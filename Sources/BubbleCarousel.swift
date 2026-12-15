import AppKit

@MainActor
extension PetApp {
    static func bubbleReadingDuration(_ text: String) -> TimeInterval {
        min(30, max(12, Double(text.count) / 8))
    }

    func startBubbleCarousel() {
        bubbleRotationTimer?.invalidate()
        bubbleReadingStarted = Date()
        bubbleRotationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.bubble?.isVisible == true else { return }
                self.deliverJarvis(idle: 20)
            }
        }
    }

    @discardableResult
    func rotateBubbleIfNeeded(now: Date = Date(), pointerInside: Bool? = nil) -> Bool {
        guard let panel = bubble, panel.isVisible, let view = bubbleView else { return false }
        let hovering = pointerInside ?? panel.frame.contains(NSEvent.mouseLocation)
        let current = displayedAlertPanel === panel ? jarvis.current : nil
        let hasExpiredSource = current?.ref(on: jarvis.currentPage).map { !Inbox.isRecent($0.time, now: now) } ?? false
        let hasExpiredOverview = current?.ref(on: jarvis.currentPage) == nil &&
            (current?.refs.contains { !Inbox.isRecent($0.time, now: now) } ?? false)
        let expired = (current?.expiresAt ?? .distantFuture) <= now || hasExpiredSource || hasExpiredOverview
        if !expired, hovering || manualReplyActive || dashboardInUse || petMenuOpen ||
              character.isDragging || perimeterSprint != nil || !sessionAvailable || quiet {
            bubbleReadingStarted = now
            return false
        }
        guard expired || now.timeIntervalSince(bubbleReadingStarted) >= Self.bubbleReadingDuration(view.fullText) else { return false }
        guard current?.kind == "online" || expired || !arbiter.waiting.isEmpty || !jarvis.interruptedAlerts.isEmpty || (current?.pageCount ?? 0) > 1 else { return false }
        if let current, current.kind != "online", let remaining = undismissedAlert(current, now: now) {
            jarvis.interruptedAlerts.removeAll { $0.alert.key == remaining.key }
            let page = remaining.refs == current.refs ? (jarvis.currentPage + 1) % remaining.pageCount : 0
            jarvis.interruptedAlerts.append((remaining, page))
        } else if current == nil, let receipt = visibleBubbleReceipt, !dismissedBubbles.contains(receipt) {
            let saved = JarvisAlert(kind: "dialogue", key: "dialogue:" + receipt, level: .green,
                                    title: panel.title, message: view.fullText, evidence: "尚未關閉的對話",
                                    displayReceipt: receipt)
            jarvis.interruptedAlerts.removeAll { $0.alert.key == saved.key }
            jarvis.interruptedAlerts.append((saved, 0))
        }
        jarvis.current = nil
        jarvis.currentPage = 0
        displayedAlertPanel = nil
        bubbleTimer?.invalidate()
        bubbleRotationTimer?.invalidate()
        view.finishTyping()
        panel.orderOut(nil)
        return true
    }
}
