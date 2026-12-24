// The decisions Caffeine makes, with no AppKit and no side effects, so Tests/main.swift can check them.

import Foundation

// MARK: - Should the Mac stay awake?

enum Reason: Equatable {
    case timer(Date), indefinite, process(String), work(String), window(String), app(String), charger, display, busy
}

enum Pause: Equatable {
    case lowBattery(Int), unplugged, heat
}

enum Status: Equatable {
    case off, awake(Reason), paused(Pause)

    var isAwake: Bool { if case .awake = self { return true } else { return false } }
    var isPaused: Bool { if case .paused = self { return true } else { return false } }
}

enum Heat: Int { case normal, serious, critical }

struct Conditions {
    var userOn = false
    var endDate: Date?
    var triggers: [Reason] = []      // automatic reasons that hold right now, most specific first
    var triggersMuted = false        // the user switched off by hand; wait for a new trigger
    var onAC = true
    var allowOnBattery = true
    var batteryPercent: Int?
    var batteryCutoff = 20           // 0 = never
    var heat = Heat.normal
    var lidClosed = false

    var status: Status {
        let reason: Reason
        if userOn {
            reason = endDate.map(Reason.timer) ?? .indefinite
        } else if !triggersMuted, let first = triggers.first {
            reason = first
        } else {
            return .off
        }
        // A closed lid traps heat, so give up earlier there.
        if heat == .critical || (heat == .serious && lidClosed) { return .paused(.heat) }
        if !onAC {
            if !allowOnBattery { return .paused(.unplugged) }
            if batteryCutoff > 0, let percent = batteryPercent, percent <= batteryCutoff {
                return .paused(.lowBattery(percent))
            }
        }
        return .awake(reason)
    }
}

// MARK: - Typed times

/// Understands `45`, `90m`, `90 min`, `1.5h`, `2 hours`, `1h30m`, `17:30`, `5pm` and `5:30pm`. Returns nil for anything else.
func parseEnd(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
    var text = raw.lowercased().filter { !$0.isWhitespace }
    for (word, letter) in [("hours", "h"), ("hour", "h"), ("hrs", "h"), ("hr", "h"),
                           ("minutes", "m"), ("minute", "m"), ("mins", "m"), ("min", "m")] {
        text = text.replacingOccurrences(of: word, with: letter)
    }
    guard !text.isEmpty else { return nil }

    if text.contains(":") || text.hasSuffix("am") || text.hasSuffix("pm") {
        return parseClock(text, now: now, calendar: calendar)
    }

    var minutes = 0.0
    if let hourMark = text.firstIndex(of: "h") {
        guard let hours = plainNumber(text[..<hourMark]) else { return nil }
        minutes = hours * 60
        var rest = text[text.index(after: hourMark)...]
        if rest.hasSuffix("m") { rest = rest.dropLast() }
        if !rest.isEmpty {
            guard let extra = plainNumber(rest) else { return nil }
            minutes += extra
        }
    } else {
        guard let value = plainNumber(text.hasSuffix("m") ? text.dropLast() : text[...]) else { return nil }
        minutes = value
    }
    guard minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
    return now.addingTimeInterval(minutes * 60)
}

private func parseClock(_ text: String, now: Date, calendar: Calendar) -> Date? {
    var body = text[...]
    let isPM = text.hasSuffix("pm")
    let twelveHour = isPM || text.hasSuffix("am")
    if twelveHour { body = body.dropLast(2) }

    let parts = body.split(separator: ":", omittingEmptySubsequences: false).map(wholeNumber)
    guard (1...2).contains(parts.count), var hour = parts[0] else { return nil }
    let minute: Int
    if parts.count == 2 {
        guard let value = parts[1] else { return nil }
        minute = value
    } else {
        minute = 0
    }
    if twelveHour {
        guard (1...12).contains(hour) else { return nil }
        hour = hour % 12 + (isPM ? 12 : 0)
    }
    guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
    return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                             matchingPolicy: .nextTime)
}

