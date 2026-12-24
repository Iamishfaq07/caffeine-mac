<p align="center">
  <img src="assets/banner.png" alt="Caffeine: AI that keeps your Mac awake" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Iamishfaq07/caffeine-mac/actions/workflows/build.yml"><img src="https://github.com/Iamishfaq07/caffeine-mac/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="https://github.com/Iamishfaq07/caffeine-mac/releases/latest"><img src="https://img.shields.io/github/v/release/Iamishfaq07/caffeine-mac?color=DB8C3D&label=download" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-12%2B-1d1d1f?logo=apple&logoColor=white" alt="macOS 12+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3a8f5c" alt="MIT License"></a>
</p>

<p align="center">
  <b>AI that keeps your Mac awake.</b><br>
  Tell Caffeine how long, in your own words: "until my build ends, 6pm at the latest."<br>
  A tiny, native menu bar app. Private, and all on your Mac.
</p>

<p align="center">
  <img src="assets/demo.gif" alt="The Caffeine panel: typing a sentence, checking the plan, starting it, and asking if the Mac slept last night" width="300">
</p>

---

## Features

| | |
|---|---|
| **Say what you want** | "Until my build ends, 6pm at the latest." Caffeine shows what it understood and starts when you say so. |
| **Hear how it went** | Choose a window to watch. When its work ends, Caffeine quotes the result: "BUILD FAILED, 2 errors". |
| **Ask why** | "Why is my Mac still awake?" "Did it sleep last night?" You get an answer from what your Mac recorded. |
| **Lid closed** | Keep working with the lid shut. No external display, no password. Open the lid and Caffeine tells you whether your Mac really stayed awake. |
| **Coffee by the hour** | Every hour awake is one shot. 1 hour pours a cappuccino, 2 hours 2 lattes, 8 hours 4 americanos, and they empty as the caffeine wears off. |
| **Timers** | One click for 15 minutes to 8 hours, or no end. Or type `45`, `2 hours`, `1h30m`, `17:30` or `5pm`. Add more time while it runs. |
| **Automatic** | Turn on while an app is open, until a process ends, on the charger, with a display connected, or while your Mac is busy. |
| **Safe on battery** | Pauses at the battery level you choose, and when your Mac gets too hot. |
| **Screen off, Mac on** | Turn the screen off with one click and let the work carry on. |
| **Scriptable** | `caffeine://` links for Shortcuts, Raycast, scripts and coding agents. |
| **Private** | The AI runs on your Mac. No network access, no analytics, no accounts, no dependencies. |

The AI needs macOS 26 or later on Apple silicon, with Apple Intelligence turned on. On other Macs, back to macOS 12, everything else works, and you can still type times in plain words and ask the usual questions.

<p align="center">
  <img src="assets/light-dark.png" alt="The Caffeine panel in light and dark mode" width="640">
</p>
<p align="center">
  <img src="assets/themes.png" alt="The panel in its five colors: matcha, espresso, cherry, blueberry and charcoal" width="100%">
</p>

## Install

### Download

