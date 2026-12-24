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
expect(commandLine("/Applications/Xcode.app/usr/bin/swift-build -c release", matches: "swift build"), "a command that runs under another name")
expect(!commandLine("vim swift-build.log", matches: "swift build"), "but not a file named after it")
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

// Spoken times. Noon is 12:00 on Wednesday 23 December 2026.
func spoken(_ text: String) -> Double? { spokenEnd(text, now: noon, calendar: utc).map { $0.timeIntervalSince(noon) / 60 } }
let spokenTimes: [(String, Double)] = [("till 6", 360.0), ("until 6pm", 360), ("until 6 p.m.", 360), ("until 6:30", 390), ("until 6 in the evening", 360),
                     ("until 6 tomorrow morning", 1080), ("until 9 tomorrow", 1260), ("until tomorrow at 9", 1260),
                     ("until tomorrow at 5", 1740), ("until friday at 5pm", 3180), ("until Friday at 5", 3180),
                     ("until 18:15", 375), ("until midnight", 720), ("until noon", 1440), ("until 12 tonight", 720), ("until 9 tonight", 540),
                     ("until half past four", 270), ("until quarter to five", 285), ("until quarter past 3", 195), ("until 5 o'clock", 300),
                     ("until five o’clock", 300), ("by about 7", 420), ("until 11", 660), ("until 4.30pm", 270),
                     ("for 2 hours", 120), ("for two hours", 120), ("for an hour", 60), ("for the next hour", 60), ("for half an hour", 30),
                     ("for an hour and a half", 90), ("two and a half hours", 150), ("for 1 hour 30 minutes", 90), ("1h30m", 90),
                     ("for forty-five minutes", 45), ("a couple of hours", 120), ("for 90 more minutes", 90), ("3 quarters of nothing for 5 min", 5),
                     ("for three quarters of an hour", 45), ("for a day", 1440), ("until 6 but stop at 20% battery", 360),
                     ("the call is at 14:00", 120), ("give me another hour and a half", 90), ("for the next hour and a half", 90),
                     ("hour and a half", 90), ("2 hours and a half", 150), ("an hour and a quarter", 75), ("another two and a half hours", 150),
                     ("another hour", 60), ("no later than 6", 360), ("6 at the latest", 360), ("6:30 pm at the latest", 390), ("not past 9", 540)]
for (text, want) in spokenTimes {
    expect(spoken(text) == want, "\"\(text)\" should be \(want) minutes, got \(String(describing: spoken(text)))")
}
for bad in ["until my build finishes", "stop at 20% battery", "until 20 percent", "until friday", "for 9 days", "until 25", "until 13pm", "", "until 6:75",
            "iPhone 15 backup", "for 0 minutes", "until 3 files are left"] {
    expect(spoken(bad) == nil, "\"\(bad)\" has no time, got \(String(describing: spoken(bad)))")
}

// Jobs
let processes = """
    1     0   0.0 /sbin/launchd
   90     1  35.0 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer -daemon
   95     1  80.0 /usr/libexec/mds_stores
  100     1   2.0 /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal
  101   100   0.0 login -pf someone
  102   101   0.1 -zsh
  200   102   1.0 swift build -c release
  201   200  98.0 /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -c a.swift
  202   200  97.5 /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -c b.swift
  300   102  60.0 /opt/homebrew/Cellar/python@3.12/3.12.4/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python -u /Users/me/train.py --epochs 3
  310   102  12,5 node /opt/homebrew/bin/npm run dev
  320   102  40.0 bash /Users/me/bin/backup.sh
  321   320  10.0 rsync -a a b
  330   102   5.0 /Applications/Xcode 26.app/Contents/Developer/usr/bin/xcodebuild -scheme App
  400     1  20.0 /Applications/Final Cut Pro.app/Contents/MacOS/Final Cut Pro
  401   400 150.0 /Applications/Final Cut Pro.app/Contents/PlugIns/Render.appex/Contents/MacOS/Render
  402     1  10.0 /Applications/Final Cut Pro.app/Contents/XPCServices/Share.xpc/Contents/MacOS/Share
  500     1   1.0 /Applications/Caffeine.app/Contents/MacOS/Caffeine
  501   500  90.0 /bin/ps -axo pid=
  600   102   3.0 claude
  601   600   0.0 /bin/zsh -c cargo test --workspace
  602   601  70.0 cargo test --workspace
"""
let jobs = runningJobs(processes, ignoring: 500)
let jobNames = jobs.map(\.name)
expect(Array(jobNames.prefix(2)) == ["swift build", "Final Cut Pro"], "one job per build or app, busiest first: \(jobNames)")
expect(jobs[0].pid == 200 && !jobs[0].isApp && abs(jobs[0].cores - 1.965) < 0.001, "a build counts its compilers")
expect(jobs[1].pid == 400 && jobs[1].isApp && abs(jobs[1].cores - 1.8) < 0.001, "an app counts its helpers")
expect(jobNames.contains("Python train.py") && jobNames.contains("backup.sh") && jobNames.contains("xcodebuild"), "names: \(jobNames)")
expect(jobNames.contains("npm run dev") && jobNames.contains("cargo test"), "names: \(jobNames)")
expect(!jobNames.contains { ["WindowServer", "mds_stores", "-zsh", "zsh", "claude", "Caffeine", "ps", "login", "launchd"].contains($0) }, "nothing of macOS's or ours: \(jobNames)")
expect(runningJobs("garbage\n1 2\n", ignoring: 1).isEmpty && runningJobs("5 6 1.0 a\n6 5 1.0 b", ignoring: 1).isEmpty, "odd input is harmless")

