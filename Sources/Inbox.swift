import AppKit
import CryptoKit

struct InboxMessage: Codable, Equatable {
    let kind: String
    let thread: String
    let sender: String
    let subject: String
    let text: String
    let time: Date
    var priority = "pending"
    var summary = ""
    var reason = ""
    var points: [String]?
    var more: Int?
    var resolvedBy: String?
    var resolutionQuote: String?
    var doneAt: Date?
    var nagAt: Date?
    var snoozedUntil: Date?
    var nags: Int?
    var fullBody: Bool?
    var sourceClipped: Bool?
    var direction: String?
    var clipped: Bool { sourceClipped == true || (kind == "email" && fullBody != true && text.count >= 250) }
    var clipNote: String? {
        if sourceClipped == true { return "內容過長，請在來源程式查閱剩餘部分" }
        if kind == "email" && fullBody != true && text.count >= 250 { return "Outlook 只同步到預覽文字，後段尚未取得" }
        return nil
    }
    var source: String { kind == "teams" ? "Teams" : "Outlook" }
    var line: String { subject.isEmpty ? text : "\(subject)｜\(text)" }
    var id: String {
        let fingerprint = SHA256.hash(data: Data("\(sender)\u{1F}\(subject)\u{1F}\(text)".utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(thread)|\(Int(time.timeIntervalSince1970))|\(fingerprint)"
    }
    var headline: String { summary.isEmpty ? Inbox.fallbackSummary(self) : summary }
    var who: String {
        let name = sender.prefix { !" _(（<@".contains($0) }
        return name.isEmpty ? (sender.isEmpty ? "未知寄件者" : sender) : String(name)
    }
    var ask: String {
        var text = headline
        let letters = who.prefix { !$0.isNumber }
        if !letters.isEmpty, text.hasPrefix(letters) {
            text = String(text.dropFirst(letters.count))
            if letters.first?.isASCII == true {
                text = text.replacingOccurrences(of: "^[A-Za-z0-9_.]*(\\s+[A-Za-z]+)?\\s*(\\([^)]*\\))?", with: "", options: .regularExpression)
            }
        }
        text = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "：:，,")))
        if text.isEmpty { text = headline }
        return text
    }
    var brief: String {
        var out = headline
        if (points ?? []).contains(where: { $0.count == 40 }), !text.isEmpty {
            out += "\n\n舊摘要項目曾被截短，請按「查看對話」核對完整規格。"
            if let clipNote { out += "\n（\(clipNote)）" }
            return out
        }
        for point in points ?? [] { out += "\n• " + point }
        if let more, more > 0 { out += "\n另外還有 \(more) 項，按「查看對話」" }
        if let clipNote { out += "\n（\(clipNote)）" }
        return out
    }
    var noticeLine: String {
        let request = ask.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "\(who)（\(source)）｜" + Triage.clip(request, to: 85)
    }
    mutating func apply(_ verdict: Triage) {
        summary = verdict.summary.isEmpty ? Inbox.fallbackSummary(self) : verdict.summary
        points = verdict.points.isEmpty ? nil : verdict.points
        more = verdict.more > 0 ? verdict.more : nil
    }
}

struct WorkItem: Equatable {
    enum State: String { case needsMe, replied, done, snoozed }
    let thread: String
    let latestRequest: InboxMessage
    let state: State
    let updatedAt: Date
}

