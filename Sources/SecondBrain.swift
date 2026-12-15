import AppKit
import SQLite3

struct BrainHit: Equatable, Identifiable {
    let uri: String
    let score: Double
    let kind: String
    let plain: String
    let vaultPath: String?
    var label: String? = nil
    var sourceURL: URL? = nil
    var id: String { uri }
    var open: URL? { obsidian ?? sourceURL }
    var kindName: String { ["memory": "記憶", "summary": "專案摘要", "link": "本機收藏"][kind] ?? "筆記" }
    var title: String {
        if let label { return label }
        let name = uri.split(separator: "/").last.map(String.init) ?? uri
        return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
    }
    var obsidian: URL? {
        guard let vaultPath else { return nil }
        var parts = URLComponents()
        parts.scheme = "obsidian"; parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "vault", value: "Notes"), URLQueryItem(name: "file", value: vaultPath)]
        return parts.url
    }

    static func clean(_ markdown: String) -> String {
        var text = markdown.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "^\\s*---\\n[\\s\\S]*?\\n---\\s*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "^\\s*#+\\s*(Summary|摘要)\\s*\\n", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s*(#+|[-*]|\\d+\\.)\\s+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[\\[([^\\]|]+)(\\|([^\\]]+))?\\]\\]", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "[`*_>]", with: "", options: .regularExpression)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    static func vaultPath(in markdown: String) -> String? {
        guard let range = markdown.range(of: "openviking-source:\\s*([^;\\n]+?)\\s*;", options: .regularExpression) else { return nil }
        let match = String(markdown[range])
        return match.replacingOccurrences(of: "openviking-source:", with: "").replacingOccurrences(of: ";", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
    static func query(title: String, app: String) -> String {
        var text = title
        for pattern in [" [-—] 高記憶體用量 [-—] [0-9.]+ ?[KMG]B", " [-—] (Google Chrome|Microsoft Edge|Safari|Visual Studio Code|Sublime Text).*$",
                        "^● ?", " [-—] (Edited|已編輯)$"] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.lowercased() != app.lowercased() else { return "" }
        return String(text.prefix(160))
    }
    func worth(for text: String, min: Double) -> Bool {
        guard kind != "summary", score >= min else { return false }
        let wanted = VaultSearch.tokens(text).filter { $0.count >= 2 && !$0.allSatisfy(\.isNumber) }
        let note = (title + " " + plain).lowercased()
        return wanted.contains { note.contains($0) }
    }
}

struct BrainHealth: Equatable {
    var online = false
    var memories = 0
    var lastLearned: Date?
    var failuresToday = 0
    var problem = ""

    func isStale(at now: Date) -> Bool { lastLearned.map { now.timeIntervalSince($0) > 7 * 86400 } ?? false }
    var lastWriteLabel: String {
        lastLearned.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) }
            ?? "本次未取得寫入時間"
    }
    func learningStatus(at now: Date) -> String {
        if !problem.isEmpty { return problem }
        guard lastLearned != nil else { return "本次未取得記憶檔案的寫入時間，最新萃取狀態待確認。" }
        if isStale(at: now) { return "最近可見的記憶寫入已超過 7 天；請確認新對話是否有送交萃取，以及任務是否完成。" }
        if failuresToday > 0 {
            return "今天紀錄中曾有 \(failuresToday) 次萃取失敗，之後已有較新的記憶檔案寫入；最新對話是否完成萃取仍待確認。"
        }
        return "已取得最近的記憶檔案寫入時間；服務可回應不代表最新對話已完成萃取。"
    }
    func learningNotice(at now: Date) -> (title: String, message: String, evidence: String)? {
        guard online, !problem.isEmpty || isStale(at: now) else { return nil }
        return (problem.isEmpty ? "第二大腦 · 寫入待確認" : "第二大腦 · 今日萃取紀錄",
                learningStatus(at: now),
                "最近可見記憶寫入：\(lastWriteLabel)；今天已讀取的日誌中有 \(failuresToday) 次萃取失敗。未以服務連線推定萃取成功。")
    }
}