var build = JobWatch(jobs[0])
expect(!build.isOver(jobs, at: noon), "a build that is running isn't over")
expect(build.isOver(jobs.filter { $0.pid != 200 }, at: noon + 5), "a build is over when it ends")
let cut = jobs[1]
var export = JobWatch(cut)
func quiet(_ cores: Double) -> [Job] { [Job(pid: 400, name: "Final Cut Pro", isApp: true, cores: cores)] }
expect(!export.isOver([cut], at: noon) && !export.isOver(quiet(0.05), at: noon + 30), "an app may pause for breath")
expect(!export.isOver(quiet(1), at: noon + 60) && !export.isOver(quiet(0), at: noon + 90), "work starts the wait again")
expect(!export.isOver(quiet(0), at: noon + 1000), "time asleep doesn't count as quiet")
var after = export
for second in stride(from: 1050, through: 1150, by: 50) { expect(!after.isOver(quiet(0), at: noon + Double(second)), "not quiet for long enough") }
expect(after.isOver(quiet(0), at: noon + 1180), "over after three quiet minutes")
expect(export.isOver([], at: noon + 1001), "over when the app quits")

// Sentences. `pick` plays the model, right or wrong.
let apps = [KnownApp(id: "a", name: "Finder", running: true), KnownApp(id: "b", name: "Final Cut Pro", running: true),
            KnownApp(id: "c", name: "Google Chrome", running: true), KnownApp(id: "d", name: "Keynote", running: false),
            KnownApp(id: "e", name: "Xcode", running: true), KnownApp(id: "f", name: "Visual Studio Code", running: true)]
func plan(_ sentence: String, _ pick: Picked = Picked(), hasLid: Bool = true, seesProcesses: Bool = true) -> Plan? {
    try? Plan(pick, sentence: sentence, jobs: jobs, apps: apps, hasLid: hasLid, seesProcesses: seesProcesses, now: noon, calendar: utc)
}
func problem(_ sentence: String, _ pick: Picked = Picked(), hasLid: Bool = true, seesProcesses: Bool = true) -> String? {
    do {
        _ = try Plan(pick, sentence: sentence, jobs: jobs, apps: apps, hasLid: hasLid, seesProcesses: seesProcesses, now: noon, calendar: utc)
        return nil
    } catch { return (error as? Unclear)?.text }
}
var p = plan("Stay awake until my build finishes, screen off", Picked(time: "none", waitingFor: .job, name: "my build", job: "swift build", screen: "off"))
expect(p?.wait == .job(jobs[0]) && p?.end == nil && p?.screenOn == false && p?.lidClosed == false, "my build: \(String(describing: p))")
p = plan("Keep going till 6 with the lid closed, but stop at 20% battery", Picked(time: "6", screen: "not mentioned"))
expect(p?.end == noon + 6 * 3600 && p?.lidClosed == true && p?.batteryCutoff == 20 && p?.screenOn == nil && p?.wait == nil, "till 6: \(String(describing: p))")
expect(plan("Keep going till 6 with the lid closed", Picked(time: "till 6 pm")) == plan("Keep going till 6 with the lid closed"), "a time the model reworded")
p = plan("Stay on while Final Cut is open", Picked(waitingFor: .app, name: "Final Cut"))
expect(p?.wait == .app(apps[1]) && p?.end == nil, "while Final Cut is open: \(String(describing: p))")
expect(plan("stay awake while Keynote is open", Picked(waitingFor: .app, name: "Keynote"))?.lines(now: noon).first?.text.hasPrefix("Whenever") == true, "an app that isn't open")
expect(plan("until ffmpeg ends", Picked(waitingFor: .job, name: "ffmpeg", job: "swift build"))?.wait == .process("ffmpeg"), "their name beats the model's guess")
expect(plan("until train.py is done", Picked(waitingFor: .job, name: "train.py", job: "none"))?.wait == .job(jobs.first { $0.name == "Python train.py" }!), "a script by name")
expect(plan("until the Final Cut export is done", Picked(waitingFor: .job, name: "Final Cut export", job: "Final Cut Pro"))?.wait == .job(cut)
       || plan("until the Final Cut export is done", Picked(waitingFor: .job, name: "Final Cut", job: "Final Cut Pro"))?.wait == .job(cut), "an app's export")