/// Digits only: `Int("+5")` and `Int("-0")` both succeed.
private func wholeNumber(_ text: Substring) -> Int? {
    text.allSatisfy { ("0"..."9").contains($0) } ? Int(text) : nil
}

/// Digits and one decimal point only: `Double("inf")`, `Double("1e300")` and `Double("0x10")` all succeed.
private func plainNumber(_ text: Substring) -> Double? {
    guard !text.isEmpty, text.allSatisfy({ ("0"..."9").contains($0) || $0 == "." }) else { return nil }
    return Double(text)
}

func shortRemaining(_ seconds: TimeInterval) -> String {
    let minutes = max(0, Int((seconds / 60).rounded(.up)))
    return minutes >= 60 ? String(format: "%dh %02dm", minutes / 60, minutes % 60) : "\(minutes)m"
}

func clockString(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds.rounded(.up)))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Finding a process

/// True when `query` names the program or one of its arguments as whole words, so `nmap` matches
/// `/opt/homebrew/bin/nmap -sV host` but not `vim nmap-notes.txt`.
func commandLine(_ command: String, matches query: String) -> Bool {
    let words = command.lowercased().split(separator: " ")
    let wanted = query.lowercased().split(separator: " ")
    guard !wanted.isEmpty else { return false }
    // `swift build` runs as `swift-build`
    if wanted.count > 1, commandLine(command, matches: wanted.joined(separator: "-")) { return true }
    guard words.count >= wanted.count else { return false }
    return (0...(words.count - wanted.count)).contains { start in
        zip(words[start...], wanted).allSatisfy { word, want in
            word == want || word.split(separator: "/").last == want
        }
    }
}

/// Looks for `query` in the output of `ps -axo pid=,ppid=,args=`, leaving out Caffeine (`own`) and what it started,
/// which includes that `ps`.
func processList(_ output: String, shows query: String, ignoring own: Int32) -> Bool {
    output.split(separator: "\n").contains { line in
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 3, let pid = Int32(parts[0]), let parent = Int32(parts[1]),
              pid != own, parent != own else { return false }
        return commandLine(String(parts[2]), matches: query)
    }
}

// MARK: - "While the Mac is busy"

/// Turns noisy CPU samples into a steady yes or no: 30 s of work to start, 3 quiet minutes to stop.
struct BusyMeter {
    private(set) var isBusy = false
    private var changingSince: Date?
    private var lastSample: Date?

    /// `cores` is how many cores' worth of CPU is in use.
    mutating func add(cores: Double, at now: Date) {
        // After sleep, a sample from before it says nothing about now.
        if let last = lastSample, now.timeIntervalSince(last) > 15 { changingSince = nil }
        lastSample = now
        let wantsChange = isBusy ? cores < 0.6 : cores >= 1
        guard wantsChange else { changingSince = nil; return }
        let since = changingSince ?? now
        changingSince = since
        if now.timeIntervalSince(since) >= (isBusy ? 180 : 30) {
            isBusy.toggle()
            changingSince = nil
        }
    }
}

// MARK: - Did lid-closed mode really work?

struct LidReport: Equatable { let seconds: TimeInterval; let stayedAwake: Bool }

/// Follows one lid-closed stretch and reports on it when the lid opens again.
struct LidWatch {
    private var closedAt: Date?
    private var slept = false
    private var heldThroughout = false

    mutating func update(closed: Bool, holding: Bool, now: Date) -> LidReport? {
        if closed {
            if closedAt == nil {
                closedAt = now
                slept = false
                heldThroughout = holding
            } else if !holding, !slept {
                heldThroughout = false      // the session ended on purpose, so sleep is fine
            }
            return nil
        }
        guard let start = closedAt else { return nil }
        closedAt = nil
        let seconds = now.timeIntervalSince(start)
        guard heldThroughout, slept || seconds >= 20 else { return nil }
        return LidReport(seconds: seconds, stayedAwake: !slept)
    }

    /// Call when macOS says it is about to sleep.
    mutating func systemWillSleep(closed: Bool, holding: Bool, now: Date) {
        _ = update(closed: closed, holding: holding, now: now)
        if closed, holding { slept = true }
    }
}

