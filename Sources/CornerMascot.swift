import AppKit
import QuartzCore

private let mascotSide: CGFloat = 108
private let dragThreshold: CGFloat = 4

/// Small companion that sits in the corner, like ChatGPT's desktop mascot.
/// The panel does not activate the app. A click opens the input; a drag moves it.
@MainActor
final class CornerMascotController: NSObject {
    static let shared = CornerMascotController()

    private var panel: NSPanel?
    private var disc: MascotDiscView?
    private var watchingScreens = false

    override init() {
        super.init()
    }

    func start() {
        if !watchingScreens {
            watchingScreens = true
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { _ in
                mascotScreenChanged()
            }
        }
        if Prefs.showCornerMascot {
            show()
        }
    }

    func show() {
        Prefs.showCornerMascot = true
        let panel = ensurePanel()
        clampToScreen()
        panel.orderFrontRegardless()
        disc?.startBob()
    }

    @objc func hideFromUser(_ sender: Any?) {
        Prefs.showCornerMascot = false
        disc?.stopBob()
        panel?.orderOut(nil)
        AppDelegate.shared?.refreshMenu()
    }

    func visibleFrame() -> NSRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    func clampToScreen() {
        guard let panel else { return }
        let origin = clamp(panel.frame.origin, size: panel.frame.size)
        if origin != panel.frame.origin {
            panel.setFrameOrigin(origin)
        }
    }

    func toggleComposer() {
        guard let panel else { return }
        PanelController.shared.toggleNearMascot(panel.frame)
    }

    func noteDrag(to origin: NSPoint) {
        guard let panel else { return }
        let clamped = clamp(origin, size: panel.frame.size)
        panel.setFrameOrigin(clamped)
    }

    func savePosition() {
        guard let panel else { return }
        Prefs.mascotOrigin = panel.frame.origin
    }

    func showMenu(from view: NSView, event: NSEvent) {
        let menu = NSMenu()
        let hide = NSMenuItem(title: "Hide mascot", action: #selector(hideFromUser(_:)), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        let open = NSMenuItem(title: "Open Grok Bot", action: #selector(openGrokBot(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        let point = view.convert(event.locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: point, in: view)
    }

    @objc private func openGrokBot(_ sender: Any?) {
        openGrokBotFromMascot()
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let rect = NSRect(x: 0, y: 0, width: mascotSide, height: mascotSide)
        let panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.title = "Grok Bot Mini"
        panel.ignoresMouseEvents = false

        let disc = MascotDiscView(frame: rect)
        disc.autoresizingMask = [.width, .height]
        panel.contentView = disc
        self.panel = panel
        self.disc = disc
        let saved = Prefs.mascotOrigin ?? defaultOrigin(size: rect.size)
        panel.setFrameOrigin(clamp(saved, size: rect.size))
        return panel
    }

    private func defaultOrigin(size: NSSize) -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSPoint(
            x: visible.maxX - size.width - 16,
            y: visible.minY + 16
        )
    }

    private func clamp(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let center = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let maxX = max(visible.minX + 8, visible.maxX - size.width - 8)
        let maxY = max(visible.minY + 8, visible.maxY - size.height - 8)
        return NSPoint(
            x: min(max(origin.x, visible.minX + 8), maxX),
            y: min(max(origin.y, visible.minY + 8), maxY)
        )
    }
}

private func mascotScreenChanged() {
    MainJob {
        CornerMascotController.shared.clampToScreen()
    }.run()
}

private func openGrokBotFromMascot() {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    config.addsToRecentItems = false
    NSWorkspace.shared.open(GrokBot.deepLink, configuration: config) { _, error in
        guard error != nil else { return }
        openGrokBotByName()
    }
}

private func openGrokBotByName() {
    MainJob {
        guard let url = GrokBotLocator.url() else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
    }.run()
}

/// 8-bit pixel Grok Bot. Hover scales a sublayer. A Core Animation bob uses no timer.
final class MascotDiscView: NSView {
    private let scaleLayer = CALayer()
    private let discLayer = CALayer()
    private var pressScreen: NSPoint?
    private var pressOrigin: NSPoint?
    private var dragged = false
    private var laidOut = CGSize.zero
    private var layersInstalled = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
    }

    override func layout() {
        super.layout()
        installLayersIfNeeded()
        guard bounds.size != laidOut else { return }
        laidOut = bounds.size
        let side: CGFloat = bounds.width - 6
        let frame = CGRect(
            x: (bounds.width - side) / 2,
            y: (bounds.height - side) / 2,
            width: side,
            height: side
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scaleLayer.frame = frame
        discLayer.frame = scaleLayer.bounds
        CATransaction.commit()
        discLayer.removeAnimation(forKey: "bob")
        startBob()
    }

    override func mouseEntered(with event: NSEvent) {
        setScale(1.08)
    }

    override func mouseExited(with event: NSEvent) {
        setScale(1)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            CornerMascotController.shared.showMenu(from: self, event: event)
            return
        }
        pressScreen = NSEvent.mouseLocation
        pressOrigin = window?.frame.origin
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressScreen, let pressOrigin else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - pressScreen.x
        let dy = now.y - pressScreen.y
        if hypot(dx, dy) >= dragThreshold {
            dragged = true
        }
        guard dragged else { return }
        CornerMascotController.shared.noteDrag(to: NSPoint(x: pressOrigin.x + dx, y: pressOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        let wasDrag = dragged
        pressScreen = nil
        pressOrigin = nil
        dragged = false
        if wasDrag {
            CornerMascotController.shared.savePosition()
        } else {
            CornerMascotController.shared.toggleComposer()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        CornerMascotController.shared.showMenu(from: self, event: event)
    }

    func startBob() {
        installLayersIfNeeded()
        guard discLayer.animation(forKey: "bob") == nil else { return }
        let mid = discLayer.position.y
        guard mid > 0 else { return }
        let bob = CABasicAnimation(keyPath: "position.y")
        bob.fromValue = mid - 1.5
        bob.toValue = mid + 2
        bob.duration = 1.8
        bob.autoreverses = true
        bob.repeatCount = .infinity
        bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        discLayer.add(bob, forKey: "bob")
    }

    func stopBob() {
        discLayer.removeAnimation(forKey: "bob")
    }

    private func installLayersIfNeeded() {
        guard !layersInstalled, let root = layer else { return }
        layersInstalled = true
        root.backgroundColor = NSColor.clear.cgColor
        root.masksToBounds = false
        scaleLayer.shadowColor = NSColor.black.withAlphaComponent(0.25).cgColor
        scaleLayer.shadowOpacity = 1
        scaleLayer.shadowRadius = 5
        scaleLayer.shadowOffset = CGSize(width: 0, height: -1)
        scaleLayer.masksToBounds = false
        discLayer.masksToBounds = false
        discLayer.contentsGravity = .resizeAspect
        discLayer.magnificationFilter = .nearest
        discLayer.minificationFilter = .nearest
        let sprite = Bundle.main.url(forResource: "CornerSprite", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        if let image = sprite ?? Artwork.mascot {
            var proposed = NSRect(origin: .zero, size: image.size)
            if let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
                discLayer.contents = cgImage
            }
        }
        scaleLayer.addSublayer(discLayer)
        root.addSublayer(scaleLayer)
    }

    private func setScale(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        scaleLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
    }
}
