// The app's state: what the user asked for, what the Mac is doing, and what Caffeine holds as a result.

import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct AppEntry: Identifiable { let id: String; let name: String; let icon: NSImage?; let running: Bool }

struct Notice: Equatable {
    enum Action { case restoreSleep, useGuard }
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
    private var tickTimer: Timer?
    private var endTimer: Timer?
    private var powerSource: CFRunLoopSource?

    init(defaults: UserDefaults = .standard, readBattery: @escaping () -> Battery? = { Machine.battery }) {
        self.defaults = defaults
        self.readBattery = readBattery
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        lidMode = flag("lidClosedMode", false)
        keepScreenOn = flag("keepScreenOn", true)
        allowOnBattery = flag("allowOnBattery", true)
        batteryCutoff = defaults.object(forKey: "batteryCutoff") as? Int ?? 20
        lidGuard = flag("lidGuard", false)
        autoOnCharger = flag("autoOnCharger", false)
        autoOnDisplay = flag("autoOnDisplay", false)
        autoWhenBusy = flag("autoWhenBusy", false)
        watchedApps = defaults.stringArray(forKey: "watchedApps") ?? []
        sleepWhenDone = flag("sleepWhenDone", false)
        clickToToggle = flag("clickToToggle", true)
        showCountdown = flag("showCountdown", true)
        notificationsOn = flag("notificationsOn", true)
        colorIcon = flag("colorIcon", true)
        iconStyle = defaults.string(forKey: "iconStyle").flatMap(IconStyle.init) ?? .cup
        theme = defaults.string(forKey: "theme").flatMap(Theme.init) ?? .matcha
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
        for assertion in [idleSleep, displaySleep, systemSleep] { assertion.set(false) }
        Lid.setGuardFlag(false)          // the root script sees this, or our exit, and restores normal sleep
        if releasePending { releaseLid() }
    }

    func panelOpened() {
        panelVisible = true
        apply()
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
        if autoWhenBusy {
            busyMeter.add(cores: cpu.coresInUse(), at: Date())
        } else if busyMeter.isBusy {
            busyMeter = BusyMeter()
        }
        if userOn, let end = endDate, Date() >= end {
            clearTimer()
            userOn = false
            apply()
            if !status.isAwake { finished("Time's up. Your Mac can sleep again.") }
        } else {
            apply()
        }
        checkProcess()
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
            apply()
            if status.isAwake {
                notify("“\(process)” finished.")
            } else {
                finished("“\(process)” finished. Your Mac can sleep again.")
            }
        }
    }

    private func finished(_ text: String) {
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
        clearTimer()
        userOn = false
        watchedProcess = nil
        triggersMuted = true         // stay off until a new trigger appears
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
        watchedProcess = query
        triggersMuted = false
        apply()
        return nil
    }

    func stopWatchingProcess() {
        watchedProcess = nil
        apply()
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
        switch status {
        case .off: return "Your Mac sleeps as usual"
        case .awake(let reason):
            switch reason {
            case .timer(let end): return "Until \(end.formatted(date: .omitted, time: .shortened))"
            case .indefinite: return "Until you turn it off"
            case .process(let name): return "While “\(name)” runs"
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
        if let process = watchedProcess { parts.append(process) }
        if !watchedApps.isEmpty { parts.append(watchedApps.count == 1 ? "1 app" : "\(watchedApps.count) apps") }
        if autoOnCharger { parts.append("charger") }
        if autoOnDisplay { parts.append("display") }
        if autoWhenBusy { parts.append("busy") }
        guard let first = parts.first else { return Edition.isStore ? "Apps, charger, displays and more" : "Apps, processes, charger and more" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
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

    func notify(_ text: String) {
        guard notificationsOn else { return }
        let content = UNMutableNotificationContent()
        content.title = appName
        content.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
