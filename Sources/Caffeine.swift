// Caffeine — a tiny menu bar app that keeps your Mac awake.
// Build with:  bash build.sh   (needs Xcode Command Line Tools)

import Cocoa
import SwiftUI
import Carbon.HIToolbox
import IOKit.pwr_mgt
import IOKit.ps
import ServiceManagement
import UserNotifications

private let powerChangedNote = Notification.Name("CaffeinePowerSourceChanged")
private let hotKeyNote = Notification.Name("CaffeineHotKeyPressed")

let coffee = Color(red: 0.86, green: 0.55, blue: 0.24)
let coffeeNS = NSColor(red: 0.86, green: 0.55, blue: 0.24, alpha: 1)

// MARK: - Entry point

@main
struct CaffeineMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        app.run()
    }
}

// MARK: - App delegate: menu bar icon + popover

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = CaffeineModel()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var hotKeyRef: EventHotKeyRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }

        popover.behavior = .transient
        popover.animates = true
        let hosting = NSHostingController(rootView: PanelView(model: model))
        if #available(macOS 13.0, *) { hosting.sizingOptions = .preferredContentSize }
        popover.contentViewController = hosting

        model.onChange = { [weak self] in self?.updateIcon() }
        registerHotKey()
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let wantsPanel = !model.clickToToggle
            || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
        if wantsPanel {
            togglePopover()
        } else {
            model.toggle()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refreshForPanel()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let base = CaffeineModel.iconStyles.first { $0.id == model.iconStyle }?.symbol ?? "cup.and.saucer"
        let name = model.isActive ? base + ".fill" : base
        var image = NSImage(systemSymbolName: name, accessibilityDescription: "Caffeine")
        if model.isActive && model.colorIcon,
           let tinted = image?.withSymbolConfiguration(.init(paletteColors: [coffeeNS])) {
            tinted.isTemplate = false
            image = tinted
        } else {
            image?.isTemplate = true
        }
        button.image = image
        button.appearsDisabled = model.isPaused
        button.toolTip = "\(model.title) — \(model.subtitle)"
            + (model.clickToToggle ? "\nClick to toggle · right-click for panel" : "")
        if model.showCountdown, model.isActive, model.userOn, let end = model.endDate {
            button.title = " " + CaffeineModel.shortRemaining(end)
        } else {
            button.title = ""
        }
    }

    // ⌃⌥⌘C toggles from anywhere
    private func registerHotKey() {
        NotificationCenter.default.addObserver(self, selector: #selector(hotKeyPressed),
                                               name: hotKeyNote, object: nil)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            NotificationCenter.default.post(name: hotKeyNote, object: nil)
            return OSStatus(noErr)
        }, 1, &spec, nil, nil)
        let hotKeyID = EventHotKeyID(signature: OSType(0x4341_4646), id: 1)   // 'CAFF'
        RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(cmdKey | optionKey | controlKey),
                            hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    @objc private func hotKeyPressed() {
        model.toggle()
        model.notify(model.isActive ? "Keeping your Mac awake." : "Off — your Mac can sleep normally.")
    }
}

// MARK: - Model: all the keep-awake logic

struct Preset: Identifiable { let title: String; let minutes: Int; var id: Int { minutes } }
struct BatteryInfo { let percent: Int; let charging: Bool }
struct IconStyle: Identifiable { let id: String; let symbol: String }
struct AppEntry: Identifiable { let id: String; let name: String; let icon: NSImage?; let running: Bool }

@MainActor
final class CaffeineModel: ObservableObject {

    static let iconStyles = [IconStyle(id: "cup", symbol: "cup.and.saucer"),
                             IconStyle(id: "bolt", symbol: "bolt"),
                             IconStyle(id: "eye", symbol: "eye"),
                             IconStyle(id: "sun", symbol: "sun.max")]

    var onChange: (() -> Void)?