expect(plan("while plugged in", Picked(waitingFor: .charger))?.wait == .charger, "charger")
expect(plan("until this progress bar is done", Picked(waitingFor: .window))?.wait == .window, "a window")
expect(plan("until 6pm", Picked(time: "6pm", waitingFor: .charger))?.wait == nil, "a choice nobody asked for is dropped")
expect(plan("for 2 hours", Picked(time: "until 9pm"))?.end == noon + 7200, "a time nobody said is dropped")
expect(plan("for 2 hours", Picked(screen: "off"))?.screenOn == nil, "a screen choice nobody made is dropped")
expect(plan("for 2 hours with the screen off")?.screenOn == false && plan("for 2 hours, turn off the display")?.screenOn == false, "screen off without the model")
expect(plan("stay awake forever")?.end == nil && plan("stay awake") != nil && plan("Turn on") != nil, "no end")
expect(plan("stay awake for 3 hours, keep the lid open")?.lidClosed == false, "lid open")
expect(plan("stay awake for 3 hours but not with the lid closed")?.lidClosed == false, "lid refused")
expect(plan("I'm closing the lid, stay awake for 3 hours")?.lidClosed == true, "closing the lid")
expect(plan("stay awake for 3 hours, stop when battery is below 30 percent")?.batteryCutoff == 30, "battery in words")
expect(plan("stay awake for 3 hours, 5% battery")?.batteryCutoff == 5 && plan("for 3 hours, battery 0%")?.batteryCutoff == nil, "battery limits have limits")
expect(plan("until the export is 50% done or 3 hours")?.batteryCutoff == nil, "50% of something else isn't the battery")

// A time and something to wait for: whichever comes first
let build6 = Picked(time: "none", waitingFor: .job, name: "my build", job: "swift build")
for sentence in ["until my build finishes, 6pm at the latest", "until my build finishes, 6 at the latest", "until my build is done but no later than 6",
                 "until my build finishes or 6pm, whichever comes first", "until my build ends, but stop at 6pm", "until my build ends or for 6 hours at most"] {
    let both = plan(sentence, build6)
    expect(both?.wait == .job(jobs[0]) && both?.end == noon + 6 * 3600, "\"\(sentence)\": \(String(describing: both))")
}
p = plan("until 6 or until ffmpeg ends", Picked(time: "until 6", waitingFor: .job, name: "ffmpeg"))
expect(p?.wait == .process("ffmpeg") && p?.end == noon + 6 * 3600, "two ends")
expect(p?.lines(now: noon, calendar: utc).count == 2 && p?.lines(now: noon, calendar: utc)[1].text.contains("whichever comes first") == true, "says that the first one counts")
p = plan("while Keynote is open, until 6 at the latest", Picked(time: "until 6", waitingFor: .app, name: "Keynote"))
expect(p?.wait == .app(apps[3]) && p?.end == noon + 6 * 3600, "an app with a limit")
expect(plan("until the 3 hour render is done", Picked(waitingFor: .job, name: "render", job: "Final Cut Pro"))?.end == nil, "a 3 hour render isn't a limit")
expect(plan("until the 3 hour render is done, but stop at 20% battery", Picked(time: "3 hour", waitingFor: .job, name: "render", job: "Final Cut Pro"))?.end == nil,
       "still not a limit when the model says it is")
