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
        .frame(width: 320)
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
            AskBar(model: model).arriving(0, model.panelVisible)
            Hero(model: model).arriving(1, model.panelVisible)
            if let notice = model.notice { NoticeBar(notice: notice, model: model) }
            DurationBar(model: model).arriving(2, model.panelVisible)
            tiles.arriving(3, model.panelVisible)
            automaticRow.arriving(4, model.panelVisible)
            footer.arriving(5, model.panelVisible)
        }
        .animation(.easeOut(duration: 0.2), value: model.notice)
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            if model.hasLid {
                Tile(kind: .lid, title: "Lid closed", isOn: $model.lidMode)
                    .help("Keep your Mac awake when you close the lid. Don't put it in a bag while it's on.")
            }
            Tile(kind: .screen, title: "Screen on", isOn: $model.keepScreenOn)
                .help("Keep the screen on too. Turn off to let the screen sleep while your Mac keeps working.")
            Tile(kind: .battery(Double(model.battery?.percent ?? 100) / 100), title: "On battery", isOn: $model.allowOnBattery)
                .help("Stay awake without the charger, down to the battery limit in Settings.")
        }
    }

    private var automaticRow: some View {
        Button { open(.automatic) } label: {
            HStack(spacing: 10) {
                Symbol("wand.and.stars", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Automatic").font(.system(size: 13, weight: .medium))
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
    @State private var pour = 0.0
    @State private var served = 99        // cups on the tray so far, while they arrive
    @State private var serving = 0
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
            VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button(action: model.toggle) {
                    CupView(level: model.level(at: timeline.date), warmth: model.status.isAwake ? 1 : 0, pour: pour,
                            moving: model.panelVisible && model.status.isAwake && !reduceMotion, theme: theme, coffee: model.round?.coffee)
                        .frame(width: 104, height: 104)
                        .animation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.8),
                                   value: model.level(at: timeline.date))
                        .animation(.easeOut(duration: 0.6), value: model.status.isAwake)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityHidden(true)       // the switch does the same

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center) {
                        Text(headline(at: timeline.date))
                            .font(.system(size: headline(at: timeline.date).count > 5 ? 23 : 30, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .fixedSize()
                            .rollingDigits(hasTimer && !reduceMotion, headline(at: timeline.date))
                        Spacer(minLength: 4)
                        Toggle("Keep awake", isOn: Binding(get: { model.status != .off }, set: { _ in model.toggle() }))
                            .toggleStyle(DrinkSwitch(width: 42))
                            .labelsHidden()
                    }
                    Text(model.detail)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .transaction { $0.animation = nil }
                    if hasTimer {
                        HStack(spacing: 6) {
                            ForEach([15, 60], id: \.self) { minutes in
                                Button(minutes == 60 ? "+1h" : "+\(minutes)m") { model.extend(minutes: minutes) }.buttonStyle(ChipStyle())
                            }
                        }
                        .padding(.top, 5)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                    }
                }
            }
            if let round = model.round {
                CoffeeTray(round: round, level: model.level(at: timeline.date), served: served)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 8)
        .padding(.trailing, 13)
        .background(backdrop)
        .animation(.easeOut(duration: 0.35), value: model.status)
        .animation(.easeOut(duration: 0.35), value: model.round)
        .onChange(of: model.status.isAwake) { awake in if awake, model.round == nil { serve(cups: 0) } }
        .onChange(of: model.round) { round in if let round = round { serve(cups: Int(round.cups.rounded(.up))) } }
    }

    /// Pours for as long as the cups take to arrive.
    private func serve(cups: Int) {
        guard !reduceMotion, model.panelVisible, model.status.isAwake else { served = 99; return }
        served = 0
        serving += 1
        let mine = serving
        withAnimation(.easeOut(duration: 0.12)) { pour = 1 }
        withAnimation(.easeIn(duration: 0.3).delay(0.6 + 0.2 * Double(min(cups, CoffeeTray.room)))) { pour = 0 }
        for cup in 1...max(1, min(cups, CoffeeTray.room)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + 0.2 * Double(cup)) {
                guard mine == serving else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { served = cup == min(cups, CoffeeTray.room) ? 99 : cup }
            }
        }
    }

    /// Lit from the cup while the Mac is awake.
    private var backdrop: some View {
        let awake = model.status.isAwake
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [theme.accent.opacity(awake ? 0.20 : 0.07), theme.accent.opacity(awake ? 0.06 : 0.03)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.fill(RadialGradient(colors: [theme.drink.top.opacity(awake ? 0.30 : 0), .clear],
                                               center: UnitPoint(x: 0.19, y: 0.55), startRadius: 0, endRadius: 130)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.14 : 0.7), theme.accent.opacity(awake ? 0.16 : 0.06)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }

    private var hasTimer: Bool { model.userOn && model.endDate != nil && model.status.isAwake }

    private func headline(at now: Date) -> String {
        guard hasTimer, let end = model.endDate else { return model.title }
        return clockString(end.timeIntervalSince(now))
    }
}

