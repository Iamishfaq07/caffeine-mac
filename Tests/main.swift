// Plain checks for Sources/Logic.swift. Run with: bash test.sh

import Foundation

var failures = 0
var checks = 0
func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !condition { failures += 1; print("FAIL line \(line): \(what)") }
}

// `print-guard <pid> <flag>` prints the root script so test.sh can run the real one.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "print-guard" {
    print(lidGuardScript(pid: Int32(CommandLine.arguments[2])!, flagPath: CommandLine.arguments[3]))
    exit(0)
}

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
let noon = utc.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))!
func minutes(_ text: String) -> Double? {
    parseEnd(text, now: noon, calendar: utc).map { $0.timeIntervalSince(noon) / 60 }
}

// Typed times
for (text, want) in [("45", 45.0), ("90m", 90), ("1.5h", 90), ("1h30m", 90), ("1h30", 90), (" 2 h ", 120),
                     ("90 min", 90), ("2 hours", 120), ("1 hr 30 mins", 90), ("1 hour", 60), ("45 Minutes", 45),
                     ("17:30", 330), ("5pm", 300), ("5:30PM", 330), ("12am", 720), ("12pm", 1440), ("11:00", 1380)] {
    expect(minutes(text) == want, "\(text) should be \(want) minutes, got \(String(describing: minutes(text)))")
}
for bad in ["", "inf", "infinity", "nan", "1e300", "0x10", "-5", "0", "abc", "25:00", "12:75", "13pm", "1:2:3",
            ":30", "5:", "h", "m", "hours", "+5:30", "-0:30", "5:+3", "99999999999999999999", "200h", "1..5"] {
    expect(minutes(bad) == nil, "\"\(bad)\" should be rejected")
}
expect(shortRemaining(3601) == "1h 01m", "short time rounds up")
expect(clockString(2538) == "42:18" && clockString(3661) == "1:01:01", "clock format")

// Awake or not
var c = Conditions()
expect(c.status == .off, "off by default")
c.triggers = [.process("nmap"), .charger]
expect(c.status == .awake(.process("nmap")), "first trigger wins")
c.userOn = true; c.endDate = noon
expect(c.status == .awake(.timer(noon)), "a timer wins over triggers")
c.userOn = false; c.endDate = nil
expect(c.status == .awake(.process("nmap")), "a watched process keeps going after the timer ends")
c.triggersMuted = true
expect(c.status == .off, "switching off by hand mutes triggers")
c.triggersMuted = false; c.onAC = false; c.batteryPercent = 20
expect(c.status == .paused(.lowBattery(20)), "pauses at the cutoff")
c.batteryPercent = 21
expect(c.status.isAwake, "awake above the cutoff")
c.batteryPercent = 3; c.batteryCutoff = 0
expect(c.status.isAwake, "cutoff off")
c.allowOnBattery = false
expect(c.status == .paused(.unplugged), "battery not allowed")
c.onAC = true; c.heat = .serious
expect(c.status.isAwake, "warm with the lid open is fine")
c.lidClosed = true
expect(c.status == .paused(.heat), "warm with the lid closed pauses")
c.lidClosed = false; c.heat = .critical
expect(c.status == .paused(.heat), "critical heat always pauses")

// Processes
expect(commandLine("/opt/homebrew/bin/nmap -sV host", matches: "nmap"), "program by name")
expect(commandLine("/usr/bin/python3 /Users/me/train.py --fast", matches: "train.py"), "script by name")
expect(commandLine("python train.py", matches: "python train.py"), "program and script")
expect(commandLine("/Applications/Burp Suite.app/Contents/MacOS/Burp Suite", matches: "burp suite"), "spaces in paths")
expect(commandLine("c++ main.cc", matches: "c++"), "regex characters are plain text")
expect(!commandLine("vim nmap-notes.txt", matches: "nmap"), "part of a word is not a match")
expect(!commandLine("nmap", matches: ""), "empty query")