expect(plan("stay awake for my 2 hour meeting")?.end == noon + 7200, "a 2 hour meeting takes 2 hours")
expect(plan("until my build finishes", build6)?.end == nil, "no limit unless they say one")
for later in ["until my build finishes and at least until 6", "until 6 or my build finishes, whichever is later"] {
    expect(problem(later, Picked(time: "until 6", waitingFor: .job, name: "my build", job: "swift build"))?.contains("first") == true, "\"\(later)\" is refused")
}
expect(problem("until my laundry is done")?.contains("when to stop") == true, "no idea when to stop")
expect(problem("let my mac sleep") != nil && problem("asdf") != nil && problem("") != nil, "not a request to stay awake")
expect(problem("turn off")?.contains("click the cup") == true && plan("turn off in 2 hours")?.end == noon + 7200, "off now, and off later")
expect(problem("until my download finishes", Picked(waitingFor: .job, name: "download", job: "none"))?.contains("can't see") == true, "a download that isn't running")
expect(problem("until my download finishes", Picked(waitingFor: .job, job: "invented"))?.contains("can't see") == true, "a job the model made up")
expect(problem("until the video conversion is done", Picked(waitingFor: .job, name: "video conversion", job: "none"))?.contains("“video conversion”") != true,
       "a kind of work isn't a program's name")
expect(plan("until my build finishes, screen off", Picked(waitingFor: .job, name: "my build", job: "none", screen: "off"))?.wait == .job(jobs[0]), "finds the build when the model can't")
expect(plan("until my build finishes", Picked(waitingFor: .job, name: "none", job: "Final Cut Pro"))?.wait == .job(jobs[0]), "a build isn't a video editor")
expect(plan("until training is done", Picked(waitingFor: .job, name: "training", job: "none"))?.wait == .job(jobs.first { $0.name == "Python train.py" }!), "finds the training run")
expect(plan("until the tests pass", Picked(waitingFor: .job, name: "tests", job: "none"))?.wait == .job(jobs.first { $0.name == "cargo test" }!), "finds the tests")
expect(plan("until the backup is done", Picked(waitingFor: .job, name: "backup", job: "none"))?.wait == .job(jobs.first { $0.name == "backup.sh" }!), "finds the backup")
let converting = [Job(pid: 1, name: "ffmpeg", isApp: false, cores: 1), Job(pid: 2, name: "swift build", isApp: false, cores: 3)]
expect((try? Plan(Picked(waitingFor: .job, name: "video conversion", job: "none"), sentence: "until the video conversion is done", jobs: converting, apps: apps))?.wait
       == .job(converting[0]), "finds the conversion, not the busiest job")

// The screen: plain words beat the model
for off in ["for 3 hours but let the display sleep", "for 3 hours, the screen can go dark", "for 3 hours, let the screen turn off",
            "for 3 hours, don't sleep, screen off", "for 3 hours, don't sleep with the screen off"] {
    expect(plan(off, Picked(screen: "on"))?.screenOn == false, "\"\(off)\" lets the screen turn off")
}
for on in ["for 3 hours, keep the screen on", "for 3 hours and don't let the screen sleep", "for 3 hours, never turn off the display",
           "for 3 hours without the screen going dark"] {
    expect(plan(on, Picked(screen: "off"))?.screenOn == true, "\"\(on)\" keeps the screen on")
}
expect(plan("while my external monitor is connected", Picked(waitingFor: .display, screen: "on"))?.screenOn == nil, "a monitor to wait for isn't a screen setting")

// Which jobs may end by themselves
for name in ["node npm run dev", "npm run dev", "python3 http.server", "redis-server", "cargo watch", "node npm start", "python3 manage.py runserver", "docker compose up"] {
    expect(!mayEnd(name), "\(name) never ends by itself")
}
for name in ["swift build", "ffmpeg", "node vite build", "cargo test", "python3 train.py", "Final Cut Pro", "Compressor", "npm run build"] {
    expect(mayEnd(name), "\(name) may end")
}
expect(problem("while Photoshop is open", Picked(waitingFor: .app, name: "Photoshop"))?.contains("Photoshop") == true, "an app that isn't there")
expect(problem("while Photoshop is open", Picked(waitingFor: .app, name: "Keynote")) != nil, "an app nobody named")
expect(problem("till 6 with the lid closed", hasLid: false)?.contains("Lid") == true, "no lid")
expect(problem("until ffmpeg ends", Picked(waitingFor: .job, name: "ffmpeg"), seesProcesses: false)?.contains("edition") == true, "App Store edition")
expect(plan("for 2 hours, screen off", Picked(screen: "off"))?.changesSettings == true && plan("for 2 hours")?.changesSettings == false, "says when it changes settings")
expect(bestMatch("chrome", in: apps.map(\.name)) == 2 && bestMatch("code", in: apps.map(\.name)) == 5 && bestMatch("finalcut", in: ["Finder", "Final Cut"]) == 1, "app names")
expect(bestMatch("cut", in: ["Shortcuts"]) == nil && bestMatch("", in: ["A"]) == nil, "whole words only")