/// What the timer poured, emptying cup by cup as the caffeine wears off.
private struct CoffeeTray: View {
    let round: Round
    let level: Double
    let served: Int
    static let room = 5
    @Environment(\.theme) private var theme

    var body: some View {
        let cups = Int(round.cups.rounded(.up)), left = round.milligrams(left: level)
        HStack(spacing: 6) {
            HStack(spacing: -5) {
                ForEach(0..<(cups > Self.room ? 1 : cups), id: \.self) { cup in
                    CupView(level: round.fill(ofCup: cup, left: level), warmth: 0, moving: false, theme: theme, coffee: round.coffee, bold: 1.5)
                        .frame(width: 24, height: 24)
                        .offset(y: -4)
                        .scaleEffect(cup < served ? 1 : 0.3, anchor: .bottom)
                        .opacity(cup < served ? 1 : 0)
                }
            }
            Text(round.name).font(.system(size: 12, weight: .semibold, design: .rounded)).fixedSize()
            Spacer(minLength: 0)
            Text("\(left) mg left")
                .font(.system(size: 11)).monospacedDigit().foregroundColor(.secondary)
        }
        .lineLimit(1)
        .padding(.leading, 5)
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(round.name), \(left) of \(round.milligrams) milligrams of caffeine left")
    }
}