enum Inbox {
    static func isRecent(_ time: Date, now: Date) -> Bool {
        time <= now && notificationExpiry(time) > now
    }
    static func notificationExpiry(_ time: Date) -> Date {
        let calendar = NewsPolicy.calendar
        return calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: time))!
    }

    enum Verdict: Equatable { case high(String), low(String) }
    struct Malformed: Error {}
    struct SystemEvent: Error {}

    static func decode(_ value: Any?) -> String {
        guard let raw = value as? String else { return "" }
        return (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func parse(_ data: Data) throws -> InboxMessage {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String, type == "teams" || type == "email",
              let thread = json[type == "teams" ? "chatId" : "threadId"] as? String, !thread.isEmpty else { throw Malformed() }
        let sender = decode(json["sender"]), subject = type == "email" ? decode(json["subject"]) : ""
        let body = type == "email" ? plainText(decode(json["body"])) : ""
        let text = body.isEmpty ? decode(json[type == "teams" ? "message" : "preview"]) : body
        guard !(sender.isEmpty && subject.isEmpty && text.isEmpty) else { throw SystemEvent() }
        var message = InboxMessage(kind: type, thread: String(thread.prefix(300)), sender: String(sender.prefix(200)),
                                   subject: String(subject.prefix(300)), text: String(text.prefix(12000)),
                                   time: date(json["time"] as? String) ?? Date())
        message.fullBody = !body.isEmpty ? true : nil
        message.sourceClipped = text.count > 12000 ? true : nil
        let direction = decode(json["direction"]).lowercased()
        message.direction = ["incoming", "outgoing"].contains(direction) ? direction : (type == "email" ? "incoming" : nil)
        return message
    }
    static func plainText(_ html: String) -> String {
        guard html.range(of: "<[a-zA-Z/!]", options: .regularExpression) != nil else { return html }
        var text = html
        for (pattern, replacement) in [("(?is)<(style|script|head)[^>]*>.*?</\\1>", ""), ("(?is)<!--.*?-->", ""),
                                       ("(?i)<br\\s*/?>", "\n"), ("(?i)</(p|div|tr|li|h[1-6])>", "\n"), ("(?s)<[^>]+>", "")] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, char) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: char)
        }
        text = text.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        return text.replacingOccurrences(of: "[ \t\u{00A0}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s*\n\\s*(\n\\s*)+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        return ISO8601DateFormatter().date(from: value.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression))
    }
    static let aliases: [String] = (CommandLine.arguments.contains("--self-check") ? "" : (UserDefaults.standard.string(forKey: "inboxAliases") ?? ""))
        .split(whereSeparator: { ",，、\n".contains($0) })
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && $0.count <= 100 }
        .prefix(20).sorted { $0.count > $1.count }
    static let aliasPattern = aliases.isEmpty ? "(?!)" :
        "(?:" + aliases.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")"
    static func mentionsSelf(_ text: String) -> Bool {
        text.range(of: "(?i)" + aliasPattern, options: .regularExpression) != nil
    }
    static func isSelf(_ sender: String) -> Bool {
        aliases.contains { $0.caseInsensitiveCompare(sender.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }
    }
    static func isOutgoing(_ message: InboxMessage) -> Bool {
        if message.direction == "incoming" { return false }
        if message.direction == "outgoing" { return true }
        return message.kind == "teams" && (message.priority == "self" || isSelf(message.sender))
    }
    static let noticeReason = "明確警示通知"
    static let scheduleNoticeReason = "時程異動需確認"
    static let assignedCheckReason = "指定你檢查"
    private static let checkAction = #"(?:(?:負責|協助|幫忙|幫我|先|再)\s*)?(?:檢查|查核|核對|檢核|驗收|複核|覆核|驗證(?!碼)|確認(?!收到|收悉|收件)|測試|看一下|review\b|check\b|verify\b|validate\b|test\b)"#
    private static let checkAddressee = "@?" + aliasPattern + #"(?=[\s,，:：]|請|麻煩|可否|能否|可以|負責|協助|幫|檢查|核對|驗收|驗證|確認|測試)"#
    private static let checkRequestLead = #"(?:請|麻煩|可否請?|能否請?|可以請?|please\b|could you\b|can you\b)"#
    private static let namedCheck = try! NSRegularExpression(
        pattern: "^(?:\\s*【[^】]{1,16}】\\s*|\\s*\\[[^\\]]{1,16}\\]\\s*)*(?:"
            + checkAddressee + "[\\s,，:：]*" + checkRequestLead + "?\\s*(?:你|您)?\\s*"
            + "|(?:" + checkRequestLead + "|(?:請|需)?由)\\s*" + checkAddressee + "[\\s,，:：]*)" + checkAction,
        options: .caseInsensitive)
    private static let directCheck = try! NSRegularExpression(
        pattern: "^(?:\\s*【[^】]{1,16}】\\s*|\\s*\\[[^\\]]{1,16}\\]\\s*)*"
            + checkRequestLead + "\\s*(?:你|您)?\\s*" + checkAction,
        options: .caseInsensitive)
    private static let secondPersonCheck = try! NSRegularExpression(
        pattern: #"^(?:(?:請|麻煩|可否請|能否請|可以請)\s*(?:你|您)\s*|(?:could|can) you\s+)"# + checkAction,
        options: .caseInsensitive)

    static func assignedCheck(in message: InboxMessage) -> String? {
        guard !isOutgoing(message) else { return nil }
        let body = currentBody(message)
        let bodyLines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let freshLines = bodyLines.prefix { line in
            line.range(of: #"(?i)^(?:[>＞]|(?:from|寄件者|發件人|sent|寄件日期)\s*[:：]|-+\s*(?:original message|forwarded message))"#,
                       options: .regularExpression) == nil
        }
        func matches(_ pattern: NSRegularExpression, _ line: String) -> Bool {
            pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        let subject = message.subject.trimmingCharacters(in: .whitespaces)
        if let named = ([subject] + freshLines).first(where: { matches(namedCheck, $0) }) { return named }
        if let to = addressee(body), !isSelf(to) { return nil }
        let groupGreeting = freshLines.first?.range(of: #"(?i)^(?:(?:dear|hi|hello)\s+(?:all|team|everyone)\b|各位|大家)"#,
                                                     options: .regularExpression) != nil
        guard !groupGreeting else { return nil }
        if let directed = freshLines.first(where: { matches(secondPersonCheck, $0) }) { return directed }
        if message.kind == "email", matches(directCheck, subject) { return subject }
        if let to = addressee(body), isSelf(to) { return freshLines.first { matches(directCheck, $0) } }
        return nil
    }
    static func isMarkedNotice(_ message: InboxMessage) -> Bool {
        message.kind == "email" && message.subject.range(
            of: "(?i)^\\s*(?:【(?:注意|緊急|警示|重要)】|\\[(?:注意|緊急|警示|重要|urgent|alert)\\])",
            options: .regularExpression) != nil
    }
    static func isScheduleNotice(_ message: InboxMessage) -> Bool {
        guard message.kind == "email" else { return false }
        let text = message.subject + "\n" + currentBody(message)
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        return has("(?i)(會議|課程|課前|講座|研討|活動|meeting|workshop|webinar)") &&
            has("(?i)(順延|延期|改期|更正|異動|變更|延後|改為|改至|reschedul)") &&
            has("[0-9]{1,2}[/:月][0-9]{1,2}")
    }
    static func isDirectNotice(_ message: InboxMessage) -> Bool { isMarkedNotice(message) || isScheduleNotice(message) }
    private static let canned = try! NSRegularExpression(
        pattern: "^(ok|okay|k|好|好的|好喔|收到|了解|知道了|謝謝|感謝|謝啦|thx|thanks?|thank you|沒問題|讚|👍|🙏|ok 謝謝|好 謝謝)$",
        options: .caseInsensitive)
    static func rules(_ m: InboxMessage, bosses: [String]) -> Verdict? {
        let body = currentBody(m)
        let all = m.subject + "\n" + body
        func has(_ pattern: String) -> Bool { all.range(of: pattern, options: .regularExpression) != nil }
        let bare = body.replacingOccurrences(of: "(?i)@?" + aliasPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
        if m.subject.isEmpty, canned.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)) != nil { return .low("單純回覆") }
        if assignedCheck(in: m) != nil { return .high(assignedCheckReason) }
        if let boss = bosses.first(where: { !$0.isEmpty && m.sender.localizedCaseInsensitiveContains($0) }) { return .high("主管 \(boss)") }
        if let to = addressee(body), !isSelf(to),
           !has("(?i)(\(aliasPattern)[^\\n]{0,60}(請|麻煩|幫忙|確認|回覆|please|could you|can you)|(請|麻煩|please)[^\\n]{0,30}\(aliasPattern))") {
            return .low("寄給 \(to) 的通知")
        }
        if isMarkedNotice(m) { return .high(noticeReason) }
        if isScheduleNotice(m) { return .high(scheduleNoticeReason) }
        let faultBody = m.kind == "email" && m.sender.lowercased() == "notifications@github.com"
            ? body.replacingOccurrences(of: "(?im)^[ \t]*Re-run failed (?:[A-Za-z0-9_-]+ )?checks[ \t]*$", with: "", options: .regularExpression)
            : body
        let faultText = m.subject + "\n" + faultBody
        if faultText.range(of: "(?i)((系統|服務|網站|伺服器|主機|機台|連線|資料庫|server|service)\\s*異常|報錯|當機|掛了|告警|故障|\\berror\\b|\\bfail(ed|ure)?\\b|\\bexception\\b|\\bincident\\b|\\boutage\\b|\\bis down\\b)", options: .regularExpression) != nil {
            return .high("系統異常")
        }
        if has("(?i)(即將開始|會議開始|開會了|\\bstart(s|ing) (now|soon|in)\\b|meeting (is )?(starting|now))") { return .high("會議即將開始") }
        if mentionsSelf(all), has("(?i)(請|麻煩|幫忙|確認|回覆|回一下|看一下|\\?|？|please|could you|can you)") {
            return .high("點名要你回覆")
        }
        if has("(?i)(緊急|急件|今天內|盡快|\\burgent\\b|\\basap\\b)") { return .high("標示緊急") }
        if m.sender.range(of: "(?i)(no-?reply|donotreply|newsletter|notification|notice|電子報)", options: .regularExpression) != nil {
            return .low("自動通知")
        }
        return nil
    }
    static func currentBody(_ message: InboxMessage) -> String {
        guard message.kind == "email" else { return message.text }
        let pattern = "(?im)^\\s*(?:From|寄件者|發件人|Sent|寄件日期|[- ]*Original Message[- ]*)\\s*[:：]"
        guard let range = message.text.range(of: pattern, options: .regularExpression) else { return message.text }
        let current = String(message.text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return current.isEmpty ? message.text : current
    }
    static func explicitClosure(_ quote: String) -> Bool {
        guard quote.range(of: "(?i)(尚未|還沒|未完成|not[ ]+(resolved|closed)|unresolved)", options: .regularExpression) == nil else { return false }
        return quote.range(of: "(?i)(已結案|已取消|不用再|不需要再|已完成|已處理完|問題.{0,12}解決|\\bclosed\\b|\\bresolved\\b|resolution[ ]*:[ ]*solved)", options: .regularExpression) != nil
    }
    static func addressee(_ text: String) -> String? {
        let head = String(text.prefix(400))
        guard let r = head.range(of: "(?im)^\\s*(dear|hi|hello)\\s+([^\\s:：,，]+)", options: .regularExpression) else { return nil }
        let name = head[r].replacingOccurrences(of: "(?i)^\\s*(dear|hi|hello)\\s+", with: "", options: .regularExpression)
        return ["all", "team", "各位", "all,", "everyone"].contains(name.lowercased()) ? nil : name
    }
    static func fallbackSummary(_ m: InboxMessage) -> String {
        Triage.clip("\(m.sender)：\(m.line)", to: 160)
    }
    static func workItems(_ conversations: [[InboxMessage]], now: Date, muted: [String: Date] = [:]) -> [WorkItem] {
        func mine(_ m: InboxMessage) -> Bool { isOutgoing(m) }
        return conversations.compactMap { original -> WorkItem? in
            let thread = ThreadContext(original).messages
            guard var request = thread.filter({ $0.priority == "high" && !mine($0) })
                .max(by: { $0.time < $1.time }) else { return nil }
            if request.reason != assignedCheckReason, assignedCheck(in: request) != nil {
                request.reason = assignedCheckReason
            }
            let index = thread.firstIndex(where: { $0.id == request.id })!
            let reply = thread.dropFirst(index + 1).last(where: mine)
            let state: WorkItem.State
            if request.doneAt != nil || request.resolvedBy != nil { state = .done }
            else if reply != nil { state = .replied }
            else if (muted["inbox:\(request.thread)"] ?? .distantPast) > now ||
                    (request.snoozedUntil ?? .distantPast) > now { state = .snoozed }
            else { state = .needsMe }
            return WorkItem(thread: request.thread, latestRequest: request, state: state,
                            updatedAt: max(request.doneAt ?? request.time, reply?.time ?? request.time))
        }.sorted { $0.updatedAt > $1.updatedAt }
    }
    static func pending(_ conversations: [[InboxMessage]], now: Date, muted: [String: Date] = [:]) -> [InboxMessage] {
        workItems(conversations, now: now, muted: muted).filter { $0.state == .needsMe }.map(\.latestRequest)
    }
    static func unanswered(_ items: [InboxMessage], history: (String) -> [InboxMessage]) -> [InboxMessage] {
        items.filter { m in
            let context = ThreadContext(history(m.thread)).messages
            guard let index = context.firstIndex(where: { $0.id == m.id }) else {
                return m.doneAt == nil && m.resolvedBy == nil && !context.contains {
                    isOutgoing($0) && $0.time > m.time
                }
            }
            guard context[index].doneAt == nil, context[index].resolvedBy == nil else { return false }
            return !context.dropFirst(index + 1).contains { isOutgoing($0) }
        }
    }
    static func digest(_ pending: [InboxMessage]) -> [InboxMessage] {
        func rank(_ m: InboxMessage) -> Int {
            if m.reason == assignedCheckReason { return -1 }
            return m.reason.hasPrefix("主管") ? 0 : ["系統異常", "標示緊急", "會議即將開始", noticeReason, scheduleNoticeReason].contains(m.reason) ? 1 : m.reason == "點名要你回覆" ? 2 : 3
        }
        var seen = Set<String>()
        return pending.sorted { (rank($0), -$0.time.timeIntervalSince1970) < (rank($1), -$1.time.timeIntervalSince1970) }
            .filter { seen.insert($0.thread).inserted }
    }
    static func followUps(_ pending: [InboxMessage], now: Date) -> [InboxMessage] {
        pending.filter { ($0.nags ?? 0) < 3 && $0.time > now.addingTimeInterval(-12 * 3600)
            && ($0.nagAt ?? $0.time.addingTimeInterval(1800)) <= now }
    }
}

final class InboxStore {
    let directory: URL
    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    static func standard() -> InboxStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return InboxStore(directory: base.appendingPathComponent("DesktopPetShare/inbox", isDirectory: true))
    }
    private func file(_ thread: String) -> URL {
        let hash = SHA256.hash(data: Data(thread.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".json")
    }
    private func confirmationFile(_ thread: String) -> URL {
        directory.appendingPathComponent("confirmations", isDirectory: true).appendingPathComponent(file(thread).lastPathComponent)
    }
    private func confirmations(_ thread: String) -> [String: Date] {
        guard let data = try? Data(contentsOf: confirmationFile(thread)) else { return [:] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: Date].self, from: data)) ?? [:]
    }
    func isConfirmed(_ message: InboxMessage) -> Bool {
        confirmations(message.thread)[message.id] != nil ||
            history(message.thread).contains { $0.id == message.id && $0.doneAt != nil }
    }
    func confirm(_ messages: [InboxMessage], at date: Date) -> Set<String> {
        var savedIDs = Set<String>()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        for thread in Set(messages.map(\.thread)) {
            var saved = confirmations(thread)
            let matching = messages.filter { $0.thread == thread }
            for message in matching { saved[message.id] = date }
            do {
                let url = confirmationFile(thread)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(saved).write(to: url, options: .atomic)
                savedIDs.formUnion(matching.map(\.id))
            } catch { continue }
        }
        return savedIDs
    }
    func history(_ thread: String) -> [InboxMessage] {
        guard let data = try? Data(contentsOf: file(thread)) else { return [] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let saved = confirmations(thread)
        return ((try? decoder.decode([InboxMessage].self, from: data)) ?? []).map { message in
            var message = message
            if let date = saved[message.id] { message.doneAt = date }
            return message
        }
    }
    func append(_ message: InboxMessage) throws {
        var all = history(message.thread)
        var message = message
        message.doneAt = confirmations(message.thread)[message.id] ?? message.doneAt
        if let saved = all.first(where: { $0.id == message.id }) {
            message.doneAt = saved.doneAt ?? message.doneAt
            message.resolvedBy = saved.resolvedBy ?? message.resolvedBy
            message.resolutionQuote = saved.resolutionQuote ?? message.resolutionQuote
            message.nagAt = saved.nagAt
            message.snoozedUntil = saved.snoozedUntil
            message.nags = saved.nags
        }
        all.removeAll { $0.id == message.id }
        all.append(message)
        all = ThreadContext(all).messages
        var list = Array(all.suffix(20))
        if let item = Inbox.workItems([all], now: Date()).first, item.state != .done,
           !list.contains(where: { $0.id == item.latestRequest.id }) {
            list.insert(item.latestRequest, at: 0)
        }
        if let reply = all.last(where: { Inbox.isOutgoing($0) }),
           !list.contains(where: { $0.id == reply.id }),
           let request = list.first(where: { $0.priority == "high" }), reply.time >= request.time {
            list.append(reply); list = ThreadContext(list).messages
        }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(list).write(to: file(message.thread), options: .atomic)
    }
    @discardableResult
    func update(_ messages: [InboxMessage], _ change: (inout InboxMessage) -> Void) -> Set<String> {
        let ids = Set(messages.map(\.id))
        var savedIDs = Set<String>()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        for thread in Set(messages.map(\.thread)) {
            var list = history(thread)
            for i in list.indices where ids.contains(list[i].id) { change(&list[i]) }
            do {
                try encoder.encode(list).write(to: file(thread), options: .atomic)
                savedIDs.formUnion(list.filter { ids.contains($0.id) }.map(\.id))
            } catch { continue }
        }
        return savedIDs
    }
    func conversations() -> [[InboxMessage]] {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { url -> [InboxMessage]? in
                guard let list = try? decoder.decode([InboxMessage].self, from: Data(contentsOf: url)), let thread = list.first?.thread else { return nil }
                let saved = confirmations(thread)
                return list.map { message in
                    var message = message
                    message.doneAt = saved[message.id] ?? message.doneAt
                    return message
                }
            }
            .filter { !$0.isEmpty }
            .sorted { $0.last!.time > $1.last!.time }
    }
    var threads: Int { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.count }
    func recoverReceivedMailAlerts(now: Date, lessons: [InboxLesson] = []) -> [InboxMessage] {
        let recent = now.addingTimeInterval(-12 * 3600)
        let messages: [InboxMessage] = conversations().flatMap { $0 }
        let candidates = messages.filter { message in
            guard message.kind == "email", message.direction == nil,
                  message.priority == "self", message.reason == "本人發送" else { return false }
            guard message.doneAt == nil, message.resolvedBy == nil,
                  message.time <= now, message.time > recent else { return false }
            return InboxLesson.match(message, in: lessons) == nil && Inbox.rules(message, bosses: []) == .high(Inbox.noticeReason)
        }
        var recovered: [InboxMessage] = []
        for var message in candidates {
            message.direction = "incoming"; message.priority = "high"
            message.reason = Inbox.noticeReason; message.summary = message.subject
            do {
                try append(message)
                if message.nagAt == nil {
                    let next = now.addingTimeInterval(1800)
                    let saved = update([message]) { if $0.nagAt == nil { $0.nagAt = next } }
                    if saved.contains(message.id) { message.nagAt = next }
                }
                recovered.append(message)
            } catch { continue }
        }
        return recovered
    }
    func prune(now: Date) {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in urls where url.pathExtension == "json" && ((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now) < now.addingTimeInterval(-30 * 86400) {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            if let data = try? Data(contentsOf: url),
               let history = try? decoder.decode([InboxMessage].self, from: data),
               Inbox.workItems([history], now: now).contains(where: { $0.state != .done }) { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
    func wipe() {
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

@MainActor
final class InboxWatcher {
    let folder: URL
    let store: InboxStore
    var enabled: () -> Bool = { true }
    var bosses: () -> [String] = { [] }
    var lessons: () -> [InboxLesson] = { [] }
    var triage: (InboxMessage, [InboxMessage]) async throws -> Triage? = { _, _ in nil }
    var onStored: (String) -> Void = { _ in }
    var onConversation: (String) async -> Void = { _ in }
    private var changedThreads = Set<String>()
    private var reviewRetryAfter: [String: Date] = [:]
    private var fresh: [InboxMessage] = []
    func retryReview(_ thread: String, after delay: TimeInterval = 0) {
        changedThreads.insert(thread)
        reviewRetryAfter[thread] = Date().addingTimeInterval(delay)
    }
    var hasUnprocessedFiles: Bool {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .contains { $0.pathExtension.lowercased() == "json" }
    }
    var onHigh: (InboxMessage) -> Void = { _ in }
    var onLog: (String) -> Void = { _ in }
    var onBacklog: ([InboxMessage]) -> Void = { _ in }
    private var backlog: [InboxMessage] = [] {
        didSet { if persists { UserDefaults.standard.set(try? JSONEncoder().encode(backlog), forKey: "inboxBacklog") } }
    }
    private var persists: Bool { folder == Self.dropFolder }
    private(set) var status = "尚未開始"
    private(set) var handled = 0, important = 0
    private var busy = false
    var modelRetryAfter = Date.distantPast
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?

    init(folder: URL, store: InboxStore) { self.folder = folder; self.store = store }
    static var dropFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DesktopPetShare/alerts")
    }
    func start() {
        let recovered = store.recoverReceivedMailAlerts(now: Date(), lessons: lessons())
        fresh.append(contentsOf: recovered)
        changedThreads.formUnion(recovered.map(\.thread))
        if !recovered.isEmpty { onLog("修正 \(recovered.count) 封被舊版誤當本人回覆的收件通知，已加入提醒。") }
        store.prune(now: Date())
        if persists, let saved = UserDefaults.standard.data(forKey: "inboxBacklog") {
            backlog = (try? JSONDecoder().decode([InboxMessage].self, from: saved)) ?? []
        }
        if persists, !UserDefaults.standard.bool(forKey: "inboxBacklogRecovered") {
            UserDefaults.standard.set(true, forKey: "inboxBacklogRecovered")
            let now = Date()
            backlog += store.conversations().flatMap { $0 }.filter {
                $0.priority == "high" && $0.time <= now.addingTimeInterval(-12 * 3600) && Inbox.isRecent($0.time, now: now)
            }
        }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scan() } }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
        scan()
    }
    private func watch() {
        guard source == nil else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .rename], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        source.setCancelHandler { close(descriptor) }
        source.resume(); self.source = source
    }
    private func ingestRepliesDuringWait() {
        guard enabled() else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in files.filter({ $0.pathExtension.lowercased() == "json" }).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(64) {
            guard (url.resourceValues(forKey: .contentModificationDateKey) ?? .distantPast) < Date().addingTimeInterval(-1),
                  let data = try? Data(contentsOf: url), var message = try? Inbox.parse(data), Inbox.isOutgoing(message) else { continue }
            message.priority = "self"; message.reason = "本人發送"
            do { try store.append(message) } catch { continue }
            try? FileManager.default.removeItem(at: url)
            changedThreads.insert(message.thread); reviewRetryAfter.removeValue(forKey: message.thread); handled += 1
            onStored(message.thread)
        }
    }
    func scan() {
        guard !busy else { ingestRepliesDuringWait(); return }
        guard enabled() else { status = "觀察暫停中，Teams／Outlook 通知一起暫停"; return }
        if Date() < modelRetryAfter {
            ingestRepliesDuringWait()
            status = "模型判讀未完成，原檔保留，等待重試"
            return
        }
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                options: [.skipsHiddenFiles])
                .filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            status = "讀不到本機 alerts 資料夾（\(error.localizedDescription)）"; return
        }
        watch()
        let settled = files.first { ($0.resourceValues(forKey: .contentModificationDateKey) ?? .distantPast) < Date().addingTimeInterval(-1) }
        guard let next = settled else {
            status = files.isEmpty ? "監看中，沒有待處理訊息" : "等待檔案同步完成"
            if files.isEmpty, !changedThreads.isEmpty || !fresh.isEmpty || !backlog.isEmpty {
                busy = true
                Task { [weak self] in
                    guard let self else { return }
                    await self.flush()
                    self.busy = false
                }
            }
            return
        }
        busy = true
        Task { [weak self] in
            await self?.process(next)
            self?.busy = false
            self?.scan()
        }
    }
    func flush() async {
        guard enabled(), !hasUnprocessedFiles else { return }
        let threads = changedThreads; changedThreads = []
        let ready = fresh; fresh = []
        for thread in threads { onStored(thread) }
        let active = Set(Inbox.pending(store.conversations(), now: Date()).map(\.id))
        for message in Inbox.digest(ready.filter { active.contains($0.id) }) { onHigh(message) }
        if !backlog.isEmpty { onBacklog(backlog); backlog = [] }
        for thread in threads {
            guard enabled(), !hasUnprocessedFiles else { changedThreads.formUnion(threads); return }
            if let until = reviewRetryAfter[thread], until > Date() {
                changedThreads.insert(thread); continue
            }
            reviewRetryAfter.removeValue(forKey: thread)
            await onConversation(thread)
        }
    }
    func process(_ url: URL) async {
        guard let data = try? Data(contentsOf: url) else { status = "讀不到 \(url.lastPathComponent)，稍後重試"; return }
        var message: InboxMessage
        var resolution: Triage?
        do { message = try Inbox.parse(data) } catch is Inbox.SystemEvent {
            let skipped = folder.appendingPathComponent("skipped", isDirectory: true)
            try? FileManager.default.createDirectory(at: skipped, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: url, to: skipped.appendingPathComponent(url.lastPathComponent))
            return
        } catch {
            let failed = folder.appendingPathComponent("failed", isDirectory: true)
            try? FileManager.default.createDirectory(at: failed, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: url, to: failed.appendingPathComponent(url.lastPathComponent))
            onLog("Teams／Outlook：\(url.lastPathComponent) 格式無法解析，已移到 alerts/failed/，沒有刪除。")
            return
        }
        if Inbox.isOutgoing(message) {
            message.priority = "self"; message.reason = "本人發送"
        } else if let taught = InboxLesson.match(message, in: lessons()) {
            message.priority = "low"; message.reason = "你說過這類不用提醒（\(taught.label)）"
        } else {
            let history = store.history(message.thread)
            switch Inbox.rules(message, bosses: bosses()) {
            case .low(let reason)?:
                message.priority = "low"; message.reason = reason
            case .high(let reason)?:
                message.priority = "high"; message.reason = reason
                if reason == Inbox.assignedCheckReason, let request = Inbox.assignedCheck(in: message) {
                    message.summary = Triage.clip(request, to: 160)
                    break
                }
                if reason == Inbox.noticeReason || reason == Inbox.scheduleNoticeReason {
                    message.summary = message.subject
                    break
                }
                do {
                    let verdict = try await triage(message, history) ?? Triage(high: true, summary: "")
                    resolution = verdict
                    if verdict.high || verdict.suppressesRule { message.apply(verdict) }
                    if !verdict.high, verdict.suppressesRule { message.priority = "low"; message.reason = "本機模型複核：原文已結案或非本人待辦" }
                    else if !verdict.high { message.reason = "規則候選：\(reason)，模型低優先判斷尚無足夠原文支持" }
                }
                catch is CancellationError { status = "先回覆你的問題，稍後重新判讀訊息"; return }
                catch { message.apply(Triage(high: true, summary: "")) }
            case nil:
                guard Date() >= modelRetryAfter else { return }
                let verdict: Triage?
                do { verdict = try await triage(message, history) }
                catch is CancellationError { status = "先回覆你的問題，稍後重新判讀訊息"; return }
                catch { verdict = nil }
                if let verdict {
                    resolution = verdict
                    message.priority = verdict.high ? "high" : "low"; message.reason = "本機模型依對話判斷"
                    if verdict.high { message.apply(verdict) }
                } else {
                    modelRetryAfter = Date().addingTimeInterval(60)
                    status = "模型判讀未完成，原檔保留，60 秒後重試"
                    return
                }
            }
        }
        do { try store.append(message) } catch { status = "寫入本機歷史失敗，原檔保留：\(error.localizedDescription)"; return }
        if let resolution, let id = resolution.resolvedRequestID, let quote = resolution.resolutionQuote {
            let targets = store.history(message.thread).filter { ThreadContext.sourceID($0) == id }
            store.update(targets) { $0.resolvedBy = message.id; $0.resolutionQuote = quote }
        }
        try? FileManager.default.removeItem(at: url)
        changedThreads.insert(message.thread)
        reviewRetryAfter.removeValue(forKey: message.thread)
        onStored(message.thread)
        handled += 1
        status = "監看中，本次啟動處理 \(handled) 則（高優先 \(important)）"
        guard message.priority == "high" else {
            if message.priority == "low" { onLog("\(message.source) · \(message.sender.prefix(24))：\(message.line.prefix(40))\n判為一般，未打擾（\(message.reason)）") }
            return
        }
        important += 1
        status = "監看中，本次啟動處理 \(handled) 則（高優先 \(important)）"
        let now = Date()
        guard Inbox.isRecent(message.time, now: now) else { return }
        if message.reason == Inbox.assignedCheckReason || message.time > now.addingTimeInterval(-12 * 3600) { fresh.append(message) }
        else {
            onLog("\(message.source) · \(message.sender)：\(message.summary)（延遲同步，列入補報）")
            backlog.append(message)
        }
    }
}