final class SecondBrain: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let base = "http://127.0.0.1:1933/api/v1"
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    private func get(_ path: String, _ query: [String: String] = [:]) async throws -> Any {
        var parts = URLComponents(string: base + path)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        let (data, response) = try await session.data(from: parts.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LocalReplyError.incompleteReply }
        return json["result"] as Any
    }

    let vault = VaultSearch()
    let library = BookmarkLibrary()
    private let stateLock = NSLock()
    private var slowUntil = Date.distantPast
    func find(_ query: String, limit: Int = 4, timeout: TimeInterval = 8) async -> (hits: [BrainHit], source: String) {
        let slow = stateLock.withLock { Date() < slowUntil }
        if !slow {
            do {
                let hits = try await semanticFind(query, limit: limit, timeout: timeout)
                if !hits.isEmpty { return withBookmarks((hits, "OpenViking"), query: query, limit: limit) }
            } catch {
                stateLock.withLock { slowUntil = Date().addingTimeInterval(600) }
            }
        }
        return withBookmarks((vault.search(query, limit: limit), "Vault 關鍵字"), query: query, limit: limit)
    }
    func findQuick(_ query: String, limit: Int = 4) -> (hits: [BrainHit], source: String) {
        withBookmarks((vault.search(query, limit: limit), "Vault 關鍵字"), query: query, limit: limit)
    }
    private func withBookmarks(_ found: (hits: [BrainHit], source: String), query: String, limit: Int) -> (hits: [BrainHit], source: String) {
        let saved = library.search(query, limit: limit)
        guard !saved.isEmpty else { return found }
        return (Array((found.hits + saved).sorted { $0.score > $1.score }.prefix(limit + 2)), found.source + "＋本機收藏")
    }
    func semanticFind(_ query: String, limit: Int, timeout: TimeInterval) async throws -> [BrainHit] {
        var req = URLRequest(url: URL(string: base + "/search/find")!)
        req.timeoutInterval = timeout
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": String(query.prefix(200)), "limit": limit])
        let (data, response) = try await session.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LocalReplyError.incompleteReply }
        return try await hits(from: data)
    }
    func hits(from data: Data) async throws -> [BrainHit] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any] else { throw LocalReplyError.incompleteReply }
        var hits: [BrainHit] = []
        for (kind, items) in [("memory", result["memories"]), ("resource", result["resources"])] {
            for item in items as? [[String: Any]] ?? [] {
                guard let uri = item["uri"] as? String else { continue }
                let score = (item["score"] as? Double) ?? Double(item["score"] as? String ?? "") ?? 0
                var text = item["abstract"] as? String ?? ""
                var path: String?
                if kind == "resource" || text.isEmpty, let full = try? await read(uri) {
                    path = BrainHit.vaultPath(in: full)
                    if text.isEmpty { text = full }
                }
                hits.append(BrainHit(uri: uri, score: score, kind: kind, plain: String(BrainHit.clean(text).prefix(600)), vaultPath: path))
            }
        }
        return hits.filter { !$0.plain.isEmpty }.sorted { $0.score > $1.score }
    }
    func read(_ uri: String) async throws -> String {
        guard let text = try await get("/content/read", ["uri": uri]) as? String else { throw LocalReplyError.incompleteReply }
        return text
    }
    func health() async -> BrainHealth {
        var health = BrainHealth()
        guard let status = try? await get("/system/status") as? [String: Any] else { return health }
        health.online = status["initialized"] as? Bool ?? false
        health.memories = ((try? await get("/stats/memories")) as? [String: Any])?["total_memories"] as? Int ?? 0
        for root in ["viking://user/default/memories", "viking://user/default/peers"] {
            let items = (try? await get("/fs/tree", ["uri": root, "node_limit": "5000"])) as? [[String: Any]] ?? []
            for item in items where item["isDir"] as? Bool == false {
                if let date = Inbox.date(item["modTime"] as? String), date > health.lastLearned ?? .distantPast { health.lastLearned = date }
            }
        }
        (health.failuresToday, health.problem) = Self.learningProblems(in: Self.logTail(), today: Date(), lastLearned: health.lastLearned)
        return health
    }
    static func logTail() -> String {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DesktopPetShare/server.log")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }
    static func learningProblems(in log: String, today: Date, lastLearned: Date? = nil) -> (Int, String) {
        struct Record { let time: Date; var text: String }
        let expression = try! NSRegularExpression(pattern: "^([0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}(?:[.,][0-9]+)?(?:Z|[+-][0-9]{2}:?[0-9]{2})?)")
        let local = DateFormatter(); local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = .current; local.dateFormat = "yyyy-MM-dd HH:mm:ss"; local.isLenient = false
        func timestamp(_ line: String) -> Date? {
            guard let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line) else { return nil }
            let raw = String(line[range])
            if raw.range(of: "(?:Z|[+-][0-9]{2}:?[0-9]{2})$", options: .regularExpression) != nil {
                let iso = raw.replacingOccurrences(of: " ", with: "T").replacingOccurrences(of: ",", with: ".")
                return Inbox.date(iso)
            }
            guard let base = local.date(from: String(raw.prefix(19)).replacingOccurrences(of: "T", with: " ")) else { return nil }
            let fraction = String(raw.dropFirst(19)).replacingOccurrences(of: ",", with: ".")
            return base.addingTimeInterval(Double("0" + fraction) ?? 0)
        }
        var records: [Record] = [], current: Record?
        for line in log.components(separatedBy: .newlines) {
            if let time = timestamp(line) {
                if let current { records.append(current) }
                current = Record(time: time, text: line)
            } else if line.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}", options: .regularExpression) != nil {
                if let current { records.append(current) }
                current = nil
            } else if current != nil {
                current!.text += "\n" + line
            }
        }
        if let current { records.append(current) }
        let start = Calendar.current.startOfDay(for: today)
        let failures = records.filter {
            $0.time >= start && $0.time <= today && $0.text.localizedCaseInsensitiveContains("Memory extraction failed")
        }.sorted { $0.time < $1.time }
        let unresolved = failures.filter { $0.time > (lastLearned ?? .distantPast) }
        guard let latest = unresolved.last else { return (failures.count, "") }
        let when = DateFormatter.localizedString(from: latest.time, dateStyle: .none, timeStyle: .short)
        let authorization = latest.text.localizedCaseInsensitiveContains("token_revoked") ||
            latest.text.localizedCaseInsensitiveContains("invalidated oauth token")
        let reason = authorization ? "記憶萃取曾回報授權失效（401 token_revoked）" : "曾有記憶萃取失敗紀錄"
        let relation = lastLearned == nil ? "本次未取得記憶寫入時間" : "這筆紀錄晚於最近可見的記憶寫入"
        return (failures.count, "今天 \(when) \(reason)；\(relation)。目前是否已恢復、最新任務是否完成仍待確認。")
    }
}

