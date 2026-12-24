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
        ]
        for (window, words, want) in windows {
            let began = Date()
            do {
                let answer = try await within(60) { try await model.state(window, words) }
                score(answer == want, words.replacingOccurrences(of: "\n", with: " / "), answer.rawValue, began)
            } catch { score(false, words, "No answer: \(error)", began) }
        }
        print("\n\(good) of \(all) right")
        exit(0)
    }
}