expect(plan("until this progress bar is done", Picked(waitingFor: .job, name: "none", job: "none"))?.wait == .window, "a progress bar is something to look at")
expect(plan("give me another hour and a half", Picked(time: "another hour and a half", waitingFor: .job))?.end == noon + 5400, "a time the model took for a job")
expect(plan("until the training run is over or it's 11pm", Picked(time: "11pm", waitingFor: .job, name: "training run"))?.wait == .job(jobs.first { $0.name == "Python train.py" }!), "a training run")

// Watching a window
func look(_ text: String, _ shade: UInt8 = 0) -> Look { Look(text: text, picture: [UInt8](repeating: shade, count: 64)) }
var w = WindowWatch(now: noon)
expect(w.saw(look("40%"), at: noon) == .ask && w.heard(.working) == .wait, "working")
expect(w.saw(look("40%"), at: noon + 60) == .wait, "the same words aren't read twice")
expect(w.saw(look("Done"), at: noon + 120) == .ask && w.heard(.finished) == .wait, "one finished look isn't enough")
expect(w.saw(look("41%"), at: noon + 180) == .ask && w.heard(.working) == .wait, "it was wrong, carry on")
expect(w.saw(look("Done"), at: noon + 240) == .ask && w.heard(.finished) == .wait, "finished again")
expect(w.saw(look("Done"), at: noon + 300) == .done(.finished), "still finished a minute later")
w = WindowWatch(now: noon)
_ = w.saw(look("Done 1"), at: noon); _ = w.heard(.finished)
expect(w.saw(look("Done 2"), at: noon + 60) == .ask && w.heard(.finished) == .done(.finished), "two different finished looks")
w = WindowWatch(now: noon)
expect(w.saw(look("x"), at: noon) == .ask && w.heard(nil) == .wait && w.saw(look("x"), at: noon + 60) == .ask, "asks again after a failed answer")
/// Looks at the same thing once a minute, `from` to `to` minutes after noon, and returns the last step.
func stare(_ watch: inout WindowWatch, _ thing: Look, from: Int, to: Int) -> WindowWatch.Step {
    var step = WindowWatch.Step.wait
    for minute in from...to where step == .wait || step == .ask { step = watch.saw(thing, at: noon + Double(minute * 60)) }
    return step
}
w = WindowWatch(now: noon)
expect(stare(&w, look("", 0), from: 0, to: 18) == .wait && stare(&w, look("", 50), from: 19, to: 38) == .wait, "no words, but it moves")
expect(stare(&w, look("", 52), from: 39, to: 39) == .done(.still), "no words and nothing moves for 20 minutes")
w = WindowWatch(now: noon)
_ = w.saw(look("90%"), at: noon); _ = w.heard(.working)
expect(stare(&w, look("90%"), from: 1, to: 39) == .wait && stare(&w, look("90%"), from: 40, to: 40) == .done(.still), "a stuck job gets 40 minutes")
var cursor = [UInt8](repeating: 0, count: 64); cursor[3] = 200
w = WindowWatch(now: noon)
_ = stare(&w, look(""), from: 0, to: 19)
expect(w.saw(Look(text: "", picture: cursor), at: noon + 1200) == .done(.still), "a blinking cursor isn't movement")
w = WindowWatch(now: noon)
_ = w.saw(look("x"), at: noon); _ = w.heard(nil)
expect(stare(&w, look("x"), from: 1, to: 19) == .ask && stare(&w, look("x"), from: 20, to: 20) == .done(.still), "ends even if the model never answers")
w = WindowWatch(now: noon)
_ = w.saw(look("90%"), at: noon); _ = w.heard(.working)
expect(w.saw(look("90%"), at: noon + 7200) == .wait, "time asleep doesn't count as stuck")
expect(w.missed(at: noon + 7260, gone: false) == .wait && w.missed(at: noon + 7320, gone: true) == .wait, "one failed look doesn't end it")
expect(w.missed(at: noon + 7380, gone: true) == .done(.closed), "closed")
expect(w.missed(at: noon + WindowWatch.limit, gone: false) == .done(.tooLong) && w.saw(look("50%"), at: noon + WindowWatch.limit) == .done(.tooLong), "never longer than 12 hours")
expect(shortened("abc") == "abc" && shortened(String(repeating: "a", count: 9000) + "END").hasSuffix("END"), "keeps the end of a long log")
expect(shortened(String(repeating: "a", count: 9000)).count < 2500, "long text is cut")

