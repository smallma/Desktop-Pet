import AppKit

extension Sentinel {
    private static let weekdayNames = ["日": 1, "天": 1, "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7,
                                       "sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
    private static let monthDay = #"(\d{1,2})(?:/|月)(\d{1,2})[日號]?"#
    private static let weekdayPatterns = [
        monthDay + #"\s*[（(]\s*(?:週|周|星期|禮拜)?\s*([一二三四五六日天])\s*[)）]"#,
        monthDay + #"\s*(?:週|周|星期|禮拜)([一二三四五六日天])"#,
        monthDay + #"\s*\(\s*(?i:(sun|mon|tue|wed|thu|fri|sat))[a-z]*\.?\s*\)"#,
    ].map { try! NSRegularExpression(pattern: $0) }
    private static let dateTime = try! NSRegularExpression(pattern:
        monthDay + #"\s*(?:[（(][^)）]{1,4}[)）])?\s*(上午|下午|早上|中午|晚上)?\s*(\d{1,2})[:：](\d{2})"#)

    static func resolve(month: Int, day: Int, now: Date, calendar: Calendar = .current) -> Date? {
        let year = calendar.component(.year, from: now)
        return (year - 1...year + 1).compactMap { y -> Date? in
            guard let d = calendar.date(from: DateComponents(year: y, month: month, day: day)),
                  calendar.component(.month, from: d) == month, calendar.component(.day, from: d) == day else { return nil }
            return d
        }.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }
    private static func groups(_ m: NSTextCheckingResult, in text: String) -> [String?] {
        (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }

    static func weekdayMistakes(in text: String, now: Date, calendar: Calendar = .current) -> [String] {
        let label = ["", "日", "一", "二", "三", "四", "五", "六"]
        var found: [String] = []
        for pattern in weekdayPatterns {
            for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let g = groups(m, in: text)
                guard let month = g[1].flatMap(Int.init), let day = g[2].flatMap(Int.init),
                      let written = g[3].flatMap({ weekdayNames[$0.lowercased()] }),
                      let date = resolve(month: month, day: day, now: now, calendar: calendar) else { continue }
                let actual = calendar.component(.weekday, from: date)
                if actual != written, let whole = g[0] { found.append("「\(whole)」其實是星期\(label[actual])") }
            }
        }
        return found
    }

    static func clashes(in text: String, events: [ScheduledItem], now: Date, calendar: Calendar = .current) -> [String] {
        dateTime.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            let g = groups(m, in: text)
            guard let month = g[1].flatMap(Int.init), let day = g[2].flatMap(Int.init),
                  var hour = g[4].flatMap(Int.init), let minute = g[5].flatMap(Int.init), hour < 24, minute < 60,
                  let date = resolve(month: month, day: day, now: now, calendar: calendar) else { return nil }
            if let half = g[3], ["下午", "晚上"].contains(half), hour < 12 { hour += 12 }
            guard let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date),
                  let event = events.first(where: { $0.due <= at && at < ($0.end ?? $0.due.addingTimeInterval(1800)) }) else { return nil }
            return "\(g[0] ?? "") 你已經有「\(event.title.prefix(20))」"
        }
    }

    static func draftAlert(draft: String, app: String, bundle: String, events: [ScheduledItem], now: Date) -> JarvisAlert? {
        guard messagingApps.contains(bundle), !draft.isEmpty else { return nil }
        let problems = weekdayMistakes(in: draft, now: now) + clashes(in: draft, events: events, now: now)
        guard !problems.isEmpty else { return nil }
        let list = problems.prefix(2).joined(separator: "；")
        return JarvisAlert(kind: "draft-check", key: "draft-\(bundle)-\(list)", level: .orange, title: "送出前再看一下",
                           message: "\(app) 正在打的內容：\(list)。確認後再送。",
                           evidence: "比對草稿日期與萬年曆、macOS 行事曆；草稿未保存")
    }

    private static let tonePatterns: [(NSRegularExpression, String)] = [
        (#"(?:你們?|妳|他們?|她們?|這種人|這些人|很多人|有些人|那些人|這個人|那個人|對方|同事|主管)\s*(?:是不是|到底|有沒有|根本就?|真的|也|就是|是個?|都是|都|很|有夠|太)*\s*(?:有神經病|神經病|有病(?!假|歷|史|痛|人)|腦子有病|白[癡痴]|智障|廢物|垃圾(?!桶|郵件|信箱)|沒腦[子袋]?|有沒有腦[子袋]?)"#,
         "拿掉對人的評語，寫出哪個行為或哪一處內容需要調整。"),
        (#"(?:你|妳)(?:到底)?(?:會不會做事|有沒有在用腦|是看不懂中文嗎|連這個都不會|連這都不會|每次都在拖累大家)|\b(?:you(?:'re| are) (?:an? )?(?:idiot|moron|incompetent)|are you (?:stupid|an idiot))\b"#,
         "直接寫出缺漏和你需要的結果。"),
        (#"(?:我會|我要|我一定會)?讓你(?:後悔|在這行混不下去|混不下去)|你給我等著|你敢再.{0,16}試試看|要你好看|\byou(?:'ll| will) regret this\b"#,
         "說明具體影響和要走的處理流程。"),
    ].map { pattern, guidance in (try! NSRegularExpression(pattern: pattern, options: .caseInsensitive), guidance) }