private extension URL {
    func resourceValues(forKey key: URLResourceKey) -> Date? {
        (try? resourceValues(forKeys: [key]))?.contentModificationDate
    }
}

@MainActor
extension PetApp {
    var bossNames: [String] {
        (preferences.string(forKey: "inboxBosses") ?? "").split(whereSeparator: { ",，、\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    func saveBosses(_ text: String) {
        preferences.set(text, forKey: "inboxBosses")
        appendObservation(bossNames.isEmpty ? "主管名單已清空。" : "主管名單：\(bossNames.joined(separator: "、"))；他們的新訊息優先核對，已回覆或原文明確結案不重催。")
    }
    func startInbox() {
        let folder = InboxWatcher.dropFolder
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { appendObservation("無法建立本機收件資料夾"); return }
        let watcher = InboxWatcher(folder: folder, store: InboxStore.standard())
        watcher.enabled = { [weak self] in self.map { $0.observing && $0.sessionAvailable } ?? false }
        watcher.bosses = { [weak self] in self?.bossNames ?? [] }
        watcher.lessons = { [weak self] in self?.inboxLessons ?? [] }
        let model = localModel
        watcher.triage = { message, history in try await model.triage(message, history: history) }
        watcher.onStored = { [weak self] thread in self?.conversationChanged(thread) }
        watcher.onConversation = { [weak self] thread in
            await self?.reviewConversation(thread)
            await self?.reviewRelatedConversation(thread)
        }
        watcher.onLog = { [weak self] entry in self?.appendObservation(entry) }
        watcher.onHigh = { [weak self] message in
            guard let self else { return }
            let now = Date()
            guard self.unreadWorkMessages(now).contains(where: { $0.id == message.id }),
                  !self.representedWorkIDs.contains(message.id) else { return }
            self.appendObservation("\(message.source) 高優先 · \(message.sender)\n判斷：\(message.reason)\n\(message.brief)")
            self.arbiter.submit(self.incomingAlert(message), now: now)
            self.deliverJarvis(idle: 0)
        }
        watcher.onBacklog = { [weak self] items in self?.reportBacklog(items) }
        inbox = watcher
        for message in watcher.store.conversations().flatMap({ $0 }) where dismissedBubbles.contains(BubbleDismissals.source(message)) {
            dismissedBubbles.record(BubbleDismissals.sourceContent(message))
        }
        watcher.start()
        Task { [weak self] in await self?.catchUpRelatedConversations() }
    }
    func pendingMessages(_ now: Date = Date()) -> [InboxMessage] {
        Inbox.pending(inbox?.store.conversations() ?? [], now: now, muted: arbiter.muted)
    }
    func unreadWorkMessages(_ now: Date = Date()) -> [InboxMessage] {
        pendingMessages(now).filter { Inbox.isRecent($0.time, now: now) && !dismissedBubbles.hasRead($0) }
    }
    func workQuestionAnswer(_ question: String, now: Date) -> String? {
        let normalized = question.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "？?。！!")))
        let shape = "^(?:請問|幫我看一下|幫我看)?(?:我)?(?:今天|現在)?(?:我)?(?:該?先做(?:什麼|哪件事?)|先處理(?:什麼|哪一?件事?)|有(?:哪些|什麼|沒有)(?:工作)?待辦|還有(?:哪些|什麼)(?:工作)?待辦)$"
        guard normalized.range(of: shape, options: .regularExpression) != nil else { return nil }
        guard let inbox else { return "Teams／Outlook 的本機訊息還沒載入。" }
        let items = Inbox.digest(pendingMessages(now).filter { Inbox.isRecent($0.time, now: now) })
        let sync = inbox.hasUnprocessedFiles ? "\n還有訊息正在等同步判讀。" : ""
        guard let first = items.first else {
            return "已同步的 Teams／Outlook 裡，今天和昨天沒有待你確認的高優先訊息。" + sync
        }
        var answer = "先看 \(first.noticeLine)"
        if !first.reason.isEmpty { answer += "\n優先依據：\(first.reason)" }
        for item in items.dropFirst().prefix(2) { answer += "\n• \(item.noticeLine)" }
        if items.count > 3 { answer += "\n其餘 \(items.count - 3) 件近期訊息可到「工作總覽」查看。" }
        return answer + sync
    }
    var representedWorkIDs: Set<String> {
        Set((arbiter.waiting + jarvis.interruptedAlerts.map(\.alert) + (jarvis.current.map { [$0] } ?? []))
            .flatMap(\.refs).map(\.id))
    }
    func incomingAlert(_ message: InboxMessage) -> JarvisAlert {
        let title = message.reason == Inbox.assignedCheckReason ? "急件 · 請你檢查" : "\(message.source) · \(message.sender)"
        return JarvisAlert(kind: "inbox:\(message.thread)", key: "inbox-" + message.id, level: .red, title: title,
                           message: message.brief, evidence: "\(message.source) \(clock(message.time))；\(message.reason)", refs: [message])
    }
    func queueUnreadWork(now: Date) {
        guard observing, sessionAvailable, inbox?.hasUnprocessedFiles != true else { return }
        let represented = representedWorkIDs
        let items = Inbox.digest(unreadWorkMessages(now)).filter { !represented.contains($0.id) }
        let urgent = items.prefix { $0.reason == Inbox.assignedCheckReason }
        for item in urgent { arbiter.submit(incomingAlert(item), now: now) }
        for item in items.dropFirst(urgent.count).prefix(max(0, 3 - represented.count - urgent.count)) {
            arbiter.submit(JarvisAlert(kind: "followup", key: "unread-work:" + item.id, level: .green,
                title: "有件工作待確認", message: item.brief, evidence: item.reason, refs: [item]), now: now)
        }
    }
    func reportBacklog(_ items: [InboxMessage]) {
        let now = Date()
        let lateIDs = Set(items.map(\.id)).subtracting(representedWorkIDs)
        let late = Inbox.digest(unreadWorkMessages(now).filter { lateIDs.contains($0.id) })
        let urgent = late.prefix { $0.reason == Inbox.assignedCheckReason }
        for item in urgent { arbiter.submit(incomingAlert(item), now: now) }
        let open = late.dropFirst(urgent.count)
        if open.isEmpty, !urgent.isEmpty { deliverJarvis(idle: 0) }
        guard !open.isEmpty else { return }
        let shown = Array(open.prefix(3))
        arbiter.submit(JarvisAlert(kind: "backlog", key: "backlog-" + open.map(\.id).joined(separator: ","), level: .orange,
                                   title: "剛補收到的工作訊息", message: "有幾則訊息剛同步到這台 Mac。",
                                   evidence: "延遲同步的 Teams／Outlook 訊息", refs: shown), now: now)
        deliverJarvis(idle: 0)
    }
    func showMessageSource(_ message: InboxMessage) {
        dashboard.model.thread = message.thread
        dashboard.model.focusedMessageID = message.id
        dashboard.model.filter = .all
        showDashboard(.messages)
    }
    func showPendingMessages() {
        dashboard.model.thread = nil
        dashboard.model.focusedMessageID = nil
        dashboard.model.filter = .needsMe
        showDashboard(.messages)
    }
    @objc func openAlertThread() {
        let threads = jarvis.current?.conversationThread.map { Set([$0]) } ??
            Set((currentAlertRef.map { [$0] } ?? jarvis.current?.refs ?? []).map(\.thread))
        dashboard.model.thread = threads.count == 1 ? threads.first : nil
        dashboard.model.focusedMessageID = nil
        dashboard.model.filter = threads.count == 1 ? .all : .needsMe
        showDashboard(.messages)
    }
    @objc func openRelatedAlertThread() {
        guard let thread = jarvis.current?.relatedSourceThread else { return }
        dashboard.model.thread = thread
        dashboard.model.focusedMessageID = nil
        dashboard.model.filter = .all
        showDashboard(.messages)
    }
    func pendingMatching(_ refs: [InboxMessage]) -> [InboxMessage] {
        let current = Dictionary(uniqueKeysWithValues: pendingMessages().map { ($0.id, $0) })
        return refs.compactMap { current[$0.id] }
    }
    @objc func markAlertDone() {
        guard let ref = currentAlertRef else {
            bubbleView?.showFeedback("這則沒有可標記的待辦。", failed: true)
            placeBubble()
            return
        }
        confirmMessages([ref])
    }
    @objc func snoozeAlert() {
        let refs = currentAlertRef.map { [$0] } ?? []
        let matching = pendingMatching(refs)
        inbox?.store.update(matching) {
            $0.nagAt = Date().addingTimeInterval(1800)
            $0.snoozedUntil = $0.nagAt
        }
        appendObservation(matching.isEmpty ? "這則訊息的狀態已更新，沒有延後新的待辦。" :
            "好，30 分鐘後再提醒：" + refs.map { "\($0.who)：\($0.ask)" }.joined(separator: "、"))
        nextAlertPage()
    }
    func markDone(_ message: InboxMessage) {
        confirmMessages([message])
    }
    func confirmMessages(_ messages: [InboxMessage]) {
        let selectedIDs = Set(messages.map(\.id))
        func report(_ text: String, failed: Bool = false) {
            dashboard.model.messageActionNote = text
            appendObservation(text)
            if displayedAlertPanel === bubble, let ref = currentAlertRef, selectedIDs.contains(ref.id) {
                bubbleView?.showFeedback(text, failed: failed)
                placeBubble()
            }
            refreshDashboard()
        }
        guard let store = inbox?.store else {
            report("無法儲存：訊息資料尚未就緒，請稍後再試。", failed: true)
            return
        }
        let selected = messages.filter { !Inbox.isOutgoing($0) }
        guard !selected.isEmpty else {
            report("這裡沒有可標記的收到訊息。", failed: true)
            return
        }
        let alreadyConfirmed = Set(selected.filter { store.isConfirmed($0) }.map(\.id))
        let matching = selected.filter { !alreadyConfirmed.contains($0.id) }
        let confirmed = store.confirm(matching, at: Date())
        store.update(matching.filter { confirmed.contains($0.id) }) { $0.doneAt = Date(); $0.snoozedUntil = nil }
        let handled = confirmed.union(alreadyConfirmed)
        arbiter.removeConfirmed(handled)
        jarvis.interruptedAlerts = jarvis.interruptedAlerts.compactMap { previous in
            guard !previous.alert.refs.isEmpty else { return previous }
            var alert = previous.alert
            alert.refs.removeAll { handled.contains($0.id) }
            guard !alert.refs.isEmpty else { return nil }
            return (alert, min(previous.page, alert.pageCount - 1))
        }
        let failed = Set(matching.map(\.id)).subtracting(confirmed).count
        let note = failed > 0 ? "有 \(failed) 則儲存失敗，尚未標記；請稍後重試。" :
            confirmed.isEmpty ? "這則先前已標記為已處理。" :
            confirmed.count == 1 ? "✓ 已儲存，這則已標記為已處理。" : "✓ 已儲存，\(confirmed.count) 則已標記為已處理。"
        if displayedAlertPanel === bubble, let ref = currentAlertRef, handled.contains(ref.id) {
            showCurrentAlertPage(feedback: note)
        }
        report(note, failed: failed > 0)
    }
}

