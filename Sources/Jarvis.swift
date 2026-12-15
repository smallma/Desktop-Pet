import AppKit
import IOKit.ps
import Network

// MARK: - Alerts

enum AlertLevel: Int, Comparable {
    case green, orange, red
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var label: String { ["提醒", "注意", "警示"][rawValue] }
}

struct JarvisAlert: Equatable {
    let kind: String
    let key: String
    let level: AlertLevel
    let title: String
    var message: String
    let evidence: String
    var refs: [InboxMessage] = []
    var link: URL? = nil
    var image: URL? = nil
    var conversationThread: String? = nil
    var conversationRevision: String? = nil
    var imageAlt: String? = nil
    var scheduledReminder: DueReminder? = nil
    var relatedThreads: [String] = []
    var relatedSourceThread: String? = nil
    var displayReceipt: String? = nil
    var expiresAt: Date? = nil
    var meetingOccurrence: ScheduledItem? = nil
    var onlineHeadline: String? = nil
    var contextSnapshot: WorkSnapshot? = nil
    var contextDay: String? = nil
    var messageSource: InboxMessage? = nil
    var isWork: Bool {
        !refs.isEmpty || contextSnapshot != nil || contextDay != nil || scheduledReminder != nil || conversationThread != nil || meetingOccurrence != nil ||
            ["brief", "backlog", "followup", "meeting", "clash", "screen-problem"].contains(kind)
    }

    var hasOverviewPage: Bool { refs.count > 1 || (refs.count > 0 && kind == "brief") || kind == "backlog" }
    var pageCount: Int { max(1, refs.count + (hasOverviewPage ? 1 : 0)) }
    var overviewText: String {
        ([message] + refs.enumerated().map { "\($0.offset + 1). \($0.element.noticeLine)" })
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
    func ref(on page: Int) -> InboxMessage? {
        let index = page - (hasOverviewPage ? 1 : 0)
        return refs.indices.contains(index) ? refs[index] : nil
    }
}

struct AlertArbiter {
    var muted: [String: Date] = [:]
    private(set) var seen: [String: Date] = [:]
    private(set) var waiting: [JarvisAlert] = []
    static func cooldown(_ level: AlertLevel) -> TimeInterval { [3 * 3600, 1800, 600][level.rawValue] }

    mutating func submit(_ alert: JarvisAlert, now: Date) {
        if let until = muted[alert.kind], until > now { return }
        if let last = seen[alert.key], now.timeIntervalSince(last) < Self.cooldown(alert.level) { return }
        guard !waiting.contains(where: { $0.key == alert.key }) else { return }
        if let reminder = alert.scheduledReminder {
            waiting.removeAll { $0.scheduledReminder?.item.id == reminder.item.id }
        }
        if alert.kind.hasPrefix("inbox:") { waiting.removeAll { $0.kind == alert.kind } }
        waiting.append(alert)
        waiting = waiting.enumerated().sorted {
            ($0.element.level, $0.element.isWork ? 1 : 0, -$0.offset) > ($1.element.level, $1.element.isWork ? 1 : 0, -$1.offset)
        }.map(\.element)
    }
    mutating func removePending(kind: String) { waiting.removeAll { $0.kind == kind } }
    mutating func takeInterruptingAlert(now: Date) -> JarvisAlert? {
        guard let index = waiting.firstIndex(where: {
            let draftWarning = $0.contextSnapshot != nil && ($0.level == .red || $0.kind == "draft-tone")
            let assignedCheck = $0.level == .red && $0.refs.first?.reason == Inbox.assignedCheckReason
            return (draftWarning || assignedCheck) &&
                ($0.expiresAt ?? .distantFuture) > now && (muted[$0.kind] ?? .distantPast) <= now
        }) else { return nil }
        let alert = waiting.remove(at: index)
        seen[alert.key] = now
        return alert
    }
    mutating func filterPending(_ transform: (JarvisAlert) -> JarvisAlert?) {
        waiting = waiting.compactMap(transform)
    }
    mutating func removeConfirmed(_ ids: Set<String>) {
        waiting = waiting.compactMap { alert in
            guard !alert.refs.isEmpty else { return alert }
            guard alert.refs.contains(where: { ids.contains($0.id) }) else { return alert }
            var updated = alert
            updated.refs.removeAll { ids.contains($0.id) }
            guard !updated.refs.isEmpty else { return nil }
            updated.message = "已確認項目已移除，還有 \(updated.refs.count) 件待確認。"
            return updated
        }
    }
    mutating func next(now: Date, idle: TimeInterval, canSpeak: Bool, activeKinds: Set<String> = []) -> JarvisAlert? {
        waiting.removeAll { (muted[$0.kind] ?? .distantPast) > now || ($0.expiresAt ?? .distantFuture) <= now }
        seen = seen.filter { now.timeIntervalSince($0.value) < 86400 }
        let workWaiting = waiting.contains(where: \.isWork)
        guard let index = waiting.firstIndex(where: {
            !($0.kind == "online" && workWaiting) &&
            ($0.level >= .orange || $0.isWork || idle >= 20 || activeKinds.contains($0.kind)) &&
            (canSpeak || $0.level == .red)
        }) else { return nil }
        let alert = waiting.remove(at: index)
        seen[alert.key] = now
        return alert
    }
    mutating func mute(_ kind: String, now: Date) {
        muted[kind] = now.addingTimeInterval(7 * 86400)
        waiting.removeAll { $0.kind == kind }
    }
}

// MARK: - Detectors (pure, so every rule is checkable without the Mac being in that state)

enum Sentinel {
    static let meetingApps: Set<String> = ["com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos",
                                           "com.cisco.webexmeetingsapp", "Cisco-Systems.Spark", "com.apple.FaceTime"]
    static let messagingApps = Set(["com.microsoft.Outlook", "com.microsoft.teams2", "com.microsoft.teams"])
        .union(WorkObserver.browsers)