final class VaultSearch: @unchecked Sendable {
    static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DesktopPetShare/Notes")
    private struct Note { let path: String; let title: String; let raw: String; let lower: String }
    let root: URL
    private let lock = NSLock()
    private var notes: [Note] = []
    private var loaded = Date.distantPast
    private static let stop: Set<String> = ["google", "chrome", "safari", "edge", "visual", "studio", "code", "microsoft",
                                            "the", "and", "for", "md", "app", "new", "tab"]
    init(root: URL = VaultSearch.defaultRoot) { self.root = root }

    private func load() -> [Note] {
        lock.lock(); defer { lock.unlock() }
        guard Date().timeIntervalSince(loaded) > 600 else { return notes }
        var paths: [String] = []
        let fm = FileManager.default
        for folder in ["Shared", "Projects"] {
            for name in (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? [] {
                if name.hasSuffix(".md") { paths.append("\(folder)/\(name)") }
                let memory = "\(folder)/\(name)/memory"
                for file in (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(memory).path)) ?? [] where file.hasSuffix(".md") {
                    paths.append("\(memory)/\(file)")
                }
            }
        }
        notes = paths.compactMap { path in
            guard let raw = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else { return nil }
            let title = String(path.split(separator: "/").last ?? "").replacingOccurrences(of: ".md", with: "")
            return Note(path: path, title: title, raw: raw, lower: (path + "\n" + raw).lowercased())
        }
        loaded = Date()
        return notes
    }
    static func tokens(_ text: String) -> Set<String> {
        var out = Set<String>(), word = "", han: [Character] = []
        func flush() {
            if word.count >= 2, !stop.contains(word) { out.insert(word) }
            word = ""
            if han.count == 1 { out.insert(String(han)) }
            for i in han.indices.dropLast() { out.insert(String(han[i...i + 1])) }
            han = []
        }
        for ch in text.lowercased() {
            if ch.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }) {
                if !word.isEmpty { let h = han; han = []; flush(); han = h }
                han.append(ch)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber) {
                if !han.isEmpty { let w = word; word = ""; flush(); word = w }
                word.append(ch)
            } else { flush() }
        }
        flush()
        return out
    }
    func search(_ query: String, limit: Int) -> [BrainHit] {
        let wanted = Self.tokens(query)
        guard !wanted.isEmpty else { return [] }
        let ranked: [(Note, Double)] = load().compactMap { note in
            let found = wanted.filter { note.lower.contains($0) }.count
            guard found >= min(2, wanted.count) else { return nil }
            let titled = wanted.contains { note.title.lowercased().contains($0) }
            return (note, min(0.95, 0.8 * Double(found) / Double(wanted.count) + (titled ? 0.15 : 0)))
        }
        var seen = Set<String>()
        let unique = ranked.sorted { $0.1 > $1.1 }.filter { seen.insert($0.0.title).inserted }
        return unique.prefix(limit).map { note, score in
            let summary = note.path.hasPrefix("Projects/") && note.path.split(separator: "/").count == 2
            return BrainHit(uri: "vault://" + note.path, score: summary ? max(0, score - 0.2) : score, kind: summary ? "summary" : "note",
                     plain: String(BrainHit.clean(note.raw.replacingOccurrences(of: "(?s)^---.*?---", with: "", options: .regularExpression)).prefix(600)),
                     vaultPath: note.path)
        }.sorted { $0.score > $1.score }
    }
}

