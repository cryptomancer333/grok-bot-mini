import AppKit
import ApplicationServices
import Carbon
import Darwin

/// The Grok Bot chat this helper opens. There is no public API, so the id is
/// only used in the in-app link the desktop app already understands.
enum GrokBot {
    static let appName = "Grok Bot"
    static let agentID = "8db4bd14-bda8-4588-b8d3-15c9510aa936"
    static let deepLink = URL(string: "grokbot://app/v1/agent?id=\(agentID)")!
}

/// Delays are guesses. Grok Bot has to be frontmost, with its field focused,
/// before a synthetic paste is safe to send.
enum HandoffTiming {
    static let pollIntervalMs = 180
    static let pollTries = 8
    static let afterFocusMs = 160
    static let afterPasteMs = 140
    static let beforeRestoreMs = 420
}

enum Accessibility {
    /// The CFString value of kAXTrustedCheckOptionPrompt. Swift 6 treats that
    /// C global as shared mutable state, so the literal is the concurrency-safe form.
    static let promptKey = "AXTrustedCheckOptionPrompt"

    static func trusted(prompt: Bool) -> Bool {
        guard prompt else { return AXIsProcessTrusted() }
        let options = [promptKey: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}

@MainActor
enum GrokBotLocator {
    static func matches(_ app: NSRunningApplication) -> Bool {
        if app.localizedName?.caseInsensitiveCompare(GrokBot.appName) == .orderedSame {
            return true
        }
        let bundleName = app.bundleURL?.deletingPathExtension().lastPathComponent
        return bundleName?.caseInsensitiveCompare(GrokBot.appName) == .orderedSame
    }

    static func isFrontmost() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        return matches(app)
    }

    /// Finds Grok Bot by its display name. No bundle id is assumed.
    static func url() -> URL? {
        for app in NSWorkspace.shared.runningApplications where matches(app) {
            if let bundle = app.bundleURL {
                return bundle
            }
        }
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        for root in roots {
            let candidate = root.appendingPathComponent("Grok Bot.app", isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
        }
        return nil
    }
}

@MainActor
struct ClipboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]
    let hadItems: Bool

    static func capture() -> ClipboardSnapshot {
        let pb = NSPasteboard.general
        let raw = pb.pasteboardItems ?? []
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        for item in raw {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            if !dict.isEmpty {
                items.append(dict)
            }
        }
        return ClipboardSnapshot(items: items, hadItems: !raw.isEmpty)
    }

    func restore() {
        let pb = NSPasteboard.general
        // If the previous clipboard had items we could not read (file promises
        // and the like), leave whatever is there instead of wiping it.
        guard !items.isEmpty else {
            if !hadItems {
                pb.clearContents()
            }
            return
        }
        pb.clearContents()
        let objects: [NSPasteboardItem] = items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pb.writeObjects(objects)
    }
}

@MainActor
enum Clipboard {
    static func replace(with string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }
}

@MainActor
enum Keystroke {
    static func paste() {
        let command = CGKeyCode(kVK_Command)
        let v = CGKeyCode(kVK_ANSI_V)
        post(command, down: true, flags: .maskCommand)
        post(v, down: true, flags: .maskCommand)
        usleep(20_000)
        post(v, down: false, flags: .maskCommand)
        post(command, down: false, flags: [])
    }

    static func pressReturn() {
        let key = CGKeyCode(kVK_Return)
        post(key, down: true, flags: [])
        usleep(15_000)
        post(key, down: false, flags: [])
    }

    private static func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}

/// Workspace completions are Sendable and not main-actor isolated.
/// Only a Bool crosses; the stored job runs later on the main actor.
nonisolated(unsafe) var handoffOpenResult: (@MainActor (Bool) -> Void)?

private func finishDeepLink(_ ok: Bool) {
    MainJob {
        let callback = handoffOpenResult
        handoffOpenResult = nil
        callback?(ok)
    }.run()
}

private func finishNamedOpen(_ ok: Bool, paste: Bool) {
    MainJob {
        guard paste else { return }
        let callback = handoffOpenResult
        handoffOpenResult = nil
        callback?(ok)
    }.run()
}

private func finishNameFallback() {
    MainJob {
        Handoff.shared.activateByName(thenPaste: false)
    }.run()
}

@MainActor
final class Handoff {
    static let shared = Handoff()

    private var busy = false
    private var cancelled = false
    private var pasteOnly = false
    private var snapshot: ClipboardSnapshot?
    private var fallbackArmed = false
    private var attempt = 0

    private init() {}

