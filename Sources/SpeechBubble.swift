import AppKit

final class BubbleButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
}

@MainActor
final class SpeechBubbleView: NSView {
    enum Tone { case whisper, notice, alert }
    static let preferredTextWidth: CGFloat = 560
    let tone: Tone
    var tailX: CGFloat = 26 { didSet { needsDisplay = true } }
    var tailOnLeft = true { didSet { needsDisplay = true } }
    let tailInset: CGFloat = 26
    var onClick: (() -> Void)?
    var isCurrent: () -> Bool = { true }
    private let onClose: (() -> Void)?
    private let clickToDismiss: Bool
    private weak var actionTarget: AnyObject?
    private var selectors: [ObjectIdentifier: Selector] = [:]
    private var navigationButtons: [NSButton] = []
    private var closeButton: NSButton?
    private let feedbackLabel = NSTextField(wrappingLabelWithString: "")
    private let caption: NSTextField?
    private let label = NSTextField(wrappingLabelWithString: "")
    private let textScroll = NSScrollView()
    private let previewImage = NSImageView()
    private let maxTextWidth: CGFloat
    private var maxBubbleHeight: CGFloat
    private var buttons: [NSButton] = []
    private(set) var fullText = ""
    private var typing: Timer?
    private let tail: CGFloat = 10, radius: CGFloat = 14, padX: CGFloat = 13, padTop: CGFloat = 10, padBottom: CGFloat = 8

    static func accent(_ tone: Tone) -> NSColor {
        switch tone {
        case .alert: return NSColor(red: 0.9, green: 0.28, blue: 0.3, alpha: 1)
        case .notice: return NSColor(red: 0.85, green: 0.55, blue: 0.08, alpha: 1)
        case .whisper: return NSColor(red: 0.18, green: 0.5, blue: 0.47, alpha: 1)
        }
    }

