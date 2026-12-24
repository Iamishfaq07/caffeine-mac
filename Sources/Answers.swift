// Answers: how something went, why the Mac is awake and whether it slept. The model only picks a line or a topic
// from a list. The words come from here, with no side effects, so Tests/main.swift can check them.

import Foundation

func clockTime(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

// MARK: - How it went

/// The last lines of a window that could say how its work went, for the model to pick from.
func endingLines(_ words: String) -> [String] {
    var lines: [String] = []
    for line in words.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        guard (4...90).contains(line.count), line.contains(where: \.isLetter), !looksLikePrompt(line), !lines.contains(line) else { continue }
        lines.append(line)
    }
    return lines.suffix(10)
}

/// "me@mac project %", also with a command typed after it.
private func looksLikePrompt(_ line: String) -> Bool {
    mentions(#"(?<!\d)(?<!\d )[%$#❯➜]$|^\S+@\S+.*[%$#❯➜] "#, in: line)
}

func saysItFailed(_ line: String) -> Bool {
    let bad = #"(?:errors?|fail(?:s|ed|ures?)?)"#
    let rest = line.replacingOccurrences(of: #"\b(?:0|no|without(?: any)?|zero) \#(bad)\b|\b\#(bad)\s*[:=]\s*0\b"#, with: "",
                                         options: [.regularExpression, .caseInsensitive])
    return mentions(#"\b\#(bad)\b|\b(?:cancell?ed|aborted|crashed|couldn['’]t|could not|unable to)\b"#, in: rest)
}

func endingText(_ window: String, line: String?, at time: Date) -> String {
    let said = line.map { ": “\($0)”" } ?? ""
    let ending = saysItFailed(line ?? "") ? "looks like it failed" : "looked finished"
    return "“\(window)” \(ending) at \(clockTime(time))\(said)."
}

// MARK: - Questions

/// What a question can be about, in words the model understands.
enum Topic: String, CaseIterable {
    case awake = "why the Mac is awake now, or what stops it from sleeping"
    case slept = "whether, when or why the Mac slept earlier"
    case ending = "how much time is left, or when it will stop or sleep"
    case stopped = "why the app stopped, paused or is off, or whether a job finished"
    case other = "something else"
}

/// "can you stay awake till 6?" asks for something, so it isn't one.
func isQuestion(_ text: String) -> Bool {
    let about = #"(?:is|are|was|were|has|have|had|did|does|do|will|would|can|could|should|won't|didn't|doesn't|isn't)"#
    return mentions(#"^\s*(?:(?:so|hey|and|ok|okay|please|tell me|show me|explain)[ ,]+)*(?:why|who|which|did|didn't|does|doesn't|is|isn't|was|has|hasn't|had|how (?:long|much|many|come)|(?:what|what's|whats)(?! about)|when \#(about))\b"#,
                    in: text.replacingOccurrences(of: "’", with: "'"))
}

/// Good enough for the usual ways to ask, on Macs without the model or when it can't tell.
func guessTopic(_ raw: String) -> Topic {
    let text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
    let past = mentions(#"\b(?:did|has|was|slept|woke|last night|overnight|yesterday)\b"#, in: text)
    let sleep = mentions(#"\b(?:sleep|slept|sleeping|asleep|awake|wake|woke)\b"#, in: text)
    if mentions(#"\b(?:didn't|won't|doesn't|can't|isn't|not|never)\b.*\bsleep"#, in: text) { return .awake }
    if past, sleep { return .slept }
    if mentions(#"\b(?:how long|how much (?:time|longer)|when (?:will|does|is)|time (?:is )?left|remaining)\b"#, in: text) { return .ending }
    if mentions(#"\b(?:stop|stopped|paused?|off|finish|finished|end|ended|done|fail|failed|happened)\b"#, in: text) { return .stopped }
    return sleep || mentions(#"\bkeep(?:s|ing)?\b"#, in: text) ? .awake : .other
}

// MARK: - When the Mac slept

struct SleepSpan: Equatable {
    var from: Date
    var to: Date?           // nil if the history ends there
    var why: String?
}

/// Reads `pmset -g log`. Macs wake for seconds at night with the screen dark; that still counts as asleep.
func sleepSpans(_ log: String) -> [SleepSpan] {
    let reader = DateFormatter()
    reader.locale = Locale(identifier: "en_US_POSIX")
    reader.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    let reasons = ["Clamshell Sleep": "the lid was closed", "Idle Sleep": "nobody was using it", "Low Power Sleep": "the battery was almost empty",
                   "Thermal Emergency Sleep": "it was too hot", "Software Sleep": "someone or an app put it to sleep"]
    var spans: [SleepSpan] = []
    for line in log.split(separator: "\n") {
        let parts = line.split(separator: "\t", maxSplits: 1)
        let head = parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard parts.count == 2, head.count > 26, let date = reader.date(from: String(head.prefix(25))) else { continue }
        let asleep = spans.last.map { $0.to == nil } ?? false
        switch head.dropFirst(26) {
        case "Sleep" where !asleep:
            let quoted = parts[1].split(separator: "'", omittingEmptySubsequences: false)
            spans.append(SleepSpan(from: date, to: nil, why: quoted.count > 1 ? reasons[String(quoted[1])] : nil))
        case "Wake" where asleep, "Start" where asleep: spans[spans.count - 1].to = date
        default: break
        }
    }
    return spans
}

/// Whether the Mac slept in the time a question asks about, or else in the last 24 hours.
func sleepAnswer(_ question: String, _ spans: [SleepSpan], now: Date = Date(), calendar: Calendar = .current) -> String {
    let today = calendar.startOfDay(for: now), yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
    func hour(_ hour: Int, on day: Date) -> Date { calendar.date(byAdding: .hour, value: hour, to: day)! }
    let from: Date, to: Date, when: String, none: String
    if mentions(#"\b(?:last night|overnight|during the night)\b"#, in: question) {
        (from, to, when, none) = (hour(20, on: yesterday), min(now, hour(10, on: today)), "last night", "didn't sleep last night")
    } else if mentions(#"\byesterday\b"#, in: question) {
        (from, to, when, none) = (yesterday, today, "yesterday", "didn't sleep yesterday")
    } else if mentions(#"\b(?:today|this morning)\b"#, in: question) {
        (from, to, when, none) = (today, now, "today", "hasn't slept today")
    } else {
        (from, to, when, none) = (now - 24 * 3600, now, "in the last 24 hours", "hasn't slept in the last 24 hours")
    }
    let slept = spans.map { (from: $0.from, to: $0.to ?? now, why: $0.why) }
        .filter { $0.to > from && $0.from < to && $0.to.timeIntervalSince($0.from) >= 60 }
    guard let longest = slept.max(by: { $0.to.timeIntervalSince($0.from) < $1.to.timeIntervalSince($1.from) }) else { return "Your Mac \(none)." }
    let details = "from \(clockTime(longest.from)) to \(clockTime(longest.to))" + (longest.why.map { ", because \($0)" } ?? "")
    if slept.count == 1 { return "Your Mac slept \(when), \(details)." }
    let total = slept.reduce(0) { $0 + min($1.to, to).timeIntervalSince(max($1.from, from)) }
    return "Your Mac slept \(slept.count) times \(when), \(shortRemaining(total)) in all. The longest was \(details)."
}