    private static let patterns: [(kind: String, regex: String)] = [
        ("私鑰", "-----BEGIN [A-Z ]*PRIVATE KEY-----"),
        ("API 金鑰", "(sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{35})"),
        ("存取權杖", "eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}"),
        ("密碼", "(?i)(password|passwd|pwd|密碼)\\s*[:：=]\\s*\\S{4,}"),
    ]
    static func secrets(in text: String) -> [String] {
        var found = patterns.filter { text.range(of: $0.regex, options: .regularExpression) != nil }.map(\.kind)
        if matches(in: text, "[A-Z][12][0-9]{8}").contains(where: validTaiwanID) { found.append("身分證字號") }
        if matches(in: text, "(?:[0-9][ -]?){12,18}[0-9]").contains(where: luhn) { found.append("信用卡號") }
        return found
    }
    static func redact(_ text: String) -> String {
        var out = text
        for pattern in patterns { out = out.replacingOccurrences(of: pattern.regex, with: "［已遮罩］", options: .regularExpression) }
        return out
    }
    private static func matches(in text: String, _ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
    }
    static func luhn(_ number: String) -> Bool {
        let digits = number.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, item in
            let v = item.offset % 2 == 1 ? item.element * 2 : item.element
            return total + (v > 9 ? v - 9 : v)
        }
        return sum % 10 == 0
    }
    static func validTaiwanID(_ id: String) -> Bool {
        let letters = "ABCDEFGHJKLMNPQRSTUVXYWZIO"
        guard id.count == 10, let first = id.first, let index = letters.firstIndex(of: first) else { return false }
        let code = letters.distance(from: letters.startIndex, to: index) + 10
        let digits = id.dropFirst().compactMap(\.wholeNumberValue)
        guard digits.count == 9 else { return false }
        let weights = [8, 7, 6, 5, 4, 3, 2, 1, 1]
        return (code / 10 + code % 10 * 9 + zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 }) % 10 == 0
    }
    static func secretAlert(draft: String, app: String, bundle: String) -> JarvisAlert? {
        guard messagingApps.contains(bundle), !draft.isEmpty else { return nil }
        let kinds = secrets(in: draft)
        guard !kinds.isEmpty else { return nil }
        let list = kinds.joined(separator: "、")
        return JarvisAlert(kind: "secret", key: "secret-\(bundle)-\(list)-\(draft.count / 40)", level: .red,
                           title: "送出前先看一下", message: "你在 \(app) 正在打的內容看起來有\(list)。確定要傳給對方再送出。",
                           evidence: "\(app) 編輯欄位符合\(list)格式；內容未保存")
    }

    struct System: Equatable {
        var battery: Int?
        var charging = true
        var freeGB: Double?
        var offlineFor: TimeInterval = 0
        var hog: String?
        var hogMinutes = 0
    }
    static func system(_ s: System) -> [JarvisAlert] {
        var alerts: [JarvisAlert] = []
        if let b = s.battery, !s.charging, b <= 15 {
            let critical = b <= 7
            alerts.append(JarvisAlert(kind: "battery", key: "battery-\(critical ? "critical" : "low")", level: critical ? .red : .orange,
                title: "電池剩 \(b)%", message: critical ? "電池只剩 \(b)%，沒接電源。先存檔、插電，不然等一下直接黑畫面。"
                                                         : "電池剩 \(b)%，沒插電。開會或跑東西前先接電源。",
                evidence: "電池 \(b)%，未接電源"))
        }
        if let gb = s.freeGB, gb < 10 {
            let critical = gb < 3
            alerts.append(JarvisAlert(kind: "disk", key: "disk-\(critical ? "critical" : "low")", level: critical ? .red : .orange,
                title: "磁碟快滿了", message: String(format: "磁碟只剩 %.1f GB。%@", gb, critical ? "存檔和更新都可能失敗，先清一點空間。" : "錄影、build 或下載大檔前先清一下。"),
                evidence: String(format: "可用空間 %.1f GB", gb)))
        }
        if s.offlineFor >= 20 {
            alerts.append(JarvisAlert(kind: "network", key: "offline", level: .orange, title: "網路斷了",
                message: "網路已經斷了 \(Int(s.offlineFor)) 秒。Teams、Outlook 的訊息可能沒送出去，先確認一下。",
                evidence: "系統網路狀態：無法連線 \(Int(s.offlineFor)) 秒"))
        }
        if let hog = s.hog, s.hogMinutes >= 5 {
            alerts.append(JarvisAlert(kind: "cpu", key: "cpu-\(hog)", level: .green, title: "有程式在狂吃 CPU",
                message: "\(hog) 已經連續 \(s.hogMinutes) 分鐘吃滿 CPU。風扇狂轉、電池掉很快多半是它，不需要的話可以關掉。",
                evidence: "\(hog) CPU ≥ 80% 持續 \(s.hogMinutes) 分鐘"))
        }
        return alerts
    }
    static func meeting(_ events: [ScheduledItem], now: Date, front: String, frontName: String, idle: TimeInterval) -> JarvisAlert? {
        guard idle < 30, !front.isEmpty, !meetingApps.contains(front) else { return nil }
        for event in events.sorted(by: { $0.due < $1.due }) {
            let seconds = event.due.timeIntervalSince(now)
            let stamp = "\(event.id):\(Int(event.due.timeIntervalSince1970))"
            if seconds > 0 && seconds <= 60 {
                return JarvisAlert(kind: "meeting", key: stamp + ":soon", level: .red, title: "會議 1 分鐘內開始",
                    message: "「\(event.title.prefix(30))」不到 1 分鐘就開始，你還在 \(frontName)。先切過去。",
                    evidence: "\(event.source)；前景 App：\(frontName)")
            }
            if seconds <= 0 && seconds >= -180 {
                return JarvisAlert(kind: "meeting", key: stamp + ":late", level: .red, title: "會議已經開始",
                    message: "「\(event.title.prefix(30))」已經開始 \(max(1, Int(-seconds / 60))) 分鐘，你還在 \(frontName)。",
                    evidence: "\(event.source)；前景 App：\(frontName)")
            }
        }
        return nil
    }
    static func isEdited(_ title: String) -> Bool {
        ["已編輯", "Edited", "未儲存", "Unsaved", "●"].contains { title.contains($0) } || title.hasPrefix("*")
    }
    static func unsaved(title: String, app: String, since: Date, now: Date) -> JarvisAlert? {
        let minutes = Int(now.timeIntervalSince(since) / 60)
        guard minutes >= 30 else { return nil }
        return JarvisAlert(kind: "unsaved", key: "unsaved-\(app)-\(title)", level: .orange, title: "\(minutes) 分鐘沒存檔",
            message: "\(app) 的「\(title.prefix(30))」已經 \(minutes) 分鐘沒存。按一下 ⌘S，當機就不心疼。",
            evidence: "視窗標題顯示未儲存超過 \(minutes) 分鐘")
    }
    static func workload(streak: TimeInterval, now: Date, lateAfter: Date?, day: String) -> [JarvisAlert] {
        var alerts: [JarvisAlert] = []
        if streak >= 5400 {
            alerts.append(JarvisAlert(kind: "break", key: "streak-\(day)-\(Int(streak / 5400))", level: .green, title: "連續 \(Int(streak / 60)) 分鐘",
                message: "已經連續 \(Int(streak / 60)) 分鐘沒離開超過 5 分鐘。找個段落站起來，回來我幫你接上。",
                evidence: "鍵鼠連續有操作，中間沒有 5 分鐘以上的閒置"))
        }
        if let lateAfter, now > lateAfter {
            alerts.append(JarvisAlert(kind: "late", key: "late-\(day)", level: .green, title: "比平常晚很多了",
                message: "比你平常收工晚了兩小時以上。今天剩下的，挑一件最重要的收尾就好。",
                evidence: "依本機時間軸算出的平常收工時間"))
        }
        return alerts
    }
}

