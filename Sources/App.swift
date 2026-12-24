// Caffeine: a small menu bar app that keeps your Mac awake.
// Build with: bash build.sh   (needs only the Xcode Command Line Tools)

import AppKit
import Carbon.HIToolbox
import SwiftUI
import UserNotifications

@main
struct CaffeineMain {
    @MainActor
    static func main() {
        #if !STORE
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == Lid.sitterArgument, let pid = pid_t(arguments[2]) {
            Lid.sitUntilExit(of: pid)
        }
        #endif

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)      // menu bar only, no Dock icon
        app.run()
    }
}

private let hotKeyPressed = Notification.Name("CaffeineHotKeyPressed")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private let model = CaffeineModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private var quitSignal: DispatchSourceSignal?
    private var pour: Timer?
    private var shownLevel: CGFloat = 0
    private var drawnLook = ""
    private var started = false
    private var earlyLinks: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }

        let panel = NSHostingController(rootView: PanelView(model: model))
        if #available(macOS 13.0, *) { panel.sizingOptions = .preferredContentSize }
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.delegate = self

        model.onChange = { [weak self] in self?.updateIcon() }
        registerHotKey()

        // `kill` and logout scripts send SIGTERM, which would otherwise skip shutdown().
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        quitSignal = source

        UNUserNotificationCenter.current().delegate = self
        let stay = UNNotificationAction(identifier: CaffeineModel.jobCategory, title: Notice.Action.waitForJob.title)
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: CaffeineModel.jobCategory, actions: [stay], intentIdentifiers: []),
        ])
        if !Edition.isStore { quitOtherCopies() }
        model.start()
        started = true
        open(earlyLinks)
        earlyLinks = []
    }

    func applicationWillTerminate(_ notification: Notification) { model.shutdown() }

    func application(_ application: NSApplication, open urls: [URL]) {
        // A link that launches Caffeine arrives before applicationDidFinishLaunching.
        if started { open(urls) } else { earlyLinks += urls }
    }

    private func open(_ links: [URL]) {
        for link in links {
            if let command = Command(url: link) {
                model.perform(command)
            } else {
                model.notify("\(appName) doesn't understand \(link.absoluteString.prefix(80))")
            }
        }
    }

    /// Without this, macOS hides our notifications while Caffeine is the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let accepted = response.actionIdentifier == CaffeineModel.jobCategory
        Task { @MainActor in if accepted { self.model.perform(.waitForJob) } }
        completionHandler()
    }

    // MARK: Panel

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let modified = !(event?.modifierFlags.intersection([.control, .option]).isEmpty ?? true)
        if model.clickToToggle, event?.type != .rightMouseUp, !modified {
            model.toggle()
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            model.panelOpened()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        model.panelVisible = false
        // Give the keyboard back to the app the user came from.
        DispatchQueue.main.async { [popover] in
            if NSApp.isActive, !popover.isShown { NSApp.hide(nil) }
        }
    }

    // MARK: Menu bar icon

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        button.appearsDisabled = model.status.isPaused
        button.toolTip = "\(appName): \(model.title). \(model.detail)"
            + (model.clickToToggle ? "\nClick to turn \(model.status == .off ? "on" : "off"), right-click for the panel" : "")
        button.setAccessibilityLabel("\(appName), \(model.title). \(model.detail)")

        if model.showCountdown, model.status.isAwake, model.userOn, let end = model.endDate {
            button.title = " " + shortRemaining(end.timeIntervalSinceNow)
        } else {
            button.title = ""
        }

        let target = CGFloat(model.level(at: Date()))
        if model.iconStyle == .cup, abs(target - shownLevel) > 0.2,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pourIcon(to: target)
        } else if pour == nil {
            shownLevel = target
            drawIcon()
        }
    }

    /// Fills or empties the cup over a third of a second instead of jumping.
    private func pourIcon(to target: CGFloat) {
        pour?.invalidate()
        let from = shownLevel
        let began = Date()
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self = self else { timer.invalidate(); return }
                let t = min(1, Date().timeIntervalSince(began) / 0.35)
                self.shownLevel = from + (target - from) * CGFloat(1 - pow(1 - t, 3))
                if t >= 1 { timer.invalidate(); self.pour = nil }
                self.drawIcon()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pour = timer
    }

    private func drawIcon() {
        let on = model.status.isAwake
        let look = "\(model.iconStyle) \(model.theme) \(model.colorIcon) \(on) \(Int(shownLevel * 60))"
        guard look != drawnLook else { return }
        drawnLook = look
        let tint = on && model.colorIcon ? model.theme.accentNS : nil
        if model.iconStyle == .cup {
            statusItem.button?.image = MenuCup.image(level: shownLevel, steam: on, tint: tint)
            return
        }
        let name = model.iconStyle.symbol + (on ? ".fill" : "")
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: appName)
        if let tint = tint, let colored = symbol?.withSymbolConfiguration(.init(paletteColors: [tint])) {
            colored.isTemplate = false
            statusItem.button?.image = colored
        } else {
            symbol?.isTemplate = true
            statusItem.button?.image = symbol
        }
    }

    // MARK: ⌃⌥⌘C from anywhere

    private func registerHotKey() {
        NotificationCenter.default.addObserver(self, selector: #selector(toggleFromKeyboard), name: hotKeyPressed, object: nil)
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            NotificationCenter.default.post(name: hotKeyPressed, object: nil)
            return noErr
        }, 1, &pressed, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(cmdKey | optionKey | controlKey),
                            EventHotKeyID(signature: 0x4341_4646, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    @objc private func toggleFromKeyboard() {
        model.toggle()
        model.notify("\(model.title). \(model.detail).")
    }
}
