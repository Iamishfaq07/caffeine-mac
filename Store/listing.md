# App Store Connect: what goes where

| Field | Value |
|---|---|
| Platform | macOS |
| Name | Caffeine Cup |
| Subtitle | AI that keeps your Mac awake |
| Bundle ID | com.iamishfaq07.caffeinecup |
| SKU | caffeinecup |
| Primary language | English (U.S.) |
| Category | Utilities |
| Price | Free |
| Privacy policy URL | https://github.com/Iamishfaq07/caffeine-mac/blob/main/PRIVACY.md |
| Support URL | https://github.com/Iamishfaq07/caffeine-mac/issues |
| App privacy | Data Not Collected |
| Copyright | 2026 Ishfaq Ahmad Bhat |
| Screenshots | `Store/screenshots`, 2880 x 1800 |

## Promotional text

```
AI that keeps your Mac awake. Say it in your own words, and it stays on your Mac.
```

## Keywords

```
awake,sleep,prevent,timer,screen,display,battery,menu bar,presentation,download,render,no sleep
```

## Description

```
Caffeine Cup keeps your Mac awake for as long as you need, then lets it sleep again.

Click the cup in the menu bar and your Mac stays awake. Pick a time, and the drink goes down as the timer does, so one look tells you how long is left.

TIMERS
• One click for 15 minutes to 8 hours, or no end
• Or type a time: 45, 2 hours, 1h30m, 17:30 or 5pm
• Add 15 minutes or an hour while it runs

AUTOMATIC
Turn on by itself while:
• an app you choose is open
• the charger is connected
• a display is connected
• your Mac is busy, for example with a render or an export

APPLE INTELLIGENCE, ON YOUR MAC ONLY
• Say it in a sentence: "keep going till 6, but stop at 20% battery"
• Choose a window, and stay awake until it looks finished
• Needs macOS 26 or later, Apple silicon and Apple Intelligence turned on

EASY ON YOUR BATTERY
• Pauses at the battery level you choose
• Pauses if your Mac gets too hot
• Let the screen sleep while your Mac keeps working

MADE FOR THE MAC
• Small, native and quick
• Light and dark mode, and five colors
• Press Control-Option-Command-C anywhere to turn it on or off
• Links for Shortcuts and scripts

PRIVATE
No accounts, no analytics and no internet connection.

Caffeine Cup keeps your Mac awake while the lid is open. Closing the lid still puts a MacBook to sleep.
```

## Notes for App Review

```
Caffeine Cup is a menu bar app, so it has no Dock icon or main window. After opening it, look for the cup in the menu bar. Left-click turns it on or off. Right-click opens the panel.

It keeps the Mac awake with the public IOKit function IOPMAssertionCreateWithName. No account or sign-in is needed.

On Macs with Apple Intelligence, Automatic has "Until a window looks finished". It opens the system window picker (SCContentSharingPicker), takes a picture of the chosen window about once a minute with ScreenCaptureKit, and reads it with Vision and Foundation Models on the device. Pictures and text are not saved or sent.
```