// MARK: - Timeline memory (local only, 30 days)

struct TimelineSegment: Codable, Equatable {
    var start: Date
    var end: Date
    let app: String
    let bundle: String
    let title: String
    var seconds: TimeInterval { end.timeIntervalSince(start) }
}

struct Baseline: Equatable {
    let start: Int, end: Int, activeMinutes: Int, days: Int
}

final class Timeline {
    let directory: URL
    let keepDays = 30
    private(set) var current: TimelineSegment?
    private var calendar = Calendar(identifier: .gregorian)
    private let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    init(directory: URL) {
        self.directory = directory
        calendar.timeZone = .current
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    static func standard() -> Timeline {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Timeline(directory: base.appendingPathComponent("DesktopPetShare/timeline", isDirectory: true))
    }
    func dayKey(_ date: Date) -> String { dayFormat.string(from: date) }
    private func file(_ day: Date) -> URL { directory.appendingPathComponent(dayKey(day) + ".jsonl") }

    func record(app: String, bundle: String, title: String, at now: Date) {
        let title = String(Sentinel.redact(title).prefix(120))
        if var open = current, open.bundle == bundle, open.title == title,
           now.timeIntervalSince(open.end) <= 20, calendar.isDate(open.start, inSameDayAs: now) {
            open.end = now; current = open; return
        }
        flush()
        current = TimelineSegment(start: now, end: now, app: app, bundle: bundle, title: title)
    }
    func flush() {
        guard let open = current else { return }
        current = nil
        guard open.seconds >= 5, let line = try? JSONEncoder().encode(open) else { return }
        let url = file(open.start)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data("\n".utf8))
    }
    func segments(on day: Date) -> [TimelineSegment] {
        let saved = ((try? String(contentsOf: file(day), encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
            try? JSONDecoder().decode(TimelineSegment.self, from: Data($0.utf8))
        }
        if let open = current, calendar.isDate(open.start, inSameDayAs: day) { return saved + [open] }
        return saved
    }
    var days: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasSuffix(".jsonl") }.map { String($0.dropLast(6)) }.sorted()
    }
    func prune(now: Date) {
        guard let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: calendar.startOfDay(for: now)) else { return }
        for day in days {
            if let date = dayFormat.date(from: day), date < cutoff {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(day + ".jsonl"))
            }
        }
    }
    func wipe() {
        current = nil
        for day in days { try? FileManager.default.removeItem(at: directory.appendingPathComponent(day + ".jsonl")) }
    }
    func baseline(before now: Date, lookback: Int = 14) -> Baseline? {
        var starts: [Int] = [], ends: [Int] = [], actives: [Int] = []
        for offset in 1...lookback {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let summary = DaySummary(segments(on: day))
            guard summary.active >= 1800, let first = summary.first, let last = summary.last else { continue }
            starts.append(minuteOfDay(first)); ends.append(minuteOfDay(last)); actives.append(Int(summary.active / 60))
        }
        guard starts.count >= 3 else { return nil }
        func median(_ values: [Int]) -> Int { values.sorted()[values.count / 2] }
        return Baseline(start: median(starts), end: median(ends), activeMinutes: median(actives), days: starts.count)
    }
    func minuteOfDay(_ date: Date) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date); return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
    func date(minuteOfDay minute: Int, on day: Date) -> Date {
        calendar.startOfDay(for: day).addingTimeInterval(TimeInterval(minute * 60))
    }
}