/// Where you say what you want, or ask why. Without Apple Intelligence it still takes times.
private struct AskBar: View {
    @ObservedObject var model: CaffeineModel
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                if model.hasIntelligence {
                    Spark(busy: model.thinking && !reduceMotion, theme: theme).frame(width: 18, height: 18)
                } else {
                    Image(systemName: "pencil").font(.system(size: 14, weight: .medium)).foregroundColor(theme.accent).accessibilityHidden(true)
                }
                TextField("What you need", text: $model.asking,
                          prompt: Text(model.hasIntelligence ? "Ask or tell \(appName) anything" : "45, 5pm or “till 6, lid closed”").foregroundColor(.secondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .focused($focused)
                    .onSubmit(submit)
                    .onChange(of: model.asking) { _ in
                        problem = nil
                        model.cancelPlan()
                    }
                if model.thinking, reduceMotion {
                    Text("Thinking").font(.system(size: 11)).foregroundColor(.secondary).transition(.opacity)
                } else if !model.thinking, !model.asking.isEmpty, model.plan == nil, model.reply == nil {
                    Button(action: submit) {
                        Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold)).foregroundColor(theme.onAccent)
                            .frame(width: 22, height: 22).background(Circle().fill(theme.accent))
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Go")
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .padding(.leading, 11)
            .padding(.trailing, 8)
            .frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.055)))
            .overlay(edge)

            if let plan = model.plan {
                PlanCard(plan: plan, cancel: model.cancelPlan, start: startPlan).transition(card)
            } else if let reply = model.reply {
                ReplyCard(text: reply) { model.asking = ""; model.cancelPlan() }.id(reply).transition(card)
            } else if let problem = problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11.5))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .transition(card)
            } else if model.asking.isEmpty {
                HStack(spacing: 6) {
                    ForEach(ideas, id: \.label) { idea in
                        Button(idea.label) { model.asking = idea.says; DispatchQueue.main.async(execute: submit) }.buttonStyle(ChipStyle())
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: model.plan)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: model.reply)
        .animation(.easeOut(duration: 0.15), value: model.asking.isEmpty)
        .animation(.easeOut(duration: 0.15), value: model.thinking)
    }

    private var card: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)) }

    private var ideas: [(label: String, says: String)] {
        if Edition.isStore { return [("2 hours", "2 hours"), ("Till 6, screen off", "till 6, screen off"), ("How long is left?", "how long is left?")] }
        return [("2 hours", "2 hours"), model.hasIntelligence ? ("Until my build ends", "until my build ends") : ("Till 6pm", "until 6pm"),
                ("Did it sleep?", "did my Mac sleep last night?")]
    }

    /// The light runs around the box while the model is thinking.
    private var edge: some View {
        let running = model.thinking && !reduceMotion
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: !running)) { timeline in
            let turn = running ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360 : 0
            let calm = theme.accent.opacity(focused ? 0.65 : 0.28)
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(running
                    ? AngularGradient(colors: [theme.accent.opacity(0.15), theme.drink.top, theme.accent, theme.accent.opacity(0.15)], center: .center, angle: .degrees(turn))
                    : AngularGradient(colors: [calm, calm], center: .center), lineWidth: running ? 1.8 : 1.2)
        }
        .allowsHitTesting(false)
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
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium, design: .rounded))
                .foregroundColor(selected ? theme.onAccent : .primary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(theme.accent)
                            .shadow(color: theme.accent.opacity(0.35), radius: 5, y: 1)
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The answer, written out word by word.
private struct ReplyCard: View {
    let text: String
    let done: () -> Void
    @State private var shown = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            CupView(level: 0.7, warmth: 0, moving: false, theme: theme, bold: 1.5).frame(width: 22, height: 22).offset(y: -4)
            // The whole text sets the size, so the card doesn't grow while it's written
            Text(text).font(.system(size: 13)).opacity(0)
                .overlay(alignment: .topLeading) { Text(text.prefix(shown)).font(.system(size: 13)).textSelection(.enabled) }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
            Spacer(minLength: 0)
            CloseButton(label: "Done", action: done)
        }
        .padding(11)
        .card(theme)
        .task {
            guard !reduceMotion else { shown = text.count; return }
            let step = max(1, text.count / 36)
            while shown < text.count {
                shown = min(text.count, shown + step)
                try? await Task.sleep(nanoseconds: 16_000_000)
                if Task.isCancelled { return }
            }
        }
    }
}

