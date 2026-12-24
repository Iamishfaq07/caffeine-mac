// The app's state: what the user asked for, what the Mac is doing, and what Caffeine holds as a result.

import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct AppEntry: Identifiable { let id: String; let name: String; let icon: NSImage?; let running: Bool }

struct Notice: Equatable {
    enum Action {
        case restoreSleep, useGuard, waitForJob
        var title: String {
            switch self {
            case .restoreSleep: return "Restore"
            case .useGuard: return "Turn on"
            case .waitForJob: return "Stay awake"
            }
        }
    }
    var symbol: String
    var text: String
    var action: Action?
    var isWarning = false
}

@MainActor
final class CaffeineModel: ObservableObject {

    /// Called after every change so the menu bar icon can follow.
    var onChange: (() -> Void)?

    // What is happening now
    @Published private(set) var status = Status.off
    @Published private(set) var userOn = false
    @Published private(set) var startDate: Date?
    @Published private(set) var endDate: Date?
    @Published private(set) var preset: Int?              // minutes; 0 = no end
    @Published private(set) var watchedProcess: String?
    @Published private(set) var watchedJob: JobWatch?
    @Published private(set) var watchedWindow: String?
    @Published private(set) var windowNews = ""           // what the last look at that window said
    @Published private(set) var hasIntelligence = false
    @Published private(set) var plan: Plan?               // what a typed sentence means, waiting for a yes
    @Published var asking = ""                            // what is typed in the box at the top of the panel
    @Published private(set) var reply: String?            // the answer to a typed question
    @Published private(set) var thinking = false
    @Published private(set) var deadline: Date?           // stop waiting then, even if what we wait for isn't over
    @Published private(set) var battery: Battery?
    @Published private(set) var onAC = true
    @Published private(set) var hasLid = !Edition.isStore
    @Published private(set) var notice: Notice?
    @Published var panelVisible = false

    // Settings, saved as they change
    @Published var lidMode: Bool { didSet { save("lidClosedMode", lidMode) } }
    @Published var keepScreenOn: Bool { didSet { save("keepScreenOn", keepScreenOn) } }
    @Published var allowOnBattery: Bool { didSet { save("allowOnBattery", allowOnBattery) } }
    @Published var batteryCutoff: Int { didSet { save("batteryCutoff", batteryCutoff) } }
    @Published private(set) var lidGuard: Bool { didSet { save("lidGuard", lidGuard) } }
    @Published var autoOnCharger: Bool { didSet { save("autoOnCharger", autoOnCharger) } }
    @Published var autoOnDisplay: Bool { didSet { save("autoOnDisplay", autoOnDisplay) } }
    @Published var autoWhenBusy: Bool { didSet { save("autoWhenBusy", autoWhenBusy) } }
    @Published var spotJobs: Bool { didSet { save("spotJobs", spotJobs) } }
    @Published private(set) var watchedApps: [String] { didSet { save("watchedApps", watchedApps) } }
    @Published var sleepWhenDone: Bool { didSet { save("sleepWhenDone", sleepWhenDone) } }
    @Published var clickToToggle: Bool { didSet { save("clickToToggle", clickToToggle) } }
    @Published var showCountdown: Bool { didSet { save("showCountdown", showCountdown) } }
    @Published var notificationsOn: Bool { didSet { save("notificationsOn", notificationsOn) } }
    @Published var colorIcon: Bool { didSet { save("colorIcon", colorIcon) } }
    @Published var iconStyle: IconStyle { didSet { save("iconStyle", iconStyle.rawValue) } }
    @Published var theme: Theme { didSet { save("theme", theme.rawValue) } }

    private let defaults: UserDefaults
    private let readBattery: () -> Battery?
    private let intelligence: () -> Intelligence?
    private let pickWindow: () async throws -> ChosenWindow?
    private let lookInterval: Double
    private let idleSleep = PowerAssertion(kIOPMAssertionTypePreventUserIdleSystemSleep)
    private let displaySleep = PowerAssertion(kIOPMAssertionTypePreventUserIdleDisplaySleep)
    private let systemSleep = PowerAssertion(kIOPMAssertionTypePreventSystemSleep)   // helps with the lid shut on AC power

    private var triggersMuted = false
    private var lastTriggers: [Reason] = []
    private var lidHeld = false
    private var releasePending = false       // we set the kernel's lid flag and still have to clear it
    private var screenWasHidden = false
    private enum GuardState { case stopped, starting, running }
    private var guardState = GuardState.stopped
    private var guardFlag = false
    private var guardChecked = Date()
    private var sitter: Process?
    private var lidWatch = LidWatch()
    private var busyMeter = BusyMeter()
    private var cpu = CPUSampler()
    private var pauseNotified = false
    private var checkingProcess = false
    private var windowTask: Task<Void, Never>?
    private var workMeter = BusyMeter()
    private var offeredJob: Job?
    private var judgedJobs = Set<String>()       // already offered, or not the kind that ends
    private var nextSpot = Date.distantPast
    private var planRequest = 0
    private var limited: (wait: Plan.Wait, addedRule: Bool)?       // what `deadline` is for
    private var lastEnding: String?
    private let sleeps: () async -> [SleepSpan]?
    private let turnScreenOff: () -> Void
    private var tickTimer: Timer?
    private var endTimer: Timer?
    private var powerSource: CFRunLoopSource?