// What the words in a window say for themselves
for over in ["error: build failed\nme@mac project %", "** BUILD FAILED **\nme@mac app $", "make: *** [all] Error 2\n~/code ❯", "Build complete! (9.1s)\nme@mac project %"] {
    expect(checked(.unclear, words: over) == .finished && checked(.working, words: over) == .finished, "back at a prompt: \(over)")
}
for running in ["error: retrying\nDownloading 47 %", "error: 1 file skipped\nCopying 12 of 90", "Compiling Orbit (214/902)", "me@mac project %", "2 tests failed so far\n88%"] {
    expect(checked(.working, words: running) == .working, "not over: \(running)")
}
expect(checked(.unclear, words: "Milk\nEggs") == .unclear, "leaves the rest to the model")

// How it went
let log = "me@mac app % make test\nCompiling 3 files\nerror: no such module 'Foo'\nBUILD FAILED, 2 errors\n\nme@mac app %"
expect(endingLines(log) == ["Compiling 3 files", "error: no such module 'Foo'", "BUILD FAILED, 2 errors"], "real lines, no prompts: \(endingLines(log))")
expect(endingLines("100%\n---\n" + String(repeating: "x", count: 200)).isEmpty, "nothing worth quoting")
expect(endingLines((1...40).map { "line number \($0)" }.joined(separator: "\n")).last == "line number 40"
       && endingLines((1...40).map { "line number \($0)" }.joined(separator: "\n")).count == 10, "the last ten")
for bad in ["BUILD FAILED, 2 errors", "error: no such module", "1 failed, 41 passed", "Export canceled", "Couldn't save the file"] { expect(saysItFailed(bad), "\(bad) failed") }
for good in ["Build complete! (9.1s)", "0 errors, 0 warnings", "Finished with no errors", "41 passed, 0 failed", "Errors: 0", "Completed without errors"] {
    expect(!saysItFailed(good), "\(good) didn't fail")
}
expect(endingText("Terminal", line: "BUILD FAILED, 2 errors", at: noon) == "“Terminal” looks like it failed at \(clockTime(noon)): “BUILD FAILED, 2 errors”.", "failed")
expect(endingText("HandBrake", line: "Work Complete", at: noon) == "“HandBrake” looked finished at \(clockTime(noon)): “Work Complete”.", "finished")
expect(endingText("HandBrake", line: nil, at: noon) == "“HandBrake” looked finished at \(clockTime(noon)).", "nothing to quote")
w = WindowWatch(now: noon)
_ = w.saw(look("Done"), at: noon + 60); _ = w.heard(.finished); _ = w.saw(look("Done"), at: noon + 120)
expect(w.finishedAt == noon + 60, "finished when it first looked finished")
w = WindowWatch(now: noon)
_ = w.saw(look("Done"), at: noon + 60); _ = w.heard(.finished); _ = w.saw(look("50%"), at: noon + 120); _ = w.heard(.working)
expect(w.finishedAt == nil, "not finished after all")