final class BookmarkLibrary: @unchecked Sendable {
    struct Entry: Equatable {
        let id: Int, title: String, summary: String, category: String, url: String
        let tags: String, importance: Int, captured: String, reviewed: Bool, content: String
        var hit: BrainHit {
            BrainHit(uri: "hermes://\(id)", score: 0, kind: "link", plain: "\(title)：\(summary)", vaultPath: nil,
                     label: title, sourceURL: URL(string: url))
        }
    }
    static let defaultPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DesktopPetShare/knowledge.db").path
    let path: String
    private let lock = NSLock()
    private var cache: [Entry] = []
    private var loaded = Date.distantPast
    init(path: String = BookmarkLibrary.defaultPath) { self.path = path }
    var available: Bool { FileManager.default.fileExists(atPath: path) }

    func entries() -> [Entry] {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(loaded) > 300, let fresh = Self.read(path) { cache = fresh; loaded = Date() }
        return cache
    }
    private static func read(_ path: String) -> [Entry]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2("file:\(path)?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db); return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        let sql = """
            SELECT e.id, e.title, e.summary, e.category, e.source_url, e.importance, e.captured_at, e.workflow_status,
                   substr(e.content, 1, 1500),
                   COALESCE((SELECT group_concat(t.name, '、') FROM entry_tags et JOIN tags t ON t.id = et.tag_id WHERE et.entry_id = e.id), '')
            FROM entries e WHERE e.workflow_status NOT IN ('trash', 'archived') AND e.status != 'archived'
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        var out: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append(Entry(id: Int(sqlite3_column_int64(statement, 0)), title: text(1), summary: text(2), category: text(3), url: text(4),
                             tags: text(9), importance: Int(sqlite3_column_int(statement, 5)), captured: text(6),
                             reviewed: text(7) == "reviewed", content: text(8)))
        }
        return out
    }
    func search(_ query: String, limit: Int) -> [BrainHit] {
        let wanted = VaultSearch.tokens(query)
        guard !wanted.isEmpty else { return [] }
        let ranked: [(Entry, Double)] = entries().compactMap { entry in
            let haystack = [entry.title, entry.summary, entry.tags, entry.category, entry.content].joined(separator: "\n").lowercased()
            let found = wanted.filter { haystack.contains($0) }.count
            guard found >= min(2, wanted.count) else { return nil }
            let titled = wanted.contains { entry.title.lowercased().contains($0) || entry.tags.lowercased().contains($0) }
            return (entry, min(0.95, 0.8 * Double(found) / Double(wanted.count) + (titled ? 0.15 : 0)))
        }
        return ranked.sorted { $0.1 > $1.1 }.prefix(limit).map { entry, score in
            var hit = entry.hit
            hit = BrainHit(uri: hit.uri, score: score, kind: hit.kind, plain: hit.plain, vaultPath: nil, label: hit.label, sourceURL: hit.sourceURL)
            return hit
        }
    }
    func resurface(now: Date, skip: Set<Int> = []) -> Entry? {
        let utc = DateFormatter(); utc.locale = Locale(identifier: "en_US_POSIX"); utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyyMMdd"
        let seed = (Int(utc.string(from: now)) ?? 0) % 9973
        utc.dateFormat = "yyyy-MM-dd"
        let cutoff = utc.string(from: now.addingTimeInterval(-7 * 86400))
        return entries().filter { $0.reviewed && $0.importance >= 4 && String($0.captured.prefix(10)) <= cutoff && !skip.contains($0.id) }
            .sorted { ($0.id * 7919 + seed) % 10007 < ($1.id * 7919 + seed) % 10007 }.first
    }
}

