import AppKit

@MainActor
enum Artwork {
    static let mascot: NSImage? = {
        guard let url = Bundle.main.url(forResource: "Mascot", withExtension: "jpg") else { return nil }
        return NSImage(contentsOf: url)
    }()

    static func menuBarIcon() -> NSImage {
        let candidates: [(String, String)] = [
            ("MenuBarIcon", "pdf"),
            ("MenuBarIcon2x", "png"),
            ("MenuBarIcon", "png")
        ]
        for (name, ext) in candidates {
            if let url = Bundle.main.url(forResource: name, withExtension: ext),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = true
                image.size = NSSize(width: 18, height: 18)
                return image
            }
        }
        return drawnMenuIcon()
    }

    /// Black circle, two clear ovals. Template images use alpha, not white pixels.
    private static func drawnMenuIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            MainActor.assumeIsolated {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 5.2, y: 8.6, width: 2.4, height: 3.2)).fill()
                NSBezierPath(ovalIn: NSRect(x: 10.4, y: 8.6, width: 2.4, height: 3.2)).fill()
                return true
            }
        }
        image.isTemplate = true
        return image
    }
}

final class FloatingPanel: NSPanel {
    var allowsKey = true

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isRestorable = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .utilityWindow
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

final class DragEffectView: NSVisualEffectView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

final class AvatarView: NSView {
    let side: CGFloat

    init(side: CGFloat) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.imageInterpolation = .high
        NSBezierPath(ovalIn: bounds).addClip()
        if let image = Artwork.mascot {
            // Center crop so the face fills the circle the way the app icon does.
            let src = image.size
            let scale: CGFloat = 0.78
            let from = NSRect(
                x: src.width * (1 - scale) / 2,
                y: src.height * (1 - scale) / 2,
                width: src.width * scale,
                height: src.height * scale
            )
            image.draw(in: bounds, from: from, operation: .sourceOver, fraction: 1)
        } else {
            NSColor.black.setFill()
            bounds.fill()
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: side * 0.28, y: side * 0.48, width: side * 0.14, height: side * 0.18)).fill()
            NSBezierPath(ovalIn: NSRect(x: side * 0.56, y: side * 0.48, width: side * 0.14, height: side * 0.18)).fill()
        }
        context.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.stroke()
    }
}

final class PlaceholderLabel: NSView {
    override var intrinsicContentSize: NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16)]
        let size = ("Ask Grok Bot..." as NSString).size(withAttributes: attrs)
        return NSSize(width: ceil(size.width) + 2, height: 22)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        let text = "Ask Grok Bot..." as NSString
        let size = text.size(withAttributes: attrs)
        let rect = NSRect(x: 0, y: (bounds.height - size.height) / 2, width: bounds.width, height: size.height)
        text.draw(in: rect, withAttributes: attrs)
    }
}

final class KeyCatcher: NSView {
    var onKey: (@MainActor (NSEvent) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        onKey?(event)
    }
}

final class PromptTextView: NSTextView {
    var onSubmit: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?
    var onEdit: (@MainActor () -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // esc
            onCancel?()
        case 36, 76: // return, keypad enter
            if event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else {
                onSubmit?()
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        onEdit?()
    }
}

@MainActor
final class PanelController {
    static let shared = PanelController()

    private let composer: FloatingPanel
    private let noticePanel: FloatingPanel
    private let textView: PromptTextView
    private let scroll: NSScrollView
    private let placeholder: PlaceholderLabel
    private let hint: NSTextField
    private let bannerTitle: NSTextField
    private let bannerSubtitle: NSTextField
    private let captureKeys: KeyCatcher
    private var scrollTrailing: NSLayoutConstraint!
    private var clickMonitor: Any?
    private var capturing = false
    private var noticeToken = 0

    private let corner: CGFloat = 16
    private let pad: CGFloat = 12
    private let panelWidth: CGFloat = 600