    init(message: String, caption: String?, tone: Tone, actions: [(String, Selector)], target: AnyObject,
         maxTextWidth: CGFloat = 380, maxBubbleHeight: CGFloat = 600,
         navigation: [(String, Selector)] = [], onClose: (() -> Void)? = nil,
         clickToDismiss: Bool = false) {
        self.tone = tone
        self.maxTextWidth = maxTextWidth
        self.maxBubbleHeight = maxBubbleHeight
        self.onClose = onClose
        self.clickToDismiss = clickToDismiss
        self.actionTarget = target
        self.caption = caption.map { text in
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: 11, weight: .semibold)
            field.textColor = Self.accent(tone)
            return field
        }
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 14)
        label.textColor = .labelColor
        label.isSelectable = !clickToDismiss
        textScroll.drawsBackground = false
        textScroll.borderType = .noBorder
        textScroll.hasHorizontalScroller = false
        textScroll.autohidesScrollers = false
        textScroll.scrollerStyle = .legacy
        textScroll.documentView = label
        previewImage.imageScaling = .scaleProportionallyUpOrDown
        previewImage.isHidden = true
        addSubview(previewImage)
        for (index, (title, action)) in (clickToDismiss ? actions.filter { $0.1 == #selector(PetApp.openVisibleBubbleSource) } : actions).enumerated() {
            let button = BubbleButton(title: title, target: self, action: #selector(invokeAction(_:)))
            selectors[ObjectIdentifier(button)] = action
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12, weight: index == 0 ? .semibold : .regular)
            button.contentTintColor = index == 0 ? Self.accent(tone) : .labelColor
            button.setAccessibilityLabel(title)
            button.identifier = NSUserInterfaceItemIdentifier("bubble.action.\(NSStringFromSelector(action))")
            if title == "標記已處理" { button.toolTip = "只標記這則訊息，不代你回覆，也不變更其他提醒" }
            button.sizeToFit()
            button.setFrameSize(NSSize(width: button.frame.width + 8, height: 28))
            buttons.append(button)
        }
        for (title, action) in (clickToDismiss ? [] : navigation) {
            let button = BubbleButton(title: title == "上一則" ? "‹" : "›", target: self, action: #selector(invokeAction(_:)))
            selectors[ObjectIdentifier(button)] = action
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 16)
            button.frame.size = NSSize(width: 28, height: 28)
            button.setAccessibilityLabel(title); button.toolTip = title
            navigationButtons.append(button); addSubview(button)
        }
        if onClose != nil {
            let button = BubbleButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "關閉對話泡泡")!,
                                      target: self, action: #selector(closeBubble))
            button.isBordered = false; button.frame.size = NSSize(width: 28, height: 28)
            button.keyEquivalent = "\u{1b}"; button.keyEquivalentModifierMask = []
            button.setAccessibilityLabel("關閉對話泡泡")
            button.toolTip = "關閉後不再顯示這則內容，不會標記待辦完成（Esc）"
            closeButton = button; addSubview(button)
        }
        feedbackLabel.font = .systemFont(ofSize: 11, weight: .medium)
        feedbackLabel.textColor = .secondaryLabelColor
        feedbackLabel.isHidden = true
        addSubview(feedbackLabel)
        if let caption = self.caption { addSubview(caption) }
        addSubview(textScroll)
        buttons.forEach(addSubview)
        update(message)
        setAccessibilityElement(true); setAccessibilityRole(clickToDismiss ? .button : .group)
        if clickToDismiss {
            toolTip = "點任意位置關閉並不再顯示；停留閱讀會暫停輪播（Esc）"
            setAccessibilityHelp("點任意位置立即關閉，同一則內容不再顯示；不會標記待辦完成")
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func invokeAction(_ sender: NSButton) {
        guard isCurrent(), let action = selectors[ObjectIdentifier(sender)], let actionTarget else { return }
        NSApp.sendAction(action, to: actionTarget, from: sender)
    }
    @objc private func closeBubble() { if isCurrent() { onClose?() } }
    override func cancelOperation(_ sender: Any?) { closeBubble() }
    override func accessibilityPerformPress() -> Bool {
        guard clickToDismiss, isCurrent() else { return super.accessibilityPerformPress() }
        closeBubble(); return true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { clickToDismiss || super.acceptsFirstMouse(for: event) }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if clickToDismiss {
            if let button = hit as? NSButton, buttons.contains(where: { $0 === button }) { return button }
            return self
        }
        return hit
    }
    override func scrollWheel(with event: NSEvent) {
        if clickToDismiss { textScroll.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }
    func showFeedback(_ text: String, failed: Bool = false) {
        feedbackLabel.stringValue = text
        feedbackLabel.textColor = failed ? .systemRed : .secondaryLabelColor
        feedbackLabel.isHidden = text.isEmpty
        update(fullText)
    }

    func update(_ text: String) {
        typing?.invalidate(); typing = nil
        fullText = text
        label.stringValue = text
        setAccessibilityLabel(text)
        let textSize = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: maxTextWidth, height: 10_000)) ?? .zero
        let captionSize = caption?.intrinsicContentSize ?? .zero
        let longestAction = buttons.map { $0.frame.width }.max() ?? 0
        let toolsWidth = CGFloat(navigationButtons.count + (closeButton == nil ? 0 : 1)) * 32
        let inlineToolsWidth = caption == nil ? toolsWidth : 0
        let allActionsWidth = buttons.reduce(CGFloat(0)) { $0 + $1.frame.width + 8 } - 8
        let inner = min(maxTextWidth, max(textSize.width + inlineToolsWidth, min(captionSize.width + toolsWidth, maxTextWidth), longestAction,
                                          min(allActionsWidth, maxTextWidth), toolsWidth,
                                          previewImage.image == nil ? 48 : 240)).rounded(.up)
        var actionRows: [[NSButton]] = [[]]
        var rowWidth: CGFloat = 0
        for button in buttons {
            let nextWidth = rowWidth + (rowWidth == 0 ? 0 : 8) + button.frame.width
            if nextWidth > inner && !actionRows[actionRows.count - 1].isEmpty {
                actionRows.append([])
                rowWidth = 0
            }
            actionRows[actionRows.count - 1].append(button)
            rowWidth += (rowWidth == 0 ? 0 : 8) + button.frame.width
        }
        let textWidth = max(1, inner - inlineToolsWidth)
        var textHeight = (label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 10_000)).height ?? textSize.height).rounded(.up)
        let feedbackHeight = feedbackLabel.isHidden ? 0 : (feedbackLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: 10_000)).height ?? 16).rounded(.up) + 6
        let actionsHeight: CGFloat = (buttons.isEmpty ? 0 : CGFloat(actionRows.count) * 34) + feedbackHeight
        let captionWidth = max(1, inner - toolsWidth)
        let captionHeight = max(caption != nil && toolsWidth > 0 ? 28 : 0,
            caption.map { ($0.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: captionWidth, height: 10_000)).height ?? captionSize.height).rounded(.up) + 4 } ?? 0)
        let chromeHeight = tail + padBottom + actionsHeight + captionHeight + padTop
        let pictureBudget = max(0, maxBubbleHeight - chromeHeight - min(textHeight, 72))
        let pictureHeight: CGFloat = previewImage.image == nil || pictureBudget < 40 ? 0 : min(156, pictureBudget)
        previewImage.isHidden = pictureHeight == 0
        let fixedHeight = tail + padBottom + actionsHeight + pictureHeight + captionHeight + padTop
        let availableTextHeight = max(1, maxBubbleHeight - fixedHeight)
        let hasOverflow = textHeight > availableTextHeight + 1
        let documentWidth = hasOverflow ? max(1, textWidth - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)) : textWidth
        if hasOverflow {
            textHeight = (label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: documentWidth, height: 10_000)).height ?? textHeight).rounded(.up)
        }
        let visibleTextHeight = min(textHeight, availableTextHeight)
        let bodyHeight = max(visibleTextHeight, inlineToolsWidth > 0 ? 28 : 0)
        setFrameSize(NSSize(width: inner + padX * 2, height: fixedHeight + bodyHeight))
        for (rowIndex, row) in actionRows.enumerated() {
            var x = padX
            let y = tail + padBottom + CGFloat(actionRows.count - rowIndex - 1) * 34
            for button in row {
                button.setFrameOrigin(NSPoint(x: x, y: y))
                x += button.frame.width + 8
            }
        }
        feedbackLabel.frame = NSRect(x: padX, y: tail + padBottom + actionsHeight - feedbackHeight,
                                     width: inner, height: max(0, feedbackHeight - 6))
        previewImage.frame = NSRect(x: padX, y: tail + padBottom + actionsHeight + 4,
                                    width: inner, height: max(0, pictureHeight - 8))
        let textY = tail + padBottom + actionsHeight + pictureHeight
        textScroll.frame = NSRect(x: padX, y: textY + bodyHeight - visibleTextHeight, width: textWidth, height: visibleTextHeight)
        textScroll.hasVerticalScroller = hasOverflow
        textScroll.toolTip = textScroll.hasVerticalScroller ? "內容較長，可在此上下捲動閱讀全文" : nil
        label.frame = NSRect(x: 0, y: 0, width: documentWidth, height: textHeight)
        let top = label.isFlipped ? 0 : max(0, textHeight - visibleTextHeight)
        textScroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        textScroll.reflectScrolledClipView(textScroll.contentView)
        let headerY = textY + bodyHeight
        caption?.frame = NSRect(x: padX, y: headerY + 2, width: captionWidth, height: max(0, captionHeight - 4))
        var toolX = padX + inner - 28
        for button in ([closeButton].compactMap { $0 } + navigationButtons.reversed()) {
            let toolY = caption == nil ? headerY - 28 : headerY + max(0, (captionHeight - 28) / 2)
            button.setFrameOrigin(NSPoint(x: toolX, y: toolY))
            toolX -= 32
        }
        needsDisplay = true
    }
    func setPreviewImage(_ image: NSImage, alt: String) {
        previewImage.image = image
        previewImage.toolTip = alt
        previewImage.setAccessibilityLabel(alt)
        previewImage.isHidden = false
        update(fullText)
    }
    func fitAbovePet(height: CGFloat) {
        let limit = max(120, height)
        guard frame.height > limit + 1 else { return }
        maxBubbleHeight = min(maxBubbleHeight, limit)
        update(fullText)
    }
    func present(in panel: NSPanel, typewriter: Bool) {
        let target = panel.frame
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx: 0, dy: -6), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
        let characters = Array(fullText)
        guard typewriter, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, characters.count > 1 else { return }
        var shown = 0
        label.stringValue = ""
        let timer = Timer(timeInterval: 0.028, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                shown = min(characters.count, shown + (characters.count > 60 ? 2 : 1))
                self.label.stringValue = String(characters[..<shown])
                if shown == characters.count { timer.invalidate(); self.typing = nil }
            }
        }
        typing = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func finishTyping() {
        typing?.invalidate(); typing = nil
        label.stringValue = fullText
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = dark ? NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.2, alpha: 0.97) : NSColor(calibratedWhite: 1, alpha: 0.97)
        let path = shape()
        fill.setFill(); path.fill()
        let border = tone == .whisper ? NSColor(white: dark ? 1 : 0, alpha: dark ? 0.14 : 0.1) : Self.accent(tone).withAlphaComponent(0.85)
        border.setStroke(); path.lineWidth = tone == .whisper ? 1 : 1.5; path.stroke()
    }
    private func shape() -> NSBezierPath {
        let b = NSRect(x: 1, y: tail, width: bounds.width - 2, height: bounds.height - tail - 1), r = radius
        let x = min(max(tailX, b.minX + r + 7), b.maxX - r - 7), lean: CGFloat = tailOnLeft ? -6 : 6
        let path = NSBezierPath()
        path.move(to: NSPoint(x: b.minX + r, y: b.minY))
        path.line(to: NSPoint(x: x - 7, y: b.minY))
        path.curve(to: NSPoint(x: x + lean, y: 1), controlPoint1: NSPoint(x: x - 3, y: b.minY), controlPoint2: NSPoint(x: x + lean * 0.4, y: b.minY - 4))
        path.curve(to: NSPoint(x: x + 7, y: b.minY), controlPoint1: NSPoint(x: x + lean * 0.2, y: b.minY - 3), controlPoint2: NSPoint(x: x + 3, y: b.minY))
        path.line(to: NSPoint(x: b.maxX - r, y: b.minY))
        path.appendArc(withCenter: NSPoint(x: b.maxX - r, y: b.minY + r), radius: r, startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: b.maxX, y: b.maxY - r))
        path.appendArc(withCenter: NSPoint(x: b.maxX - r, y: b.maxY - r), radius: r, startAngle: 0, endAngle: 90)
        path.line(to: NSPoint(x: b.minX + r, y: b.maxY))
        path.appendArc(withCenter: NSPoint(x: b.minX + r, y: b.maxY - r), radius: r, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: b.minX, y: b.minY + r))
        path.appendArc(withCenter: NSPoint(x: b.minX + r, y: b.minY + r), radius: r, startAngle: 180, endAngle: 270)
        path.close()
        return path
    }
    override func mouseDown(with event: NSEvent) {
        if clickToDismiss { closeBubble() }
        else { finishTyping(); onClick?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        if clickToDismiss { closeBubble() } else { super.rightMouseDown(with: event) }
    }
}

