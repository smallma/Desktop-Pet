import AppKit

struct OnlineDialogue: Decodable {
    let id: String
    let source: String
    let message: String
    let timestamp: String
    let formatVersion: Int
    let sourceURL: String?
    let imageURL: String?
    let imageAlt: String?
    let sourceTimestamp: String?
    let sourceName: String?
    let category: String?
    let headline: String?
    let newsPriority: Int?

    enum CodingKeys: String, CodingKey {
        case id, source, message, timestamp
        case formatVersion = "format_version"
        case sourceURL = "source_url"
        case imageURL = "image_url"
        case imageAlt = "image_alt"
        case sourceTimestamp = "source_timestamp"
        case sourceName = "source_name"
        case category, headline
        case newsPriority = "news_priority"
    }

    var priority: Int {
        if let newsPriority { return min(2, max(0, newsPriority)) }
        let text = ((headline ?? "") + " " + message).lowercased()
        if ["程式設計", "無障礙", "網頁效能", "人工智慧", "資安", "javascript", "typescript", "css", "react", "llm"].contains(where: text.contains) { return 2 }
        return ["科技", "AI與開發", "ai-tools", "software-engineering"].contains(category ?? "") ? 1 : 0
    }
    var newsLabel: String { priority == 2 ? "工作相關新聞" : priority == 1 ? "科技新聞" : "一般新聞" }

    var date: Date? { NewsPolicy.date(timestamp) }
    var link: URL? {
        guard let sourceURL, let url = URL(string: sourceURL), url.scheme == "https",
              let host = url.host, !host.isEmpty, host != "localhost" else { return nil }
        return url
    }
    var picture: URL? {
        guard let imageURL, let url = URL(string: imageURL), url.scheme == "https",
              let host = url.host, !host.isEmpty, host != "localhost" else { return nil }
        return url
    }
    var isUsable: Bool { isUsable(now: Date()) }
    func isUsable(now: Date) -> Bool {
        guard formatVersion == 2, !id.isEmpty,
              (source == "horizon" || source == "rss" || source == "x" || source == "instagram" || source == "dcard:food" || source == "dcard:talk"),
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.count <= 240, let date else { return false }
        return NewsPolicy.isToday(date, now: now) && NewsPolicy.isToday(sourceTimestamp.flatMap(NewsPolicy.date), now: now)
    }
}