func brainEvidence(_ hits: [BrainHit]) -> String {
    guard !hits.isEmpty else { return "" }
    return "\n第二大腦（夥伴在這台 Mac 的筆記，可能過時）：\n" +
        hits.prefix(3).map { "【\($0.title)】\($0.plain.prefix(400))" }.joined(separator: "\n")
}

struct BrainState {
    var focus = ""
    var focusSince = Date()
    var asked = false
    var busy = false
    var lastWhisper = Date.distantPast
    var pending: Task<Void, Never>?
    var sources: [BrainHit] = []
    var source = ""
    var lookups: [String] = []
    var meetingNotes: [String: BrainHit] = [:]
    var checkedMeetings = Set<String>()
    var lastMeetingScan = Date.distantPast
    var lastHealthCheck = Date.distantPast
}

@MainActor
extension PetApp {
    var brainEnabled: Bool { preferences.bool(forKey: "brainEnabled") }
    func toggleBrain() { preferences.set(!brainEnabled, forKey: "brainEnabled"); refreshDashboard() }

    func askWithBrain(_ question: String, evidence: String, fallback: String) {
        brainState.pending?.cancel()
        guard brainEnabled else {
            askLocalModel(ActivityNotice(evidence: evidence, fallback: fallback), request: question); return
        }
        manualReplyActive = true
        partialReply = "我先翻一下你的第二大腦…"
        showBubble(partialReply, title: "查筆記", action: "停止回覆", selector: #selector(cancelReply))
        brainState.pending = Task { [weak self] in
            guard let found = await self?.brain.find(question, limit: 4), let self, !Task.isCancelled else { return }
            let useful = found.hits.filter { $0.score >= 0.45 }
            self.brainState.sources = Array(useful.prefix(3)); self.brainState.source = found.source
            if !useful.isEmpty {
                self.appendObservation("第二大腦（\(found.source)）：找到 \(useful.count) 份相關筆記\n" + useful.prefix(3).map { "\($0.title)（\(Int($0.score * 100))%）" }.joined(separator: "、"))
            }
            self.brainState.pending = nil
            self.askLocalModel(ActivityNotice(evidence: evidence + brainEvidence(useful), fallback: fallback), request: question)
        }
    }

    func brainNotice(title: String, app: String, now: Date) {
        guard brainEnabled, observing else { return }
        let query = BrainHit.query(title: title, app: app)
        guard !query.isEmpty else { brainState.focus = ""; return }
        let editor = ["Code", "Visual Studio Code", "Xcode", "Sublime Text", "Cursor"].contains(app)
        let focus = app + "|" + (editor ? (query.components(separatedBy: " — ").last ?? query) : query)
        guard brainState.focus == focus else {
            brainState.focus = focus; brainState.focusSince = now; brainState.asked = false; return
        }
        guard !brainState.asked, !brainState.busy, now.timeIntervalSince(brainState.focusSince) >= 45,
              now.timeIntervalSince(brainState.lastWhisper) >= 600 else { return }
        brainState.asked = true; brainState.busy = true
        Task { [weak self] in
            guard let brain = self?.brain else { return }
            let found = await Task.detached(priority: .utility) { brain.findQuick(query, limit: 4) }.value
            guard let self else { return }
            self.brainState.busy = false
            var shown = self.preferences.dictionary(forKey: "brainShown") as? [String: Date] ?? [:]
            shown = shown.filter { now.timeIntervalSince($0.value) < 7 * 86400 }
            let hit = found.hits.first { $0.worth(for: query, min: 0.6) && shown[$0.uri] == nil }
            let best = found.hits.first
            self.noteLookup("「\(query.prefix(28))」→ " + (hit.map { "提了《\($0.title)》\(Int($0.score * 100))%" }
                ?? best.map { "最接近《\($0.title)》\(Int($0.score * 100))%，不夠相關，沒說" } ?? "沒有筆記") + "（\(found.source)）")
            guard let hit else { return }
            shown[hit.uri] = now
            self.preferences.set(shown, forKey: "brainShown")
            self.brainState.lastWhisper = now
            self.arbiter.submit(JarvisAlert(kind: "brain", key: "brain-\(hit.uri)", level: .green, title: "我記得",
                                            message: hit.kind == "link" ? "這個你在 本機收藏 存過：\(hit.plain.prefix(90))"
                                                                         : "這個你之前有筆記：\(hit.plain.prefix(90))",
                                            evidence: "第二大腦「\(hit.title)」相關度 \(Int(hit.score * 100))%；視窗：\(query.prefix(40))",
                                            link: hit.open), now: now)
        }
    }
    func noteLookup(_ line: String) {
        brainState.lookups.insert(clock(Date()) + "  " + line, at: 0)
        if brainState.lookups.count > 8 { brainState.lookups.removeLast() }
        refreshDashboard()
    }
    func refreshMeetingNotes(now: Date) {
        guard brainEnabled, now.timeIntervalSince(brainState.lastMeetingScan) >= 600 else { return }
        brainState.lastMeetingScan = now
        let upcoming = Array(calendar.events.filter { $0.due > now && $0.due < now.addingTimeInterval(86400) &&
                                                     !brainState.checkedMeetings.contains($0.id) }.prefix(5))
        guard !upcoming.isEmpty else { return }
        upcoming.forEach { brainState.checkedMeetings.insert($0.id) }
        Task { [weak self] in
            for event in upcoming {
                guard let found = await self?.brain.find(event.title, limit: 3, timeout: 20), let self else { return }
                if let hit = found.hits.first(where: { $0.worth(for: event.title, min: 0.55) }) {
                    self.brainState.meetingNotes[event.id] = hit
                    self.noteLookup("會議「\(event.title.prefix(20))」→ 備好《\(hit.title)》\(Int(hit.score * 100))%")
                }
            }
        }
    }
    func checkBrainHealth(now: Date) {
        guard brainEnabled, now.timeIntervalSince(brainState.lastHealthCheck) >= 6 * 3600 else { return }
        brainState.lastHealthCheck = now
        Task { [weak self] in
            guard let health = await self?.brain.health(), let self else { return }
            guard health.online else { return }
            guard let notice = health.learningNotice(at: now) else {
                self.arbiter.removePending(kind: "brainHealth")
                self.jarvis.interruptedAlerts.removeAll { $0.alert.kind == "brainHealth" }
                if self.jarvis.current?.kind == "brainHealth" {
                    if self.displayedAlertPanel === self.bubble { self.finishCurrentAlert() } else { self.jarvis.current = nil }
                }
                return
            }
            self.arbiter.submit(JarvisAlert(kind: "brainHealth", key: "brainHealth-\(self.timeline.dayKey(now))", level: .orange,
                                            title: notice.title, message: notice.message, evidence: notice.evidence), now: now)
        }
    }
    @objc func showBrainPage() { hideBubble(); showDashboard(.brain) }
    func resurfaceSaved(now: Date) {
        let day = timeline.dayKey(now), hour = Calendar.current.component(.hour, from: now)
        guard brainEnabled, (10..<18).contains(hour), preferences.string(forKey: "resurfaceDay") != day,
              brain.library.available else { return }
        preferences.set(day, forKey: "resurfaceDay")
        var seen = preferences.dictionary(forKey: "resurfaced") as? [String: Date] ?? [:]
        seen = seen.filter { now.timeIntervalSince($0.value) < 30 * 86400 }
        guard let entry = brain.library.resurface(now: now, skip: Set(seen.keys.compactMap(Int.init))) else { return }
        seen[String(entry.id)] = now
        preferences.set(seen, forKey: "resurfaced")
        let saved = ISO8601DateFormatter().date(from: entry.captured.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression))
        let when = saved.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .none) + " " } ?? ""
        noteLookup("每日回顧 → 《\(entry.title.prefix(24))》（本機收藏，重要度 \(entry.importance)）")
        arbiter.submit(JarvisAlert(kind: "resurface", key: "resurface-\(day)", level: .green, title: "回顧收藏",
                                   message: "翻出一則你 \(when)存的：《\(entry.title.prefix(30))》\n\(entry.summary.prefix(80))",
                                   evidence: "本機收藏 #\(entry.id)，分類 \(entry.category)，重要度 \(entry.importance)",
                                   link: URL(string: entry.url)), now: now)
    }
    func meetingNote(for item: ScheduledItem) -> String? {
        brainState.meetingNotes[item.id].map { "相關筆記《\($0.title)》：\($0.plain.prefix(60))" }
    }
    func whisperNotes(for evidence: String) async -> String {
        guard brainEnabled else { return "" }
        let window = timeline.current.map { BrainHit.query(title: $0.title, app: $0.app) } ?? ""
        let query = (window + " " + evidence.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "" }
        let found = await brain.find(query, limit: 4, timeout: 6)
        let notes = found.hits.filter { $0.worth(for: query, min: 0.5) }.prefix(2)
        guard !notes.isEmpty else { return "" }
        noteLookup("工作耳語附上《" + notes.map(\.title).joined(separator: "》《") + "》（\(found.source)）")
        return "\n---\n第二大腦筆記（夥伴過去整理的，可能過時）：\n" + notes.map { "【\($0.title)】\($0.plain.prefix(400))" }.joined(separator: "\n")
    }
    nonisolated static func todayTitles(limit: Int = 12) -> [(String, String)] {
        let segments = Timeline.standard().segments(on: Date()).filter { !$0.title.isEmpty }
        let ranked = Dictionary(grouping: segments, by: { $0.app + "\u{1F}" + $0.title })
            .map { ($0.value[0].app, $0.value[0].title, $0.value.reduce(0) { $0 + $1.seconds }) }
            .sorted { $0.2 > $1.2 }
        return ranked.prefix(limit).map { ($0.0, $0.1) }
    }
    @objc func openAlertLink() {
        if let link = jarvis.current?.link { NSWorkspace.shared.open(link) }
        hideBubble()
    }
}
