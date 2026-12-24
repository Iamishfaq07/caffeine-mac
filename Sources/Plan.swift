// What Caffeine does with the on-device model's answers. The model only points at words or picks from a list.
// Everything that decides anything is here, with no side effects, so Tests/main.swift can check it.

import Foundation

// MARK: - Jobs: programs that are hard at work

struct Job: Equatable {
    var pid: Int32
    var name: String
    var isApp: Bool         // an app stays open after its work is done, so wait for it to go quiet instead
    var cores: Double       // CPU in use, counted in cores, with everything it started
}

/// Groups `ps -axo pid=,ppid=,pcpu=,args=` into what a person would call one job: a build is one job, not its
/// hundred compilers. Leaves out macOS itself, terminals, and Caffeine (`own`). Busiest first.
func runningJobs(_ output: String, ignoring own: Int32) -> [Job] {
    var entries: [Int32: (parent: Int32, cores: Double, command: String)] = [:]
    for line in output.split(separator: "\n") {
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count == 4, let pid = Int32(parts[0]), let parent = Int32(parts[1]),
              let percent = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { continue }
        entries[pid] = (parent, percent / 100, parts[3].trimmingCharacters(in: .whitespaces))
    }

    /// The process a person started: as far up as we can go without reaching a terminal, a shell or launchd.
    func root(of pid: Int32) -> Int32? {
        var current = pid
        for _ in 0..<64 {
            guard current != own, let entry = entries[current] else { return nil }
            guard entry.parent > 1, let parent = entries[entry.parent], !hostsJobs(parent.command) else { return current }
            current = entry.parent
        }
        return nil
    }

    var jobs: [String: Job] = [:]
    for (pid, entry) in entries {
        guard let top = root(of: pid), let command = entries[top]?.command, !isPartOfMacOS(command) else { continue }
        let app = appInside(command)
        if app == nil, hostsJobs(command) { continue }
        let key = app ?? "\(top)"
        var job = jobs[key] ?? Job(pid: top, name: app ?? commandName(command), isApp: app != nil, cores: 0)
        job.pid = min(job.pid, top)
        job.cores += entry.cores
        jobs[key] = job
    }
    return jobs.values.filter { !$0.name.isEmpty }.sorted { ($0.cores, $1.pid) > ($1.cores, $0.pid) }
}

private let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh"]
private let interpreters: Set<String> = ["node", "ruby", "perl", "java", "deno", "bun", "php", "rscript"]

/// Things that start jobs and carry on after them.
private func hostsJobs(_ command: String) -> Bool {
    var words = command.split(separator: " ")
    let program = words.isEmpty ? "" : baseName(words.removeFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "-:"))
    if shells.contains(program) {
        // No script, so it's a prompt. Or a script on the command line, where what it runs says more than its text.
        return words.allSatisfy { $0.hasPrefix("-") } || words.prefix { $0.hasPrefix("-") }.contains { !$0.hasPrefix("--") && $0.hasSuffix("c") }
    }
    return ["login", "sshd", "sshd-session", "tmux", "screen", "claude", "codex", "gemini"].contains(program)
}

private func isPartOfMacOS(_ command: String) -> Bool {
    if command.hasPrefix("/System/Applications/") { return false }
    return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "("].contains(where: command.hasPrefix)
}

