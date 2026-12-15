import AppKit
import UserNotifications

enum CodexResetMonitor {
    static var handle: String {
        let value = UserDefaults.standard.string(forKey: "resetSourceHandle") ?? ""
        return value.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) == nil ? "" : value
    }
    static var since: Date { Date().addingTimeInterval(-86400) }
    static let indexes = [
        "https://codex-resets.com/",
        "https://opentherank.com/codex-reset/",
        "https://codexreset.org/"
    ]

    struct Post {
        let id: String
        let text: String
        let date: Date
        let state: String
        let scope: String
        let action: String
        let link: URL
    }

    private struct Embed: Decodable {
        let author_url: String
        let html: String
    }

    static func date(for id: String) -> Date? {
        guard let value = UInt64(id), value > (1 << 22) else { return nil }
        let millis = (value >> 22) + 1_288_834_974_657
        return Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
    }

    static func ids(in html: String) -> [String] {
        let normalized = html.replacingOccurrences(of: "\\/", with: "/")
        let expression = try! NSRegularExpression(pattern: #"(?:x\.com|twitter\.com)/\#(handle)/status/([0-9]{15,20})"#, options: [.caseInsensitive])
        let ns = normalized as NSString
        let all = expression.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        return Array(Set(all.map { ns.substring(with: $0.range(at: 1)) })).sorted { $0 > $1 }
    }

    private static func plainText(from html: String) -> String? {
        guard let start = html.range(of: "<p "),
              let open = html.range(of: ">", range: start.lowerBound..<html.endIndex),
              let end = html.range(of: "</p>", range: open.upperBound..<html.endIndex) else { return nil }
        var value = String(html[open.upperBound..<end.lowerBound])
        value = value.replacingOccurrences(of: "<br>", with: "\n")
            .replacingOccurrences(of: "<br/>", with: "\n")
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (entity, replacement) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"] {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        value = value.replacingOccurrences(of: #"&#(\d+);"#, with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func classify(id: String, author: String, html: String, now: Date) -> Post? {
        guard author == "https://x.com/\(handle)" || author == "https://twitter.com/\(handle)",
              let date = date(for: id), date >= since, date <= now.addingTimeInterval(300),
              let words = plainText(from: html), !words.isEmpty else { return nil }
        let text = words.lowercased()
        guard !["no reset", "not resetting", "won't reset", "will not reset", "reset is cancelled"].contains(where: text.contains) else { return nil }
        let banked = text.contains("banked reset") || text.contains("reset credit") || text.contains("reset into")
        let full = text.contains("reset usage") || text.contains("usage limits") && text.contains("reset")
            || text.contains("reset all") || text.contains("reset has been processed")
            || text.contains("resets all propagated") || text.contains("global reset")
        guard banked || full else { return nil }
        let planned = ["will ", "going to ", "coming ", "landing ", "loading ", "tomorrow", "next hour", "we plan", "resetting", "crediting"].contains { text.contains($0) }
        let completed = ["has been processed", "have reset", "have now reset", "has landed", "landed across", "all propagated", "are reset", "reset all propagated", "is available", "has been credited"].contains { text.contains($0) }
        let eligibility = text.contains("eligib") || text.contains("qualif")
        guard completed || planned || eligibility else { return nil }
        let state = banked ? (completed ? "可領取" : "預告") : (completed ? "已執行" : "預告")
        let scope: String
        if text.contains("plus") && text.contains("pro") && text.contains("business") { scope = "Plus／Pro／Business" }
        else if text.contains("paid") && text.contains("codex") && text.contains("chatgpt work") { scope = "Codex／ChatGPT Work 付費帳號" }
        else if text.contains("paid") { scope = "付費帳號" }
        else if text.contains("codex") && text.contains("chatgpt work") { scope = "Codex／ChatGPT Work" }
        else if text.contains("all accounts") || text.contains("everyone") { scope = "所有帳號（依原文）" }
        else { scope = "原文未明示" }
        let action = eligibility ? "開啟原文確認你的方案資格。" :
            banked ? "到 Codex 的 Usage 查看是否可用。" : "到 Codex 的 Usage 確認你的額度。"
        return Post(id: id, text: words, date: date, state: state, scope: scope, action: action,
                    link: URL(string: "https://x.com/\(handle)/status/\(id)")!)
    }

    static func parseEmbed(id: String, data: Data, now: Date) -> Post? {
        guard let embed = try? JSONDecoder().decode(Embed.self, from: data) else { return nil }
        return classify(id: id, author: embed.author_url, html: embed.html, now: now)
    }

    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 800_000 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func check(now: Date, seen: Set<String>) async -> (posts: [Post], sources: Int) {
        var candidates: Set<String> = []
        var sources = 0
        for address in indexes {
            guard !Task.isCancelled else { return ([], sources) }
            guard let url = URL(string: address), let data = try? await fetch(url),
                  let html = String(data: data, encoding: .utf8) else { continue }
            sources += 1
            for id in ids(in: html) where !seen.contains(id) {
                if let date = date(for: id), date >= since, date <= now.addingTimeInterval(300) {
                    candidates.insert(id)
                }
            }
        }
        var posts: [Post] = []
        for id in candidates.sorted(by: >).prefix(20) {
            guard !Task.isCancelled else { break }
            let encoded = "https://x.com/\(handle)/status/\(id)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            guard let url = URL(string: "https://publish.twitter.com/oembed?url=\(encoded)"),
                  let data = try? await fetch(url), let post = parseEmbed(id: id, data: data, now: now) else { continue }
            posts.append(post)
        }
        return (posts.sorted { $0.date < $1.date }, sources)
    }
}

