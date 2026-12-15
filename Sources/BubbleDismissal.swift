import Foundation
import CryptoKit

final class BubbleDismissals {
    static let preferenceKey = "dismissedBubbleReceipts.v1"
    private let preferences: UserDefaults
    private var receipts: Set<String>

    init(preferences: UserDefaults) {
        self.preferences = preferences
        receipts = Set(preferences.stringArray(forKey: Self.preferenceKey) ?? [])
    }
    static func fingerprint(_ parts: [String]) -> String {
        let data = try! JSONEncoder().encode(parts)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func text(_ text: String) -> String {
        fingerprint(["text", text.split(whereSeparator: \.isWhitespace).joined(separator: " ")])
    }
    static func source(_ message: InboxMessage) -> String {
        fingerprint(["source", message.kind, message.id])
    }
    static func sourceContent(_ message: InboxMessage) -> String {
        fingerprint(["source-content-v2", message.kind, message.thread, message.sender, message.subject,
                     message.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")])
    }
    static func onlineSource(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.fragment = nil
        parts.queryItems = parts.queryItems?.filter { !$0.name.lowercased().hasPrefix("utm_") && !["fbclid", "gclid"].contains($0.name.lowercased()) }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        return fingerprint(["online-source-v1", parts.string ?? url.absoluteString])
    }
    func hasRead(_ message: InboxMessage) -> Bool {
        contains(Self.source(message)) || contains(Self.sourceContent(message))
    }
    static func alert(_ alert: JarvisAlert, page: Int = 0) -> String {
        if let receipt = alert.displayReceipt { return receipt }
        if alert.kind == "online", let link = alert.link { return onlineSource(link) }
        if let ref = alert.ref(on: page) { return source(ref) }
        if !alert.refs.isEmpty {
            return fingerprint(["overview"] + alert.refs.map(source).sorted())
        }
        if let reminder = alert.scheduledReminder {
            return fingerprint(["schedule", reminder.item.id, String(reminder.item.due.timeIntervalSince1970)])
        }
        if let revision = alert.conversationRevision {
            return fingerprint(["conversation", alert.conversationThread ?? "", revision])
        }
        return fingerprint(["alert", alert.kind, alert.link?.absoluteString ?? "", text(alert.message)])
    }
    func contains(_ receipt: String) -> Bool { receipts.contains(receipt) }
    func record(_ receipt: String) {
        guard receipts.insert(receipt).inserted else { return }
        preferences.set(receipts.sorted(), forKey: Self.preferenceKey)
    }
}

@MainActor
extension PetApp {
    func undismissedAlert(_ alert: JarvisAlert, now: Date = Date()) -> JarvisAlert? {
        guard (alert.expiresAt ?? .distantFuture) > now else { return nil }
        if let source = alert.messageSource, dismissedBubbles.hasRead(source) { return nil }
        if alert.refs.isEmpty {
            guard !dismissedBubbles.contains(BubbleDismissals.alert(alert)),
                  !dismissedBubbles.contains(BubbleDismissals.text(alert.message)) else { return nil }
            return alert
        }
        var result = alert
        result.refs.removeAll { !Inbox.isRecent($0.time, now: now) || dismissedBubbles.hasRead($0) }
        guard !result.refs.isEmpty else { return nil }
        return result
    }
    func rememberVisibleBubbleDismissal() {
        guard bubble?.isVisible == true, let receipt = visibleBubbleReceipt else { return }
        dismissedBubbles.record(receipt)
        if let view = bubbleView { dismissedBubbles.record(BubbleDismissals.text(view.fullText)) }
        for ref in visibleBubbleReadSources {
            dismissedBubbles.record(BubbleDismissals.source(ref))
            dismissedBubbles.record(BubbleDismissals.sourceContent(ref))
        }
        if displayedAlertPanel === bubble, let ref = currentAlertRef {
            dismissedBubbles.record(BubbleDismissals.source(ref))
            dismissedBubbles.record(BubbleDismissals.sourceContent(ref))
        }
        arbiter.filterPending { self.undismissedAlert($0) }
        jarvis.interruptedAlerts = jarvis.interruptedAlerts.compactMap { saved in
            guard let alert = undismissedAlert(saved.alert) else { return nil }
            return (alert, alert.refs == saved.alert.refs ? saved.page : 0)
        }
        if displayedAlertPanel === bubble, let current = jarvis.current,
           let remaining = undismissedAlert(current) {
            jarvis.interruptedAlerts.removeAll { $0.alert.key == remaining.key }
            jarvis.interruptedAlerts.append((remaining, remaining.hasOverviewPage ? 1 : 0))
        }
    }
}
