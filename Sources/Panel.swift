// The panel that opens from the menu bar: one compact main page, with automatic rules and settings a click deeper.

import SwiftUI

struct PanelView: View {
    enum Page { case main, automatic, settings }

    @ObservedObject var model: CaffeineModel
    @State private var page: Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: CaffeineModel, page: Page = .main) {
        self.model = model
        _page = State(initialValue: page)
    }

    var body: some View {
        Group {
            switch page {
            case .main: MainPage(model: model, open: go).transition(slide(from: -1))
            case .automatic: AutomaticPage(model: model, back: { go(.main) }).transition(slide(from: 1))
            case .settings: SettingsPage(model: model, back: { go(.main) }).transition(slide(from: 1))
            }
        }
        .padding(14)
        .frame(width: 300)
        .tint(model.theme.accent)
        .environment(\.theme, model.theme)
    }

    private func go(_ next: Page) {
        withAnimation(.easeOut(duration: 0.2)) { page = next }
    }

    /// Deeper pages come from the right and leave to the right.
    private func slide(from side: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(x: side * 28))
    }
}

// MARK: - Main page

private struct MainPage: View {
    @ObservedObject var model: CaffeineModel
    let open: (PanelView.Page) -> Void

    var body: some View {
        VStack(spacing: 10) {
            AskBar(model: model)
            Hero(model: model)
            if let notice = model.notice { NoticeBar(notice: notice, model: model) }
            DurationBar(model: model)
            tiles
            automaticRow
            footer
        }
        .animation(.easeOut(duration: 0.2), value: model.notice)
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            if model.hasLid {
                Tile(symbol: "laptopcomputer", title: "Lid closed", isOn: $model.lidMode)
                    .help("Keep your Mac awake when you close the lid. Don't put it in a bag while it's on.")
            }
            Tile(symbol: "display", title: "Screen on", isOn: $model.keepScreenOn)
                .help("Keep the screen on too. Turn off to let the screen sleep while your Mac keeps working.")
            Tile(symbol: "battery.75", title: "On battery", isOn: $model.allowOnBattery)
                .help("Stay awake without the charger, down to the battery limit in Settings.")
        }
    }

    private var automaticRow: some View {
        Button { open(.automatic) } label: {
            HStack(spacing: 10) {
                Symbol("wand.and.stars")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Automatic").font(.system(size: 12.5, weight: .medium))
                    Text(model.automaticSummary).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            }
            .padding(9)
            .surface()
        }
        .buttonStyle(.press)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if let battery = model.battery {
                Image(systemName: battery.symbol).font(.system(size: 12))
                Text("\(battery.percent)%").font(.system(size: 11)).monospacedDigit()
            }
            Spacer()
            if !Edition.isStore {
                FooterButton(symbol: "moon", label: "Turn the screen off now") { Machine.screenOff() }
            }
            FooterButton(symbol: "gearshape", label: "Settings") { open(.settings) }
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.press)
                .font(.system(size: 11.5))
                .padding(.leading, 6)
        }
        .foregroundColor(.secondary)
        .padding(.horizontal, 2)
    }
}