@MainActor
extension PetApp {
    func startCodexMonitor() {
        UNUserNotificationCenter.current().delegate = self
        if codexMonitorEnabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        codexMonitorTimer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkCodexResets() }
        }
        codexMonitorTimer?.tolerance = 15
        RunLoop.main.add(codexMonitorTimer!, forMode: .common)
        checkCodexResets()
    }

    @objc func toggleCodexMonitor() {
        codexMonitorEnabled.toggle()
        preferences.set(codexMonitorEnabled, forKey: "codexResetMonitoringEnabled")
        if codexMonitorEnabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            checkCodexResets()
        } else {
            codexMonitorGeneration += 1
            codexMonitorTask?.cancel()
            codexMonitorTask = nil
            codexMonitorStatus = "已暫停"
        }
        refreshStatus()
    }

    @objc func checkCodexResetsNow() { checkCodexResets() }

    func checkCodexResets() {
        guard codexMonitorEnabled, sessionAvailable, codexMonitorTask == nil else { return }
        guard !CodexResetMonitor.handle.isEmpty else {
            codexMonitorStatus = "請設定要核對的公開帳號"
            refreshStatus()
            return
        }
        codexMonitorGeneration += 1
        let generation = codexMonitorGeneration
        codexMonitorTask = Task { [weak self] in
            guard let self else { return }
            let now = Date()
            let seen = Set(preferences.stringArray(forKey: "codexResetSeenIDs") ?? [])
            let result = await CodexResetMonitor.check(now: now, seen: seen)
            guard !Task.isCancelled, self.codexMonitorEnabled, self.sessionAvailable else {
                if self.codexMonitorGeneration == generation { self.codexMonitorTask = nil }
                return
            }
            guard self.codexMonitorGeneration == generation else { return }
            self.codexMonitorStatus = result.sources > 0 ? "上次檢查：\(self.clock(Date()))" : "來源暫時無法查詢"
            self.statusItem?.menu = self.makeMenu()
            if result.sources == 0 {
                self.codexMonitorFailures += 1
                if self.codexMonitorFailures >= 3 && !self.codexMonitorFailureNotified {
                    self.codexMonitorFailureNotified = true
                    self.presentJarvis(JarvisAlert(kind: "codexMonitorHealth", key: "codex-monitor-unavailable", level: .orange,
                        title: "Codex 監測來源中斷", message: "Codex 重置消息的公開來源連續三次讀取失敗。桌寵目前無法確認有沒有新公告，恢復後會繼續查。",
                        evidence: "連續三次查詢公開索引均失敗"))
                }
            } else {
                self.codexMonitorFailures = 0
                self.codexMonitorFailureNotified = false
            }
            for post in result.posts {
                var saved = self.preferences.stringArray(forKey: "codexResetSeenIDs") ?? []
                guard !saved.contains(post.id) else { continue }
                saved.append(post.id)
                self.preferences.set(Array(saved.suffix(500)), forKey: "codexResetSeenIDs")
                self.announceCodexReset(post)
            }
            self.codexMonitorTask = nil
        }
    }

    private func announceCodexReset(_ post: CodexResetMonitor.Post) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_TW")
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        formatter.dateFormat = "M/d HH:mm"
        let when = formatter.string(from: post.date)
        let message = "重要：Codex 額度重置\n\(post.state) · \(post.scope) · \(when)\n\(post.action)"
        presentJarvis(JarvisAlert(kind: "codexReset", key: "codex-reset-\(post.id)", level: .red,
                                  title: "重要：Codex 額度重置", message: message,
                                  evidence: "@\(CodexResetMonitor.handle) 原貼文；\(post.date)", link: post.link))
        let content = UNMutableNotificationContent()
        content.title = "重要：Codex 額度重置"
        content.body = "\(post.state) · \(post.scope) · \(when)。\(post.action)"
        content.sound = .default
        content.userInfo = ["url": post.link.absoluteString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "codex-reset-\(post.id)", content: content, trigger: nil))
    }
}

extension PetApp: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if let address = response.notification.request.content.userInfo["url"] as? String,
           let url = URL(string: address), url.scheme == "https", url.host == "x.com", url.path.hasPrefix("/\(CodexResetMonitor.handle)/status/") {
            Task { @MainActor in NSWorkspace.shared.open(url) }
        }
        completionHandler()
    }
}