    // Display state
    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false
    @Published private(set) var title = "Off"
    @Published private(set) var subtitle = ""
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var onAC = true
    @Published private(set) var userOn = false
    @Published private(set) var startDate: Date?
    @Published private(set) var endDate: Date?
    @Published private(set) var activePreset: Int?        // minutes; 0 = indefinitely
    @Published private(set) var watchedProcess: String?
    @Published private(set) var lidSleepStuck = false
    @Published private(set) var lidClosedMode: Bool

    // Settings (saved automatically)
    @Published var allowOnBattery: Bool { didSet { save("allowOnBattery", allowOnBattery) } }
    @Published var autoOnCharger: Bool { didSet { save("autoOnCharger", autoOnCharger); if autoOnCharger { suppressed = false } } }
    @Published var keepScreenOn: Bool { didSet { save("keepScreenOn", keepScreenOn) } }
    @Published var clickToToggle: Bool { didSet { save("clickToToggle", clickToToggle) } }
    @Published var showCountdown: Bool { didSet { save("showCountdown", showCountdown) } }
    @Published var notificationsOn: Bool { didSet { save("notificationsOn", notificationsOn) } }
    @Published var colorIcon: Bool { didSet { save("colorIcon", colorIcon) } }
    @Published var iconStyle: String { didSet { save("iconStyle", iconStyle) } }
    @Published var batteryCutoff: Int { didSet { save("batteryCutoff", batteryCutoff) } }
    @Published var watchedApps: [String] { didSet { save("watchedApps", watchedApps) } }

    private var suppressed = false
    private var lastWatchedApp: String?
    private var lastOnAC = true
    private var lowBatteryNotified = false
    private var weDisabledLidSleep = false
    private var systemAssertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var tickTimer: Timer?
    private var powerRunLoopSource: CFRunLoopSource?
    private let defaults = UserDefaults.standard

    init() {
        let d = UserDefaults.standard
        func flag(_ key: String, _ value: Bool) -> Bool { d.object(forKey: key) as? Bool ?? value }
        lidClosedMode = flag("lidClosedMode", false)
        allowOnBattery = flag("allowOnBattery", true)
        autoOnCharger = flag("autoOnCharger", false)
        keepScreenOn = flag("keepScreenOn", true)
        clickToToggle = flag("clickToToggle", true)
        showCountdown = flag("showCountdown", true)
        notificationsOn = flag("notificationsOn", true)
        colorIcon = flag("colorIcon", true)
        iconStyle = d.string(forKey: "iconStyle") ?? "cup"
        batteryCutoff = d.object(forKey: "batteryCutoff") as? Int ?? 20
        watchedApps = d.stringArray(forKey: "watchedApps") ?? []
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        // Defer so the @Published value is fully stored before we react.
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    // MARK: Lifecycle

    func start() {
        NotificationCenter.default.addObserver(self, selector: #selector(powerSourceChanged),
                                               name: powerChangedNote, object: nil)
        if let src = IOPSNotificationCreateRunLoopSource({ _ in
            NotificationCenter.default.post(name: powerChangedNote, object: nil)
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            powerRunLoopSource = src
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appsChanged),
                       name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appsChanged),
                       name: NSWorkspace.didTerminateApplicationNotification, object: nil)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        tickTimer = Timer.scheduledTimer(timeInterval: 5, target: self, selector: #selector(tick),
                                         userInfo: nil, repeats: true)
        lastOnAC = isOnACPower()
        apply()
    }

    func shutdown() {
        setAssertion(&systemAssertion, type: "PreventUserIdleSystemSleep", on: false)
        setAssertion(&displayAssertion, type: "PreventUserIdleDisplaySleep", on: false)
        if weDisabledLidSleep { _ = setLidSleepDisabled(false) }
    }

    func refreshForPanel() {
        lidSleepStuck = !weDisabledLidSleep && lidSleepCurrentlyDisabled()
        apply()
    }

    // MARK: Core