struct DaySummary {
    let active: TimeInterval
    let apps: [(name: String, seconds: TimeInterval)]
    let titles: [(name: String, seconds: TimeInterval)]
    let first: Date?, last: Date?
    let focus: (app: String, seconds: TimeInterval)?
    init(_ segments: [TimelineSegment]) {
        active = segments.reduce(0) { $0 + $1.seconds }
        func ranked(_ key: (TimelineSegment) -> String) -> [(name: String, seconds: TimeInterval)] {
            Dictionary(grouping: segments, by: key).map { ($0.key, $0.value.reduce(0) { $0 + $1.seconds }) }
                .filter { !$0.0.isEmpty }.sorted { $0.1 > $1.1 }
        }
        apps = ranked(\.app)
        titles = ranked { $0.title.isEmpty ? "" : "\($0.app)「\($0.title)」" }
        first = segments.map(\.start).min(); last = segments.map(\.end).max()
        var best: (app: String, seconds: TimeInterval)?, run: (app: String, start: Date, end: Date)?
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            if let open = run, open.app == segment.app, segment.start.timeIntervalSince(open.end) <= 60 {
                run = (open.app, open.start, max(open.end, segment.end))
            } else { run = (segment.app, segment.start, segment.end) }
            if let open = run, open.end.timeIntervalSince(open.start) > best?.seconds ?? 0 {
                best = (open.app, open.end.timeIntervalSince(open.start))
            }
        }
        focus = best
    }
    var top: String { titles.first?.name ?? apps.first?.name ?? "還沒有紀錄" }
}

func spoken(_ seconds: TimeInterval) -> String {
    let minutes = Int(seconds / 60)
    return minutes >= 60 ? "\(minutes / 60) 小時 \(minutes % 60) 分" : "\(minutes) 分鐘"
}

// MARK: - Live state

struct JarvisState {
    var streakStart: Date?
    var edited: (key: String, since: Date)?
    var hogStreak: [String: Int] = [:]
    var offlineSince: Date?
    var system = Sentinel.System()
    var lastSystemCheck = Date.distantPast
    var lastFollowUp = Date.distantPast
    var awaySince: Date?
    var current: JarvisAlert?
    var currentPage = 0
    var interruptedAlerts: [(alert: JarvisAlert, page: Int)] = []
    var sampling = false
    var monitor: NWPathMonitor?

    mutating func updateHogs(_ hot: [String]) {
        hogStreak = Dictionary(uniqueKeysWithValues: Set(hot).map { ($0, (hogStreak[$0] ?? 0) + 1) })
        let worst = hogStreak.max { $0.value < $1.value }
        system.hog = worst?.key; system.hogMinutes = worst?.value ?? 0
    }
    static func battery() -> (percent: Int, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (current * 100 / max, (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }
    static func freeGB() -> Double? {
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map { Double($0) / 1e9 }
    }
    static func hotProcesses() -> [String] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Aceo", "pcpu=,comm="]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let cpu = Double(parts[0]), cpu >= 80, parts[1] != "DesktopPetShare" else { return nil }
            return String(parts[1])
        }
    }
}

// MARK: - Wiring