    private init() {
        composer = FloatingPanel(size: NSSize(width: 600, height: 60))
        composer.title = "Ask Grok Bot"
        composer.allowsKey = true
        noticePanel = FloatingPanel(size: NSSize(width: 440, height: 64))
        noticePanel.title = "Grok Bot Mini"
        noticePanel.allowsKey = false

        textView = PromptTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 36))
        scroll = NSScrollView()
        placeholder = PlaceholderLabel()
        hint = NSTextField(labelWithString: "Return to send")
        bannerTitle = NSTextField(labelWithString: "")
        bannerSubtitle = NSTextField(labelWithString: "")
        captureKeys = KeyCatcher()

        configureTextView()
        buildComposer()
        buildNotice()
        wireText()
    }

    func installOutsideClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            fireOutsideClick()
        }
    }

    func toggle() {
        if capturing || composer.isVisible {
            hideAll()
        } else {
            showComposer()
        }
    }

    /// `near` is the mascot window frame. The field opens just above it, or below if that would leave the screen.
    func showComposer(near anchor: NSRect? = nil) {
        endCapture()
        hideNotice()
        NSApp.unhide(nil)
        NSApp.activate()
        if let anchor {
            position(composer, near: anchor, size: NSSize(width: fittedWidth(), height: 60))
        } else {
            position(composer, size: NSSize(width: fittedWidth(), height: 60))
        }
        applyChrome()
        composer.orderFrontRegardless()
        composer.makeKey()
        composer.makeFirstResponder(textView)
    }

    func toggleNearMascot(_ anchor: NSRect) {
        if capturing || composer.isVisible {
            hidePanels(deactivate: false)
        } else {
            showComposer(near: anchor)
        }
    }

    func showNotice(_ message: String) {
        endCapture()
        presentBanner(title: message, subtitle: nil, timed: true)
    }

    func beginHotkeyCapture() {
        hideComposer()
        capturing = true
        noticePanel.allowsKey = true
        NSApp.unhide(nil)
        NSApp.activate()
        presentBanner(
            title: "Press a new hotkey",
            subtitle: "Use Control, Option, or Command. Esc cancels.",
            timed: false
        )
        noticePanel.makeKey()
        noticePanel.makeFirstResponder(captureKeys)
    }

    func hideAll() {
        hidePanels(deactivate: true)
    }

    private func hidePanels(deactivate: Bool) {
        endCapture()
        hideComposer()
        hideNotice()
        // Hiding the app would also hide the corner mascot. Skip that while it is on.
        if deactivate && !Prefs.showCornerMascot {
            NSApp.hide(nil)
        }
    }

    private func hideComposer() {
        composer.orderOut(nil)
    }

    private func hideNotice() {
        noticeToken += 1
        noticePanel.orderOut(nil)
    }

    private func endCapture() {
        capturing = false
        noticePanel.allowsKey = false
    }

    fileprivate func dismissIfClickIsOutside() {
        let point = NSEvent.mouseLocation
        if let mascot = CornerMascotController.shared.visibleFrame(), mascot.contains(point) {
            return
        }
        let hitComposer = composer.isVisible && composer.frame.contains(point)
        let hitNotice = noticePanel.isVisible && noticePanel.frame.contains(point)
        if (composer.isVisible || noticePanel.isVisible), !hitComposer, !hitNotice {
            // Don't hide the process. The click may be opening the status menu.
            hidePanels(deactivate: false)
        }
    }

    private func configureTextView() {
        let font = NSFont.systemFont(ofSize: 16)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.font = font
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.allowsUndo = true
        textView.focusRingType = .none
        textView.textContainerInset = NSSize(width: 2, height: 8)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 36)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]
    }

    private func wireText() {
        textView.onSubmit = { [weak self] in self?.submit() }
        textView.onCancel = { [weak self] in self?.hideAll() }
        textView.onEdit = { [weak self] in self?.applyChrome() }
        captureKeys.onKey = { [weak self] event in self?.handleCaptureKey(event) }
    }

    private func buildComposer() {
        let effect = makeEffect()
        let avatar = AvatarView(side: 36)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.focusRingType = .none
        scroll.documentView = textView
        scroll.contentView.drawsBackground = false

        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.setContentHuggingPriority(.required, for: .horizontal)

        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .right
        hint.setContentHuggingPriority(.required, for: .horizontal)
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)

        let content = NSView()
        composer.contentView = content
        content.addSubview(effect)
        effect.addSubview(avatar)
        effect.addSubview(scroll)
        effect.addSubview(placeholder)
        effect.addSubview(hint)
        pin(effect, to: content)

        scrollTrailing = scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -pad)

        NSLayoutConstraint.activate([
            scrollTrailing,
            avatar.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: pad),
            avatar.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 36),
            avatar.heightAnchor.constraint(equalToConstant: 36),

            scroll.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            scroll.topAnchor.constraint(equalTo: effect.topAnchor, constant: pad),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -pad),

            placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 4),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -8),
            placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            placeholder.heightAnchor.constraint(equalToConstant: 22),

            hint.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -pad),
            hint.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
        ])
    }

    private func buildNotice() {
        let effect = makeEffect()
        let avatar = AvatarView(side: 28)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        bannerTitle.translatesAutoresizingMaskIntoConstraints = false
        bannerTitle.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        bannerTitle.textColor = .labelColor
        bannerTitle.lineBreakMode = .byTruncatingTail

        bannerSubtitle.translatesAutoresizingMaskIntoConstraints = false
        bannerSubtitle.font = NSFont.systemFont(ofSize: 12)
        bannerSubtitle.textColor = .secondaryLabelColor
        bannerSubtitle.lineBreakMode = .byWordWrapping
        bannerSubtitle.maximumNumberOfLines = 2
        bannerSubtitle.preferredMaxLayoutWidth = 360

        let textColumn = NSStackView(views: [bannerTitle, bannerSubtitle])
        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 2
        textColumn.translatesAutoresizingMaskIntoConstraints = false

        noticePanel.contentView = captureKeys
        captureKeys.addSubview(effect)
        effect.addSubview(avatar)
        effect.addSubview(textColumn)
        pin(effect, to: captureKeys)

        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: pad),
            avatar.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 28),
            avatar.heightAnchor.constraint(equalToConstant: 28),
            textColumn.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            textColumn.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -pad),
            textColumn.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
        ])
    }

    private func makeEffect() -> DragEffectView {
        let effect = DragEffectView()
        effect.translatesAutoresizingMaskIntoConstraints = false
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = corner
        effect.layer?.masksToBounds = true
        return effect
    }

    private func pin(_ child: NSView, to parent: NSView) {
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
    }

    private func submit() {
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            NSSound.beep()
            return
        }
        let pasteOnly = Prefs.pasteOnly
        textView.string = ""
        applyChrome()
        hideComposer()
        Handoff.shared.send(text, pasteOnly: pasteOnly)
    }

    private func applyChrome() {
        let empty = textView.string.isEmpty
        placeholder.isHidden = !empty
        placeholder.needsDisplay = true
        hint.isHidden = !empty
        let hintSpace = empty ? hint.intrinsicContentSize.width + 8 : 0
        scrollTrailing.constant = -(pad + hintSpace)
        resizeComposer()
        composer.contentView?.layoutSubtreeIfNeeded()
        resizeComposer()
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    private func resizeComposer() {
        guard composer.isVisible || composer.frame.width > 1 else { return }
        let block = textBlockHeight()
        var frame = composer.frame
        let top = frame.maxY
        let height = max(block + pad * 2, 60)
        guard abs(frame.height - height) > 0.5 else { return }
        frame.size.height = height
        frame.origin.y = top - height
        composer.setFrame(frame, display: true)
        composer.invalidateShadow()
    }

    private func textBlockHeight() -> CGFloat {
        let width = textWidth()
        guard let container = textView.textContainer, let layout = textView.layoutManager else { return 36 }
        textView.frame.size.width = width
        container.containerSize = NSSize(width: width, height: 10_000)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        let insets = textView.textContainerInset.height * 2
        return min(max(ceil(used + insets), 36), 150)
    }

    private func textWidth() -> CGFloat {
        composer.contentView?.layoutSubtreeIfNeeded()
        let content = scroll.contentSize.width
        if content > 40 { return content }
        var reserved = pad + 36 + 10 + pad
        if !hint.isHidden {
            reserved += hint.intrinsicContentSize.width + 8
        }
        return max(composer.frame.width - reserved, 80)
    }

    private func presentBanner(title: String, subtitle: String?, timed: Bool) {
        bannerTitle.stringValue = title
        if let subtitle, !subtitle.isEmpty {
            bannerSubtitle.stringValue = subtitle
            bannerSubtitle.isHidden = false
        } else {
            bannerSubtitle.stringValue = ""
            bannerSubtitle.isHidden = true
        }
        let width: CGFloat = subtitle == nil ? 420 : 480
        let height: CGFloat = subtitle == nil ? 64 : 84
        position(noticePanel, size: NSSize(width: width, height: height))
        noticePanel.orderFrontRegardless()
        noticeToken += 1
        guard timed else { return }
        let token = noticeToken
        let job = MainJob { [token] in
            guard self.noticeToken == token, !self.capturing else { return }
            self.noticePanel.orderOut(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            job.run()
        }
    }

    private func handleCaptureKey(_ event: NSEvent) {
        if event.isARepeat { return }
        if event.keyCode == 53 {
            hideAll()
            return
        }
        // Modifier keys alone are not a chord.
        let modifierKeys: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        if modifierKeys.contains(event.keyCode) { return }
        let mods = Hotkey.carbonModifiers(from: event.modifierFlags)
        guard Hotkey.isValid(modifiers: mods) else {
            NSSound.beep()
            bannerSubtitle.stringValue = "Add Control, Option, or Command."
            bannerSubtitle.isHidden = false
            return
        }
        let code = UInt32(event.keyCode)
        if HotkeyController.shared.replace(keyCode: code, modifiers: mods) {
            let name = Hotkey.label(keyCode: code, modifiers: mods)
            endCapture()
            showNotice("Hotkey set to \(name)")
            AppDelegate.shared?.refreshMenu()
        } else {
            NSSound.beep()
            bannerSubtitle.stringValue = "That hotkey is already in use."
            bannerSubtitle.isHidden = false
        }
    }

    private func position(_ panel: NSPanel, size: NSSize) {
        let screen = screenUnderMouse()
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(size.width, visible.width - 32)
        let height = size.height
        let x = visible.midX - width / 2
        let y = visible.maxY - height - 72
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        panel.invalidateShadow()
    }

    private func position(_ panel: NSPanel, near anchor: NSRect, size: NSSize) {
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(size.width, visible.width - 16)
        let height = size.height
        var x = anchor.maxX - width
        x = min(max(x, visible.minX + 8), visible.maxX - width - 8)
        var y = anchor.maxY + 8
        if y + height > visible.maxY - 4 {
            y = anchor.minY - height - 8
        }
        y = min(max(y, visible.minY + 4), visible.maxY - height - 4)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        panel.invalidateShadow()
    }

    private func fittedWidth() -> CGFloat {
        let visible = screenUnderMouse()?.visibleFrame.width ?? panelWidth
        return min(panelWidth, visible - 32)
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

/// Global so the NSEvent monitor (a Sendable callback) does not touch main-actor state.
private func fireOutsideClick() {
    MainJob {
        PanelController.shared.dismissIfClickIsOutside()
    }.run()
}
