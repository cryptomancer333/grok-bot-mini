# Grok Bot Mini

![Grok Bot Mini mascot](assets/grok-bot-mascot.jpg)

A menu-bar companion for the Grok Bot Mac app. An 8-bit pixel Grok Bot sits in the bottom-right corner of the screen. Click it, or press Option+G, and a floating window opens. Type, press Return, and the message is handed to Grok Bot.

Unofficial community tool. Grok Bot Mini is not made by SpaceXAI or the Grok Bot team, and it is not affiliated with them. It drives the Grok Bot app you already have installed. Grok Bot has no public API this tool can call.

## Build

Command Line Tools only (`xcode-select --install`). No full Xcode, and no Xcode project.

```bash
./build.sh
```

That writes `release-app/Grok Bot Mini.app`. The script compiles a universal binary when both slices build, center-crops the mascot, builds `AppIcon.icns` with `sips` and `iconutil`, and ad-hoc signs the app with `codesign -s -`.

macOS 14 or later.

## Install

Drag `Grok Bot Mini.app` to `/Applications`, then open it. It is a menu-bar app: no Dock icon.

The app is ad-hoc signed, so Gatekeeper will block the first launch. Right-click the app, choose Open, then Open again. If macOS still refuses, use System Settings > Privacy & Security and choose Open Anyway.

Launch at Login only works after the app lives in `/Applications` or `~/Applications`.

## Accessibility

Auto-send copies your message, focuses Grok Bot, pastes, and presses Return. macOS only allows that paste if Grok Bot Mini is enabled under:

System Settings > Privacy & Security > Accessibility

You can also use the menu item Accessibility Permission, which prompts for the same access.

If permission is missing, the text stays on the clipboard and a notice says "Copied, paste into Grok Bot".

Each rebuild changes the ad-hoc signature. If paste stops working after a rebuild, remove Grok Bot Mini from the Accessibility list and add the new copy.

## Hotkey

The default is Option+G. Option+Space already belongs to ChatGPT.

To change it: click the menu-bar icon, choose the Hotkey item, then press a combination that includes Control, Option, or Command. Esc cancels.

The shipped default is `Hotkey.defaultKeyCode` and `Hotkey.defaultModifiers` in `Sources/Hotkey.swift`. A hotkey you set from the menu is stored in UserDefaults and wins over those constants. To return to the default:

```bash
defaults delete com.cryptomancer333.grokbotmini hotkeyKeyCode
defaults delete com.cryptomancer333.grokbotmini hotkeyModifiers
```

Then quit and reopen the app.

In the window, Return sends, Shift+Return inserts a newline, and Esc closes it.

## Corner mascot

![8-bit pixel Grok Bot](assets/grok-mascot-8bit.png)

An 8-bit pixel Grok Bot, 108 points on a side, sits at the bottom-right of the main screen, above other windows, on every Space. It is on by default.

Click it to open the input just above it (or just below it if it is near the top of the screen). Drag it to move it. The spot is remembered. Right-click it for Hide mascot, Open Grok Bot, and Quit.

Show Corner Mascot in the menu bar turns it off and on again. That choice is saved.

## Paste only

The menu item "Paste only, don't send" is off by default, so a normal send also presses Return. Turn it on to paste the text and leave sending to you.

## Launch at login

The menu item Launch at Login registers this app with `SMAppService`. macOS may ask you to approve it under System Settings > General > Login Items.

## How a send works

1. The message is copied to the clipboard. Your previous clipboard is restored after a successful paste.
2. The app opens `grokbot://app/v1/agent?id=8db4bd14-bda8-4588-b8d3-15c9510aa936`.
3. If that link does not open an app, it activates an application named "Grok Bot" (running app, `/Applications`, or `~/Applications`). No bundle id is assumed.
4. When Grok Bot is the front app, the helper pastes and presses Return.

The agent id lives in `GrokBot.agentID` in `Sources/Handoff.swift`.

Nothing is sent over the network. Message text is not stored. The only preferences kept are the hotkey, the paste-only switch, and whether the corner mascot is shown plus where you left it.

## Known limitations

- Sending works only if Grok Bot's text field accepts a paste and a Return keystroke. If Grok Bot uses a different key to send, turn on "Paste only, don't send".
- The `grokbot://` link is best effort. It may not be registered for links opened from other apps, and it may not focus the right chat.
- The target agent id is fixed unless you change `GrokBot.agentID` and rebuild.
- Without Accessibility permission, the helper cannot paste or press Return. The text is left on the clipboard.
- Keystrokes are sent only after an app named "Grok Bot" is frontmost. If it never comes forward, nothing is typed into the app you were using.
- Clipboard restore is best effort. Unusual items (promised files, some private pasteboard types) may stay replaced by the message.
- Launch at Login requires the app to stay in an Applications folder.
- Rebuilding changes the ad-hoc signature, so Accessibility permission may need to be granted again.

## License

MIT. Copyright 2026 cryptomancer333. See [LICENSE](LICENSE).
