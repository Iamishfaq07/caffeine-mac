// Asks the real on-device model a set of questions and counts the good answers.
// Needs a Mac with Apple Intelligence turned on. Run with: bash Tools/try-intelligence.sh

import Foundation

@main
struct TryIntelligence {
    static let jobs = ["swift build", "ffmpeg", "node npm run", "python3 train.py", "Google Chrome"].enumerated().map {
        Job(pid: Int32($0.offset + 100), name: $0.element, isApp: $0.element == "Google Chrome", cores: 1)
    }
    static let apps = ["Final Cut Pro", "Keynote", "Google Chrome", "Xcode", "zoom.us", "Finder"].map {
        KnownApp(id: $0, name: $0, running: true)
    }

    static func main() async {
        guard let model = Intelligence.onDevice else {
            print("Apple Intelligence isn't available on this Mac: \(Intelligence.whyNot)")
            exit(0)
        }
        var good = 0, all = 0
        func score(_ passed: Bool, _ question: String, _ answer: String, _ began: Date) {
            all += 1
            if passed { good += 1 }
            print("\(passed ? "ok   " : "WRONG") \(question)\n        \(answer) (\(String(format: "%.1f", Date().timeIntervalSince(began))) s)")
        }

        print("\nSentences")
        typealias Want = (String, (Plan) -> Bool)
        let sentences: [Want] = [
            ("Stay awake until my build finishes, screen off", { $0.wait == .job(jobs[0]) && $0.screenOn == false }),
            ("Keep going till 6 with the lid closed, but stop at 20% battery", { $0.wait == nil && $0.end != nil && $0.lidClosed && $0.batteryCutoff == 20 }),
            ("Stay on while Final Cut is open", { $0.wait == .app(apps[0]) }),
            ("until the video conversion is done", { $0.wait == .job(jobs[1]) }),
            ("keep my mac up until training is done", { $0.wait == .job(jobs[3]) }),
            ("until nmap finishes", { $0.wait == .process("nmap") }),
            ("while I'm presenting in Keynote", { $0.wait == .app(apps[1]) }),
            ("as long as it's plugged in", { $0.wait == .charger }),
            ("while my external monitor is connected", { $0.wait == .display }),
            ("until this progress bar is done", { $0.wait == .window }),
            ("my flight boards at half past four, keep it awake until then", { $0.wait == nil && $0.end != nil }),
            ("give me another hour and a half", { $0.wait == nil && $0.end.map { abs($0.timeIntervalSinceNow - 5400) < 90 } == true }),
            ("stay awake for 3 hours but let the display sleep", { $0.wait == nil && $0.end != nil && $0.screenOn == false }),
            ("just stay awake", { $0.wait == nil && $0.end == nil }),
            ("wait for the compile, then you can sleep", { $0.wait == .job(jobs[0]) }),
            ("don't sleep before the render is finished", { $0.wait == .job(jobs[1]) }),
            ("I need two and a half hours, keep the display on", { $0.wait == nil && $0.screenOn == true && $0.end.map { abs($0.timeIntervalSinceNow - 9000) < 90 } == true }),
            ("stay up while I'm on a zoom call", { $0.wait == .app(apps[4]) }),
            ("for the next 45 minutes, the monitor can go to sleep", { $0.wait == nil && $0.screenOn == false && $0.end != nil }),
            ("don't let the screen turn off until 11pm", { $0.wait == nil && $0.screenOn == true && $0.end != nil }),
        ]
        for (sentence, isRight) in sentences {
            let began = Date()
            do {
                let picked = try await within(60) { try await model.understand(sentence, jobs.map(\.name)) }
                do {
                    let plan = try Plan(picked, sentence: sentence, jobs: jobs, apps: apps)
                    score(isRight(plan), sentence, plan.lines().map(\.text).joined(separator: ". "), began)
                } catch { score(false, sentence, "\((error as? Unclear)?.text ?? "\(error)") The model said \(picked)", began) }
            } catch { score(false, sentence, "No answer: \(error)", began) }
        }

        print("\nWhich job ends by itself")
        let lists: [([String], String?)] = [
            (["Google Chrome", "ffmpeg"], "ffmpeg"), (["node npm run dev"], nil), (["cargo build"], "cargo build"),
            (["Python train.py", "Spotify"], "Python train.py"), (["Google Chrome"], nil), (["Compressor"], "Compressor"),
            (["redis-server", "rsync"], "rsync"), (["Slack"], nil), (["Minecraft", "python3 http.server"], nil), (["cargo test"], "cargo test"),
        ]
        for (names, want) in lists {
            let began = Date()
            do {
                let answer = try await within(60) { try await model.jobThatEnds(names) }
                score(answer == want, names.joined(separator: ", "), answer ?? "none", began)
            } catch { score(false, names.joined(separator: ", "), "No answer: \(error)", began) }
        }

        print("\nIs this window finished")
        let windows: [(String, String, WindowWatch.Answer)] = [
            ("HandBrake", "Encoding: 47.2%, 88 fps, ETA 00h12m31s", .working), ("HandBrake", "Work Complete\nPut down that cocktail, your queue is done!", .finished),
            ("Terminal", "Compiling Orbit (214/902)", .working), ("Terminal", "Build complete! (182.41s)\nme@mac project %", .finished),
            ("Terminal", "error: build failed\nme@mac project %", .finished), ("App Store", "Downloading 3.1 GB of 12.6 GB\nAbout 20 minutes remaining", .working),
            ("Notes", "Shopping\nMilk\nEggs", .unclear),
            ("Mail", "Hi Sam,\nLunch on Friday?\nBest, Alex", .unclear), ("Terminal", "FAILED tests/test_api.py - 3 failed, 41 passed\nme@mac api %", .finished),
            ("Finder", "Copying 214 items to Backup\n8.1 GB of 40.2 GB", .working), ("Xcode", "Archive Succeeded", .finished),
        ]
        for (window, words, want) in windows {
            let began = Date()
            do {
                let answer = try await within(60) { try await model.state(window, words) }
                score(answer == want, words.replacingOccurrences(of: "\n", with: " / "), answer.rawValue, began)
            } catch { score(false, words, "No answer: \(error)", began) }
        }
        print("\nBoth a time and something to wait for")
        for (sentence, isRight) in [
            ("until my build ends, 6pm at the latest", { $0.wait == .job(jobs[0]) && $0.end != nil }),
            ("wait for ffmpeg but no longer than 2 hours", { $0.wait == .job(jobs[1]) && $0.end != nil }),
            ("while Keynote is open, but stop at midnight", { $0.wait == .app(apps[1]) && $0.end != nil }),
            ("until the training run is over or it's 11pm", { $0.wait == .job(jobs[3]) && $0.end != nil }),
            ("until the 3 hour render is done", { $0.wait == .job(jobs[1]) && $0.end == nil }),
        ] as [Want] {
            let began = Date()
            do {
                let picked = try await within(60) { try await model.understand(sentence, jobs.map(\.name)) }
                let plan = try Plan(picked, sentence: sentence, jobs: jobs, apps: apps)
                score(isRight(plan), sentence, plan.lines().map(\.text).joined(separator: ". "), began)
            } catch { score(false, sentence, "\(error)", began) }
        }

        print("\nHow did it go")
        let endings: [(String, String, String?)] = [
            ("Terminal", "me@mac app % make\nCompiling 41 files\nerror: no such module 'Foo'\nBUILD FAILED, 2 errors\nme@mac app %", "BUILD FAILED, 2 errors"),
            ("HandBrake", "Source: holiday.mov\nPreset: Fast 1080p30\nWork Complete\nStart Queue", "Work Complete"),
            ("Terminal", "test_login.py ....\ntest_api.py ..F\n1 failed, 41 passed in 12.3s\nme@mac api %", "1 failed, 41 passed in 12.3s"),
            ("Final Cut Pro", "Libraries\nHoliday 2026\nShare Successful\nClose", "Share Successful"),
            ("Notes", "Shopping\nMilk and bread\nEggs", nil),
        ]
        for (window, words, want) in endings {
            let began = Date()
            do {
                let line = try await within(60) { try await model.ending(window, endingLines(words)) }
                score(line == want, words.replacingOccurrences(of: "\n", with: " / "), endingText(window, line: line, at: Date()), began)
            } catch { score(false, words, "No answer: \(error)", began) }
        }

        print("\nWhat a question is about (questions the plain rules can't place)")
        let questions: [(String, Topic)] = [
            ("what's going on with my Mac's power?", .awake), ("why is the battery draining so fast with nothing open?", .battery), ("what keeps the machine up?", .awake),
            ("how much more do I have?", .ending), ("what happened to my export?", .stopped), ("who won the world cup?", .other),
            ("why did you give up on my build?", .stopped), ("was the machine out cold during the night?", .slept),
        ]
        for (question, want) in questions {
            let began = Date()
            do {
                let guess = guessTopic(question)
                let topic = guess != .other ? guess : try await within(60) { try await model.topic(question) }
                score(topic == want, question, "\(topic)" + (guess != .other ? " (rules)" : ""), began)
            } catch { score(false, question, "No answer: \(error)", began) }
        }

        print("\n\(good) of \(all) right")
        exit(0)
    }
}