// Questions
for question in ["why is my mac still awake?", "why won't it sleep", "did my mac sleep last night?", "how long is left", "When will it stop?", "what is keeping my mac awake",
                 "tell me why caffeine stopped", "is anything keeping it awake?", "has it slept today"] {
    expect(isQuestion(question), "\(question) is a question")
}
for request in ["can you stay awake till 6?", "could you keep going for an hour?", "when I'm plugged in", "do not sleep until 5", "until my build finishes", "how about until 6?",
                "stay awake", "while Keynote is open", "", "what about 2 hours"] {
    expect(!isQuestion(request), "\(request) is a request")
}
let topics: [(String, Topic)] = [
    ("why is my mac still awake?", .awake), ("why won't my mac sleep", .awake), ("what is keeping it awake", .awake), ("why didn't it sleep last night", .awake),
    ("did my mac sleep last night?", .slept), ("did it stay awake overnight", .slept), ("why did my mac go to sleep", .slept), ("how long did it sleep", .slept),
    ("how long is left?", .ending), ("when will it sleep", .ending), ("when does it stop", .ending),
    ("why did caffeine stop", .stopped), ("why is it paused", .stopped), ("did my build finish", .stopped), ("what happened to my export?", .stopped), ("what is the weather", .other),
]
for (question, want) in [("how much battery do I have?", Topic.battery), ("is my mac hot?", .heat), ("why is my fan loud?", .heat), ("what's using my cpu?", .busy),
                         ("can I close the lid?", .lid), ("are you awake?", .stopped), ("how is my battery?", .battery), ("is it safe to leave you on overnight?", .safe), ("do you send my data anywhere?", .privacy), ("did it sleep because the battery was low?", .slept)] {
    expect(isQuestion(question) && guessTopic(question) == want, "\(question): \(isQuestion(question)) \(guessTopic(question))")
}
let orders: [(String, Order?)] = [
    ("hi", .hello), ("Hello!", .hello), ("hey caffeine", .hello), ("thanks", .thanks), ("Thank you so much", .thanks),
    ("help", .help), ("what can you do?", .help), ("who are you", .help), ("how does this work?", .help),
    ("turn off", .off), ("stop", .off), ("turn it off please", .off), ("can you turn caffeine off", .off), ("let my mac sleep", .off), ("cancel the timer", .off), ("sleep now", .sleep), ("Go to sleep.", .sleep),
    ("turn the screen off", .screenOff), ("make the screen turn off", .screenOff), ("switch off my display", .screenOff), ("let the screen turn off", .screenCanSleep),
    ("stop at 30% battery", .cutoff(30)), ("pause when the battery reaches 15 percent", .cutoff(15)), ("turn off lid closed mode", .lidOff),
    ("add 30 minutes", .more(30)), ("extend by an hour", .more(60)), ("30 more minutes", .more(30)),
    // These say when to stop, so they are for Plan
    ("until 11pm, screen off", nil), ("stop at 6pm", nil), ("till 6, stop at 20% battery", nil), ("stop when ffmpeg ends", nil), ("turn off in 2 hours", nil), ("turn off at 9", nil), ("stay awake", nil),
    ("turn off when my build ends", nil), ("for 2 hours, stop at 20%", nil), ("keep the screen on", nil), ("extend to 6pm", nil), ("ok until 6", nil), ("stop my mac from sleeping", nil), ("hi, stay awake till 6", nil),
    ("don't turn off", nil), ("never stop", nil), ("don't let my mac sleep", nil),
]
for (said, want) in orders { expect(Order(said) == want, "\(said): \(String(describing: Order(said)))") }
for said in ["work with lid closed", "I'm going to close the lid", "don't let my mac sleep tonight", "stop my mac from sleeping", "until the battery is at 20%", "keep the screen on"] {
    expect((try? Plan(Picked(), sentence: said, jobs: [], apps: [])) != nil, "\(said) is a plan")
}
for (said, chat) in [("I'm watching a movie", true), ("change the color to blue", true), ("until my thing is over", false)] {
    do { _ = try Plan(Picked(), sentence: said, jobs: [], apps: []); expect(false, "\(said) isn't a plan") } catch { expect((error as? Unclear)?.isChat == chat, "\(said): chat \(chat)") }
}
for said in ["I'm watching a movie", "my download is slow"] {       // what the model tends to pick
    for picked in [Picked(waitingFor: .app, name: "movie"), Picked(waitingFor: .job)] {
        do { _ = try Plan(picked, sentence: said, jobs: [], apps: []); expect(false, "\(said) isn't a plan") } catch { expect((error as? Unclear)?.isChat == true, "\(said) is chat") }
    }
}
do { _ = try Plan(Picked(waitingFor: .app, name: "Foo"), sentence: "while Foo is open", jobs: [], apps: []); expect(false, "no Foo") } catch { expect((error as? Unclear)?.isChat == false, "a missing app is still said") }
expect(runningJobs("7 1 1.0 /bin/zsh -c { case x; } && make all\n8 7 90.0 /usr/bin/make all", ignoring: 1).map(\.name) == ["make all"], "a script on the command line isn't the job: \(runningJobs("7 1 1.0 /bin/zsh -c { case x; } && make all\n8 7 90.0 /usr/bin/make all", ignoring: 1))")
expect(runningJobs("7 1 90.0 /bin/tool -c swiftc Sources/*.swift -o Live.app/Contents/MacOS/Live", ignoring: 1).first?.name == "tool", "an app named in an option")
expect(goodReply("Type 'check wifi' in Settings.") == nil && goodReply("That's under the gear.") == nil, "no made-up directions")
expect(goodReply("Your battery is at 80%.") == "Your battery is at 80%.", "a plain reply stays")
expect(goodReply("I've turned the screen off for you.") == nil && goodReply("I'll keep your Mac awake until 6.") == nil && goodReply("Sure! I have started a timer.") == nil && goodReply("  ") == nil, "no claims about things it didn't do")
for (question, want) in topics { expect(guessTopic(question) == want, "\(question): \(guessTopic(question))") }

