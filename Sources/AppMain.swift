import AppKit
import ServiceManagement

/// Carries a main-actor job across a Sendable callback (Carbon, NSWorkspace,
/// DispatchQueue, NSEvent monitors). The class is unchecked because the job
/// itself is main-actor isolated and is only run on the main thread.
final class MainJob: @unchecked Sendable {
    private let body: @MainActor () -> Void

    init(_ body: @escaping @MainActor () -> Void) {
        self.body = body
    }

    func run() {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.async {
                self.runOnMain()
            }
        }
    }

    private func runOnMain() {
        MainActor.assumeIsolated(body)
    }
}

enum Prefs {
    private static let pasteOnlyKey = "pasteOnly"
    private static let keyCodeKey = "hotkeyKeyCode"
    private static let modifiersKey = "hotkeyModifiers"
    private static let showMascotKey = "showCornerMascot"
    private static let mascotXKey = "mascotOriginX"
    private static let mascotYKey = "mascotOriginY"

    /// When true, the helper pastes into Grok Bot and does not press Return.
    static var pasteOnly: Bool {
        get { UserDefaults.standard.bool(forKey: pasteOnlyKey) }
        set { UserDefaults.standard.set(newValue, forKey: pasteOnlyKey) }
    }

    static var keyCode: UInt32 {
        get {
            guard UserDefaults.standard.object(forKey: keyCodeKey) != nil else {
                return Hotkey.defaultKeyCode
            }
            return UInt32(UserDefaults.standard.integer(forKey: keyCodeKey))
        }
        set { UserDefaults.standard.set(Int(newValue), forKey: keyCodeKey) }
    }

    static var modifiers: UInt32 {
        get {
            guard UserDefaults.standard.object(forKey: modifiersKey) != nil else {
                return Hotkey.defaultModifiers
            }
            return UInt32(UserDefaults.standard.integer(forKey: modifiersKey))
        }
        set { UserDefaults.standard.set(Int(newValue), forKey: modifiersKey) }
    }

    /// On the first launch the key is missing, and the corner mascot is shown.
    static var showCornerMascot: Bool {
        get {
            guard UserDefaults.standard.object(forKey: showMascotKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: showMascotKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: showMascotKey) }
    }

    static var mascotOrigin: NSPoint? {
        get {
            guard UserDefaults.standard.object(forKey: mascotXKey) != nil,
                  UserDefaults.standard.object(forKey: mascotYKey) != nil else { return nil }
            return NSPoint(
                x: UserDefaults.standard.double(forKey: mascotXKey),
                y: UserDefaults.standard.double(forKey: mascotYKey)
            )
        }
        set {
            if let newValue {
                UserDefaults.standard.set(Double(newValue.x), forKey: mascotXKey)
                UserDefaults.standard.set(Double(newValue.y), forKey: mascotYKey)
            } else {
                UserDefaults.standard.removeObject(forKey: mascotXKey)
                UserDefaults.standard.removeObject(forKey: mascotYKey)
            }
        }
    }
}

@main
enum GrokBotMiniMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    private var pasteOnlyItem: NSMenuItem!
    private var mascotItem: NSMenuItem!
    private var hotkeyItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var accessItem: NSMenuItem!

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        HotkeyController.shared.start { [weak self] in
            self?.toggleFromHotkey()
        }
        PanelController.shared.installOutsideClickMonitor()
        CornerMascotController.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyController.shared.unregister()
    }

    func menuWillOpen(_ menu: NSMenu) {
        NSApp.unhide(nil)
        refreshMenu()
    }

    func refreshMenu() {
        let label = Hotkey.label(keyCode: Prefs.keyCode, modifiers: Prefs.modifiers)
        hotkeyItem?.title = "Hotkey: \(label)"
        pasteOnlyItem?.state = Prefs.pasteOnly ? .on : .off
        mascotItem?.state = Prefs.showCornerMascot ? .on : .off
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        accessItem?.state = Accessibility.trusted(prompt: false) ? .on : .off
        statusItem?.button?.toolTip = "Grok Bot Mini (\(label))"
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = Artwork.menuBarIcon()
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("Grok Bot Mini")
        }

        let menu = NSMenu()
        menu.delegate = self

        let ask = NSMenuItem(title: "Ask Grok Bot", action: #selector(showPanel), keyEquivalent: "")
        ask.target = self
        menu.addItem(ask)
        menu.addItem(.separator())

        mascotItem = NSMenuItem(title: "Show Corner Mascot", action: #selector(toggleCornerMascot(_:)), keyEquivalent: "")
        mascotItem.target = self
        menu.addItem(mascotItem)

        pasteOnlyItem = NSMenuItem(title: "Paste only, don't send", action: #selector(togglePasteOnly(_:)), keyEquivalent: "")
        pasteOnlyItem.target = self
        menu.addItem(pasteOnlyItem)

        hotkeyItem = NSMenuItem(title: "Hotkey", action: #selector(changeHotkey(_:)), keyEquivalent: "")
        hotkeyItem.target = self
        menu.addItem(hotkeyItem)

        loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)

        accessItem = NSMenuItem(title: "Accessibility Permission", action: #selector(requestAccessibility(_:)), keyEquivalent: "")
        accessItem.target = self
        menu.addItem(accessItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Grok Bot Mini", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.menu = menu
        refreshMenu()
    }

    @objc private func showPanel() {
        PanelController.shared.showComposer()
    }

    private func toggleFromHotkey() {
        PanelController.shared.toggle()
    }

    @objc private func toggleCornerMascot(_ sender: NSMenuItem) {
        if Prefs.showCornerMascot {
            CornerMascotController.shared.hideFromUser(nil)
        } else {
            CornerMascotController.shared.show()
        }
        refreshMenu()
    }

    @objc private func togglePasteOnly(_ sender: NSMenuItem) {
        Prefs.pasteOnly.toggle()
        sender.state = Prefs.pasteOnly ? .on : .off
    }

    @objc private func changeHotkey(_ sender: NSMenuItem) {
        PanelController.shared.beginHotkeyCapture()
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            present(
                title: "Launch at login failed",
                body: "Move Grok Bot Mini into the Applications folder, then try again. \(error.localizedDescription)"
            )
            refreshMenu()
            return
        }
        if SMAppService.mainApp.status == .requiresApproval {
            present(
                title: "Approve the login item",
                body: "System Settings > General > Login Items, then allow Grok Bot Mini."
            )
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshMenu()
    }

    @objc private func requestAccessibility(_ sender: NSMenuItem) {
        if Accessibility.trusted(prompt: true) {
            PanelController.shared.showNotice("Accessibility permission is on")
        } else {
            PanelController.shared.showNotice("Allow Grok Bot Mini in Accessibility settings")
        }
        refreshMenu()
    }

    private func present(title: String, body: String) {
        NSApp.unhide(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