@MainActor
extension PetApp {
    func startJarvis() {
        timeline.prune(now: Date())
        if let saved = preferences.dictionary(forKey: "jarvisMuted") as? [String: Date] { arbiter.muted = saved }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                guard let self else { return }
                if path.status == .satisfied {
                    self.jarvis.offlineSince = nil; self.jarvis.system.offlineFor = 0
                } else if self.jarvis.offlineSince == nil { self.jarvis.offlineSince = Date() }
            }
        }
        monitor.start(queue: .main)
        jarvis.monitor = monitor
    }
    func jarvisTick(idle: TimeInterval) {
        let now = Date(), app = NSWorkspace.shared.frontmostApplication
        let bundle = app?.bundleIdentifier ?? "", name = app?.localizedName ?? "未知 App"
        let ignored = bundle.isEmpty || bundle == Bundle.main.bundleIdentifier || bundle == "com.apple.loginwindow"
        if idle >= 300 { jarvis.streakStart = nil } else if jarvis.streakStart == nil { jarvis.streakStart = now }
        if idle >= 60 { timeline.flush() }
        else if !ignored, let pid = app?.processIdentifier, !jarvis.sampling {
            jarvis.sampling = true
            Task { [weak self] in
                let title = await Task.detached(priority: .utility) { WorkObserver.windowTitle(pid: pid) }.value
                guard let self else { return }
                self.jarvis.sampling = false
                guard self.observing, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.timeline.record(app: name, bundle: bundle, title: title, at: now)
                self.brainNotice(title: title, app: name, now: now)
                self.checkUnsaved(title: title, app: name, now: now)
            }
        }
        checkCalendar(now: now, front: ignored ? "" : bundle, idle: idle)
        refreshMeetingNotes(now: now)
        checkBrainHealth(now: now)
        resurfaceSaved(now: now)
        queueUnreadWork(now: now)
        let late = timeline.baseline(before: now).map { timeline.date(minuteOfDay: $0.end + 120, on: now) }
            ?? timeline.date(minuteOfDay: 21 * 60, on: now)
        for alert in Sentinel.workload(streak: jarvis.streakStart.map { now.timeIntervalSince($0) } ?? 0, now: now,
                                       lateAfter: idle < 30 ? late : nil, day: timeline.dayKey(now)) {
            arbiter.submit(alert, now: now)
        }
        if now.timeIntervalSince(jarvis.lastSystemCheck) >= 60 { jarvis.lastSystemCheck = now; sampleSystem() }
        jarvis.system.offlineFor = jarvis.offlineSince.map { now.timeIntervalSince($0) } ?? 0
        for alert in Sentinel.system(jarvis.system) { arbiter.submit(alert, now: now) }
        if idle >= 1200, jarvis.awaySince == nil { jarvis.awaySince = now.addingTimeInterval(-idle) }
        if idle < 30, let since = jarvis.awaySince {
            jarvis.awaySince = nil
            if let alert = welcomeBack(since: since, now: now) { arbiter.submit(alert, now: now) }
        }
        if now.timeIntervalSince(jarvis.lastFollowUp) >= 60 { jarvis.lastFollowUp = now; followUp(now: now) }
        scheduleBriefings(now: now, idle: idle)
        deliverJarvis(idle: idle)
    }
    private func followUp(now: Date) {
        let represented = representedWorkIDs
        let due = Inbox.followUps(unreadWorkMessages(now), now: now).filter { !represented.contains($0.id) }
        guard !due.isEmpty else { return }
        inbox?.store.update(due) { $0.nagAt = now.addingTimeInterval(1800); $0.nags = ($0.nags ?? 0) + 1 }
        let items = Inbox.digest(due), shown = Array(items.prefix(3))
        let text = shown.count == 1
            ? "\(shown[0].who) 這件尚未確認：\n\(shown[0].brief)"
            : "這幾件事還在等你確認。"
        arbiter.submit(JarvisAlert(kind: "followup", key: "followup-" + due.map(\.id).joined(separator: ","), level: .green,
                                   title: "還沒處理", message: text,
                                   evidence: "高優先訊息超過 30 分鐘尚未確認或處理", refs: shown), now: now)
    }
    func welcomeBack(since: Date, now: Date) -> JarvisAlert? {
        let away = now.timeIntervalSince(since)
        guard away >= 1200 else { return nil }
        let highs = Inbox.digest(unreadWorkMessages(now).filter { $0.time >= since })
        let next = (confirmedReminders + calendar.events).filter { $0.due > now && $0.due < now.addingTimeInterval(5400) }.min { $0.due < $1.due }
        guard !highs.isEmpty || next != nil else { return nil }
        let text = next.map { "\(clock($0.due)) 有「\($0.title)」。" } ?? ""
        return JarvisAlert(kind: "brief", key: "welcome-\(Int(since.timeIntervalSince1970))", level: .green, title: "你不在的時候",
                           message: text, evidence: "Teams／Outlook 本機紀錄與行事曆", refs: Array(highs.prefix(3)))
    }
    func deliverJarvis(idle: TimeInterval) {
        let now = Date()
        refreshVisibleScheduledReminder(now: now)
        withdrawStaleContextAlerts(now: now)
        arbiter.filterPending { self.undismissedAlert($0, now: now) }
        let savedWork = jarvis.interruptedAlerts.contains { ($0.alert.isWork || $0.alert.level >= .orange) && undismissedAlert($0.alert) != nil }
        let workWaiting = savedWork || !unreadWorkMessages(now).isEmpty || arbiter.waiting.contains { $0.isWork || $0.level >= .orange }
        if workWaiting {
            arbiter.removePending(kind: "online")
            if jarvis.current?.kind == "online", displayedAlertPanel === bubble {
                bubbleTimer?.invalidate(); bubbleRotationTimer?.invalidate(); bubbleView?.finishTyping()
                bubble?.orderOut(nil); jarvis.current = nil; jarvis.currentPage = 0; displayedAlertPanel = nil
            }
        }
        if bubble?.isVisible == true, jarvis.current?.level != .red, !quiet, !manualReplyActive, !dashboardInUse, !petMenuOpen,
           !character.isDragging, perimeterSprint == nil, let alert = arbiter.takeInterruptingAlert(now: now),
           conversationAlertIsCurrent(alert), alert.refs.isEmpty || !pendingMatching(alert.refs).isEmpty {
            presentJarvis(alert)
            return
        }
        rotateBubbleIfNeeded()
        let busy = bubble?.isVisible == true || character.isDragging || manualReplyActive || petMenuOpen || dashboardInUse
        guard !character.isDragging, perimeterSprint == nil else { return }
        guard bubble?.isVisible != true else { return }
        if !busy && !quiet && !jarvis.interruptedAlerts.isEmpty && arbiter.waiting.isEmpty {
            while !jarvis.interruptedAlerts.isEmpty {
                var previous = jarvis.interruptedAlerts.removeFirst()
                guard let unseen = undismissedAlert(previous.alert) else { continue }
                if unseen.refs != previous.alert.refs { previous.page = 0 }
                previous.alert = unseen
                guard (arbiter.muted[previous.alert.kind] ?? .distantPast) <= Date() else { continue }
                guard conversationAlertIsCurrent(previous.alert) else { continue }
                guard scheduledAlertIsCurrent(previous.alert) else { continue }
                if !previous.alert.refs.isEmpty {
                    previous.alert.refs = pendingMatching(previous.alert.refs)
                    if previous.alert.refs.isEmpty && previous.alert.kind != "brief" { continue }
                }
                jarvis.current = previous.alert
                jarvis.currentPage = min(previous.page, previous.alert.pageCount - 1)
                showCurrentAlertPage()
                return
            }
        }
        let activeKinds: Set<String> = chatterLevel == .chatty ? ["brain", "online"] : []
        while var alert = arbiter.next(now: Date(), idle: idle, canSpeak: !quiet && !busy,
                                       activeKinds: activeKinds) {
            guard let unseen = undismissedAlert(alert) else { continue }
            alert = unseen
            guard conversationAlertIsCurrent(alert) else { continue }
            guard scheduledAlertIsCurrent(alert) else { continue }
            if !alert.refs.isEmpty {
                alert.refs = pendingMatching(alert.refs)
                if alert.refs.isEmpty && alert.kind != "brief" { continue }
            }
            presentJarvis(alert)
            return
        }
        if !busy && !quiet && arbiter.waiting.isEmpty && !jarvis.interruptedAlerts.isEmpty {
            deliverJarvis(idle: idle)
        }
    }
    func presentJarvis(_ alert: JarvisAlert) {
        guard !alert.message.isEmpty || !alert.refs.isEmpty else { return }
        guard !onlineAlertWasShown(alert) else { return }
        guard scheduledAlertIsCurrent(alert) else { return }
        guard let alert = undismissedAlert(alert) else { return }
        if let previous = jarvis.current, displayedAlertPanel === bubble, bubble?.isVisible == true {
            if previous.kind != "online" { jarvis.interruptedAlerts.append((previous, jarvis.currentPage)) }
        }
        jarvis.current = alert
        jarvis.currentPage = 0
        let log = "Jarvis \(alert.level.label)：\(alert.title)\n依據：\(alert.evidence)"
        appendObservation(alert.kind == "draft-tone" ? log : log + "\n" + alert.message)
        poseReset?.invalidate(); stopWalking()
        if alert.level == .red { hideBubble() }
        let move = resolvedNotifyMove(NotifyMoves.id(for: alert), level: alert.level)
        if isScreenNotifyMove(move) {
            playNotifyMove(move) { [weak self] in
                guard let self, self.jarvis.current?.key == alert.key, self.sessionAvailable,
                      self.scheduledAlertIsCurrent(alert), self.conversationAlertIsCurrent(alert) else { return }
                self.markScheduledAlertDelivered(alert)
                self.showCurrentAlertPage()
            }
        } else {
            playNotifyMove(move)
            markScheduledAlertDelivered(alert)
            showCurrentAlertPage()
        }
    }
    var currentAlertRef: InboxMessage? { jarvis.current?.ref(on: jarvis.currentPage) }
    func showCurrentAlertPage(feedback: String? = nil, now: Date = Date()) {
        guard var alert = jarvis.current else { return }
        guard scheduledAlertIsCurrent(alert, now: now) else {
            jarvis.current = nil; displayedAlertPanel = nil
            bubble?.orderOut(nil)
            return
        }
        if let reminder = alert.scheduledReminder,
           let latest = reminder.refreshed(items: confirmedReminders + calendar.events, now: now) {
            alert = latest.alert(note: meetingNote(for: latest.item))
            jarvis.current = alert
        }
        if alert.refs.contains(where: { !Inbox.isRecent($0.time, now: now) }) {
            guard let current = undismissedAlert(alert, now: now) else {
                finishCurrentAlert()
                return
            }
            alert = current
            jarvis.current = current
            jarvis.currentPage = 0
        }
        let sourceRef = currentAlertRef
        let sourceAction: () -> Void = { [weak self] in
            guard let self else { return }
            if let link = alert.link { NSWorkspace.shared.open(link) }
            else if let source = sourceRef ?? alert.messageSource { self.showMessageSource(source) }
            else if let thread = alert.conversationThread {
                self.dashboard.model.thread = thread
                self.dashboard.model.focusedMessageID = nil
                self.dashboard.model.filter = .all
                self.showDashboard(.messages)
            } else if !alert.refs.isEmpty {
                self.showPendingMessages()
            } else if alert.scheduledReminder != nil { self.showWorkSettings() }
            else if alert.kind == "brainHealth" { self.showBrainPage() }
            else { self.showActivity() }
        }
        let receipt = BubbleDismissals.alert(alert, page: jarvis.currentPage)
        guard !dismissedBubbles.contains(receipt), !(sourceRef.map { dismissedBubbles.hasRead($0) } ?? false) else {
            if alert.hasOverviewPage, jarvis.currentPage == 0,
               let page = (1..<alert.pageCount).first(where: { page in
                   alert.ref(on: page).map { !dismissedBubbles.hasRead($0) } ?? false
               }) {
                jarvis.currentPage = page
                showCurrentAlertPage(feedback: feedback)
                return
            }
            jarvis.current = nil; displayedAlertPanel = nil
            return
        }
        let title = alert.level == .red ? "警示 · \(alert.title)" : alert.title
        let tone: SpeechBubbleView.Tone = alert.level == .red ? .alert : alert.level == .orange ? .notice : .whisper
        let pagedTitle = alert.hasOverviewPage
            ? (jarvis.currentPage == 0 ? "\(title) · 總覽" : "\(title) · 第 \(jarvis.currentPage)/\(alert.refs.count) 件")
            : title
        let shown: Bool
        if let ref = currentAlertRef {
            let day = NewsPolicy.isToday(ref.time, now: now) ? "今天" : "昨天"
            let detail = "\(ref.source) · \(ref.sender) · \(day) \(clock(ref.time))\n\(ref.brief)"
            var navigation: [(String, Selector)] = []
            if jarvis.currentPage > 0 { navigation.append(("上一則", #selector(previousAlertPage))) }
            if jarvis.currentPage + 1 < alert.pageCount { navigation.append(("下一則", #selector(nextAlertPage))) }
            let handled = inbox?.store.isConfirmed(ref) == true || ref.doneAt != nil
            let canHandle = !handled && !Inbox.isOutgoing(ref)
            shown = showBubble(detail, title: pagedTitle, action: "查看對話", selector: #selector(openAlertThread),
                       secondary: canHandle ? ("標記已處理", #selector(markAlertDone)) : nil,
                       tone: tone, overDashboard: true, navigation: navigation,
                       feedback: feedback ?? (handled ? "✓ 這則已標記為已處理" : nil), dismissalReceipt: receipt, sourceAction: sourceAction,
                       readSources: [ref], sourceLabel: "查看這則原文 ↗")
        } else if alert.pageCount > 1 {
            shown = showBubble(alert.overviewText, title: pagedTitle, action: "看第 1 件", selector: #selector(nextAlertPage),
                       secondary: ("查看全部", #selector(openAlertThread)), tone: tone,
                       overDashboard: true,
                       feedback: feedback, dismissalReceipt: receipt, sourceAction: sourceAction,
                       sourceOverview: true, sourceLabel: "查看工作總覽 ↗")
        } else {
            let autoHide = alert.level == .red ? nil : Optional(max(alert.level == .orange ? 25 : 14, Double(alert.message.count) / 4))
            let action = alert.scheduledReminder != nil ? "看時程" : alert.conversationThread != nil ? "查看對話" : alert.link != nil ? (alert.link?.scheme == "obsidian" ? "看筆記" : "看原文") : alert.kind == "brainHealth" ? "看第二大腦" : ""
            let selector = alert.scheduledReminder != nil ? #selector(showWorkSettings) : alert.conversationThread != nil ? #selector(openAlertThread) : alert.link != nil ? #selector(openAlertLink) : alert.kind == "brainHealth" ? #selector(showBrainPage) : #selector(finishCurrentAlert)
            let relatedActions: [(String, Selector)] = alert.relatedSourceThread == nil ? [] : [("看另一個來源", #selector(openRelatedAlertThread))]
            shown = showBubble(alert.message, title: pagedTitle, action: action, selector: selector, autoHide: autoHide,
                       more: relatedActions, tone: tone, overDashboard: true, feedback: feedback, dismissalReceipt: receipt,
                       sourceAction: sourceAction, readSources: alert.messageSource.map { [$0] } ?? [],
                       sourceLabel: alert.messageSource == nil ? "來源與詳細資訊 ↗" : "查看這則原文 ↗")
        }
        guard shown else {
            jarvis.current = nil; displayedAlertPanel = nil
            bubble?.orderOut(nil)
            return
        }
        displayedAlertPanel = bubble
        if alert.contextDay != nil { markTodayContextShown(alert) }
        if alert.kind == "online" { markOnlineDialogueShown(alert.key, link: alert.link, message: alert.message, headline: alert.onlineHeadline) }
        let page = jarvis.currentPage
        let visibleRefID = currentAlertRef?.id
        if let view = bubbleView {
            view.isCurrent = { [weak self, weak view] in
                guard let self, let view else { return false }
                return self.bubbleView === view && self.bubble?.isVisible == true &&
                    self.jarvis.current?.key == alert.key && self.jarvis.currentPage == page &&
                    self.currentAlertRef?.id == visibleRefID
            }
        }
        if let imageURL = alert.image, let view = bubbleView {
            Task { [weak self, weak view] in
                var request = URLRequest(url: imageURL)
                request.timeoutInterval = 10
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      data.count <= 4_000_000,
                      let response = response as? HTTPURLResponse,
                      response.statusCode == 200,
                      response.mimeType?.hasPrefix("image/") == true,
                      response.url?.scheme == "https",
                      let picture = NSImage(data: data), let self, let view,
                      self.bubbleView === view, self.jarvis.current?.key == alert.key else { return }
                view.setPreviewImage(picture, alt: alert.imageAlt ?? "文章配圖")
                self.placeBubble()
            }
        }
    }
    @objc func previousAlertPage() {
        guard jarvis.currentPage > 0 else { return }
        jarvis.currentPage -= 1
        showCurrentAlertPage()
    }
    @objc func nextAlertPage() {
        guard let alert = jarvis.current else { return }
        var next = jarvis.currentPage + 1
        let openIDs = Set(pendingMessages().map(\.id))
        while next < alert.pageCount, let ref = alert.ref(on: next), !openIDs.contains(ref.id) {
            next += 1
        }
        guard next < alert.pageCount else { finishCurrentAlert(); return }
        jarvis.currentPage = next
        showCurrentAlertPage()
    }
    @objc func finishCurrentAlert() {
        jarvis.current = nil
        jarvis.currentPage = 0
        displayedAlertPanel = nil
        let closing = bubble
        hideBubble()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            if self.bubble === closing { closing?.orderOut(nil) }
            guard self.bubble?.isVisible != true else { return }
            self.deliverJarvis(idle: 20)
        }
    }
    @objc func muteJarvisKind() {
        if let kind = jarvis.current?.kind {
            arbiter.mute(kind, now: Date())
            jarvis.interruptedAlerts.removeAll { $0.alert.kind == kind }
            preferences.set(arbiter.muted, forKey: "jarvisMuted")
            appendObservation("已靜音「\(jarvis.current?.title ?? kind)」這類提醒 7 天。")
        }
        finishCurrentAlert()
    }
    @objc func unmuteJarvis() {
        arbiter.muted = [:]; preferences.removeObject(forKey: "jarvisMuted")
        appendObservation("已解除所有 Jarvis 靜音。")
    }
    @objc func wipeMemory() {
        let alert = NSAlert()
        alert.messageText = "清空 Jarvis 記憶？"
        alert.informativeText = "會刪除這台 Mac 上 \(timeline.days.count) 天的時間軸紀錄（App、視窗標題、時段）與 Teams／Outlook 對話脈絡，無法復原。本機匯入 上的檔案不受影響。"
        alert.addButton(withTitle: "清空"); alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        timeline.wipe(); inbox?.store.wipe(); jarvis.streakStart = nil; jarvis.edited = nil
        appendObservation("已清空本機時間軸記憶。")
    }
    @objc func showBriefNow() {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        presentJarvis(hour < 12 ? morningBrief(now) : hour < 17 ? middayCheck(now) : eveningWrap(now))
    }

    private func sampleSystem() {
        Task { [weak self] in
            let battery = await Task.detached(priority: .utility) { JarvisState.battery() }.value
            let free = await Task.detached(priority: .utility) { JarvisState.freeGB() }.value
            let hot = await Task.detached(priority: .utility) { JarvisState.hotProcesses() }.value
            guard let self else { return }
            self.jarvis.system.battery = battery?.percent
            self.jarvis.system.charging = battery?.charging ?? true
            self.jarvis.system.freeGB = free
            self.jarvis.updateHogs(hot)
        }
    }
    private func checkUnsaved(title: String, app: String, now: Date) {
        guard Sentinel.isEdited(title) else { jarvis.edited = nil; return }
        let key = app + "\u{1F}" + title
        if jarvis.edited?.key != key { jarvis.edited = (key, now) }
        if let since = jarvis.edited?.since, let alert = Sentinel.unsaved(title: title, app: app, since: since, now: now) {
            arbiter.submit(alert, now: now)
        }
    }
    private func scheduleBriefings(now: Date, idle: TimeInterval) {
        guard idle < 30 else { return }
        let day = timeline.dayKey(now), hour = Calendar.current.component(.hour, from: now)
        if (5..<14).contains(hour), preferences.string(forKey: "briefDay") != day {
            preferences.set(day, forKey: "briefDay"); arbiter.submit(morningBrief(now), now: now)
        }
        let wrap = timeline.date(minuteOfDay: timeline.baseline(before: now)?.end ?? 18 * 60 + 30, on: now)
        if hour >= 14, now < wrap.addingTimeInterval(-3600), preferences.string(forKey: "noonDay") != day {
            preferences.set(day, forKey: "noonDay"); arbiter.submit(middayCheck(now), now: now)
        }
        if now >= wrap, preferences.string(forKey: "wrapDay") != day {
            preferences.set(day, forKey: "wrapDay"); arbiter.submit(eveningWrap(now), now: now)
        }
    }
    func clock(_ date: Date) -> String { DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short) }
    func briefingWork(_ now: Date) -> [InboxMessage] {
        Array(Inbox.digest(unreadWorkMessages(now)).prefix(3))
    }
    func morningBrief(_ now: Date) -> JarvisAlert {
        let meetings = calendar.events.filter { Calendar.current.isDate($0.due, inSameDayAs: now) && $0.due > now }
        var text = "早安。"
        if !calendar.canRead { text += "行事曆還沒授權，看不到會議。" }
        else if let first = meetings.first {
            text += "今天 \(meetings.count) 場會，第一場 \(clock(first.due))「\(first.title.prefix(16))」。"
            if let note = meetingNote(for: first) { text += note + "。" }
        }
        else { text += "今天沒有會。" }
        return JarvisAlert(kind: "brief", key: "brief-\(timeline.dayKey(now))", level: .green, title: "今日簡報",
                           message: text, evidence: "行事曆與 Teams／Outlook 紀錄", refs: briefingWork(now))
    }
    func middayCheck(_ now: Date) -> JarvisAlert {
        let next = (confirmedReminders + calendar.events).filter { $0.due > now && Calendar.current.isDate($0.due, inSameDayAs: now) }.min { $0.due < $1.due }
        let meeting = next.map { "\(clock($0.due)) 有「\($0.title)」。" + (meetingNote(for: $0).map { "\n" + $0 } ?? "") }
        return JarvisAlert(kind: "brief", key: "noon-\(timeline.dayKey(now))", level: .green, title: "下午進度",
                           message: meeting ?? "", evidence: "Teams／Outlook 紀錄與行事曆", refs: briefingWork(now))
    }
    func eveningWrap(_ now: Date) -> JarvisAlert {
        let today = DaySummary(timeline.segments(on: now))
        var text = "今天辛苦了，一共忙了 \(spoken(today.active))。"
        if let next = calendar.events.first(where: { !Calendar.current.isDate($0.due, inSameDayAs: now) && $0.due > now }) {
            text += "\n\n明天第一場：\(clock(next.due))「\(next.title.prefix(16))」"
            if let note = meetingNote(for: next) { text += "\n" + note }
        }
        return JarvisAlert(kind: "brief", key: "wrap-\(timeline.dayKey(now))", level: .green, title: "今天收尾",
                           message: text, evidence: "本機時間軸、行事曆與 Teams／Outlook 紀錄", refs: briefingWork(now))
    }
    var timelineEvidence: String {
        let segments = timeline.segments(on: Date()), summary = DaySummary(segments)
        guard !segments.isEmpty else { return "本機時間軸：今天還沒有紀錄。" }
        var out = "本機時間軸（今天；只記前景 App 與視窗標題，可能不完整）：活躍 \(spoken(summary.active))。"
        out += "時間最多：" + summary.titles.prefix(5).map { "\($0.name.prefix(50))（\(Int($0.seconds / 60)) 分）" }.joined(separator: "、") + "。"
        out += "最近：" + segments.suffix(8).map { "\(clock($0.start))–\(clock($0.end)) \($0.app)\($0.title.isEmpty ? "" : "「\($0.title.prefix(40))」")" }.joined(separator: "；")
        return String(out.prefix(1600))
    }
}