@MainActor
extension PetApp {
    var dialogueFile: URL {
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DesktopPetShare/pet_dialogues.json")
    }
    var onlineUnspokenCount: Int {
        guard let data = try? Data(contentsOf: dialogueFile),
              let items = try? JSONDecoder().decode([OnlineDialogue].self, from: data) else { return 0 }
        let shown = Set(preferences.stringArray(forKey: "onlineShownIDs") ?? [])
        return items.filter { $0.isUsable && !shown.contains($0.id) && !onlineSourceWasShown($0) }.count
    }
    func onlineSourceWasShown(_ item: OnlineDialogue) -> Bool {
        let receipt = item.link.map(BubbleDismissals.onlineSource)
        let shown = preferences.stringArray(forKey: "onlineShownSources.v1") ?? []
        return (receipt.map { shown.contains($0) || dismissedBubbles.contains($0) } ?? false) ||
            onlineContentWasShown(message: item.message, headline: item.headline)
    }
    func onlineContentReceipts(message: String, headline: String?, now: Date = Date()) -> [String] {
        let day = NewsPolicy.dayKey(now)
        var result = [BubbleDismissals.fingerprint(["news-text", day, BubbleDismissals.text(message)])]
        if var title = headline, !title.isEmpty {
            if let range = title.range(of: " - ", options: .backwards) { title = String(title[..<range.lowerBound]) }
            title = title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            result.append(BubbleDismissals.fingerprint(["news-headline", day, title]))
        }
        return result
    }
    func onlineContentWasShown(message: String, headline: String?) -> Bool {
        let shown = Set(preferences.stringArray(forKey: "onlineShownContent.v1") ?? [])
        return onlineContentReceipts(message: message, headline: headline).contains(where: shown.contains)
    }
    func pollOnlineDialogues(now: Date) {
        guard chatterModes.contains(.news), observing else { return }
        guard now.timeIntervalSince(lastDialoguePoll) >= 60 else { return }
        lastDialoguePoll = now
        guard let data = try? Data(contentsOf: dialogueFile),
              let items = try? JSONDecoder().decode([OnlineDialogue].self, from: data) else { return }
        let current = items.filter { $0.isUsable(now: now) }.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
        }
        let shown = preferences.stringArray(forKey: "onlineShownIDs") ?? []
        var sources = Set(preferences.stringArray(forKey: "onlineShownSources.v1") ?? [])
        for item in items where shown.contains(item.id) {
            if let link = item.link { sources.insert(BubbleDismissals.onlineSource(link)) }
        }
        preferences.set(sources.sorted(), forKey: "onlineShownSources.v1")
        guard !arbiter.waiting.contains(where: { $0.kind == "online" }),
              jarvis.current?.kind != "online" || bubble?.isVisible != true else { return }
        guard unreadWorkMessages(now).isEmpty, inbox?.hasUnprocessedFiles != true,
              !arbiter.waiting.contains(where: \.isWork), !jarvis.interruptedAlerts.contains(where: { $0.alert.isWork }),
              jarvis.current?.isWork != true else { return }
        let unshown = current.filter { !shown.contains($0.id) && !onlineSourceWasShown($0) }
        let lastSource = preferences.string(forKey: "onlineLastSource")
        guard let highest = unshown.first?.priority else { return }
        let relevant = unshown.filter { $0.priority == highest }
        guard let item = relevant.first(where: { $0.source.split(separator: ":").first.map(String.init) != lastSource }) ?? relevant.first else { return }
        let gap: TimeInterval
        switch chatterLevel {
        case .chatty: gap = 60
        case .often: gap = 3 * 60
        case .rare: gap = 10 * 60
        }
        guard now.timeIntervalSince(lastOnlineSpeech) >= gap else { return }
        let sourceName = item.source == "horizon" ? "Horizon · \(item.sourceName ?? "新聞")" : item.source.hasPrefix("dcard:") ? "Dcard" :
            (["rss": item.sourceName ?? "RSS", "x": "X", "instagram": "Instagram"][item.source] ?? "網路資訊")
        arbiter.submit(JarvisAlert(kind: "online", key: "online:" + item.id, level: .green,
                                   title: "\(item.newsLabel) · \(sourceName)", message: item.message,
                                   evidence: "公開來源 \(item.source)；匯入 \(item.timestamp)" + (item.sourceTimestamp.map { "；原文 \($0)" } ?? ""),
                                   link: item.link, image: item.picture, imageAlt: item.imageAlt,
                                   expiresAt: NewsPolicy.endOfDay(now), onlineHeadline: item.headline), now: now)
        deliverJarvis(idle: CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                                    eventType: CGEventType(rawValue: UInt32.max)!))
    }

    func markOnlineDialogueShown(_ key: String, link: URL? = nil, message: String? = nil, headline: String? = nil) {
        guard key.hasPrefix("online:") else { return }
        var shown = preferences.stringArray(forKey: "onlineShownIDs") ?? []
        let id = String(key.dropFirst("online:".count))
        guard !shown.contains(id) else { return }
        shown.removeAll { $0 == id }
        shown.append(id)
        preferences.set(Array(shown.suffix(200)), forKey: "onlineShownIDs")
        if let link {
            var sources = Set(preferences.stringArray(forKey: "onlineShownSources.v1") ?? [])
            sources.insert(BubbleDismissals.onlineSource(link))
            preferences.set(sources.sorted(), forKey: "onlineShownSources.v1")
        }
        if let message {
            var content = Set(preferences.stringArray(forKey: "onlineShownContent.v1") ?? [])
            content.formUnion(onlineContentReceipts(message: message, headline: headline))
            preferences.set(content.sorted(), forKey: "onlineShownContent.v1")
        }
        let day = NewsPolicy.dayKey(Date())
        let count = preferences.string(forKey: "onlineDailyDay") == day ? preferences.integer(forKey: "onlineDailyCount") : 0
        preferences.set(day, forKey: "onlineDailyDay")
        preferences.set(count + 1, forKey: "onlineDailyCount")
        preferences.set(id.split(separator: ":").first.map(String.init), forKey: "onlineLastSource")
        lastOnlineSpeech = Date()
        preferences.set(lastOnlineSpeech, forKey: "onlineLastSpokenAt")
    }
    func onlineAlertWasShown(_ alert: JarvisAlert) -> Bool {
        guard alert.kind == "online" else { return false }
        if onlineContentWasShown(message: alert.message, headline: alert.onlineHeadline) { return true }
        if let link = alert.link,
           (preferences.stringArray(forKey: "onlineShownSources.v1") ?? []).contains(BubbleDismissals.onlineSource(link)) { return true }
        guard alert.key.hasPrefix("online:") else { return false }
        return (preferences.stringArray(forKey: "onlineShownIDs") ?? []).contains(String(alert.key.dropFirst(7)))
    }
}