    func apply() {
        onAC = isOnACPower()
        battery = batteryInfo()

        let appOn = runningWatchedAppName()
        if appOn != nil && lastWatchedApp == nil { suppressed = false }   // a watched app just opened
        lastWatchedApp = appOn

        let chargerOn = autoOnCharger && onAC
        let autoWanted = !suppressed && (chargerOn || appOn != nil || watchedProcess != nil)
        let wanted = userOn || autoWanted
        let lowBattery = !onAC && batteryCutoff > 0 && (battery?.percent ?? 100) <= batteryCutoff
        let active = wanted && (onAC || allowOnBattery) && !lowBattery

        if wanted && lowBattery && !lowBatteryNotified {
            notify("Battery at \(battery?.percent ?? 0)% — paused keeping the Mac awake. It resumes when you plug in.")
            lowBatteryNotified = true
        }
        if !lowBattery { lowBatteryNotified = false }

        setAssertion(&systemAssertion, type: "PreventUserIdleSystemSleep", on: active)
        setAssertion(&displayAssertion, type: "PreventUserIdleDisplaySleep", on: active && keepScreenOn)

        let wantLidAwake = active && lidClosedMode
        if wantLidAwake != weDisabledLidSleep {
            if setLidSleepDisabled(wantLidAwake) {
                weDisabledLidSleep = wantLidAwake
            } else if wantLidAwake {
                lidClosedMode = false
                defaults.set(false, forKey: "lidClosedMode")
                showAlert("Lid-closed mode was not turned on",
                          "Your password is needed to keep the Mac awake with the lid closed.")
            } else {
                lidSleepStuck = true
            }
        }

        isActive = active
        isPaused = wanted && !active

        if active {
            title = "Awake"
            var text: String
            if userOn, let end = endDate {
                text = "Until \(Self.timeString(end))"
            } else if userOn {
                text = "Indefinitely"
            } else if let proc = watchedProcess {
                text = "While “\(proc)” runs"
            } else if let app = appOn {
                text = "While \(app) is open"
            } else {
                text = "Charger connected"
            }
            if lidClosedMode { text += " · lid closed OK" }
            subtitle = text
        } else if isPaused {
            title = "Paused"
            subtitle = lowBattery ? "Battery at \(battery?.percent ?? 0)%" : "Running on battery"
        } else {
            title = "Off"
            subtitle = "Your Mac sleeps normally"
        }

        onChange?()
    }

    @objc private func tick() {
        if userOn, let end = endDate, Date() >= end {
            clearTimer()
            userOn = false
            suppressed = true
            notify("Timer finished — your Mac can sleep again.")
        }
        if let proc = watchedProcess, !processIsRunning(proc) {
            watchedProcess = nil
            notify("“\(proc)” finished — Caffeine stopped keeping the Mac awake.")
        }
        apply()
    }

    // MARK: User actions

    func toggle() {
        if isActive || isPaused { turnOff() } else { turnOn(minutes: 0) }
    }

    /// minutes == 0 means indefinitely
    func turnOn(minutes: Int) {
        userOn = true
        suppressed = false
        activePreset = minutes
        if minutes > 0 {
            startDate = Date()
            endDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        } else {
            startDate = nil
            endDate = nil
        }
        apply()
    }

    func turnOn(until end: Date) {
        userOn = true
        suppressed = false
        activePreset = nil
        startDate = Date()
        endDate = end
        apply()
    }

    func turnOff() {
        userOn = false
        clearTimer()
        watchedProcess = nil
        suppressed = true      // don't let charger/app triggers flip it straight back on
        apply()
    }

    private func clearTimer() {
        startDate = nil
        endDate = nil
        activePreset = nil
    }