    static func draftToneFinding(_ snapshot: WorkSnapshot) -> (phrase: String, guidance: String)? {
        guard snapshot.draftIsMessageComposer else { return nil }
        let written = snapshot.draft.split(whereSeparator: \.isNewline).prefix {
            $0.range(of: #"(?i)^\s*(?:(?:from|sent|寄件者|發件人|寄件日期)\s*[:：]|-+\s*(?:original message|forwarded message))"#, options: .regularExpression) == nil
        }.filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("＞")
        }.joined(separator: "\n")
        let text = written.replacingOccurrences(of: #"[「『“"][^」』”"\n]{1,200}[」』”"]"#, with: "\n", options: .regularExpression)
        for (pattern, guidance) in tonePatterns {
            guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { continue }
            return (String(text[range]), guidance)
        }
        return nil
    }

    static func draftToneAlert(snapshot: WorkSnapshot, bundle: String, now: Date) -> JarvisAlert? {
        guard messagingApps.contains(bundle), let finding = draftToneFinding(snapshot) else { return nil }
        let key = "draft-tone:" + BubbleDismissals.fingerprint([bundle, snapshot.window, finding.phrase.lowercased()])
        return JarvisAlert(kind: "draft-tone", key: key, level: .orange, title: "送出前核對用字",
                           message: "「\(finding.phrase)」可能被理解成針對個人的用語。\n\(finding.guidance)",
                           evidence: "目前正在編輯的 Teams／Outlook 訊息",
                           displayReceipt: key, expiresAt: now.addingTimeInterval(30), contextSnapshot: snapshot)
    }

    static func doubleBooked(_ events: [ScheduledItem], now: Date) -> [(key: String, alert: JarvisAlert)] {
        let soon = events.filter { $0.due > now && $0.due < now.addingTimeInterval(86400) && $0.end != nil }.sorted { $0.due < $1.due }
        var out: [(String, JarvisAlert)] = []
        for (i, a) in soon.enumerated() {
            for b in soon[(i + 1)...] where b.due < a.end! && !(a.title == b.title && a.due == b.due) {
                let when = DateFormatter.localizedString(from: b.due, dateStyle: .short, timeStyle: .short)
                out.append(("\(a.id):\(Int(a.due.timeIntervalSince1970)):clash:\(b.id)", JarvisAlert(
                    kind: "clash", key: "clash-\(a.id)-\(b.id)", level: .orange, title: "會議撞期",
                    message: "\(when)「\(a.title.prefix(16))」和「\(b.title.prefix(16))」時間重疊，要先決定去哪一場。",
                    evidence: "\(a.source)、\(b.source) 的時間互相重疊")))
            }
        }
        return out
    }

    static func maybeMissed(_ events: [ScheduledItem], now: Date, joinedSince: (Date) -> Bool, front: String, idle: TimeInterval) -> (key: String, alert: JarvisAlert)? {
        guard idle < 60 else { return nil }
        guard let event = events.first(where: {
            $0.invited && (300...1200).contains(now.timeIntervalSince($0.due)) && ($0.end ?? .distantFuture) > now && !joinedSince($0.due)
        }) else { return nil }
        let minutes = Int(now.timeIntervalSince(event.due) / 60)
        return ("\(event.id):\(Int(event.due.timeIntervalSince1970)):missed", JarvisAlert(
            kind: "missed-meeting", key: "missed-\(event.id)-\(Int(event.due.timeIntervalSince1970))", level: .orange, title: "會議已開始 \(minutes) 分鐘",
            message: "「\(event.title.prefix(24))」\(minutes) 分鐘前就開始了，這台 Mac 沒看到你進會議。要參加的話現在進去還來得及；在別的裝置上了就不用理我。",
            evidence: "\(event.source)；尚未取得可與這場會議核對的入會控制項",
            expiresAt: min(event.end ?? .distantFuture, event.due.addingTimeInterval(1200)), meetingOccurrence: event))
    }
    static func looksLikeMeeting(_ segment: TimelineSegment) -> Bool {
        meetingApps.contains(segment.bundle)
            || segment.title.range(of: "(?i)(teams|zoom|webex|google meet|meet\\.google)", options: .regularExpression) != nil
    }
}

@MainActor
extension PetApp {
    func checkCalendar(now: Date, front: String, idle: TimeInterval) {
        var fresh: [(key: String, alert: JarvisAlert)] = Sentinel.doubleBooked(calendar.events, now: now)
        let notJoined = calendar.events.filter { !meetingAttendance.hasJoined($0, now: now) }
        if meetingPresenceTask == nil, let missed = Sentinel.maybeMissed(notJoined, now: now, joinedSince: { _ in false }, front: front, idle: idle) { fresh.append(missed) }
        let new = fresh.filter { !reminders.sent.contains($0.key) }
        guard !new.isEmpty else { return }
        for item in new { reminders.sent.insert(item.key); arbiter.submit(item.alert, now: now) }
        let delivered = Set(preferences.stringArray(forKey: "sentReminderKeys") ?? [])
        preferences.set(Array(delivered.union(new.map(\.key))), forKey: "sentReminderKeys")
    }
}
