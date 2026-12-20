<p align="center">
  <img src="assets/banner.png" alt="Caffeine — keep your Mac awake" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Iamishfaq07/caffeine-mac/actions/workflows/build.yml"><img src="https://github.com/Iamishfaq07/caffeine-mac/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="https://github.com/Iamishfaq07/caffeine-mac/releases/latest"><img src="https://img.shields.io/github/v/release/Iamishfaq07/caffeine-mac?color=DB8C3D&label=download" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-12%2B-1d1d1f?logo=apple&logoColor=white" alt="macOS 12+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3a8f5c" alt="MIT License"></a>
</p>

<p align="center">
  <b>Caffeine</b> is a tiny, native menu bar app that stops your Mac from sleeping —<br>
  on battery, with the lid closed, for a set time, while an app is open, or until a long-running process finishes.
</p>

<p align="center">
  <img src="assets/demo.gif" alt="Caffeine demo: turning it on, picking 1 hour, enabling lid-closed mode and waiting for nmap" width="460">
</p>

---

## ✨ Features

| | |
|---|---|
| ☕ **One click** | Left-click the cup to toggle. Right-click for the panel. Or press **⌃⌥⌘C** from anywhere. |
| ⏱️ **Timers** | 15m, 30m, 1h, 2h, 4h, 8h, ∞ — or type your own: `45`, `1.5h`, `17:30`. Live countdown in the panel and the menu bar. |
| 🔋 **Works on battery** | Keep awake unplugged, with a **low-battery cutoff** (10–50%) so it never drains you to zero. |
| 💻 **Lid closed** | Keep running with the lid shut — no external display needed. Normal sleep is restored when you turn it off or quit. |
| 🔌 **Charger trigger** | Turn on automatically whenever the power adapter is connected. |
| 🧩 **App trigger** | Stay awake while chosen apps are open (Xcode, OBS, Burp Suite, a VM…). |
| 🖥️ **Process trigger** | Stay awake **until a process finishes** — `nmap`, `ffuf`, `python train.py`, or any PID. You get a notification when it ends. |
| 🌗 **Looks native** | SwiftUI panel with light and dark mode, four menu bar icon styles and an optional coloured icon. |
| 🔒 **Private** | No network access, no analytics, no accounts. ~1 file of Swift you can read in ten minutes. |

<p align="center">
  <img src="assets/light-dark.png" alt="The Caffeine panel in light and dark mode" width="640">
  <br><sub>The panel in light and dark mode</sub>
</p>

## 📦 Install

### Download

1. Grab `Caffeine-vX.Y.Z.zip` from the [latest release](https://github.com/Iamishfaq07/caffeine-mac/releases/latest).
2. Unzip it and drag **Caffeine.app** into **Applications**.
3. The first time, **right-click → Open** (the app isn't notarized by Apple, so a normal double-click is blocked once).
   If macOS still refuses, run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Caffeine.app
   ```

### Build from source

You only need Apple's free Command Line Tools (`xcode-select --install`) — no Xcode project.

```bash
git clone https://github.com/Iamishfaq07/caffeine-mac.git
cd caffeine-mac
bash build.sh                       # or: UNIVERSAL=1 bash build.sh
cp -R Caffeine.app /Applications/ && open /Applications/Caffeine.app
```

## 🕹️ Usage

| Action | How |
|---|---|
| Toggle on / off | Left-click the menu bar icon, or **⌃⌥⌘C** |
| Open the panel | Right-click (or ⌥-click) the icon |
| Timer | Pick a chip, or **Custom** and type `45`, `2h`, `17:30` |
| Watch an app | **Automatically → +** and pick a running app |
| Wait for a process | Type its name or PID and press **Watch** |
| Settings | Gear icon at the bottom of the panel |

Prefer the old behaviour where a click opens the panel? Turn off **Settings → Click icon to toggle**.

## ⚙️ How it works

| Feature | Under the hood |
|---|---|
| Keep awake | [`IOPMAssertionCreateWithName`](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname) with `PreventUserIdleSystemSleep` (and `PreventUserIdleDisplaySleep` when *Keep screen on* is set) — the same mechanism as `caffeinate`. |
| Lid closed | `pmset -a disablesleep 1`, run through the standard macOS administrator prompt. It is set back to `0` when Caffeine turns off or quits. |
| Charger / battery | `IOPSNotificationCreateRunLoopSource` and `IOPSCopyPowerSourcesInfo` — no polling of `pmset`. |
| Apps | `NSWorkspace` launch / quit notifications. |
| Processes | `pgrep -f` (or `kill(pid, 0)` for PIDs), checked every 5 seconds. |
| Hotkey | Carbon `RegisterEventHotKey` — no Accessibility permission needed. |

## 🔐 Permissions & safety

- **Admin password** — only for *Keep awake with lid closed*, because macOS requires it for `pmset`. Caffeine never stores it.
- **Notifications** — optional, asked once on first launch.
- If Caffeine ever crashes while lid-closed mode is on, the panel shows a **Restore** button (or run `sudo pmset -a disablesleep 0`).
- ⚠️ Don't put your Mac in a bag while it's awake with the lid closed — it can overheat.

## ❓ FAQ

<details>
<summary><b>Why does lid-closed mode ask for my password every time?</b></summary>

`pmset disablesleep` is a system-wide setting that needs administrator rights. Caffeine asks through the standard macOS prompt each time rather than installing a privileged helper, which keeps the app small and easy to audit.
</details>

<details>
<summary><b>Does it work on Intel Macs?</b></summary>

Yes. Releases are universal (Apple silicon + Intel). Building from source with `bash build.sh` targets the Mac you're on; use `UNIVERSAL=1` for both.
</details>

<details>
<summary><b>How is this different from <code>caffeinate</code> in Terminal?</b></summary>

It uses the same power assertions, plus lid-closed mode, a low-battery cutoff, app/process/charger triggers and a menu bar UI — and it cleans up after itself when you quit.
</details>

## 🛠️ Project layout

```
Sources/Caffeine.swift     the whole app (AppKit status item + SwiftUI panel)
Resources/Info.plist       bundle settings (menu-bar-only, macOS 12+)
Resources/AppIcon.icns     app icon
build.sh                   builds and ad-hoc signs Caffeine.app
.github/workflows/         CI build on every push, release on every v* tag
```

## 🤝 Contributing

Issues and pull requests are welcome — bug reports with your macOS version and Mac model help a lot. See [CONTRIBUTING.md](CONTRIBUTING.md).

## 📄 License

[MIT](LICENSE) © 2026 [Ishfaq Ahmad Bhat](https://github.com/Iamishfaq07)