/// The cup, the time left and the switch.
private struct Hero: View {
    @ObservedObject var model: CaffeineModel
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
            HStack(spacing: 10) {
                Button(action: model.toggle) {
                    CupView(level: model.level(at: timeline.date), warmth: model.status.isAwake ? 1 : 0,
                            moving: model.panelVisible && model.status.isAwake && !reduceMotion, theme: theme)
                        .frame(width: 82, height: 82)
                        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85),
                                   value: model.level(at: timeline.date))
                        .animation(.easeOut(duration: 0.4), value: model.status.isAwake)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityHidden(true)       // the switch does the same

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(headline(at: timeline.date))
                            .font(.system(size: 25, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .transaction { $0.animation = nil }      // swap words, never ghost one over another
                        Spacer(minLength: 4)
                        Toggle("Keep awake", isOn: Binding(get: { model.status != .off }, set: { _ in model.toggle() }))
                            .toggleStyle(DrinkSwitch(width: 40))
                            .labelsHidden()
                    }
                    Text(model.detail)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .transaction { $0.animation = nil }
                    if hasTimer {
                        HStack(spacing: 5) {
                            ForEach([15, 60], id: \.self) { minutes in
                                Button(minutes == 60 ? "+1h" : "+\(minutes)m") { model.extend(minutes: minutes) }
                                    .buttonStyle(.press)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundColor(theme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(theme.accent.opacity(0.14)))
                            }
                        }
                        .padding(.top, 3)
                        .transition(.opacity)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [theme.accent.opacity(model.status.isAwake ? 0.20 : 0.06),
                                              theme.accent.opacity(model.status.isAwake ? 0.07 : 0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .animation(.easeOut(duration: 0.25), value: model.status)
    }

    private var hasTimer: Bool { model.userOn && model.endDate != nil && model.status.isAwake }

    private func headline(at now: Date) -> String {
        guard hasTimer, let end = model.endDate else { return model.title }
        return clockString(end.timeIntervalSince(now))
    }
}

/// Where you say what you want, or ask why. Without Apple Intelligence it still takes times.
private struct AskBar: View {
    @ObservedObject var model: CaffeineModel
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: model.hasIntelligence ? "sparkles" : "pencil")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.accent)
                    .accessibilityHidden(true)
                TextField("What you need", text: $model.asking,
                          prompt: Text(model.hasIntelligence ? "Tell \(appName) what you need" : "45, 5pm or “till 6, lid closed”").foregroundColor(.secondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onSubmit(submit)
                    .onChange(of: model.asking) { _ in
                        problem = nil
                        model.cancelPlan()
                    }
                if model.thinking {
                    ProgressView().controlSize(.small)
                } else if !model.asking.isEmpty, model.plan == nil, model.reply == nil {
                    Button(action: submit) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 16)) }
                        .buttonStyle(.press)
                        .foregroundColor(theme.accent)
                        .accessibilityLabel("Go")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .surface()
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(theme.accent.opacity(focused ? 0.7 : 0.3)))

            if let plan = model.plan {
                PlanCard(plan: plan, cancel: model.cancelPlan, start: startPlan).transition(.opacity)
            } else if let reply = model.reply {
                ReplyCard(text: reply) { model.asking = ""; model.cancelPlan() }.transition(.opacity)
            } else if let problem = problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            } else if model.hasIntelligence, model.asking.isEmpty {
                Text(Edition.isStore ? "“till 6, screen off” or “how long is left?”" : "“until my build ends, 6pm at the latest”")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 2)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.plan)
        .animation(.easeOut(duration: 0.18), value: model.reply)
    }

    private func startPlan() {
        Task {
            problem = await model.startPlan()
            if problem == nil { model.asking = "" }
        }
    }

    private func submit() {
        if model.plan != nil { startPlan(); return }        // Return a second time says yes
        problem = nil
        let asked = model.asking
        Task {
            let answer = await model.submit(asked)
            guard model.asking == asked else { return }       // they kept typing, so this answer is stale
            problem = answer
            if problem == nil, model.plan == nil, model.reply == nil { model.asking = "" }
        }
    }
}

private struct DurationBar: View {
    @ObservedObject var model: CaffeineModel
    @Namespace private var selection
    @Environment(\.theme) private var theme

    private let presets: [(title: String, minutes: Int)] =
        [("15m", 15), ("30m", 30), ("1h", 60), ("2h", 120), ("4h", 240), ("8h", 480), ("∞", 0)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(presets, id: \.minutes) { preset in
                segment(preset.title, selected: model.userOn && model.preset == preset.minutes) { model.turnOn(minutes: preset.minutes) }
                    .accessibilityLabel(preset.minutes == 0 ? "Keep awake with no end" : "Keep awake for \(preset.title)")
            }
        }
        .padding(3)
        .surface()
        .animation(.spring(response: 0.3, dampingFraction: 1), value: model.preset)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: model.userOn)
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium, design: .rounded))
                .foregroundColor(selected ? theme.onAccent : .primary)
                .frame(maxWidth: .infinity, minHeight: 25)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.accent)
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The answer to a question.
private struct ReplyCard: View {
    let text: String
    let done: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
            Button(action: done) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.press)
                .foregroundColor(.secondary)
                .accessibilityLabel("Done")
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.accent.opacity(0.13)))
    }
}

/// What Caffeine understood, for a yes or a no before anything happens.
private struct PlanCard: View {
    let plan: Plan
    let cancel: () -> Void
    let start: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(plan.lines(), id: \.text) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Symbol(line.symbol)
                    Text(line.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .center, spacing: 6) {
                if plan.changesSettings {
                    Text("Switches stay as this sets them").font(.system(size: 11)).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel)
                Button("Start", action: start).keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.accent.opacity(0.13)))
    }
}

// MARK: - Automatic page