// MARK: - Links: caffeine://on?for=45m, off, toggle, watch?process=nmap

enum Command: Equatable {
    case on(until: Date?), off, toggle, watch(String)

    init?(url: URL, now: Date = Date()) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "caffeine" else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        switch parts.host?.lowercased() {
        case "on":
            guard let text = value("for") ?? value("until") else { self = .on(until: nil); return }
            guard let end = parseEnd(text, now: now) else { return nil }
            self = .on(until: end)
        case "off": self = .off
        case "toggle": self = .toggle
        case "watch":
            guard let name = value("process"), !name.isEmpty else { return nil }
            self = .watch(name)
        default: return nil
        }
    }
}

#if !STORE
// MARK: - Extra lid protection

/// Runs as root after one password prompt. It holds `pmset disablesleep` only while `flagPath` exists and
/// the app with `pid` is alive, so normal sleep comes back when Caffeine turns off, quits or crashes.
/// Anything the user can do to the flag file can only give normal sleep back or ask for what they already approved.
func lidGuardScript(pid: Int32, flagPath: String) -> String {
    """
    export TZ=UTC
    restore() { /usr/bin/pmset -a disablesleep 0; }
    trap 'restore; exit 0' TERM INT
    trap '' HUP
    born=$(/bin/ps -o lstart= -p \(pid))
    held=0
    while [ -n "$born" ] && [ "$(/bin/ps -o lstart= -p \(pid))" = "$born" ]; do
      if [ -e \(shellQuoted(flagPath)) ]; then
        /usr/bin/pmset -g | /usr/bin/grep -q 'SleepDisabled[[:space:]]*1' || /usr/bin/pmset -a disablesleep 1
        held=1
        /bin/sleep 2
      else
        [ "$held" = 0 ] || restore
        held=0
        /bin/sleep 5
      fi
    done
    restore
    """
}

func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// An AppleScript that runs `command` through the standard macOS administrator prompt.
func adminAppleScript(_ command: String, prompt: String) -> String {
    func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    return "do shell script \(quoted(command)) with prompt \(quoted(prompt)) with administrator privileges"
}

func sleepIsDisabled(pmsetOutput: String) -> Bool {
    pmsetOutput.split(separator: "\n").contains { line in
        let words = line.split(whereSeparator: \.isWhitespace)
        return words.count >= 2 && words[0] == "SleepDisabled" && words[1] == "1"
    }
}
#endif

// MARK: - Coffee

/// What a length of time pours. An hour awake is one shot of espresso, about 63 mg of caffeine.
enum Coffee: String, CaseIterable {
    case espresso, cappuccino, latte, americano

    var shots: Double { self == .americano ? 2 : 1 }
}

struct Round: Equatable {
    let coffee: Coffee
    let cups: Double          // in quarters, or halves from 90 minutes up

    init(minutes: Double) {
        switch minutes {
        case ..<45: coffee = .espresso
        case ..<90: coffee = .cappuccino
        case ..<180: coffee = .latte
        default: coffee = .americano
        }
        let steps: Double = minutes < 90 ? 4 : 2
        cups = max(0.25, (minutes / 60 / coffee.shots * steps).rounded() / steps)
    }

    var milligrams: Int { milligrams(left: 1) }
    func milligrams(left level: Double) -> Int { Int((cups * coffee.shots * 63 * level).rounded()) }

    /// How full one of the cups is. They empty one after another, the last one first.
    func fill(ofCup index: Int, left level: Double) -> Double { min(1, max(0, cups * level - Double(index))) }

    /// “4 americanos”, “1½ lattes”, “¼ espresso”
    var name: String {
        let whole = Int(cups), part = [0.25: "¼", 0.5: "½", 0.75: "¾"][cups - Double(whole)] ?? ""
        return (whole > 0 ? "\(whole)" : "") + part + " " + coffee.rawValue + (cups > 1 ? "s" : "")
    }
}