    /// Returns false if the text couldn't be understood.
    func startCustom(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return false }
            let cal = Calendar.current
            guard var date = cal.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) else { return false }
            if date <= Date() { date = cal.date(byAdding: .day, value: 1, to: date) ?? date }
            turnOn(until: date)
            return true
        }
        var minutes: Double?
        if text.hasSuffix("h") {
            minutes = Double(text.dropLast()).map { $0 * 60 }
        } else if text.hasSuffix("m") {
            minutes = Double(text.dropLast())
        } else {
            minutes = Double(text)
        }
        guard let m = minutes, m > 0 else { return false }
        turnOn(until: Date().addingTimeInterval(m * 60))
        return true
    }

    /// Returns an error message, or nil on success.
    func watchProcess(_ raw: String) -> String? {
        let query = raw.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return "Type a process name or PID." }
        guard processIsRunning(query) else { return "Nothing running matches “\(query)”." }
        watchedProcess = query
        suppressed = false
        apply()
        return nil
    }

    func stopWatchingProcess() {
        watchedProcess = nil
        apply()
    }

    func addApp(_ id: String) {
        guard !watchedApps.contains(id) else { return }
        suppressed = false
        watchedApps.append(id)
    }

    func removeApp(_ id: String) {
        watchedApps.removeAll { $0 == id }
    }

    func setLidClosedMode(_ on: Bool) {
        if on {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Keep awake with the lid closed?"
            alert.informativeText = "macOS will ask for your password each time this switches on or off. " +
                "Don't put the Mac in a bag while it's awake with the lid closed — it can overheat."
            alert.addButton(withTitle: "Turn On")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { objectWillChange.send(); return }
        }
        lidClosedMode = on
        defaults.set(on, forKey: "lidClosedMode")
        apply()
    }

    func restoreLidSleep() {
        if setLidSleepDisabled(false) {
            lidSleepStuck = false
            weDisabledLidSleep = false
        } else {
            showAlert("Lid sleep was not restored", "Your password is needed to change this setting.")
        }
    }

    var loginEnabled: Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }

    func setLogin(_ on: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showAlert("Couldn't change Open at login",
                      "Move Caffeine.app into your Applications folder and try again.\n\(error.localizedDescription)")
        }
        objectWillChange.send()
    }

    // MARK: Apps

    func watchedAppEntries() -> [AppEntry] {
        let running = NSWorkspace.shared.runningApplications
        return watchedApps.map { id in
            if let app = running.first(where: { $0.bundleIdentifier == id }) {
                return AppEntry(id: id, name: app.localizedName ?? id, icon: app.icon, running: true)
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return AppEntry(id: id, name: url.deletingPathExtension().lastPathComponent,
                                icon: NSWorkspace.shared.icon(forFile: url.path), running: false)
            }
            return AppEntry(id: id, name: id, icon: nil, running: false)
        }
    }

    func runningAppChoices() -> [AppEntry] {
        var seen = Set(watchedApps)
        var result: [AppEntry] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !seen.contains(id) else { continue }
            seen.insert(id)
            result.append(AppEntry(id: id, name: app.localizedName ?? id, icon: app.icon, running: true))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func runningWatchedAppName() -> String? {
        let watched = Set(watchedApps)
        guard !watched.isEmpty else { return nil }
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, watched.contains(id) { return app.localizedName ?? id }
        }
        return nil
    }

    @objc private func appsChanged() { apply() }

    @objc private func powerSourceChanged() {
        let ac = isOnACPower()
        if ac && !lastOnAC && autoOnCharger { suppressed = false }   // fresh plug-in re-arms auto mode
        lastOnAC = ac
        apply()
    }

    // MARK: System helpers

    private func setAssertion(_ id: inout IOPMAssertionID, type: String, on: Bool) {
        if on && id == 0 {
            var newID: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(type as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Caffeine is keeping this Mac awake" as CFString,
                                                     &newID)
            if result == kIOReturnSuccess { id = newID }
        } else if !on && id != 0 {
            IOPMAssertionRelease(id)
            id = 0
        }
    }

    private func isOnACPower() -> Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() else { return true }
        return (type as String) == "AC Power"
    }

    private func batteryInfo() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() else { return nil }
        for source in (list as NSArray) {
            guard let descRef = IOPSGetPowerSourceDescription(blob, source as CFTypeRef)?.takeUnretainedValue(),
                  let desc = (descRef as NSDictionary) as? [String: Any],
                  (desc["Type"] as? String) == "InternalBattery",
                  let current = desc["Current Capacity"] as? Int,
                  let max = desc["Max Capacity"] as? Int, max > 0 else { continue }
            return BatteryInfo(percent: current * 100 / max, charging: desc["Is Charging"] as? Bool ?? false)
        }
        return nil
    }

    /// Lid-closed awake (no external display) needs `pmset disablesleep`, which needs an admin password.
    private func setLidSleepDisabled(_ disabled: Bool) -> Bool {
        let source = "do shell script \"/usr/bin/pmset -a disablesleep \(disabled ? 1 : 0)\" with administrator privileges"
        var error: NSDictionary?
        NSApp.activate(ignoringOtherApps: true)
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }

    private func lidSleepCurrentlyDisabled() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 2, parts[0] == "SleepDisabled" { return parts[1] == "1" }
        }
        return false
    }

    /// A number is treated as a PID; anything else is matched against full command lines (pgrep -f).
    private func processIsRunning(_ query: String) -> Bool {
        if let pid = Int32(query) { return kill(pid, 0) == 0 || errno == EPERM }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", query]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    func notify(_ text: String) {
        guard notificationsOn else { return }
        let content = UNMutableNotificationContent()
        content.title = "Caffeine"
        content.body = text
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
            withCompletionHandler: nil)
    }

    private func showAlert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: Formatting

    static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        return f.string(from: date)
    }

    static func shortRemaining(_ end: Date) -> String {
        let minutes = max(0, Int(ceil(end.timeIntervalSinceNow / 60)))
        return minutes >= 60 ? String(format: "%dh %02dm", minutes / 60, minutes % 60) : "\(minutes)m"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Panel UI

struct PanelView: View {
    @ObservedObject var model: CaffeineModel
    @State private var showCustom = false
    @State private var customText = ""
    @State private var customError = false
    @State private var processText = ""
    @State private var processError: String?
    @State private var showSettings = false

    private let presets: [Preset] = [Preset(title: "15m", minutes: 15), Preset(title: "30m", minutes: 30),
                                     Preset(title: "1h", minutes: 60), Preset(title: "2h", minutes: 120),
                                     Preset(title: "4h", minutes: 240), Preset(title: "8h", minutes: 480),
                                     Preset(title: "∞", minutes: 0)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.lidSleepStuck { stuckBanner }
            timerSection
            automaticSection
            optionsSection
            if showSettings { settingsSection }
            footer
        }
        .padding(16)
        .frame(width: 330)
        .animation(.easeInOut(duration: 0.2), value: showSettings)
        .animation(.easeInOut(duration: 0.2), value: showCustom)
    }

    // Header card
    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(model.isActive ? coffee.opacity(0.18) : Color.primary.opacity(0.06))
                        .frame(width: 52, height: 52)
                    CupIcon(active: model.isActive)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title)
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundColor(model.isPaused ? .orange : .primary)
                    Text(model.subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.isActive || model.isPaused },
                                         set: { _ in model.toggle() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            if model.isActive, model.userOn, let end = model.endDate, let start = model.startDate {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    let total = max(1, end.timeIntervalSince(start))
                    let left = max(0, end.timeIntervalSince(context.date))
                    VStack(spacing: 6) {
                        HStack {
                            Text(CaffeineModel.clock(left))
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Spacer()
                            Text("until \(CaffeineModel.timeString(end))")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Bar(fraction: left / total, color: coffee)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(model.isActive ? coffee.opacity(0.10) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(model.isActive ? coffee.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.25), value: model.isActive)
    }

    private var stuckBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            Text("Lid sleep is still disabled on this Mac.")
                .font(.system(size: 12))
            Spacer()
            Button("Restore") { model.restoreLidSleep() }
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }

    // Timer chips
    private var timerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Keep awake for")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(presets) { preset in
                    Chip(title: preset.title,
                         selected: model.userOn && model.activePreset == preset.minutes) {
                        model.turnOn(minutes: preset.minutes)
                    }
                }
                Chip(title: "Custom",
                     selected: showCustom || (model.userOn && model.activePreset == nil && model.endDate != nil)) {
                    showCustom.toggle()
                    customError = false
                }
            }
            if showCustom {
                HStack(spacing: 6) {
                    TextField("45, 1.5h or 17:30", text: $customText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(startCustom)
                    Button("Start", action: startCustom)
                        .controlSize(.regular)
                }
                if customError {
                    Text("Try something like 45, 2h or 17:30.")
                        .font(.system(size: 11)).foregroundColor(.red)
                }
            }
        }
    }

    private func startCustom() {
        if model.startCustom(customText) {
            customError = false
            showCustom = false
            customText = ""
        } else {
            customError = true
        }
    }

    // Apps, process, charger
    private var automaticSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Automatically")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    // Apps
                    HStack(spacing: 10) {
                        RowIcon("square.grid.2x2")
                        Text("While these apps are open").font(.system(size: 13))
                        Spacer()
                        addAppMenu
                    }
                    let apps = model.watchedAppEntries()
                    if !apps.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(apps) { app in
                                    AppChip(app: app) { model.removeApp(app.id) }
                                }
                            }
                        }
                    }

                    Divider()

                    // Process
                    HStack(spacing: 10) {
                        RowIcon("terminal")
                        if let proc = model.watchedProcess {
                            ProgressView().controlSize(.small).scaleEffect(0.8)
                            Text("Waiting for “\(proc)”").font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Button("Stop") { model.stopWatchingProcess() }.controlSize(.small)
                        } else {
                            TextField("Until process ends (nmap, PID…)", text: $processText)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(watchProcess)
                            Button("Watch", action: watchProcess).controlSize(.small)
                        }
                    }
                    if let err = processError {
                        Text(err).font(.system(size: 11)).foregroundColor(.red)
                    }

                    Divider()

                    OptionRow(icon: "bolt.fill", title: "When charger is connected") {
                        Toggle("", isOn: $model.autoOnCharger).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                }
            }
        }
    }

    private var addAppMenu: some View {
        Menu {
            let choices = model.runningAppChoices()
            if choices.isEmpty { Text("No other apps open") }
            ForEach(choices) { app in
                Button {
                    model.addApp(app.id)
                } label: {
                    if let icon = app.icon {
                        Label { Text(app.name) } icon: { Image(nsImage: icon) }
                    } else {
                        Text(app.name)
                    }
                }
            }
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 15))
                .foregroundColor(coffee)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func watchProcess() {
        processError = model.watchProcess(processText)
        if processError == nil { processText = "" }
    }

    // Behaviour options
    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Options")
            Card {
                VStack(spacing: 10) {
                    if let battery = model.battery {
                        BatteryRow(battery: battery, onAC: model.onAC)
                        Divider()
                    }
                    OptionRow(icon: "battery.100", title: "Keep awake on battery") {
                        Toggle("", isOn: $model.allowOnBattery).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    OptionRow(icon: "battery.25", title: "Stop on battery below") {
                        Picker("", selection: $model.batteryCutoff) {
                            Text("Never").tag(0)
                            Text("10%").tag(10)
                            Text("20%").tag(20)
                            Text("30%").tag(30)
                            Text("50%").tag(50)
                        }
                        .labelsHidden()
                        .frame(width: 84)
                    }
                    OptionRow(icon: "laptopcomputer", title: "Keep awake with lid closed") {
                        Toggle("", isOn: Binding(get: { model.lidClosedMode },
                                                 set: { model.setLidClosedMode($0) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    OptionRow(icon: "display", title: "Keep screen on") {
                        Toggle("", isOn: $model.keepScreenOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                }
            }
        }
    }

    // App settings
    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Settings")
            Card {
                VStack(spacing: 10) {
                    OptionRow(icon: "paintbrush.pointed", title: "Menu bar icon") {
                        Picker("", selection: $model.iconStyle) {
                            ForEach(CaffeineModel.iconStyles) { style in
                                Image(systemName: style.symbol + ".fill").tag(style.id)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    OptionRow(icon: "paintpalette", title: "Color icon when awake") {
                        Toggle("", isOn: $model.colorIcon).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    OptionRow(icon: "cursorarrow.click", title: "Click icon to toggle") {
                        Toggle("", isOn: $model.clickToToggle).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    OptionRow(icon: "timer", title: "Time left in menu bar") {
                        Toggle("", isOn: $model.showCountdown).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    OptionRow(icon: "bell", title: "Notifications") {
                        Toggle("", isOn: $model.notificationsOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    if #available(macOS 13.0, *) {
                        OptionRow(icon: "power", title: "Open at login") {
                            Toggle("", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        }
                    }
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var footer: some View {
        HStack {
            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .foregroundColor(showSettings ? coffee : .secondary)
            .help("Settings")

            Text("⌃⌥⌘C to toggle · right-click icon for this panel")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Components

struct CupIcon: View {
    let active: Bool
    @State private var rise = false

    var body: some View {
        ZStack {
            Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(active ? coffee : .secondary)
                .offset(y: 5)
            if active {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .fill(coffee.opacity(0.7))
                            .frame(width: 2.5, height: 7)
                            .offset(y: rise ? -17 : -9)
                            .opacity(rise ? 0 : 0.9)
                            .animation(.easeOut(duration: 1.5)
                                        .repeatForever(autoreverses: false)
                                        .delay(Double(i) * 0.4), value: rise)
                    }
                }
                .offset(x: -2)
                .onAppear { rise = true }
                .onDisappear { rise = false }
            }
        }
        .frame(width: 52, height: 52)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(.secondary)
            .tracking(0.6)
    }
}

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

struct RowIcon: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(coffee)
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(coffee.opacity(0.13)))
    }
}

struct OptionRow<Trailing: View>: View {
    let icon: String
    let title: String
    let trailing: Trailing
    init(icon: String, title: String, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 10) {
            RowIcon(icon)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 8)
            trailing
        }
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundColor(selected ? .white : .primary)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? coffee : Color.primary.opacity(hovering ? 0.12 : 0.07))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct AppChip: View {
    let app: AppEntry
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            if let icon = app.icon {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            }
            Text(app.name).font(.system(size: 11.5)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .opacity(hovering ? 1 : 0.5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(app.running ? coffee.opacity(0.15) : Color.primary.opacity(0.07)))
        .overlay(Capsule().stroke(app.running ? coffee.opacity(0.4) : .clear, lineWidth: 1))
        .onHover { hovering = $0 }
        .help(app.running ? "\(app.name) is open — keeping awake" : "\(app.name) isn't open")
    }
}

struct Bar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(color)
                    .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: 5)
    }
}

struct BatteryRow: View {
    let battery: BatteryInfo
    let onAC: Bool

    private var color: Color {
        battery.percent <= 15 ? .red : battery.percent <= 35 ? .orange : .green
    }
    private var symbol: String {
        if battery.charging { return "battery.100.bolt" }
        switch battery.percent {
        case ..<13: return "battery.0"
        case ..<60: return "battery.25"
        default: return "battery.100"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(color)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.13)))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(battery.percent)%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Text(battery.charging ? "Charging" : onAC ? "On power adapter" : "On battery")
                        .font(.system(size: 12)).foregroundColor(.secondary)
                }
                Bar(fraction: Double(battery.percent) / 100, color: color)
            }
        }
    }
}