private struct AutomaticPage: View {
    @ObservedObject var model: CaffeineModel
    let back: () -> Void
    @State private var process = ""
    @State private var problem: String?
    @State private var windowProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Automatic", back: back)
            Text("Turn on by itself while any of these is true.")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Symbol("square.grid.2x2")
                    Text("An app is open").font(.system(size: 12.5))
                    Spacer()
                    addAppMenu
                }
                let apps = model.watchedAppEntries()
                ForEach(apps) { app in
                    AppRow(app: app) { model.removeApp(app.id) }
                }
            }
            .padding(9)
            .surface()

            if !Edition.isStore { processCard }
            if model.hasIntelligence { intelligenceCard }

            VStack(spacing: 9) {
                SwitchRow("powerplug", "The charger is connected", $model.autoOnCharger)
                SwitchRow("display.2", "A display is connected", $model.autoOnDisplay)
                SwitchRow("cpu", "Your Mac is busy", $model.autoWhenBusy)
                    .help("On after 30 seconds of real work, such as a build, a render or a coding agent. Off after 3 quiet minutes.")
            }
            .padding(9)
            .surface()
        }
    }

    private var processCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Symbol("terminal")
                if let watched = model.watchedProcess ?? model.watchedJob?.job.name {
                    Text(model.watchedJob?.job.isApp == true ? "Until \(watched) goes quiet" : "Until “\(watched)” ends")
                        .font(.system(size: 12.5)).lineLimit(1)
                    Spacer()
                    Button("Stop", action: model.stopWatchingProcess).controlSize(.small)
                } else {
                    TextField("Until a process ends", text: $process)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(watch)
                    Button("Watch", action: watch).controlSize(.small)
                }
            }
            if let problem = problem {
                Text(problem).font(.system(size: 11)).foregroundColor(.red)
            } else if model.watchedProcess == nil, model.watchedJob == nil {
                Text("A name like nmap or train.py, or a PID").font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .padding(9)
        .surface()
    }

    private var intelligenceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Symbol("eye")
                if let window = model.watchedWindow {
                    Text("Until “\(window)” looks finished").font(.system(size: 12.5)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Stop", action: model.stopWatchingWindow).controlSize(.small)
                } else {
                    Text("Until a window looks finished").font(.system(size: 12.5)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Choose…") { Task { windowProblem = await model.watchWindow() } }.controlSize(.small)
                }
            }
            if let problem = windowProblem {
                Text(problem).font(.system(size: 11)).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
            } else if model.watchedWindow != nil {
                Text(model.windowNews).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !Edition.isStore {
                SwitchRow("sparkles", "Offer to wait for long jobs", $model.spotJobs)
                    .help("When a build, export or script keeps your Mac busy, \(appName) asks if it should stay awake until it finishes.")
            }
            Text("Apple Intelligence, on this Mac. Nothing is sent anywhere.")
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
        .padding(9)
        .surface()
    }

    private var addAppMenu: some View {
        Menu {
            let choices = model.runningAppChoices()
            if choices.isEmpty { Text("No other apps are open") }
            ForEach(choices) { app in
                Button { model.addApp(app.id) } label: {
                    if let icon = app.icon {
                        Label { Text(app.name) } icon: { Image(nsImage: icon) }
                    } else {
                        Text(app.name)
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Add an app")
    }

    private func watch() {
        Task {
            problem = await model.watchProcess(process)
            if problem == nil { process = "" }
        }
    }
}

private struct AppRow: View {
    let app: AppEntry
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = app.icon { Image(nsImage: icon).resizable() } else { Image(systemName: "app.dashed") }
            }
            .frame(width: 18, height: 18)
            .frame(width: 24)
            Text(app.name).font(.system(size: 12)).lineLimit(1)
            if app.running { Text("Open").font(.system(size: 11)).foregroundColor(.secondary) }
            Spacer()
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.press)
                .foregroundColor(.secondary)
                .accessibilityLabel("Remove \(app.name)")
        }
    }
}

// MARK: - Settings page

private struct SettingsPage: View {
    @ObservedObject var model: CaffeineModel
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Settings", back: back)