1. **[Download Caffeine.dmg](https://github.com/Iamishfaq07/caffeine-mac/releases/latest/download/Caffeine.dmg)** and double-click it.
2. Drag **Caffeine** onto **Applications**.
3. Open Caffeine from Applications. It's signed and notarized by Apple.

To update, quit Caffeine and do the same again. Your settings stay.

### Build from source

You only need Apple's free Command Line Tools (`xcode-select --install`), not Xcode.

```bash
git clone https://github.com/Iamishfaq07/caffeine-mac.git
cd caffeine-mac
bash build.sh                       # or: UNIVERSAL=1 bash build.sh
cp -R Caffeine.app /Applications/ && open /Applications/Caffeine.app
```

## Use

| To | Do this |
|---|---|
| Turn on or off | Press **⌃⌥⌘C** anywhere, or click the menu bar icon and use the switch |
| Open the panel | Click the menu bar icon |
| Set a time | Pick one, or type it in the box at the top |
| Keep going with the lid shut | Turn on **Lid closed** |
| Wait for a job | Type "until ffmpeg ends", or open **Automatic** and type a process name or PID |
| Find out what's going on | Type a question, such as "how long is left?" |

To turn Caffeine on or off with a normal click instead, turn on **Settings > Click the icon to turn on or off**. A right-click then opens the panel.

### From scripts and coding agents

```bash
open -g "caffeine://on?for=45m"            # also: ?until=17:30, or nothing for no end
open -g "caffeine://watch?process=nmap"    # awake until nmap ends
open -g "caffeine://off"
```

## Apple Intelligence

On macOS 26 or later, with Apple silicon and Apple Intelligence turned on, the box at the top of the panel shows sparkles and Caffeine can:

| | |
|---|---|
| **Understand a sentence** | "Keep going till 6 with the lid closed, but stop at 20% battery." It shows what it understood, and nothing starts until you click **Start**. |
| **Combine a job and a time** | "Until my build ends, 6pm at the latest" stops at whichever comes first. If the sentence turned on a rule, such as "while Keynote is open", the rule goes off again with it. |
| **Offer to wait for a job** | Turn on **Automatic > Offer to wait for long jobs**. When a build, an export or a script keeps your Mac busy, Caffeine offers to stay awake until it ends. It goes by processor use, so it doesn't notice downloads. |
| **Watch a window** | Choose a window in **Automatic**. Caffeine reads it about once a minute and stops when it looks finished twice in a row, when nothing has changed for a while, or after 12 hours. Then it picks the line that says how it went and shows it to you. macOS may ask you to allow screen recording. |

Everything runs on your Mac, and nothing Caffeine reads is saved or sent. The model only points at words in your sentence or picks from a list; ordinary code checks its answer. When you ask about your Mac, the facts come from macOS, never from the model. In small talk the model writes the reply itself, but it can only talk, not do anything. Battery, heat and lid-closed limits never depend on it.

To see how well it does on your Mac, run `bash Tools/try-intelligence.sh`.

## Lid closed

**Lid closed** works while Caffeine is on. It needs no password and stops by itself when a timer ends, the battery reaches your limit or the Mac gets too hot. If the lid is still shut at that point, your Mac goes to sleep.

macOS can sometimes override it, for example when you plug in or unplug. If Caffeine tells you your Mac slept, turn on **Settings > Extra lid protection**. That uses a stronger system setting, so macOS asks for your password once each time Caffeine starts.

> **Don't put your Mac in a bag while it's awake with the lid closed.** It can overheat.

## How it works

| Feature | Under the hood |
|---|---|
| Keep awake | [`IOPMAssertionCreateWithName`](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname), the same mechanism as `caffeinate` |
| Lid closed | The kernel's own "ignore the lid" flag, `kPMSetClamshellSleepState` in [Apple's source](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/RootDomainUserClient.cpp). It isn't a documented API, so a future macOS could change it |
| Extra lid protection | `pmset disablesleep`, held by a small root script that restores normal sleep when Caffeine turns off, quits or crashes. It's `lidGuardScript` in [`Sources/Logic.swift`](Sources/Logic.swift) |
| Busy | CPU use: on after 30 seconds of at least one core's work, off after 3 quiet minutes |
| Sleep history | `pmset -g log`, read only when you ask |
| Processes | `ps`, checked every 5 seconds and matched on whole words |
| Apple Intelligence | [Foundation Models](https://developer.apple.com/documentation/foundationmodels), Apple's on-device model. Windows come from the system picker, and Vision reads the words in them |
| Shortcut | Carbon `RegisterEventHotKey`, which needs no Accessibility permission |

If your Mac ever refuses to sleep, open the panel. Caffeine checks for `disablesleep` left on by anything and offers to restore it. By hand, that's `sudo pmset -a disablesleep 0`.

## Project layout

```
Sources/Logic.swift    every decision, with no side effects
Sources/Plan.swift     sentences, jobs and window watching, with no side effects
Sources/Answers.swift  how it went, why, and when the Mac slept, with no side effects
Sources/Intelligence.swift   questions for the on-device model
Sources/System.swift   power, lid, battery, CPU and processes
Sources/Model.swift    the app's state
Sources/Panel.swift    the panel      Sources/Cup.swift   the cup
Sources/Theme.swift    colors         Sources/App.swift   menu bar icon and shortcut
Sources/Icons.swift    icons
Tests/main.swift       tests          test.sh             runs them
Tools/snapshot.sh      renders the panel to PNG       Tools/pictures.sh   makes the pictures above
Store/                 the App Store edition, Caffeine Cup: no lid-closed mode or processes
```

## Contributing

Issues and pull requests are welcome. For bugs, your macOS version and Mac model help a lot. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © 2026 [Ishfaq Ahmad Bhat](https://github.com/Iamishfaq07)