let history = """
    2026-06-14 23:00:00 +0000 Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:40%) 115 secs
    2026-06-14 23:00:01 +0000 Wake Requests       \t[process=dasd request=SleepService deltaSecs=1044]
    2026-06-15 01:00:00 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to wifibt Using BATT (Charge:40%) 46 secs
    2026-06-15 01:00:46 +0000 Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt 434 secs
    2026-06-15 07:00:00 +0000 Wake                \tWake from Deep Idle [CDNVA] : due to lid Using BATT (Charge:40%)
    2026-06-15 07:05:00 +0000 Assertions          \tPID 1 Created Sleep 'nonsense'
    2026-06-15 10:00:00 +0000 Sleep               \tEntering Sleep state due to 'Idle Sleep':TCPKeepAlive=active Using AC 60 secs
    2026-06-15 10:30:00 +0000 Wake                \tWake from Deep Idle
    """
let day = utc.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12))!
let spans = sleepSpans(history)
expect(spans == [SleepSpan(from: day - 13 * 3600, to: day - 5 * 3600, why: "the lid was closed"), SleepSpan(from: day - 2 * 3600, to: day - 1.5 * 3600, why: "nobody was using it")],
       "dark wakes don't count: \(spans)")
expect(sleepSpans("junk\n\n2026-13-99 Sleep").isEmpty, "odd history is harmless")
let night = sleepAnswer("did it sleep last night?", spans, now: day, calendar: utc)
expect(night == "Your Mac slept last night, from \(clockTime(day - 13 * 3600)) to \(clockTime(day - 5 * 3600)), because the lid was closed.", night)
let whole = sleepAnswer("has it slept?", spans, now: day, calendar: utc)
expect(whole.hasPrefix("Your Mac slept 2 times in the last 24 hours, 8h 30m in all. The longest was from"), whole)
expect(sleepAnswer("did it sleep today?", [], now: day, calendar: utc) == "Your Mac hasn't slept today.", "no sleep")
expect(sleepAnswer("did it sleep yesterday?", [spans[1]], now: day, calendar: utc) == "Your Mac didn't sleep yesterday.", "another day")

// A build that looks idle while its compilers work is still found, by name or by kind
let quiet = Job(pid: 7, name: "swift build", isApp: false, cores: 0), loud = Job(pid: 8, name: "node server.js", isApp: false, cores: 2)
for (name, said) in [("swift build", "until my swift build ends"), ("", "until my build ends")] {
    let found = try? Plan(Picked(waitingFor: .job, name: name, job: "none"), sentence: said, jobs: [loud], idle: [quiet], apps: [])
    expect(found?.wait == .job(quiet), "\(said): \(String(describing: found?.wait))")
}
expect((try? Plan(Picked(waitingFor: .job, name: "node", job: "none"), sentence: "until node ends", jobs: [loud], idle: [Job(pid: 9, name: "node", isApp: false, cores: 0)], apps: []))?.wait == .job(loud), "busy jobs come first")

// Coffee: an hour awake is one shot
for (minutes, name, mg) in [(15, "¼ espresso", 16), (30, "½ espresso", 32), (60, "1 cappuccino", 63), (75, "1¼ cappuccinos", 79), (90, "1½ lattes", 95), (120, "2 lattes", 126),
                            (180, "1½ americanos", 189), (240, "2 americanos", 252), (480, "4 americanos", 504), (600, "5 americanos", 630), (1, "¼ espresso", 16)] {
    let round = Round(minutes: Double(minutes))
    expect(round.name == name && round.milligrams == mg, "\(minutes) min pours \(round.name), \(round.milligrams) mg")
}
let four = Round(minutes: 480)
expect((0..<4).map { four.fill(ofCup: $0, left: 0.625) } == [1, 1, 0.5, 0], "cups empty one after another")
expect(four.milligrams(left: 0) == 0 && four.milligrams(left: 0.5) == 252, "caffeine wears off")
expect((1...2000).allSatisfy { let round = Round(minutes: Double($0)); return round.cups > 0 && !round.name.hasPrefix(" ") }, "every length has a name")

for question in ["how much caffeine is left?", "How many cups are left?", "how much coffee do I have"] { expect(guessTopic(question) == .ending, question) }
expect(guessTopic("how much battery is left?") == .battery, "battery isn't coffee")

// Admin prompt
expect(shellQuoted("it's") == #"'it'\''s'"#, "shell quoting")
expect(adminAppleScript(#"echo "a\b""#, prompt: "p") ==
       #"do shell script "echo \"a\\b\"" with prompt "p" with administrator privileges"#, "AppleScript quoting")
expect(sleepIsDisabled(pmsetOutput: "System-wide power settings:\n SleepDisabled\t\t1\n"), "reads pmset")
expect(!sleepIsDisabled(pmsetOutput: " SleepDisabled\t\t0\n sleep 1\n"), "reads pmset off")

print("\(checks - failures) of \(checks) checks passed")
exit(failures == 0 ? 0 : 1)