            VStack(spacing: 10) {
                HStack {
                    Text("Drink").font(.system(size: 12.5))
                    Spacer()
                    ForEach(Theme.allCases) { ThemeSwatch(theme: $0, selection: $model.theme) }
                }
                HStack {
                    Text("Menu bar icon").font(.system(size: 12.5))
                    Spacer()
                    Picker("Menu bar icon", selection: $model.iconStyle) {
                        ForEach(IconStyle.allCases) { style in
                            if style == .cup {
                                Image(nsImage: MenuCup.image(level: 0.6, steam: true, tint: nil)).tag(style)
                            } else {
                                Image(systemName: style.symbol).tag(style)
                            }
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 136)
                }
                SwitchRow(nil, "Color the icon when awake", $model.colorIcon)
                SwitchRow(nil, "Time left in the menu bar", $model.showCountdown)
            }
            .padding(10)
            .surface()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Pause on battery at").font(.system(size: 12.5))
                    Spacer()
                    Picker("Pause on battery at", selection: $model.batteryCutoff) {
                        Text("Never").tag(0)
                        // A sentence can set any number, so make sure it's in the list.
                        ForEach(Set([10, 20, 30, 50, model.batteryCutoff]).subtracting([0]).sorted(), id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 82)
                }
                if model.hasLid {
                    SwitchRow(nil, "Extra lid protection",
                              Binding(get: { model.lidGuard }, set: { model.setLidGuard($0) }))
                    Text("Use this if your Mac still sleeps with the lid closed. Asks for your password once each time Caffeine starts.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !Edition.isStore {
                    SwitchRow(nil, "Sleep the Mac when finished", $model.sleepWhenDone)
                        .help("When a timer or process ends, if nobody has touched the Mac for a minute.")
                }
            }
            .padding(10)
            .surface()

            VStack(spacing: 10) {
                SwitchRow(nil, "Click the icon to turn on or off", $model.clickToToggle)
                SwitchRow(nil, "Notifications", $model.notificationsOn)
                if #available(macOS 13.0, *) {
                    SwitchRow(nil, "Open at login", Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                }
            }
            .padding(10)
            .surface()

            HStack {
                Text("⌃⌥⌘C turns \(appName) on or off")
                Spacer()
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { Text("v\(version)") }
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .padding(.horizontal, 2)
        }
    }
}

private struct ThemeSwatch: View {
    let theme: Theme
    @Binding var selection: Theme

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { selection = theme } } label: {
            Circle()
                .fill(LinearGradient(colors: [theme.drink.top, theme.drink.bottom], startPoint: .top, endPoint: .bottom))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().stroke(selection == theme ? theme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.press)
        .help(theme.name)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selection == theme ? .isSelected : [])
    }
}

// MARK: - Pieces

private struct NoticeBar: View {
    let notice: Notice
    let model: CaffeineModel
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: notice.symbol).foregroundColor(notice.isWarning ? .orange : theme.accent)
            Text(notice.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action = notice.action {
                Button(action.title) { model.perform(action) }.controlSize(.small)
            }
            Button(action: model.dismissNotice) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.press)
                .foregroundColor(.secondary)
                .accessibilityLabel("Dismiss")
        }
        .font(.system(size: 11.5))
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill((notice.isWarning ? Color.orange : theme.accent).opacity(0.13)))
        .transition(.opacity)
    }
}

private struct Tile: View {
    let symbol: String
    let title: String
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Button { isOn.toggle() } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(isOn ? theme.accent : .secondary)
                    .frame(height: 17)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    Text(isOn ? "On" : "Off").font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isOn ? theme.accent.opacity(0.15) : Color.primary.opacity(0.055)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOn.toggle() }
    }
}

private struct PageHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        Button(action: back) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .keyboardShortcut(.leftArrow, modifiers: .command)
        .accessibilityLabel("Back from \(title)")
    }
}

private struct SwitchRow: View {
    let symbol: String?
    let title: String
    @Binding var isOn: Bool

    init(_ symbol: String?, _ title: String, _ isOn: Binding<Bool>) {
        self.symbol = symbol
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 10) {
            if let symbol = symbol { Symbol(symbol) }
            Text(title).font(.system(size: 12.5)).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 6)
            Toggle(title, isOn: $isOn).toggleStyle(DrinkSwitch(width: 32)).labelsHidden()
        }
    }
}

private struct Symbol: View {
    let name: String
    @Environment(\.theme) private var theme
    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(theme.accent)
            .frame(width: 24)
    }
}

private struct FooterButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 26, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A switch in the drink's colour. The system one turns grey whenever the panel isn't the key window.
private struct DrinkSwitch: ToggleStyle {
    let width: CGFloat
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let height = (width * 0.58).rounded()
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? theme.accent : Color.primary.opacity(0.18))
                .frame(width: width, height: height)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? theme.onAccent : .white)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                        .padding(2.5)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.9), value: configuration.isOn)
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.press)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Every custom button dips slightly the moment it's pressed.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

private extension View {
    func surface() -> some View {
        background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.055)))
            .contentShape(Rectangle())
    }
}

private extension Battery {
    var symbol: String {
        if charging { return "battery.100.bolt" }
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.matcha }

private extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