@MainActor
extension PetApp {
    @discardableResult
    func showBubble(_ message: String, title: String = "主動互動示範", action: String = "看這件事",
                    selector: Selector = #selector(showWork), autoHide: TimeInterval? = nil,
                    secondary: (String, Selector)? = nil, more: [(String, Selector)] = [],
                    tone: SpeechBubbleView.Tone = .whisper, overDashboard: Bool = false,
                    navigation: [(String, Selector)] = [], feedback: String? = nil,
                    dismissalReceipt: String? = nil, sourceAction: (() -> Void)? = nil,
                    readSources: [InboxMessage] = [], sourceOverview: Bool = false,
                    sourceLabel: String = "來源與詳細資訊 ↗") -> Bool {
        let receipt = dismissalReceipt ?? BubbleDismissals.text(message)
        guard !dismissedBubbles.contains(receipt),
              !readSources.contains(where: { dismissedBubbles.hasRead($0) }),
              sourceOverview || !readSources.isEmpty || !dismissedBubbles.contains(BubbleDismissals.text(message)),
              overDashboard || !dashboardInUse else { return false }
        visibleBubbleReceipt = receipt
        visibleBubbleReadSources = readSources
        visibleBubbleSourceAction = sourceAction ?? { [weak self] in self?.showActivity() }
        invitationMessage = nil
        let keepKeyboardFocus = bubble?.isKeyWindow == true
        bubble?.orderOut(nil)
        sessionWatch.list?.orderOut(nil)
        bubbleTimer?.invalidate()
        var actions = action.isEmpty ? [] : [(action, selector)]
        if let secondary { actions.append(secondary) }
        actions += more
        let area = pet.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 700)
        let view = SpeechBubbleView(message: message, caption: tone == .whisper && navigation.isEmpty ? nil : title,
                                    tone: tone, actions: [(sourceLabel, #selector(openVisibleBubbleSource))], target: self,
                                    maxTextWidth: max(80, min(SpeechBubbleView.preferredTextWidth, area.width - 48)),
                                    maxBubbleHeight: max(120, min(680, area.height - 48)),
                                    navigation: navigation, onClose: { [weak self] in self?.dismissBubbleImmediately() },
                                    clickToDismiss: true)
        view.isCurrent = { [weak self, weak view] in
            guard let self, let view else { return false }
            return self.bubbleView === view && self.bubble?.isVisible == true
        }
        if let feedback { view.showFeedback(feedback) }
        let panel = floating(size: view.frame.size)
        panel.acceptsKeyboardFocus = true
        panel.autorecalculatesKeyViewLoop = true
        panel.initialFirstResponder = view.subviews.compactMap { $0 as? NSButton }.first
        panel.hasShadow = true
        panel.title = title
        panel.contentView = view
        bubble = panel; bubbleView = view
        placeBubble()
        view.present(in: panel, typewriter: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        startBubbleCarousel()
        if keepKeyboardFocus { panel.makeKeyAndOrderFront(nil) }
        if dismissalReceipt == nil, let autoHide, message.count <= 120, view.frame.height < area.height - 48 {
            bubbleTimer = Timer.scheduledTimer(withTimeInterval: autoHide, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideBubble() }
            }
        }
        return true
    }
    @objc func openVisibleBubbleSource() {
        let action = visibleBubbleSourceAction
        dismissBubbleImmediately()
        action?()
    }
    func updateBubble(_ text: String) {
        guard let view = bubbleView, bubble?.isVisible == true else { return }
        bubbleReadingStarted = Date()
        if displayedAlertPanel !== bubble { visibleBubbleReceipt = BubbleDismissals.text(text) }
        view.update(text)
        placeBubble()
    }
    func placeBubble() {
        guard let panel = bubble, let view = bubbleView,
              let area = pet.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let drawing = character.visibleSpriteBounds.offsetBy(dx: pet.frame.minX + character.frame.minX,
                                                               dy: pet.frame.minY + character.frame.minY)
        let headY = drawing.maxY + 12 + (sessionWatch.badge?.frame.height ?? 0)
        view.fitAbovePet(height: area.maxY - headY - 12)
        let size = view.frame.size
        let ear = min(34, drawing.width / 4)
        let right = drawing.midX + ear - view.tailInset + size.width <= area.maxX
        let tip = NSPoint(x: drawing.midX + (right ? ear : -ear), y: headY)
        var origin = NSPoint(x: tip.x - (right ? view.tailInset : size.width - view.tailInset), y: tip.y)
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = max(area.minY, min(origin.y, area.maxY - size.height))
        view.tailOnLeft = right
        view.tailX = tip.x - origin.x
        let next = NSRect(origin: origin, size: size)
        if abs(panel.frame.minX - next.minX) > 1 || abs(panel.frame.minY - next.minY) > 1 ||
           abs(panel.frame.width - next.width) > 1 || abs(panel.frame.height - next.height) > 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().setFrame(next, display: true)
            }
        }
    }
    @objc func hideBubble() {
        bubbleRotationTimer?.invalidate()
        invitationMessage = nil
        bubbleTimer?.invalidate()
        guard let panel = bubble, panel.isVisible else { return }
        bubbleView?.finishTyping()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        })
    }
    func dismissBubbleImmediately() {
        rememberVisibleBubbleDismissal()
        bubbleRotationTimer?.invalidate()
        bubbleTimer?.invalidate()
        bubbleView?.finishTyping()
        bubble?.orderOut(nil)
        dismissBubble()
    }
}