    func send(_ text: String, pasteOnly: Bool) {
        guard !busy else { return }
        busy = true
        cancelled = false
        attempt += 1
        let attempt = self.attempt
        self.pasteOnly = pasteOnly
        fallbackArmed = false
        handoffOpenResult = nil
        armTimeout(for: attempt)

        let trusted = Accessibility.trusted(prompt: true)
        snapshot = trusted ? ClipboardSnapshot.capture() : nil
        Clipboard.replace(with: text)

        guard trusted else {
            PanelController.shared.showNotice("Copied, paste into Grok Bot")
            openWithoutPaste()
            busy = false
            snapshot = nil
            return
        }
        beginOpen()
    }

    private func beginOpen() {
        handoffOpenResult = { ok in
            guard !Handoff.shared.cancelled else { return }
            if ok {
                Handoff.shared.waitForFrontmost(triesLeft: HandoffTiming.pollTries, allowNameFallback: true)
            } else {
                Handoff.shared.activateByName(thenPaste: true)
            }
        }
        openDeepLink()
    }

    private func openWithoutPaste() {
        let config = openConfig()
        NSWorkspace.shared.open(GrokBot.deepLink, configuration: config) { _, error in
            guard error != nil else { return }
            finishNameFallback()
        }
    }

    private func openDeepLink() {
        let config = openConfig()
        NSWorkspace.shared.open(GrokBot.deepLink, configuration: config) { _, error in
            finishDeepLink(error == nil)
        }
    }

    fileprivate func activateByName(thenPaste: Bool) {
        guard !cancelled else { return }
        guard let url = GrokBotLocator.url() else {
            if thenPaste { giveUp() }
            return
        }
        if thenPaste {
            handoffOpenResult = { ok in
                guard !Handoff.shared.cancelled else { return }
                if ok {
                    Handoff.shared.waitForFrontmost(triesLeft: HandoffTiming.pollTries, allowNameFallback: false)
                } else {
                    Handoff.shared.giveUp()
                }
            }
        }
        let config = openConfig()
        let paste = thenPaste
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            finishNamedOpen(error == nil, paste: paste)
        }
    }

    private func waitForFrontmost(triesLeft: Int, allowNameFallback: Bool) {
        guard busy, !cancelled else { return }
        if GrokBotLocator.isFrontmost() {
            let allowFallback = allowNameFallback
            let job = MainJob {
                if GrokBotLocator.isFrontmost() {
                    Handoff.shared.pasteKeys()
                } else if allowFallback {
                    Handoff.shared.activateByName(thenPaste: true)
                } else {
                    Handoff.shared.giveUp()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(HandoffTiming.afterFocusMs)) {
                job.run()
            }
            return
        }
        if triesLeft <= 0 {
            if allowNameFallback && !fallbackArmed {
                fallbackArmed = true
                activateByName(thenPaste: true)
            } else {
                giveUp()
            }
            return
        }
        let nextTries = triesLeft - 1
        let allowFallback = allowNameFallback
        let job = MainJob {
            Handoff.shared.waitForFrontmost(triesLeft: nextTries, allowNameFallback: allowFallback)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(HandoffTiming.pollIntervalMs)) {
            job.run()
        }
    }

    private func pasteKeys() {
        guard busy, !cancelled else { return }
        // Drop the launch timeout. Restoring the clipboard still clears `busy`.
        attempt += 1
        // Only reached when Grok Bot is the front app, so the keystrokes do not
        // land in whatever the user was doing before.
        Keystroke.paste()
        let shouldReturn = !pasteOnly
        let pause = shouldReturn ? HandoffTiming.afterPasteMs : 40
        let job = MainJob {
            if shouldReturn {
                Keystroke.pressReturn()
            }
            Handoff.shared.restoreClipboard()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(pause)) {
            job.run()
        }
    }

    private func restoreClipboard() {
        let job = MainJob {
            Handoff.shared.snapshot?.restore()
            Handoff.shared.snapshot = nil
            Handoff.shared.busy = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(HandoffTiming.beforeRestoreMs)) {
            job.run()
        }
    }

    private func giveUp() {
        guard busy else { return }
        cancelled = true
        snapshot = nil
        busy = false
        PanelController.shared.showNotice("Copied, paste into Grok Bot")
    }

    private func armTimeout(for attempt: Int) {
        let job = MainJob {
            guard Handoff.shared.busy, Handoff.shared.attempt == attempt else { return }
            Handoff.shared.giveUp()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            job.run()
        }
    }

    private func openConfig() -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        return config
    }
}