/// "Final Cut Pro" for anything inside Final Cut Pro.app. Tools inside Xcode and Python's framework aren't apps.
private func appInside(_ command: String) -> String? {
    guard command.hasPrefix("/"), let end = command.range(of: ".app/Contents/"),
          !mentions(#"\s[-/]|[*"'=]"#, in: String(command[..<end.lowerBound])),        // an app named in a command's options
          !command[end.upperBound...].hasPrefix("Developer/") else { return nil }
    let name = command[..<end.lowerBound].split(separator: "/").last.map(String.init) ?? ""
    return name.isEmpty || name == "Python" ? nil : name
}

/// "ffmpeg", "swift build", "python3 train.py", "npm run build". Stops at the first flag or path.
private func commandName(_ command: String) -> String {
    var text = command[...]
    for inside in [".app/Contents/Developer/", "Python.app/Contents/MacOS/"] {
        if let range = text.range(of: inside) { text = text[range.upperBound...] }     // the path may have spaces
    }
    var words = text.split(separator: " ")
    guard !words.isEmpty else { return "" }
    var program = baseName(words.removeFirst())
    if program == "node", let script = words.first.map(baseName), ["npm", "npx", "yarn", "pnpm"].contains(script) {
        program = script            // "npm run dev", not "node npm run"
        words.removeFirst()
    }
    let isShell = shells.contains(program)
    let runsScript = isShell || interpreters.contains(program) || program.lowercased().hasPrefix("python")
    var name = isShell ? [] : [program]
    for word in words where name.count < 3 {
        if word.hasPrefix("-") {
            if runsScript, name.count == (isShell ? 0 : 1) { continue }
            break
        }
        if runsScript, name.count == (isShell ? 0 : 1) { name.append(baseName(word)); continue }
        guard word.count <= 20, word.allSatisfy({ $0.isLetter || $0.isNumber || "._-:".contains($0) }) else { break }
        name.append(String(word))
    }
    return String(name.joined(separator: " ").prefix(40))
}

private func baseName(_ word: Substring) -> String { word.split(separator: "/").last.map(String.init) ?? "" }

/// Decides when a job is over: a command when it ends, an app when it has been quiet for three minutes.
struct JobWatch: Equatable {
    let job: Job
    private var quietSince: Date?
    private var lastLook: Date?

    init(_ job: Job) { self.job = job }

    mutating func isOver(_ jobs: [Job], at now: Date) -> Bool {
        if let last = lastLook, now.timeIntervalSince(last) > 60 { quietSince = nil }      // the Mac slept
        lastLook = now
        guard let current = jobs.first(where: { job.isApp ? $0.isApp && $0.name == job.name : $0.pid == job.pid }) else { return true }
        guard job.isApp, current.cores < 0.15 else { quietSince = nil; return false }
        let since = quietSince ?? now
        quietSince = since
        return now.timeIntervalSince(since) >= 180
    }
}

/// What people call a kind of work, and the programs that do it. For "my build", when the model can't tell which job that is.
private struct JobKind {
    let said: String
    let programs: String

    static let all = [
        JobKind(said: #"\b(?:builds?|building|compil\w*)\b"#,
                programs: #"\b(?:build|make|swiftc|cargo (?:build|install)|rustc|ninja|gradlew?|mvn|bazel|tsc|webpack|clang|gcc|xcodebuild|xcode)\b"#),
        JobKind(said: #"\b(?:tests?|testing)\b"#, programs: #"\b(?:x?c?tests?|pytest|jest|vitest|rspec|playwright)\b"#),
        JobKind(said: #"\b(?:videos?|conver(?:t|sion)\w*|encod\w+|transcod\w+|export\w*|render\w*)\b"#,
                programs: #"\b(?:ffmpeg|handbrake(?:cli)?|final cut pro|compressor|imovie|davinci resolve|premiere pro|after effects|media encoder|blender|x26[45])\b"#),
        JobKind(said: #"\b(?:train\w*|fine-?tun\w+)\b"#, programs: #"(?:\b|_)(?:train\w*|finetune\w*)"#),
        JobKind(said: #"\bdownload\w*\b"#, programs: #"\b(?:curl|wget|aria2c|yt-dlp|download\w*)\b"#),
        JobKind(said: #"\b(?:backups?|back(?:ing)? up|sync\w*)\b"#, programs: #"\b(?:backup\w*|rsync|restic|borg|rclone)\b"#),
        JobKind(said: #"\b(?:install\w*|updat\w+|upgrad\w+)\b"#, programs: #"\b(?:brew|pip3?|install|update|upgrade)\b"#),
    ]
}

/// False for servers and watchers, which run until someone stops them. The model often takes those for jobs.
func mayEnd(_ name: String) -> Bool {
    if mentions(#"\b(?:watch|nodemon|runserver|compose up|(?:npm|yarn|pnpm|bun) start)\b"#, in: name) { return false }
    return !mentions(#"\b(?:dev|serve|server|preview|storybook|jupyter)\b"#, in: name) || mentions(#"\b(?:build|test|export)\b"#, in: name)
}

// MARK: - Spoken times

/// Finds the end in "till 6", "for the next hour and a half", "until quarter past 3 tomorrow" or "for two hours".
/// A bare hour means the next one to come, morning or evening.
func spokenEnd(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
    let text = plainWords(raw)
    let numeral = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#
    let notALength = #"(?![\d:.]|\s*(?:h|hrs?|hours?|m|mins?|minutes?|days?|more|left|of|files?|items?|downloads?|jobs?|steps?|episodes?|times)(?![a-z]))"#
    let leadIn = #"\b(?:until|till?|by|at|before|later than|not past)\s+(?:(?:about|around|roughly|at|tomorrow|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\s+)*"#
    for pattern in [leadIn + numeral + notALength, #"\b(\d{1,2}):(\d{2})\s*(am|pm)?(?![\d:a-z])"#, #"\b(\d{1,2})()\s*(am|pm)\b"#] {
        if let parts = firstMatch(pattern, in: text), let end = clock(parts, in: text, now: now, calendar: calendar) { return end }
    }

    var minutes = 0.0
    for parts in matches(#"(\d+(?:\.\d+)?)\s*(?:more |full |whole )?(h|m|d)(?:rs?|ours?|ins?|inutes?|ays?)?(?![a-z])"#, in: text) {
        minutes += (Double(parts[1]) ?? 0) * (parts[2] == "h" ? 60 : parts[2] == "d" ? 24 * 60 : 1)
    }
    guard minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
    return now.addingTimeInterval(minutes * 60)
}

private func clock(_ parts: [String], in text: String, now: Date, calendar: Calendar) -> Date? {
    guard var hour = Int(parts[1]), hour < 24 else { return nil }
    let minute = Int(parts[2]) ?? 0
    guard minute < 60 else { return nil }
    let tomorrow = text.contains(" tomorrow ")
    let weekday = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex { text.contains(" \($0) ") }
    var hours: [Int]
    if !parts[3].isEmpty {
        guard (1...12).contains(hour) else { return nil }
        hour = hour % 12 + (parts[3] == "pm" ? 12 : 0)
        hours = [hour]
    } else if (1...12).contains(hour), !parts[1].hasPrefix("0") {
        // On another day, 6 to 11 is the morning and the rest the afternoon. Today, whichever comes first.
        hours = tomorrow || weekday != nil ? [(6...11).contains(hour) ? hour : hour % 12 + 12] : [hour % 12, hour % 12 + 12]
    } else {
        hours = [hour]
    }
    let start = tomorrow ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))! - 1 : now
    return hours.compactMap {
        calendar.nextDate(after: start, matching: DateComponents(hour: $0, minute: minute, second: 0, weekday: weekday.map { $0 + 1 }),
                          matchingPolicy: .nextTime)
    }.min()
}

/// Lowercase words with a space on each side, numbers as digits, and no percentages.
private func plainWords(_ raw: String) -> String {
    var text = " " + raw.lowercased().replacingOccurrences(of: "’", with: "'") + " "
    func swap(_ pattern: String, _ with: String) {
        text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }
    swap(#"([ap])\.m\.?"#, "$1m")
    swap(#"\s*o'clock"#, "")
    let ones = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    swap(#"\bthree quarters of an hour\b"#, "45 minutes")
    for (t, ten) in tens.enumerated() {
        for (o, one) in ones.prefix(9).enumerated() { swap("\\b\(ten)[ -]\(one)\\b", "\(t * 10 + 21 + o)") }
        swap("\\b\(ten)\\b", "\(t * 10 + 20)")
    }
    for (i, one) in ones.enumerated() { swap("\\b\(one)\\b", "\(i + 1)") }
    swap(#"\d+\s*(?:%|per ?cent\b)"#, " ")
    swap(#"\b(?:a )?couple(?: of)?\b"#, "2")
    swap(#"\b(\d+) hours? and a half\b"#, "$1.5 hours")
    swap(#"\b(\d+) hours? and a quarter\b"#, "$1.25 hours")
    swap(#"\b(?:(?:an?|another|next) )?hour and a half\b"#, "90 minutes")
    swap(#"\b(?:(?:an?|another|next) )?hour and a quarter\b"#, "75 minutes")
    swap(#"\b(\d+) and a half hours?\b"#, "$1.5 hours")
    swap(#"\b(?:a )?half(?: an)? hour\b"#, "30 minutes")
    swap(#"\b(?:a )?quarter of an hour\b"#, "15 minutes")
    swap(#"\b(?:an|next|another) (hour|minute|day)\b"#, "1 $1")
    swap(#"\ba (minute|day)\b"#, "1 $1")
    swap(#"\bhalf past (\d{1,2})\b"#, "$1:30")
    swap(#"\b(?:a )?quarter past (\d{1,2})\b"#, "$1:15")
    if let parts = firstMatch(#"\b(?:a )?quarter to (\d{1,2})\b"#, in: text), let hour = Int(parts[1]), (1...12).contains(hour) {
        text = text.replacingOccurrences(of: parts[0], with: "\(hour == 1 ? 12 : hour - 1):45")
    }
    swap(#"\b(?:noon|midday)\b"#, "12pm")
    swap(#"\bmidnight\b"#, "12am")
    swap(#"\b(\d{1,2})\.(\d{2})(?=\s*[ap]m\b)"#, "$1:$2")
    let hour = #"\b(\d{1,2}(?::\d{2})?)\s*"#
    swap(hour + #"(tomorrow )?(?:in the |this )?morning\b"#, "$1am $2")
    swap(hour + #"(tomorrow )?(?:in the |this )?(?:evening|afternoon)\b"#, "$1pm $2")
    swap(#"\b12\s*(?:at night|tonight)\b"#, "12am")
    swap(hour + #"(?:at night|tonight)\b"#, "$1pm")
    swap(#"[^a-z0-9:.']+"#, " ")
    swap(#"\b(\d{1,2}(?::\d{2})?) ?(am|pm|) ?at the latest\b"#, "by $1$2")
    swap(#"\.(?!\d)"#, " ")
    swap(#"\s+"#, " ")
    return text
}

private func matches(_ pattern: String, in text: String) -> [[String]] {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
        (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

func firstMatch(_ pattern: String, in text: String) -> [String]? { matches(pattern, in: text).first }

func mentions(_ pattern: String, in text: String) -> Bool { firstMatch(pattern, in: text) != nil }

/// What the sentence itself says about the screen: true to keep it on, false to let it turn off, nil if it's silent.
private func screenWish(in text: String) -> Bool? {
    let screen = "(?:the |my )?(?:screen|display|monitor)"
    let dark = "(?:off|sleep|sleeping|asleep|dark|black|dim)"
    let to = "(?:(?:is|be|can|may|should|to|turn|turns|turned|turning|go|goes|going) )*"
    if mentions("\\b(?:don't|do not|never|without) (?:(?:let|letting|allow|turn|turning) )?(?:off )?\(screen) (?:\(to)\(dark)\\b)", in: text)
        || mentions("\\b(?:don't|do not|never|without) (?:turn|turning|switch|switching) off \(screen)\\b", in: text) { return true }
    if mentions("\\b\(screen) \(to)\(dark)\\b", in: text) || mentions("\\boff \(screen)\\b", in: text) { return false }
    return mentions("\\b\(screen) (?:(?:is|be|can|should|to|stay|stays|staying|kept) )*on\\b", in: text) ? true : nil
}

// MARK: - From a sentence to a plan

struct KnownApp: Equatable { var id: String; var name: String; var running: Bool }

/// What the model may say a sentence is waiting for, in words it understands.
enum WaitingFor: String, CaseIterable {
    case nothing = "nothing"
    case job = "a program, build, export or other job to finish"
    case app = "an app being open"
    case charger = "the charger being connected"
    case display = "an external display being connected"
    case busy = "the Mac being busy"
    case window = "something shown on the screen to finish"
}

/// The model's answer: words from the sentence and choices from lists. Not to be trusted until `Plan` has checked it.
struct Picked: Equatable {
    var time = ""
    var waitingFor = WaitingFor.nothing
    var name = ""               // the app or program, as the person wrote it
    var job = ""                // one of the running jobs
    var screen = ""             // "on", "off" or anything else for not mentioned
}

/// Why a sentence can't be used, in words for the person who typed it.
struct Unclear: Error, Equatable {
    let text: String
    var isChat = false          // it wasn't about waiting at all, so answer it instead
}

struct Plan: Equatable {
    enum Wait: Equatable {
        case job(Job), process(String), app(KnownApp), charger, display, busy, window

        /// True for rules, which stay in Automatic, and false for things that end once.
        var isRule: Bool {
            switch self {
            case .app, .charger, .display, .busy: return true
            case .job, .process, .window: return false
            }
        }
    }

    var end: Date?
    var wait: Wait?
    var lidClosed = false
    var screenOn: Bool?
    var batteryCutoff: Int?

    /// Battery and lid come straight from the sentence. A wrong guess there could cost someone their work or cook their Mac.
    init(_ picked: Picked, sentence: String, jobs: [Job], idle: [Job] = [], apps: [KnownApp], hasLid: Bool = true, seesProcesses: Bool = true,
         now: Date = Date(), calendar: Calendar = .current) throws {
        let text = plainWords(sentence)
        let raw = sentence.lowercased()

        if mentions(#"\blid\b"#, in: text), mentions(#"\b(?:closed?|shut|down|closing)\b"#, in: text),
           !mentions(#"\b(?:without|don't|do not|not|never|isn't|unless)\b[^.,]*\b(?:clos|shut)"#, in: text) {
            guard hasLid else { throw Unclear(text: "Lid-closed mode isn't available here. Leave that part out.") }
            lidClosed = true
        }
        if let parts = firstMatch(#"\b(?:battery|charge)\b\D{0,30}?(\d{1,2})\s*(?:%|per ?cent)|(\d{1,2})\s*(?:%|per ?cent)\s+(?:of\s+)?(?:battery|charge)\b"#, in: raw),
           let percent = Int(parts[1].isEmpty ? parts[2] : parts[1]), (5...95).contains(percent) {
            batteryCutoff = percent
        }
        if let said = screenWish(in: text) {
            screenOn = said
        } else if mentions(#"\b(?:screen|display|monitor)\b"#, in: text), picked.waitingFor != .display, ["on", "off"].contains(picked.screen) {
            screenOn = picked.screen == "on"
        }

        let waits = mentions(#"\b(?:until|till?|while|when|whenever|for|after|once|as long as)\b(?! (?:the |my )?lid\b)"#, in: text)
        let stays = lidClosed && !mentions(#"\b(?:stop|off|sleep)\b"#, in: text)
            || mentions(#"\b(?:stay|keep|awake|on|forever|always|don't sleep|never sleep|run|running)\b"#, in: text)
            || mentions(#"\b(?:don't|do not|never)\s+(?:let|allow)\b.*\bsleep|\b(?:stop|prevent)\b.*\b(?:from )?sleeping\b"#, in: text)
        do {
            wait = try Plan.wait(for: picked, text: text, jobs: jobs, idle: idle, apps: apps, seesProcesses: seesProcesses)
        } catch let unclear as Unclear {
            throw Unclear(text: unclear.text, isChat: !waits && !stays)       // "I'm watching a movie" names no app
        }
        // "Until the 3 hour render is done" waits for the render. The 3 hours only describe it.
        let timed = wait == nil ? sentence : sentence.replacingOccurrences(
            of: #"\b[\w.]+[ -]?(?:hours?|hrs?|h|minutes?|mins?|days?)[ -](?:long )?(?:render|export|build|video|movie|job|task|download|upload|backup|tests?|training|run|script)\b"#,
            with: "", options: [.regularExpression, .caseInsensitive])
        if picked.time.contains(where: \.isLetter) || picked.time.contains(where: \.isNumber), picked.time.lowercased() != "none" {
            end = spokenEnd(withNeighbors(of: picked.time, in: timed), now: now, calendar: calendar)
        }
        // The model sometimes misses the time when there is also something to wait for. Only look again if it's clearly a limit.
        if end == nil, wait == nil || mentions(#"\b(?:latest|later than|longer than|not past|at most|max|maximum|whichever|or|but)\b"#, in: raw) {
            end = spokenEnd(timed, now: now, calendar: calendar)
        }
        if end != nil, wait != nil, mentions(#"\b(?:at least|minimum|whichever (?:is|comes|ends) (?:later|last)|the later)\b"#, in: text) {
            throw Unclear(text: "I can only stop at whichever comes first. Try “until ffmpeg ends, 6pm at the latest”.")
        }
        guard end == nil, wait == nil else { return }
        if mentions(#"^ (?:please )?(?:stop|off|turn (?:it |caffeine )?off|quit|sleep|go to sleep)\b(?!.*\b(?:from )?sleeping\b)"#, in: text) {
            throw Unclear(text: "To turn it off, click the cup.")
        }
        // "Until the battery is at 20%" and "while the lid is closed" are covered by those switches.
        if batteryCutoff != nil, mentions(#"\b(?:until|till?)\s+(?:(?:the|my|battery|charge|is|at|it|gets|reaches|hits|drops|to)\s+)*\d{1,2}\s*(?:%|per ?cent)"#, in: raw) { return }
        if waits || !stays {
            throw Unclear(text: "I couldn't tell when to stop. Try “until 6pm” or “while Keynote is open”.", isChat: !waits)
        }
    }

    private static func wait(for picked: Picked, text: String, jobs: [Job], idle: [Job], apps: [KnownApp], seesProcesses: Bool) throws -> Wait? {
        // A small model sometimes fills in a choice nobody asked for, so the sentence has to back it up.
        switch picked.waitingFor {
        case .nothing: return nil
        case .charger: return mentions(#"\b(?:charg\w*|plugged|power|adapter|mains)\b"#, in: text) ? .charger : nil
        case .display: return mentions(#"\b(?:displays?|monitors?|screens?|tv|projector)\b"#, in: text) ? .display : nil
        case .busy: return mentions(#"\b(?:busy|working|cpu|processor)\b"#, in: text) ? .busy : nil
        case .window: return mentions(#"\b(?:screen|window|bar|progress|this|that)\b"#, in: text) ? .window : nil
        case .app, .job: break
        }

        let name = askedName(picked.name, in: text)
        if picked.waitingFor == .app {
            guard let name = name, let index = bestMatch(name, in: apps.map(\.name)) else {
                throw Unclear(text: name.map { "I couldn't find an app called “\($0)”." } ?? "Which app? Use its name.")
            }
            return .app(apps[index])
        }
        if name == nil, mentions(#"\b(?:progress bar|this (?:window|bar|screen))\b"#, in: text) { return .window }
        // A time alone, which the model took for a job
        if name == nil, !JobKind.all.contains(where: { mentions($0.said, in: text) }), !jobs.contains(where: { $0.name == picked.job }),
           spokenEnd(text) != nil { return nil }
        guard seesProcesses else {
            throw Unclear(text: "This edition can't see other programs. Try “while my Mac is busy”.")
        }
        if let name = name, let index = bestMatch(name, in: jobs.map(\.name)) { return .job(jobs[index]) }
        if let name = name, let index = bestMatch(name, in: apps.map(\.name)), apps[index].running { return .app(apps[index]) }
        // A build does nothing itself while its compilers work, so it may look idle at this moment.
        if let name = name, let index = bestMatch(name, in: idle.map(\.name)) { return .job(idle[index]) }
        if let name = name { return .process(name) }
        let kinds = JobKind.all.filter { mentions($0.said, in: text) }
        if let job = jobs.first(where: { job in kinds.contains { mentions($0.programs, in: job.name) } }) { return .job(job) }
        if let job = jobs.first(where: { $0.name == picked.job }) { return .job(job) }
        if let job = idle.first(where: { job in !job.isApp && kinds.contains { mentions($0.programs, in: job.name) } }) { return .job(job) }
        throw Unclear(text: "I can't see that running. Start it first, or use its name: “until ffmpeg ends”.")
    }

    /// The model's name for something, if the person really wrote it and it says more than "my build".
    private static func askedName(_ raw: String, in text: String) -> String? {
        let empty: Set<String> = ["", "none", "my", "the", "a", "an", "this", "that", "it", "app", "program", "process", "job", "task",
                                  "build", "download", "export", "render", "upload", "backup", "script", "test", "tests", "training",
                                  "update", "install", "video", "file", "files", "work", "mac", "caffeine", "nothing",
                                  "conversion", "converting", "encode", "encoding", "exporting", "rendering", "compile", "compiling",
                                  "compilation", "building", "testing", "model", "long", "big", "current", "running", "run", "runs"]
        let words = raw.split(whereSeparator: { $0.isWhitespace || "“”\"',".contains($0) }).map(String.init)
        guard words.contains(where: { !empty.contains($0.lowercased()) }) else { return nil }
        let squeezed = text.filter { $0.isLetter || $0.isNumber }
        let said = words.filter { squeezed.contains($0.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let kept = said.drop { ["my", "the", "a", "an", "this", "that"].contains($0.lowercased()) }
        guard kept.contains(where: { !empty.contains($0.lowercased()) }) else { return nil }
        return kept.joined(separator: " ")
    }

    // MARK: Words for the card

    struct Line: Equatable { var symbol: String; var text: String }

    func lines(now: Date = Date(), calendar: Calendar = .current) -> [Line] {
        var lines: [Line] = []
        func clock(_ end: Date) -> String {
            let day = calendar.isDate(end, inSameDayAs: now) ? "" : end.formatted(.dateTime.weekday(.wide)) + " "
            return "\(day)\(clockTime(end)), in \(shortRemaining(end.timeIntervalSince(now)))"
        }
        switch wait {
        case .job(let job): lines.append(Line(symbol: "hourglass", text: job.isApp ? "Until \(job.name) goes quiet" : "Until “\(job.name)” ends"))
        case .process(let name): lines.append(Line(symbol: "hourglass", text: "Until “\(name)” ends"))
        case .app(let app): lines.append(Line(symbol: "square.grid.2x2", text: app.running ? "While \(app.name) is open" : "Whenever \(app.name) is open. It isn't now"))
        case .charger: lines.append(Line(symbol: "powerplug", text: "While the charger is connected"))
        case .display: lines.append(Line(symbol: "display.2", text: "While a display is connected"))
        case .busy: lines.append(Line(symbol: "cpu", text: "While your Mac is busy"))
        case .window: lines.append(Line(symbol: "eye", text: "Until a window you choose looks finished"))
        case nil:
            guard let end = end else { lines.append(Line(symbol: "infinity", text: "Until you turn it off")); break }
            lines.append(Line(symbol: "clock", text: "Until \(clock(end))"))
        }
        if wait != nil, let end = end { lines.append(Line(symbol: "clock", text: "Or at \(clock(end)), whichever comes first")) }
        if lidClosed { lines.append(Line(symbol: "laptopcomputer", text: "With the lid closed")) }
        if let on = screenOn { lines.append(Line(symbol: "display", text: on ? "The screen stays on" : "The screen can turn off")) }
        if let percent = batteryCutoff { lines.append(Line(symbol: "battery.25", text: "Pauses when the battery reaches \(percent)%")) }
        return lines
    }

    /// True if starting this changes switches that stay changed afterwards.
    var changesSettings: Bool {
        // With a time limit, the rule goes off again by itself.
        lidClosed || screenOn != nil || batteryCutoff != nil || (end == nil && wait?.isRule == true)
    }
}

/// The model often copies "6" out of "till 6 tomorrow". The words around it carry the meaning, so take them too.
private func withNeighbors(of phrase: String, in sentence: String) -> String {
    let before: Set<String> = ["until", "till", "til", "by", "at", "before", "about", "around", "for", "next", "the", "tomorrow", "on",
                               "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "half", "quarter", "past", "to", "a"]
    let after: Set<String> = ["am", "pm", "a.m.", "p.m.", "a.m", "p.m", "o'clock", "o’clock", "tomorrow", "tonight", "in", "the", "this", "at", "night", "on",
                              "morning", "evening", "afternoon", "h", "hour", "hours", "m", "min", "mins", "minute", "minutes", "days", "and", "a", "half",
                              "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    guard let range = sentence.range(of: phrase.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) else { return sentence }
    let word: (Substring) -> String = { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",;!?")) }
    let left = sentence[..<range.lowerBound].split(separator: " ").reversed().prefix { before.contains(word($0)) }.reversed()
    let right = sentence[range.upperBound...].split(separator: " ").prefix { after.contains(word($0)) }
    return (left.map(String.init) + [String(sentence[range])] + right.map(String.init)).joined(separator: " ")
}

/// Finds "final cut" in ["Finder", "Final Cut Pro"]. Whole words only, and the shortest name wins.
func bestMatch(_ query: String, in names: [String]) -> Int? {
    func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    let wanted = words(query)
    guard !wanted.isEmpty else { return nil }
    func contains(_ long: [String], _ short: [String]) -> Bool {
        !short.isEmpty && long.count >= short.count
            && (0...(long.count - short.count)).contains { Array(long[$0..<($0 + short.count)]) == short }
    }
    let ranked = names.indices.sorted { (names[$0].count, $0) < (names[$1].count, $1) }
    return ranked.first { words(names[$0]) == wanted }
        ?? ranked.first { words(names[$0]).joined() == wanted.joined() }
        ?? ranked.first { contains(words(names[$0]), wanted) }
        ?? ranked.last { contains(wanted, words(names[$0])) }
}

// MARK: - Watching a window until it looks finished

/// One look at a window: the words in it and a tiny gray copy of the picture.
struct Look: Equatable {
    var text: String
    var picture: [UInt8]
}

/// Ends only after two looks in a row say "finished", or when nothing has moved for a long time.
struct WindowWatch {
    enum Answer: String, CaseIterable { case working = "still working", finished = "finished", unclear = "can't tell" }
    enum Step: Equatable { case ask, wait, done(Ending) }
    enum Ending: Equatable { case finished, still, closed, tooLong }

    static let limit: TimeInterval = 12 * 3600

    private let began: Date
    private var last: Look?
    private var lastChange: Date
    private var lastTry: Date
    private var answer: Answer?
    private var finishedLooks = 0
    private(set) var finishedAt: Date?       // the first of the looks that said so
    private var timesGone = 0

    init(now: Date) { began = now; lastChange = now; lastTry = now }

    /// `ask` means the words are new and the model should read them. A window with no words is never asked about.
    mutating func saw(_ look: Look, at now: Date) -> Step {
        if now.timeIntervalSince(began) >= WindowWatch.limit { return .done(.tooLong) }
        if now.timeIntervalSince(lastTry) > 300 { lastChange = now }       // the Mac slept, so nothing could move
        lastTry = now
        timesGone = 0
        let newWords = look.text != last?.text
        if newWords || moved(from: last?.picture ?? [], to: look.picture) {
            last = look
            lastChange = now
        }
        if newWords {
            answer = look.text.isEmpty ? .unclear : nil
            if look.text.isEmpty { finishedLooks = 0 }
        }
        // Longer when it says it's working: some progress bars sit still for a while.
        let patience: TimeInterval = answer == .working ? 40 * 60 : 20 * 60
        let stuck = now.timeIntervalSince(lastChange) >= patience
        switch answer {
        case nil: return stuck ? .done(.still) : .ask
        case .finished:
            finishedLooks += 1
            return finishedLooks >= 2 ? .done(.finished) : .wait
        case .working, .unclear: return stuck ? .done(.still) : .wait
        }
    }

    /// nil when the model couldn't answer; the next look asks again.
    mutating func heard(_ said: Answer?) -> Step {
        answer = said
        finishedLooks = said == .finished ? finishedLooks + 1 : 0
        finishedAt = said == .finished ? finishedAt ?? lastTry : nil
        return finishedLooks >= 2 ? .done(.finished) : .wait
    }

    /// Call when a look failed. The window may be minimized or the screen locked, so keep waiting unless it's `gone`.
    mutating func missed(at now: Date, gone: Bool) -> Step {
        lastTry = now
        lastChange = now
        timesGone = gone ? timesGone + 1 : 0
        if timesGone >= 2 { return .done(.closed) }
        return now.timeIntervalSince(began) >= WindowWatch.limit ? .done(.tooLong) : .wait
    }

    /// A few cells must change by more than a blinking cursor would.
    private func moved(from old: [UInt8], to new: [UInt8]) -> Bool {
        guard old.count == new.count else { return true }
        return zip(old, new).filter { abs(Int($0) - Int($1)) > 6 }.count >= 3
    }
}

/// Corrects the model with what the window plainly shows: a terminal is back at its prompt right after saying how it went.
func checked(_ answer: WindowWatch.Answer, words: String) -> WindowWatch.Answer {
    let lines = words.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard let last = lines.last, mentions(#"(?<!\d)(?<!\d )[%$#❯➜]$"#, in: last),
          mentions(#"\b(?:error|failed|failure|succeeded|complete|completed|finished|done|canceled|cancelled)\b"#,
                   in: lines.dropLast().suffix(3).joined(separator: "\n")) else { return answer }
    return .finished
}

/// Terminals and logs say how it went at the end and what it is at the start, so keep both.
func shortened(_ text: String, to limit: Int = 2400) -> String {
    text.count <= limit ? text : text.prefix(limit / 4) + "\n…\n" + text.suffix(limit * 3 / 4)
}