    init(defaults: UserDefaults = .standard, readBattery: @escaping () -> Battery? = { Machine.battery },
         intelligence: @escaping () -> Intelligence? = { .onDevice },
         pickWindow: @escaping () async throws -> ChosenWindow? = { try await chooseWindow() }, lookInterval: Double = 60,
         sleeps: @escaping () async -> [SleepSpan]? = { await sleepHistory() }, turnScreenOff: @escaping () -> Void = { Machine.screenOff() }) {
        self.defaults = defaults
        self.readBattery = readBattery
        self.intelligence = intelligence
        self.pickWindow = pickWindow
        self.lookInterval = lookInterval
        self.sleeps = sleeps
        self.turnScreenOff = turnScreenOff
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        lidMode = flag("lidClosedMode", false)
        keepScreenOn = flag("keepScreenOn", true)
        allowOnBattery = flag("allowOnBattery", true)
        batteryCutoff = defaults.object(forKey: "batteryCutoff") as? Int ?? 20
        lidGuard = flag("lidGuard", false)
        autoOnCharger = flag("autoOnCharger", false)
        autoOnDisplay = flag("autoOnDisplay", false)
        autoWhenBusy = flag("autoWhenBusy", false)
        spotJobs = flag("spotJobs", false)
        watchedApps = defaults.stringArray(forKey: "watchedApps") ?? []
        sleepWhenDone = flag("sleepWhenDone", false)
        clickToToggle = flag("clickToToggle", false)
        showCountdown = flag("showCountdown", true)
        notificationsOn = flag("notificationsOn", true)
        colorIcon = flag("colorIcon", true)
        iconStyle = defaults.string(forKey: "iconStyle").flatMap(IconStyle.init) ?? .cup
        theme = defaults.string(forKey: "theme").flatMap(Theme.init) ?? .matcha
        hasIntelligence = intelligence() != nil
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        // Wait until @Published has stored the new value before reacting to it.
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    // MARK: Lifecycle

    func start() {
        // The lid flag outlives the app, so clear one left behind by a crash.
        releasePending = defaults.bool(forKey: "lidHeld")
        Lid.setGuardFlag(false)
        hasLid = Lid.isClosed != nil
        // Ask for the password now, not hours later when a rule first needs it and nobody is around.
        if lidGuard, lidMode, hasLid { startGuard() }

        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context = context else { return }
            let model = Unmanaged<CaffeineModel>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { model.apply() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(tick), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        for name in [NSApplication.didChangeScreenParametersNotification, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let timer = Timer(timeInterval: 5, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer

        apply()
        checkForStuckSleep()
        if Machine.runsFromDownload {
            notice = Notice(symbol: "arrow.down.app", text: "Drag \(appName) to Applications, then open it from there.")
        }
    }

    func shutdown() {
        clearDeadline()
        windowTask?.cancel()
        for assertion in [idleSleep, displaySleep, systemSleep] { assertion.set(false) }
        Lid.setGuardFlag(false)          // the root script sees this, or our exit, and restores normal sleep
        if releasePending { releaseLid() }
    }

    func panelOpened() {
        panelVisible = true
        hasIntelligence = intelligence() != nil       // it can be turned on or off in System Settings
        apply()
        dropStaleOffer()
        checkForStuckSleep()
    }

    // MARK: Core

    func apply() {
        let ac = Machine.onAC
        if onAC != ac { onAC = ac }
        let power = readBattery()
        if battery != power { battery = power }

        let triggers = currentTriggers()
        if triggers.contains(where: { !lastTriggers.contains($0) }) { triggersMuted = false }
        lastTriggers = triggers

        let lidClosed = Lid.isClosed ?? false
        let conditions = Conditions(userOn: userOn, endDate: endDate, triggers: triggers, triggersMuted: triggersMuted,
                                    onAC: ac, allowOnBattery: allowOnBattery, batteryPercent: power?.percent,
                                    batteryCutoff: batteryCutoff, heat: Machine.heat, lidClosed: lidClosed)
        let next = conditions.status
        notifyAboutPause(next)
        if status != next { status = next }

        idleSleep.set(next.isAwake)
        // Nobody can see the built-in screen with the lid shut; leaving it lit only makes heat.
        let screenHidden = lidClosed && !Machine.hasExternalDisplay
        displaySleep.set(next.isAwake && keepScreenOn && !screenHidden)
        updateLid(hold: next.isAwake && lidMode && hasLid, closed: lidClosed)
        if screenHidden, !screenWasHidden, lidHeld { Machine.screenOff() }
        screenWasHidden = screenHidden
        onChange?()
    }

    private func currentTriggers() -> [Reason] {
        var result: [Reason] = []
        if let process = watchedProcess { result.append(.process(process)) }
        if let job = watchedJob?.job { result.append(job.isApp ? .work(job.name) : .process(job.name)) }
        if let window = watchedWindow { result.append(.window(window)) }
        result += runningWatchedApps().map(Reason.app)
        if autoOnDisplay, Machine.hasExternalDisplay { result.append(.display) }
        if autoOnCharger, Machine.onAC { result.append(.charger) }
        if autoWhenBusy, busyMeter.isBusy { result.append(.busy) }
        return result
    }

    private func updateLid(hold: Bool, closed: Bool) {
        if let report = lidWatch.update(closed: closed, holding: hold, now: Date()) { show(report) }

        systemSleep.set(hold)
        let guarded = hold && lidGuard
        if guarded != guardFlag {
            guardFlag = guarded
            guardChecked = Date()
            Lid.setGuardFlag(guarded)
        }
        if guarded, guardState == .stopped { startGuard() }

        let wasHeld = lidHeld
        lidHeld = hold
        if hold {
            if !releasePending {
                releasePending = true
                defaults.set(true, forKey: "lidHeld")
            }
            if sitter?.isRunning != true { sitter = Lid.startSitter() }
            Lid.hold(true)       // every time: macOS's power service can clear it behind our back
        } else if releasePending {
            releaseLid()         // or later, if the Mac is docked
        }

        // The root script takes a moment to let go. Look at the lid once more after that, so a Mac that is
        // still shut goes to sleep instead of sitting awake in a bag.
        if wasHeld, !hold, guardState == .running {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self = self, !self.lidHeld else { return }
                Lid.recheck()
            }
        }
    }

    private func releaseLid() {
        guard !Lid.isDocked else { return }
        Lid.hold(false)
        releasePending = false
        defaults.set(false, forKey: "lidHeld")
        if guardState != .running {
            sitter?.terminate()
            sitter = nil
        }
    }

    @objc private func tick() {
        let spotting = spotJobs && hasIntelligence && !Edition.isStore
        let cores = autoWhenBusy || spotting ? cpu.coresInUse() : 0
        if autoWhenBusy {
            busyMeter.add(cores: cores, at: Date())
        } else if busyMeter.isBusy {
            busyMeter = BusyMeter()
        }
        if spotting { workMeter.add(cores: cores, at: Date()) } else { workMeter = BusyMeter() }
        if userOn, let end = endDate, Date() >= end {
            clearTimer()
            userOn = false
            apply()
            if !status.isAwake { finished("Time's up. Your Mac can sleep again.") }
        } else {
            apply()
        }
        checkDeadline()
        checkProcess()
        checkJob()
        if spotting { spotJob() }
        checkGuard()
    }

    /// Says so if extra protection has stopped working, rather than letting the user find out from a sleeping Mac.
    private func checkGuard() {
        guard guardFlag, guardState == .running, Date().timeIntervalSince(guardChecked) > 60 else { return }
        guardChecked = Date()
        Task {
            guard await !Lid.sleepDisabledSystemWide(), guardFlag, guardState == .running else { return }
            guardState = .stopped
            lidGuard = false
            notice = Notice(symbol: "exclamationmark.triangle.fill", text: "Extra lid protection stopped working.",
                            action: .useGuard, isWarning: true)
            notify("Extra lid protection stopped working. Open Caffeine to turn it back on.")
        }
    }

    private func checkProcess() {
        guard let process = watchedProcess, !checkingProcess else { return }
        checkingProcess = true
        Task {
            let running = await processIsRunning(process)
            checkingProcess = false
            guard running == false, watchedProcess == process else { return }
            watchedProcess = nil
            waitIsOver("“\(process)” finished at \(clockTime(Date())).")
        }
    }

    private func checkJob() {
        guard let watch = watchedJob, !checkingProcess else { return }
        checkingProcess = true
        Task {
            let jobs = await currentJobs()
            checkingProcess = false
            guard let jobs = jobs, var latest = watchedJob, latest.job == watch.job else { return }
            let over = latest.isOver(jobs, at: Date())
            watchedJob = over ? nil : latest
            if over { waitIsOver("“\(latest.job.name)” finished at \(clockTime(Date())).") }
        }
    }

    private func waitIsOver(_ text: String, failed: Bool = false) {
        clearDeadline(keepingRules: true)
        apply()
        // For someone who comes back later and missed the notification
        if notice?.isWarning != true {
            notice = Notice(symbol: failed ? "xmark.octagon.fill" : "checkmark.circle.fill", text: text, isWarning: failed)
        }
        if status.isAwake { notify(text) } else { finished(text + " Your Mac can sleep again.") }
        lastEnding = text
    }

    /// How the last wait went is old news once something new starts.
    private func dropOldEnding() {
        if let text = notice?.text, text == lastEnding { notice = nil }
    }

    private func finished(_ text: String) {
        lastEnding = text
        notify(text)
        // Never put the Mac to sleep under someone who is using it.
        guard sleepWhenDone else { return }
        let delay: TimeInterval = guardState == .running ? 5 : 0       // macOS refuses until the root script lets go
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            if self?.status == .off, Machine.secondsSinceInput > 60 { Machine.sleepNow() }
        }
    }

    @objc private func willSleep() {
        lidWatch.systemWillSleep(closed: Lid.isClosed ?? false, holding: lidHeld && !Lid.isDocked, now: Date())
    }

    @objc private nonisolated func environmentChanged() {
        Task { @MainActor in self.apply() }      // the heat notification can arrive on any thread
    }

    // MARK: What the user can do

    func toggle() {
        if status == .off { turnOn(minutes: 0) } else { turnOff() }
    }

    /// 0 minutes means no end.
    func turnOn(minutes: Int) {
        begin(until: minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil, preset: minutes)
    }

    func turnOn(until end: Date?) {
        begin(until: end, preset: end == nil ? 0 : nil)
    }

    func begin(from start: Date = Date(), until end: Date?, preset: Int?) {
        dropOldEnding()
        userOn = true
        self.preset = preset
        startDate = end == nil ? nil : start
        setEnd(end)
        apply()
    }

    func extend(minutes: Int) {
        guard userOn, let end = endDate else { return }
        preset = nil
        setEnd(end.addingTimeInterval(TimeInterval(minutes * 60)))
        apply()
    }

    func turnOff() {
        clearDeadline()
        clearTimer()
        userOn = false
        watchedProcess = nil
        watchedJob = nil
        triggersMuted = true         // stay off until a new trigger appears
        stopWatchingWindow()
        lastTriggers = currentTriggers()
        apply()
    }

    private func clearTimer() {
        startDate = nil
        preset = nil
        setEnd(nil)
    }

    private func setEnd(_ end: Date?) {
        endDate = end
        endTimer?.invalidate()
        endTimer = nil
        guard let end = end else { return }
        let timer = Timer(fireAt: end, interval: 0, target: self, selector: #selector(tick), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        endTimer = timer
    }

    /// Returns false if the text isn't a time.
    func startCustom(_ text: String) -> Bool {
        guard let end = parseEnd(text) else { return false }
        turnOn(until: end)
        return true
    }

    /// Returns what went wrong, or nil.
    func watchProcess(_ text: String) async -> String? {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return "Type a process name or PID." }
        guard await processIsRunning(query) == true else { return "Nothing called “\(query)” is running." }
        clearDeadline(keepingRules: true)
        watchedProcess = query
        watchedJob = nil
        triggersMuted = false
        apply()
        return nil
    }

    /// Whatever Caffeine is waiting for that isn't a window.
    func stopWatchingProcess() {
        clearDeadline(keepingRules: true)
        watchedProcess = nil
        watchedJob = nil
        apply()
    }

    func wait(for job: Job) {
        endTimerForWait()
        watchedProcess = nil
        watchedJob = JobWatch(job)
        apply()
    }

    /// A timer, or no end at all, would keep the Mac awake after the wait is over.
    private func endTimerForWait() {
        dropOldEnding()
        clearDeadline()
        clearTimer()
        userOn = false
        triggersMuted = false
    }

    // MARK: "At the latest"

    /// Forgets the time limit. A rule that was only turned on for it goes off, so it can't outlive the limit.
    private func clearDeadline(keepingRules: Bool = false) {
        guard let was = limited, !(keepingRules && was.wait.isRule) else { return }
        limited = nil
        deadline = nil
        guard was.addedRule else { return }
        switch was.wait {
        case .app(let app): removeApp(app.id)
        case .charger: autoOnCharger = false
        case .display: autoOnDisplay = false
        case .busy: autoWhenBusy = false
        case .job, .process, .window: break
        }
    }

    func checkDeadline(at now: Date = Date()) {
        guard let was = limited, let end = deadline, now >= end else { return }
        let wasAwake = status.isAwake
        clearDeadline()
        switch was.wait {
        case .job, .process:
            watchedProcess = nil
            watchedJob = nil
        case .window: stopWatchingWindow()
        case .app, .charger, .display, .busy:
            // The rule was there before, so leave it on, but quiet until it applies again.
            if !was.addedRule {
                triggersMuted = true
                lastTriggers = currentTriggers()
            }
        }
        apply()
        if wasAwake, !status.isAwake { finished("It's \(clockTime(end)), so \(appName) stopped waiting. Your Mac can sleep again.") }
    }

    // MARK: Say what you want

    /// Takes a time, a sentence or a question. Times start right away, sentences become `plan` and questions get a `reply`.
    /// Returns what went wrong, or nil.
    func submit(_ text: String) async -> String? {
        plan = nil
        reply = nil
        if startCustom(text) { return nil }
        let sentence = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !sentence.isEmpty else { return "Try 45, 2 hours, 17:30 or “until 6pm”." }
        if let order = Order(sentence), let answer = carryOut(order) { reply = answer; return nil }

        planRequest += 1
        let request = planRequest
        thinking = true
        defer { if request == planRequest { thinking = false } }
        if isQuestion(sentence) {
            let answer = await answer(sentence)
            if request == planRequest { reply = answer }
            return nil
        }
        let running = await jobsNow()
        let jobs = Array(running.filter { $0.cores >= 0.05 }.prefix(12))
        var picked = Picked()        // without the model, times and the lid still work
        if let model = intelligence() {
            let names = jobs.map(\.name)
            picked = (try? await within(30) { try await model.understand(sentence, names) }) ?? Picked()
        }
        guard request == planRequest else { return nil }       // they typed something else meanwhile
        do {
            plan = try Plan(picked, sentence: sentence, jobs: jobs, idle: running.filter { !jobs.contains($0) }, apps: knownApps(), hasLid: hasLid, seesProcesses: !Edition.isStore)
            return nil
        } catch {
            guard let unclear = error as? Unclear else { return "I couldn't work that out." }
            guard unclear.isChat, intelligence() != nil else { return unclear.text }
            let about = guessTopic(sentence)         // "my mac is so hot" is as good as a question
            let answer = [.battery, .heat, .busy, .safe, .privacy].contains(about) ? await self.answer(sentence) : await chat(sentence, jobs: jobs)
            if request == planRequest { reply = answer }
            return nil
        }
    }

    func cancelPlan() {
        planRequest += 1
        thinking = false
        plan = nil
        reply = nil
    }

    /// Returns what went wrong, or nil.
    func startPlan() async -> String? {
        guard let plan = plan else { return nil }
        self.plan = nil
        clearDeadline()          // first, or a rule it is about to turn off would look like the user's own
        var addedRule = false
        switch plan.wait {
        case .job(let job): wait(for: job)
        case .process(let name):
            if let problem = await watchProcess(name) { return problem }
            endTimerForWait()
        case .window:
            if let problem = await watchWindow() { return problem }
            guard watchedWindow != nil else { return nil }
        case .app(let app): endTimerForWait(); addedRule = !watchedApps.contains(app.id); addApp(app.id)
        case .charger: endTimerForWait(); addedRule = !autoOnCharger; autoOnCharger = true
        case .display: endTimerForWait(); addedRule = !autoOnDisplay; autoOnDisplay = true
        case .busy: endTimerForWait(); addedRule = !autoWhenBusy; autoWhenBusy = true
        case nil: turnOn(until: plan.end)
        }
        if let wait = plan.wait, let end = plan.end {
            limited = (wait, addedRule)
            deadline = end
        }
        if plan.lidClosed { lidMode = true }
        if let on = plan.screenOn { keepScreenOn = on }
        if let percent = plan.batteryCutoff { batteryCutoff = percent }
        apply()
        return nil
    }

    // MARK: Chat

    /// Does it and says so. nil if it needs a plan after all.
    private func carryOut(_ order: Order) -> String? {
        switch order {
        case .hello: return "Hi! \(now) \(ideas)"
        case .thanks: return "Any time."
        case .help: return "I keep your Mac awake for as long as you need. \(ideas)"
        case .off, .sleep:
            let wasOff = status == .off
            turnOff()
            return (wasOff ? "\(appName) is already off." : "\(appName) is off now.")
                + (order == .sleep ? " To put your Mac to sleep right away, choose Apple menu > Sleep." : " Your Mac sleeps as usual.")
        case .screenOff where !Edition.isStore:
            // A moment later, so letting go of Return doesn't light it up again
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [turnScreenOff] in turnScreenOff() }
            return "Turning the screen off. " + (status.isAwake ? "Your Mac stays awake." : "\(appName) is off, so your Mac may sleep soon after.")
        case .screenOff, .screenCanSleep:
            keepScreenOn = false
            apply()
            return "OK. The screen can turn off by itself while your Mac stays awake."
        case .lidOff:
            lidMode = false
            apply()
            return "Lid-closed mode is off. Your Mac sleeps when you close the lid."
        case .cutoff(let percent):
            guard battery != nil else { return "This Mac has no battery, so there's nothing to watch." }
            batteryCutoff = percent
            apply()
            return "OK. \(appName) pauses when the battery reaches \(percent)%." + (status == .off ? " It's off right now." : "")
        case .more(let minutes):
            guard userOn, endDate != nil else { return nil }
            extend(minutes: minutes)
            return endDate.map { "OK, until \(clockTime($0)) now." }
        }
    }

    private var now: String { status == .off ? "\(appName) is off, so your Mac sleeps as usual." : "\(title): \(detail)." }

    private var ideas: String {
        "Try “stay awake for 2 hours”, " + (Edition.isStore ? "“till 6, screen off” or “how long is left?”" : "“until my build ends” or “did my Mac sleep last night?”")
    }

    private func chat(_ message: String, jobs: [Job]) async -> String {
        let facts = await facts(jobs: jobs)
        guard let model = intelligence(),
              let said = try? await within(20, { try await model.chat(message, facts) }), let reply = goodReply(said) else { return "I'm not sure about that. \(ideas)" }
        return reply
    }

    private func facts(jobs: [Job]) async -> String {
        let others = othersKeepingAwake()
        return [
            now, batteryText, heatText, busyText(jobs),
            others.isEmpty ? nil : "Other programs keeping this Mac awake: \(others.joined(separator: ", ")).",
            "The time is \(clockTime(Date())).",
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private var batteryText: String {
        guard let battery = battery else { return "This Mac has no battery. It runs on power." }
        return "The battery is at \(battery.percent)%, " + (battery.charging ? "and charging." : onAC ? "and the charger is connected." : "and the charger isn't connected.")
    }

    private var heatText: String {
        switch Machine.heat {
        case .normal: return "macOS says this Mac isn't too hot."
        case .serious: return "This Mac is hot, and macOS is slowing it down."
        case .critical: return "This Mac is far too hot. Give it a rest."
        }
    }

    private func busyText(_ jobs: [Job]) -> String? {
        if Edition.isStore { return nil }
        let busy = jobs.filter { $0.cores >= 0.2 }.prefix(3).map(\.name)
        return busy.isEmpty ? "Nothing is using much of the processor." : "Using the processor most: \(ListFormatter.localizedString(byJoining: Array(busy)))."
    }

    private var lidText: String {
        if Edition.isStore { return "Not with this edition. Your Mac sleeps when you close the lid." }
        guard hasLid else { return "This Mac has no lid to close." }
        if lidMode, status.isAwake { return "Yes. Lid-closed mode is on, so your Mac stays awake with the lid shut." }
        return lidMode ? "Lid-closed mode is on, but \(appName) is \(title.lowercased()), so your Mac would sleep." : "Not yet: your Mac would sleep. Type “stay awake with the lid closed” first."
    }

    // MARK: Ask why

    /// The model only says what the question is about. The facts and the words are ours.
    private func answer(_ question: String) async -> String {
        var topic = guessTopic(question)
        if topic == .other, let model = intelligence() {
            topic = (try? await within(15) { try await model.topic(question) }) ?? .other
        }
        switch topic {
        case .awake: return await whyAwake()
        case .slept:
            if Edition.isStore { return "This edition can't see when your Mac slept." }
            guard let spans = await sleeps() else { return "I couldn't read your Mac's sleep history." }
            return sleepAnswer(question, spans)
        case .ending:
            switch status {
            case .off: return "\(appName) is off, so your Mac sleeps as usual."
            case .paused: return "\(appName) is paused. \(detail)."
            case .awake(.timer(let end)):
                let time = "\(shortRemaining(end.timeIntervalSinceNow)) left, until \(clockTime(end))"
                if let round = round, asksAboutCoffee(question) {
                    return "\(round.milligrams(left: level(at: Date()))) of \(round.milligrams) mg from \(round.name). It wears off in \(time.replacingOccurrences(of: " left, until", with: ", at"))."
                }
                return "\(time). Then your Mac can sleep."
            case .awake(.indefinite): return "There's no end set. Your Mac stays awake until you turn \(appName) off."
            case .awake: return "\(detail). Then your Mac can sleep."
            }
        case .stopped:
            if status.isPaused { return "\(appName) is paused. \(detail)." }
            let state = status.isAwake ? "\(appName) is on. \(detail)." : "\(appName) is off."
            return [state, lastEnding.map { "Last: \($0)" }].compactMap { $0 }.joined(separator: " ")
        case .battery:
            var parts = [batteryText]
            if mentions(#"\b(?:why|drain\w*|fast|quick\w*|using)\b"#, in: question) { parts += [busyText(await jobsNow()), await whyAwake()].compactMap { $0 } }
            if batteryCutoff > 0, battery != nil { parts.append("\(appName) pauses at \(batteryCutoff)%.") }
            return parts.joined(separator: " ")
        case .safe:
            return "Yes. \(appName) pauses when your Mac gets too hot" + (battery != nil && batteryCutoff > 0 ? " or the battery reaches \(batteryCutoff)%." : ".")
                + (lidMode && hasLid ? " With the lid closed, keep it out of a bag, so it can cool." : "")
        case .privacy: return "Everything stays on this Mac. \(appName) never connects to the internet, and the AI is Apple's own, running on your Mac."
        case .heat: return [heatText, busyText(await jobsNow())].compactMap { $0 }.joined(separator: " ")
        case .busy: return busyText(await jobsNow()) ?? "This edition can't see other programs."
        case .lid: return lidText
        case .other: return await chat(question, jobs: await jobsNow())
        }
    }

    private func jobsNow() async -> [Job] { Edition.isStore ? [] : await currentJobs() ?? [] }

    private func whyAwake() async -> String {
        let others = othersKeepingAwake()
        let list = ListFormatter.localizedString(byJoining: others)
        if status.isAwake { return "\(appName) is keeping it awake. \(detail)." + (others.isEmpty ? "" : " So \(others.count == 1 ? "is" : "are") \(list).") }
        if await Lid.sleepDisabledSystemWide() { return "Sleep is turned off for this whole Mac. That isn't \(appName)'s timer or rules." }
        if !others.isEmpty { return "\(appName) isn't keeping it awake, but \(list) \(others.count == 1 ? "is" : "are")." }
        return "Nothing is keeping it awake. It sleeps when you've been away for as long as System Settings says."
    }

    // MARK: Spot long jobs

    private func spotJob() {
        guard status == .off, workMeter.isBusy, Date() >= nextSpot, let model = intelligence() else { return }
        nextSpot = Date() + 120
        Task {
            func key(_ job: Job) -> String { "\(job.pid) \(job.name)" }
            let jobs = (await currentJobs() ?? []).filter { $0.cores >= 0.8 && !judgedJobs.contains(key($0)) }
            guard !jobs.isEmpty else { return }
            let names = jobs.map(\.name)
            guard let answer = try? await within(30, { [try await model.jobThatEnds(names)] }) else { return }      // ask again later
            guard let job = jobs.first(where: { $0.name == answer[0] }) else {
                judgedJobs.formUnion(jobs.map(key))
                return
            }
            judgedJobs.insert(key(job))
            guard status == .off else { return }
            offer(job)
        }
    }

    func offer(_ job: Job) {
        offeredJob = job
        let text = "\(job.name) is still working. Stay awake until it finishes?"
        notice = Notice(symbol: "sparkles", text: text, action: .waitForJob)
        notify(text, category: Self.jobCategory)
    }

    nonisolated static let jobCategory = "job"

    private func dropStaleOffer() {
        guard notice?.action == .waitForJob, let job = offeredJob else { return }
        Task {
            guard let jobs = await currentJobs(), notice?.action == .waitForJob, offeredJob == job else { return }
            var watch = JobWatch(job)
            if watch.isOver(jobs, at: Date()) { notice = nil; offeredJob = nil }
        }
    }

    // MARK: Watch a window

    /// Lets the user pick a window and stays awake until it looks finished. Returns what went wrong, or nil.
    func watchWindow() async -> String? {
        guard intelligence() != nil else { return "This needs Apple Intelligence." }
        do {
            guard let window = try await pickWindow() else { return nil }
            guard let first = await window.look() else {
                window.letGo()
                let problem = "\(appName) couldn't see anything in “\(window.name)”. If it isn't empty, allow \(appName) in "
                    + "System Settings > Privacy & Security > Screen & System Audio Recording."
                if !panelVisible { notify(problem) }        // the panel closes when the picker opens
                return problem
            }
            stopWatchingWindow()
            endTimerForWait()
            watchedWindow = window.name
            windowNews = "Looking"
            apply()
            notify("Awake until “\(window.name)” looks finished.")
            windowTask = Task { [weak self, lookInterval] in
                defer { window.letGo() }
                var watch = WindowWatch(now: Date())
                var look: Look? = first
                while !Task.isCancelled {
                    var step: WindowWatch.Step
                    if let look = look {
                        step = watch.saw(look, at: Date())
                        if step == .ask {
                            let model = self?.intelligence()
                            let title = [window.name, window.title].filter { !$0.isEmpty }.joined(separator: ", ")
                            let answer = try? await within(60) { try await model?.state(title, shortened(look.text)) }
                            guard !Task.isCancelled else { return }
                            step = watch.heard(answer)
                            self?.tellNews(answer)
                        }
                        if step == .done(.finished) {
                            let model = self?.intelligence(), lines = endingLines(look.text)
                            let line = try? await within(20) { try await model?.ending(window.name, lines) }
                            guard !Task.isCancelled else { return }
                            self?.windowEnded(.finished, line: line ?? nil, at: watch.finishedAt)
                            return
                        }
                    } else {
                        step = watch.missed(at: Date(), gone: window.isGone())
                    }
                    if case .done(let ending) = step { self?.windowEnded(ending); return }
                    try? await Task.sleep(nanoseconds: UInt64(lookInterval * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    look = await window.look()
                }
            }
            return nil
        } catch {
            return "macOS couldn't open its window picker."
        }
    }

    private func tellNews(_ answer: WindowWatch.Answer?) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        switch answer {
        case .working: windowNews = "Still working at \(time)"
        case .finished: windowNews = "Looks finished. Checking once more"
        case .unclear, nil: windowNews = "Can't tell yet. It ends when nothing changes for 20 minutes"
        }
    }

    func stopWatchingWindow() {
        windowTask?.cancel()
        windowTask = nil
        guard watchedWindow != nil else { return }
        clearDeadline(keepingRules: true)
        watchedWindow = nil
        apply()
    }

    private func windowEnded(_ ending: WindowWatch.Ending, line: String? = nil, at time: Date? = nil) {
        guard let name = watchedWindow else { return }
        windowTask = nil
        watchedWindow = nil
        switch ending {
        case .finished: waitIsOver(endingText(name, line: line, at: time ?? Date()), failed: saysItFailed(line ?? ""))
        case .still: waitIsOver("Nothing has changed in “\(name)” for a while.")
        case .closed: waitIsOver("“\(name)” was closed.")
        case .tooLong: waitIsOver("Stopped watching “\(name)” after 12 hours.")
        }
    }

    func perform(_ command: Command) {
        switch command {
        case .on(let end): turnOn(until: end)
        case .off: turnOff()
        case .toggle: toggle()
        case .watch where Edition.isStore: notify("The App Store edition can't wait for a process.")
        case .watch(let name):
            Task { if let problem = await watchProcess(name) { notify(problem) } }
        }
    }

    func perform(_ action: Notice.Action) {
        switch action {
        case .restoreSleep:
            Task {
                if await Lid.restoreSystemSleep() { notice = nil }
            }
        case .useGuard:
            notice = nil
            setLidGuard(true)
        case .waitForJob:
            notice = nil
            if let job = offeredJob { wait(for: job) }
            offeredJob = nil
        }
    }

    func dismissNotice() { notice = nil }

    // MARK: Lid

    func setLidGuard(_ on: Bool) {
        lidGuard = on
        // Ask for the password now, while the user is here, not when the lid is about to close.
        if on, guardState == .stopped { startGuard() }
    }

    private func startGuard() {
        guardState = .starting
        Task {
            if await Lid.startGuard() {
                guardState = .running
                guardChecked = Date()        // typing the password took time; give the script a minute from now
            } else {
                guardState = .stopped
                lidGuard = false
                notice = Notice(symbol: "lock", text: "Extra lid protection needs your password, so it's off.")
            }
        }
    }

    private func show(_ report: LidReport) {
        if report.stayedAwake {
            notice = Notice(symbol: "checkmark.circle.fill",
                            text: "Lid was closed for \(shortRemaining(report.seconds)). Your Mac stayed awake.")
        } else if lidGuard {
            notice = Notice(symbol: "exclamationmark.triangle.fill",
                            text: "macOS slept with the lid closed, even with extra protection on.", isWarning: true)
        } else {
            notice = Notice(symbol: "exclamationmark.triangle.fill",
                            text: "Your Mac slept with the lid closed. Extra protection should stop that.",
                            action: .useGuard, isWarning: true)
        }
        if let text = notice?.text { notify(text) }
    }

    /// Finds `pmset disablesleep` left on by a crash, an older version or another app.
    private func checkForStuckSleep() {
        guard guardState == .stopped else { return }
        Task {
            let stuck = await Lid.sleepDisabledSystemWide()
            guard guardState == .stopped else { return }
            if stuck {
                notice = Notice(symbol: "exclamationmark.triangle.fill", text: "Sleep is turned off for this whole Mac.",
                                action: .restoreSleep, isWarning: true)
            } else if notice?.action == .restoreSleep {
                notice = nil
            }
        }
    }

    // MARK: Apps

    func watchedAppEntries() -> [AppEntry] {
        let running = NSWorkspace.shared.runningApplications
        return watchedApps.map { id in
            if let app = running.first(where: { $0.bundleIdentifier == id }) {
                return AppEntry(id: id, name: app.localizedName ?? id, icon: app.icon, running: true)
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                return AppEntry(id: id, name: id, icon: nil, running: false)
            }
            return AppEntry(id: id, name: url.deletingPathExtension().lastPathComponent,
                            icon: NSWorkspace.shared.icon(forFile: url.path), running: false)
        }
    }

    func runningAppChoices() -> [AppEntry] {
        var seen = Set(watchedApps + [Bundle.main.bundleIdentifier].compactMap { $0 })
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return AppEntry(id: id, name: app.localizedName ?? id, icon: app.icon, running: true)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func addApp(_ id: String) {
        guard !watchedApps.contains(id) else { return }
        watchedApps.append(id)
    }

    func removeApp(_ id: String) { watchedApps.removeAll { $0 == id } }

    private func runningWatchedApps() -> [String] {
        guard !watchedApps.isEmpty else { return [] }
        return NSWorkspace.shared.runningApplications
            .filter { app in app.bundleIdentifier.map(watchedApps.contains) ?? false }
            .map { $0.localizedName ?? $0.bundleIdentifier ?? "an app" }
    }

    // MARK: Login

    var opensAtLogin: Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }

    func setOpensAtLogin(_ on: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on, SMAppService.mainApp.status == .requiresApproval {
                notice = Notice(symbol: "gearshape", text: "Allow \(appName) in System Settings > General > Login Items.")
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            notice = Notice(symbol: "exclamationmark.triangle.fill",
                            text: "Couldn't change Open at login. Move \(appName) to Applications and try again.", isWarning: true)
        }
        objectWillChange.send()
    }

    // MARK: Words

    var title: String {
        switch status {
        case .off: return "Off"
        case .awake: return "Awake"
        case .paused: return "Paused"
        }
    }

    var detail: String {
        guard let end = deadline, status.isAwake, !userOn else { return reasonText }
        return "\(reasonText), or \(clockTime(end)) at the latest"
    }

    private var reasonText: String {
        switch status {
        case .off: return "Your Mac sleeps as usual"
        case .awake(let reason):
            switch reason {
            case .timer(let end): return "Until \(clockTime(end))"
            case .indefinite: return "Until you turn it off"
            case .process(let name): return "While “\(name)” runs"
            case .work(let name): return "Until \(name) goes quiet"
            case .window(let name): return "Until “\(name)” looks finished"
            case .app(let name): return "While \(name) is open"
            case .charger: return "While the charger is connected"
            case .display: return "While a display is connected"
            case .busy: return "While your Mac is busy"
            }
        case .paused(let pause):
            switch pause {
            case .lowBattery(let percent): return "Battery at \(percent)%. Plug in to resume"
            case .unplugged: return "Resumes on power"
            case .heat: return "Too hot. Resumes when it cools"
            }
        }
    }

    var automaticSummary: String {
        var parts: [String] = []
        if let waiting = watchedProcess ?? watchedJob?.job.name ?? watchedWindow { parts.append(waiting) }
        if !watchedApps.isEmpty { parts.append(watchedApps.count == 1 ? "1 app" : "\(watchedApps.count) apps") }
        if autoOnCharger { parts.append("charger") }
        if autoOnDisplay { parts.append("display") }
        if autoWhenBusy { parts.append("busy") }
        guard let first = parts.first else { return Edition.isStore ? "Apps, charger, displays and more" : "Apps, processes, charger and more" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    /// The coffee the timer poured.
    var round: Round? {
        guard userOn, let start = startDate, let end = endDate else { return nil }
        return Round(minutes: end.timeIntervalSince(start) / 60)
    }

    /// How full the cup is: 1 with no end, draining as a timer runs down.
    func level(at now: Date) -> Double {
        guard status != .off else { return 0 }
        guard userOn, let start = startDate, let end = endDate else { return 1 }
        return min(1, max(0, end.timeIntervalSince(now) / max(1, end.timeIntervalSince(start))))
    }

    // MARK: Notifications

    private func notifyAboutPause(_ next: Status) {
        let text: String
        switch next {
        case .paused(.lowBattery(let percent)): text = "Battery at \(percent)%. \(appName) is paused until you plug in."
        case .paused(.heat): text = "Your Mac is too hot. \(appName) is paused until it cools down."
        default: pauseNotified = false; return
        }
        if !pauseNotified { notify(text) }
        pauseNotified = true
    }

    func notify(_ text: String, category: String = "") {
        // macOS throws without a bundle, as in Tools/Snapshot.swift.
        guard notificationsOn, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = appName
        content.body = text
        content.categoryIdentifier = category
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