struct InboxLesson: Codable, Equatable {
    let sender: String
    let prefix: String
    var label: String { "\(sender.prefix(20))・\(prefix)" }
    static func key(_ m: InboxMessage) -> String {
        let base = (m.subject.isEmpty ? m.text : m.subject).replacingOccurrences(of: "[0-9/:-]+", with: "", options: .regularExpression)
        return String(base.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
    }
    static func from(_ m: InboxMessage) -> InboxLesson { InboxLesson(sender: m.sender, prefix: key(m)) }
    static func match(_ m: InboxMessage, in lessons: [InboxLesson]) -> InboxLesson? {
        let k = key(m)
        return lessons.first { $0.sender == m.sender && !$0.prefix.isEmpty && k.hasPrefix($0.prefix) }
    }
    static func isCorrection(_ text: String) -> Bool {
        text.range(of: "(不是高優先|不算高優先|不是重要|不重要|不用提醒|不需要提醒|別再提醒|不要再提醒|不用追|判斷錯|判錯|誤判|搞錯|弄錯|不是要我|不是給我|跟我無關|不關我的事|不是我要處理|不是急件)",
                   options: .regularExpression) != nil
    }
}

@MainActor
extension PetApp {
    func applyPriorityCorrection(_ text: String) -> String? {
        guard InboxLesson.isCorrection(text), let store = inbox?.store else { return nil }
        let recent = store.conversations().flatMap { $0 }
            .filter { $0.priority == "high" && $0.time > Date().addingTimeInterval(-3 * 86400) }
            .sorted { $0.time > $1.time }
        guard let latest = recent.first else { return nil }
        let named = recent.first { m in
            [m.who, m.sender, m.subject].contains { !$0.isEmpty && $0.count >= 2 && text.localizedCaseInsensitiveContains(String($0.prefix(12))) }
        }
        let target = named ?? latest
        let lesson = InboxLesson.from(target)
        store.update(recent.filter { InboxLesson.match($0, in: [lesson]) != nil || $0.id == target.id }) {
            $0.priority = "low"; $0.reason = "你更正：不是高優先"; $0.doneAt = Date()
        }
        var lessons = inboxLessons
        if !lessons.contains(lesson) { lessons.append(lesson); inboxLessons = lessons }
        if jarvis.current?.refs.contains(where: { $0.thread == target.thread }) == true { hideBubble() }
        appendObservation("你更正了優先順序：\(target.source) · \(target.sender)\n「\(target.subject.prefix(40))」改成一般，之後同一寄件者、同類主旨不再列高優先。")
        refreshDashboard()
        return "好，「\(target.subject.isEmpty ? target.headline : String(target.subject.prefix(30)))」改成一般，不再追問。之後 \(target.who) 寄來的同類信也不會再列高優先。"
    }
    var inboxLessons: [InboxLesson] {
        get { (preferences.data(forKey: "inboxLessons")).flatMap { try? JSONDecoder().decode([InboxLesson].self, from: $0) } ?? [] }
        set { preferences.set(try? JSONEncoder().encode(newValue), forKey: "inboxLessons") }
    }
}
