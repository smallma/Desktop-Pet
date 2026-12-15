import AppKit

@MainActor extension PetApp {
    func invalidateRelatedConversationAlerts(changed thread: String) {
        func stale(_ alert: JarvisAlert) -> Bool {
            !alert.relatedThreads.isEmpty && !conversationAlertIsCurrent(alert)
        }
        for alert in arbiter.waiting where stale(alert) {
            arbiter.removePending(kind: alert.kind)
        }
        jarvis.interruptedAlerts.removeAll { stale($0.alert) }
        if let current = jarvis.current, stale(current) {
            if displayedAlertPanel === bubble { finishCurrentAlert() } else { jarvis.current = nil }
        }
    }

    func catchUpRelatedConversations() async {
        guard companionProfile.reviewReplies, let store = inbox?.store else { return }
        let now = Date()
        let candidates = store.conversations().filter {
            ($0.last?.time ?? .distantPast) > now.addingTimeInterval(-12 * 3600)
        }
        var reviewed = 0
        for history in candidates {
            guard observing, sessionAvailable, reviewed < 4 else { return }
            guard let thread = history.last?.thread else { continue }
            let context = store.relatedContext(thread: thread, now: now)
            guard context.isUseful, store.relatedReview(thread)?.revision != context.revision else { continue }
            reviewed += 1
            await reviewRelatedConversation(thread)
        }
    }

    func reviewRelatedConversation(_ thread: String) async {
        guard companionProfile.reviewReplies, let store = inbox?.store, observing, sessionAvailable else { return }
        let context = store.relatedContext(thread: thread)
        guard context.isUseful, store.relatedReview(thread)?.revision != context.revision,
              (context.primary.last?.time ?? .distantPast) > Date().addingTimeInterval(-12 * 3600) else { return }
        do {
            let result = try await localModel.reviewRelatedConversation(context)
            guard !Task.isCancelled, observing, sessionAvailable, companionProfile.reviewReplies,
                  inbox?.hasUnprocessedFiles == false,
                  store.relatedContext(thread: thread).revision == context.revision else { return }
            guard !result.actionable || result.validated(in: context) else {
                appendObservation("跨 Teams／Outlook 比對：雙方引文、關聯或最新進展不足，沒有據此提示你說錯。")
                return
            }
            try store.saveRelatedReview(.init(revision: context.revision, assessment: result, checkedAt: Date()), thread: thread)
            guard result.actionable,
                  let primary = context.primary.first(where: { ThreadContext.sourceID($0) == result.primaryID }),
                  let related = context.related.first(where: { ThreadContext.sourceID($0) == result.relatedID }) else {
                appendObservation("跨 Teams／Outlook 比對：\(result.state.rawValue)，沒有可核對的新差異。")
                return
            }
            func label(_ message: InboxMessage) -> String {
                let time = DateFormatter.localizedString(from: message.time, dateStyle: .short, timeStyle: .short)
                return "\(message.source) · \(Inbox.isOutgoing(message) ? "你的回覆" : message.who) · \(time)"
            }
            let latestSourceTime = max(primary.time, related.time)
            guard Inbox.isRecent(latestSourceTime, now: Date()) else { return }
            let evidence = "\(label(primary))：\(result.primaryQuote)\n\(label(related))：\(result.relatedQuote)"
            let pairKey = [result.primaryID, result.relatedID].sorted().joined(separator: "-")
            arbiter.submit(JarvisAlert(kind: "related:\(thread)", key: "related:\(pairKey)", level: .orange,
                title: "對話串聯 · 需要核對", message: result.message + "\n\n" + evidence,
                evidence: evidence, conversationThread: thread, conversationRevision: context.revision,
                relatedThreads: context.threads.sorted(), relatedSourceThread: related.thread,
                displayReceipt: BubbleDismissals.fingerprint(["related-review", pairKey]),
                expiresAt: Inbox.notificationExpiry(latestSourceTime)), now: Date())
            deliverJarvis(idle: 0)
        } catch is DecodingError {
            try? store.saveRelatedReview(.init(revision: context.revision, assessment: .unknown, checkedAt: Date()), thread: thread)
            appendObservation("跨對話模型未提供完整的雙方引文，沒有發出提醒；來源更新後再核對。")
        } catch {
            inbox?.retryReview(thread, after: error is CancellationError ? 0 : 60)
            if !(error is CancellationError) {
                appendObservation("跨 Teams／Outlook 比對尚未完成，保留來源稍後重試；未產生差異結論。")
            }
        }
    }
}