/// What Caffeine understood, for a yes or a no before anything happens.
private struct PlanCard: View {
    let plan: Plan
    let cancel: () -> Void
    let start: () -> Void
    @State private var here = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(plan.lines().enumerated()), id: \.element.text) { i, line in
                HStack(alignment: .center, spacing: 9) {
                    Symbol(line.symbol)
                    Text(line.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(here ? 1 : 0)
                .offset(x: here || reduceMotion ? 0 : -8)
                .animation(.spring(response: 0.4, dampingFraction: 0.85).delay(Double(i) * 0.07), value: here)
            }
            HStack(alignment: .center, spacing: 7) {
                if plan.changesSettings {
                    Text("Switches stay as this sets them").font(.system(size: 11)).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(PillStyle(filled: false))
                Button("Start", action: start).buttonStyle(PillStyle(filled: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(11)
        .card(theme)
        .onAppear { here = true }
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
            CloseButton(label: "Remove \(app.name)", action: remove)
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
                HStack(spacing: 10) {
                    Symbol("drop")
                    Text("Color").font(.system(size: 12.5))
                    Spacer()
                    ForEach(Theme.allCases) { ThemeSwatch(theme: $0, selection: $model.theme) }
                }
                HStack(spacing: 10) {
                    Symbol("menubar.rectangle")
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
                SwitchRow("paintpalette", "Color the icon when awake", $model.colorIcon)
                SwitchRow("timer", "Time left in the menu bar", $model.showCountdown)
            }
            .padding(10)
            .surface()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Symbol("battery.25")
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
                    SwitchRow("lock.shield", "Extra lid protection",
                              Binding(get: { model.lidGuard }, set: { model.setLidGuard($0) }))
                    Text("Use this if your Mac still sleeps with the lid closed. Asks for your password once each time Caffeine starts.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !Edition.isStore {
                    SwitchRow("moon.zzz", "Sleep the Mac when finished", $model.sleepWhenDone)
                        .help("When a timer or process ends, if nobody has touched the Mac for a minute.")
                }
            }
            .padding(10)
            .surface()

            VStack(spacing: 10) {
                SwitchRow("cursorarrow.click", "Click the icon to turn on or off", $model.clickToToggle)
                SwitchRow("bell", "Notifications", $model.notificationsOn)
                if #available(macOS 13.0, *) {
                    SwitchRow("power", "Open at login", Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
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
            CloseButton(label: "Dismiss", action: model.dismissNotice)
        }
        .font(.system(size: 11.5))
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill((notice.isWarning ? Color.orange : theme.accent).opacity(0.13)))
        .transition(.opacity)
    }
}

private struct Tile: View {
    let kind: StateIcon.Kind
    let title: String
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Button { isOn.toggle() } label: {
            VStack(alignment: .leading, spacing: 7) {
                StateIcon(kind: kind, on: isOn ? 1 : 0, theme: theme)
                    .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.75), value: isOn)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    Text(isOn ? "On" : "Off").font(.system(size: 11)).foregroundColor(isOn ? theme.accent : .secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(shape.fill(isOn ? theme.accent.opacity(0.15) : Color.primary.opacity(0.055)))
            .overlay(shape.strokeBorder(theme.accent.opacity(isOn ? 0.22 : 0), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .animation(.easeOut(duration: 0.2), value: isOn)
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
    let size: CGFloat
    @Environment(\.theme) private var theme

    init(_ name: String, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    var body: some View { Badge(name: name, theme: theme, size: size) }
}

private struct CloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.07))).contentShape(Circle())
        }
        .buttonStyle(.press)
        .foregroundColor(.secondary)
        .accessibilityLabel(label)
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

/// Every custom button brightens under the pointer and dips the moment it's pressed.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Dip(pressed: configuration.isPressed) { configuration.label } }
}

private struct Dip<Label: View>: View {
    let pressed: Bool
    @ViewBuilder let label: Label
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        label
            .brightness(hovering && !pressed ? (scheme == .dark ? 0.06 : -0.03) : 0)
            .scaleEffect(pressed ? 0.96 : 1)
            .opacity(pressed ? 0.8 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// A small tinted capsule: a suggestion, or more time.
private struct ChipStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Dip(pressed: configuration.isPressed) {
            configuration.label
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundColor(theme.accent)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(theme.accent.opacity(0.15)))
        }
    }
}

private struct PillStyle: ButtonStyle {
    let filled: Bool
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Dip(pressed: configuration.isPressed) {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(filled ? theme.onAccent : .primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(Capsule().fill(filled ? theme.accent : Color.primary.opacity(0.09)))
                .contentShape(Capsule())
        }
    }
}

private extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

/// The parts of the panel settle into place one after another when it opens.
private struct Arrival: ViewModifier {
    let order: Int
    let here: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || reduceMotion ? 0 : 8)
            .animation(here ? .spring(response: 0.42, dampingFraction: 0.86).delay(Double(order) * 0.035) : nil, value: here)
    }
}

private extension View {
    func arriving(_ order: Int, _ here: Bool) -> some View { modifier(Arrival(order: order, here: here)) }

    func surface() -> some View {
        background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.055)))
            .contentShape(Rectangle())
    }

    func card(_ theme: Theme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return background(shape.fill(LinearGradient(colors: [theme.accent.opacity(0.17), theme.accent.opacity(0.09)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(theme.accent.opacity(0.18), lineWidth: 1))
    }

    /// Digits roll as time passes. Words swap at once, so one never ghosts over another.
    @ViewBuilder func rollingDigits(_ rolling: Bool, _ text: String) -> some View {
        if #available(macOS 14.0, *), rolling {
            contentTransition(.numericText(countsDown: true)).animation(.easeOut(duration: 0.3), value: text).transition(.identity)
        } else {
            transaction { $0.animation = nil }.transition(.identity)
        }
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