let ps = """
  100     1 /Applications/Caffeine.app/Contents/MacOS/Caffeine
  101   100 /bin/ps -axo pid=,ppid=,args=
  102   100 /Applications/Caffeine.app/Contents/MacOS/Caffeine --release-lid-after 100
  200     1 /opt/homebrew/bin/nmap -sV host
"""
expect(processList(ps, shows: "nmap", ignoring: 100), "finds a process")
expect(!processList(ps, shows: "ps", ignoring: 100), "the ps that Caffeine runs is not a match")
expect(!processList(ps, shows: "caffeine", ignoring: 100), "Caffeine and its helper are not a match")

// Busy
var meter = BusyMeter()
func run(_ cores: Double, from start: Int, to end: Int) {
    for second in stride(from: start, through: end, by: 5) { meter.add(cores: cores, at: noon + Double(second)) }
}
run(3, from: 0, to: 25)
expect(!meter.isBusy, "a spike is not busy")
run(3, from: 30, to: 30)
expect(meter.isBusy, "30 s of work is busy")
run(0.1, from: 35, to: 95); run(2, from: 100, to: 105); run(0.1, from: 110, to: 285)
expect(meter.isBusy, "a pause in the work does not end it")
run(0.1, from: 290, to: 290)
expect(!meter.isBusy, "3 quiet minutes end it")
meter.add(cores: 3, at: noon + 295); meter.add(cores: 3, at: noon + 9000)
expect(!meter.isBusy, "one sample either side of sleep is not busy")

// Lid reports
var lid = LidWatch()
expect(lid.update(closed: false, holding: true, now: noon) == nil, "nothing to report")
_ = lid.update(closed: true, holding: true, now: noon)
expect(lid.update(closed: false, holding: true, now: noon + 600) == LidReport(seconds: 600, stayedAwake: true), "stayed awake")
_ = lid.update(closed: true, holding: true, now: noon)
expect(lid.update(closed: false, holding: true, now: noon + 5) == nil, "ignores a quick close")
lid.systemWillSleep(closed: true, holding: true, now: noon)
expect(lid.update(closed: false, holding: true, now: noon + 8) == LidReport(seconds: 8, stayedAwake: false), "slept straight away")
_ = lid.update(closed: true, holding: true, now: noon)
_ = lid.update(closed: true, holding: false, now: noon + 60)
lid.systemWillSleep(closed: true, holding: false, now: noon + 61)
expect(lid.update(closed: false, holding: false, now: noon + 600) == nil, "sleep after the session ended is not a failure")

lid.systemWillSleep(closed: true, holding: false, now: noon)
expect(lid.update(closed: false, holding: true, now: noon + 600) == nil, "choosing Sleep while docked is not a failure")

// Links
func command(_ text: String) -> Command? { Command(url: URL(string: text)!, now: noon) }
expect(command("caffeine://on") == .on(until: nil), "on")
expect(command("caffeine://on?for=45m") == .on(until: noon + 2700), "on for")
expect(command("caffeine://on?for=soon") == nil, "bad time does nothing")
expect(command("caffeine://off") == .off && command("caffeine://toggle") == .toggle, "off, toggle")
expect(command("caffeine://watch?process=nmap") == .watch("nmap"), "watch")
expect(command("https://on") == nil && command("caffeine://rm") == nil, "unknown links")

// Admin prompt
expect(shellQuoted("it's") == #"'it'\''s'"#, "shell quoting")
expect(adminAppleScript(#"echo "a\b""#, prompt: "p") ==
       #"do shell script "echo \"a\\b\"" with prompt "p" with administrator privileges"#, "AppleScript quoting")
expect(sleepIsDisabled(pmsetOutput: "System-wide power settings:\n SleepDisabled\t\t1\n"), "reads pmset")
expect(!sleepIsDisabled(pmsetOutput: " SleepDisabled\t\t0\n sleep 1\n"), "reads pmset off")

print("\(checks - failures) of \(checks) checks passed")
exit(failures == 0 ? 0 : 1)
