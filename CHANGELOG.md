## Caffeine v2.2.1

**A new look, coffee by the hour, and a box that understands ordinary chat**

- **It pours your coffee.** Pick a time and watch it fill: 1 hour is a cappuccino, 2 hours are 2 lattes, 8 hours are 4 americanos. Every hour awake is one shot, about 63 mg of caffeine, and the cups empty one by one as it wears off. Ask "how much caffeine is left?" at any time.
- **A new look.** A glass cup that bubbles and steams, a new app icon, and icons that show what they do: the lid folds, the screen lights up, the battery shows its real level. With Reduce Motion on, it all stays still.
- **Just say it.** "Turn off", "turn the screen off", "stop at 30% battery", "add 30 minutes" and "work with the lid closed" now work.
- **Ask about your Mac.** Battery, heat, what's using the processor, whether you can close the lid, and whether it's safe to leave on overnight.
- **Say anything else.** Say hi, ask what it can do, or go off topic, and you get a reply instead of an error. With Apple Intelligence, the reply is written on your Mac.
- **A normal click opens the panel.** To turn Caffeine on or off with a click, as before, use the switch in Settings.
- Fixed: "until my build ends" could fail while the build was waiting for its compilers.
- "Are you awake?" no longer offers to turn Caffeine on, and "what can you do?" gets a proper answer.

**Install:** double-click `Caffeine.dmg` and drag Caffeine onto Applications. To update, quit Caffeine first.

## Caffeine v2.2.0

**AI that keeps your Mac awake, on your Mac only**

- **A box at the top of the panel.** Tell Caffeine what you need, or ask it something. The timers are right below.
- **Say what you want.** Type "stay awake until my build finishes, screen off" or "keep going till 6 with the lid closed, but stop at 20% battery". Caffeine shows what it understood and starts when you say so.
- **Whichever comes first.** "Until my build ends, 6pm at the latest" now works.
- **How it went.** When a window you chose is done, Caffeine quotes the result, such as "BUILD FAILED, 2 errors", and says when.
- **Ask why.** "Why is my Mac still awake?", "how long is left?", "did it sleep last night?"
- **Offers to wait for long jobs.** Turn it on in Automatic. When a build, an export or a script keeps your Mac busy, Caffeine asks if it should stay awake until that finishes.
- **Watches a window.** Choose one in Automatic, and Caffeine stays awake until it looks finished. Good for progress bars.

These need macOS 26 or later on Apple silicon, with Apple Intelligence turned on. Nothing is sent anywhere. The battery limit, the heat limit and lid-closed mode never depend on it.

**For every Mac**

- Type times in plain words: "till 6", "for an hour and a half", "until tomorrow at 9, lid closed".
- Ask the same questions. Only unusual wording needs Apple Intelligence.
- When something Caffeine waited for ends, the panel still says so when you come back.

**Install:** double-click `Caffeine.dmg` and drag Caffeine onto Applications. To update, quit Caffeine first.

## Caffeine v2.1.1

- Signed and notarized by Apple, so macOS no longer blocks Caffeine the first time you open it.

**Install:** double-click `Caffeine.dmg` and drag Caffeine onto Applications. To update, quit Caffeine first.

## Caffeine v2.1.0

**Easier to install**

- Caffeine now comes as a disk image: double-click `Caffeine.dmg` and drag Caffeine onto Applications.
- If you open it without moving it to Applications first, Caffeine reminds you.
- Opening a new version replaces the one that's running. Two copies used to run side by side and could undo each other's lid-closed mode.

**New**

- Type times the way you say them: `90 min`, `2 hours`, `1 hr 30 min`.
- A notification when Caffeine pauses because your Mac is too hot.
- A notification when a `caffeine://` link has a mistake in it, instead of nothing happening.
- If macOS wants you to approve Open at login, Caffeine takes you to the right settings page.

**Fixed**

- Starting Caffeine with a link could ask for your password twice and leave extra lid protection off.
- Closing the panel gives the keyboard back to the app you were using.
- Notifications no longer go missing while Caffeine is the active app.
- Waiting for a process called `ps` no longer waits forever.
- Times like `-0:30` are rejected.

**Install:** the app isn't notarized, so the first time macOS blocks it: open **System Settings > Privacy & Security** and choose **Open Anyway**.

## Caffeine v2.0.0

**Lid closed, fixed**

- Keep awake with the lid closed now works without a password. Version 1 needed one every time it switched on or off, so with the lid shut it could never switch itself off.
- When a timer ends or the battery runs low with the lid closed, your Mac now goes to sleep by itself.
- When you open the lid again, Caffeine tells you whether your Mac really stayed awake.
- Extra lid protection, for Macs that still sleep. It asks for your password once each time Caffeine starts, and gives normal sleep back even if Caffeine crashes.
- Caffeine pauses if your Mac gets too hot, sooner with the lid closed.

**New look**

- A panel less than half the height, with settings and automatic rules one click deeper.
- A cup that drains as your timer runs down, in the panel and in the menu bar.
- Five colors: matcha, espresso, cherry, blueberry and charcoal. New app icon.

**New features**

- Turn on automatically while a display is connected, or while your Mac is busy with a build, a render or a coding agent.
- Add 15 minutes or an hour to a running timer.
- Type times like `1h30m` and `5pm`.
- Turn the screen off while your Mac keeps working.
- Sleep the Mac when a timer or process finishes.
- Links for Shortcuts and scripts: `caffeine://on?for=45m`, `off`, `toggle` and `watch?process=nmap`.

**Fixed**

- A timer ending no longer stops Caffeine waiting for a process.
- Cancelling the password prompt no longer brings it back every few seconds.
- Typing `inf` as a time no longer crashes the app.
- Waiting for `nmap` no longer matches things like `vim nmap-notes.txt`.

**Install:** download `Caffeine-v2.0.0.zip`, unzip it, and move `Caffeine.app` to Applications. The app isn't notarized, so the first time macOS blocks it: open **System Settings > Privacy & Security** and choose **Open Anyway**.

## Caffeine v1.0.0

First release.

- Menu bar app with a popover panel (light and dark mode)
- Keep awake for 15m / 30m / 1h / 2h / 4h / 8h / indefinitely, or a custom time (`45`, `1.5h`, `17:30`)
- Keep awake on battery, with the lid closed, and with the screen on
- Turn on automatically when the charger is connected, while chosen apps are open, or until a process finishes
- Low-battery cutoff (10–50%)
- Countdown in the menu bar, global hotkey ⌃⌥⌘C, notifications, open at login
- Four menu bar icon styles, optional colored icon

**Install:** download `Caffeine-v1.0.0.zip`, unzip, move `Caffeine.app` to Applications, then right-click it and choose **Open** the first time (the app is not notarized).
