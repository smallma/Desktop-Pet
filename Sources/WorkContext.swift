import AppKit
import ApplicationServices
import EventKit

struct WorkSnapshot: Equatable {
    let app: String
    let window: String
    let text: String
    var draft = ""
    var meetingControls: [String] = []
    var draftIsMessageComposer = false
    var isConversation: Bool {
        let identity = (app + " " + window).lowercased()
        return ["teams", "outlook"].contains(where: identity.contains)
    }
    var evidence: String { "來源 App：\(app)\n視窗：\(window)\n目前可取得的文字（可能不完整）：\n\(text)" + (draft.isEmpty ? "" : "\n編輯中的草稿（未送出）：\n\(draft)") }
}

enum WorkObserver {
    static let apps: Set<String> = ["com.microsoft.Outlook", "com.microsoft.teams2", "com.microsoft.teams",
        "com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint", "com.apple.iWork.Pages",
        "com.apple.iWork.Numbers", "com.apple.Notes", "com.apple.TextEdit", "com.microsoft.VSCode", "com.apple.dt.Xcode",
        "com.sublimetext.4", "com.openai.codex", "com.anthropic.claudefordesktop"]
    static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac"]
    static func supports(id: String) -> Bool { apps.contains(id) || browsers.contains(id) }
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    static func secure(_ element: AXUIElement) -> Bool {
        (value(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    }
    static func isMessageComposer(bundle: String, window: String, role: String, writable: Bool, labels: [String]) -> Bool {
        guard writable, [kAXTextFieldRole, kAXTextAreaRole].contains(role), Sentinel.messagingApps.contains(bundle) else { return false }
        let title = window.lowercased()
        if browsers.contains(bundle), !["outlook", "microsoft teams"].contains(where: title.contains) { return false }
        let names = labels.map { $0.lowercased() }.joined(separator: " ")
        guard !["搜尋", "搜索", "search", "recipient", "收件者", "收件人", "subject", "主旨"].contains(where: names.contains) else { return false }
        return ["type a message", "type a reply", "write a message", "enter a message", "message body", "message compose",
                "reply editor", "撰寫訊息", "輸入訊息", "鍵入訊息", "輸入回覆", "郵件內文", "郵件正文", "信件內容"]
            .contains(where: names.contains)
    }
    static func read(pid: pid_t, id: String, name: String) -> WorkSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        guard supports(id: id) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        let title = value(window, kAXTitleAttribute) as? String ?? "無視窗標題"
        if browsers.contains(id) && !["outlook", "microsoft teams", "sharepoint", "google meet", "meet.google", "zoom", "webex"].contains(where: { title.lowercased().contains($0) }) { return nil }
        let focused = element(app, kAXFocusedUIElementAttribute)
        if let focused, secure(focused) { return nil }
        var lines: [String] = [], typed = "", typedInComposer = false
        if let focused, let draft = value(focused, kAXValueAttribute) as? String, !draft.isEmpty {
            lines.append("編輯欄位目前的值（未必已送出）：\(draft.prefix(1800))")
            typed = String(draft.prefix(4000))
            if Sentinel.messagingApps.contains(id) {
                var settable = DarwinBoolean(false)
                let writable = AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
                let role = value(focused, kAXRoleAttribute) as? String ?? ""
                let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute, kAXIdentifierAttribute]
                    .compactMap { value(focused, $0) as? String }
                typedInComposer = isMessageComposer(bundle: id, window: title, role: role, writable: writable, labels: labels)
            }
        }
        var queue = [window], visited = 0, seen = Set<String>()
        let began = ProcessInfo.processInfo.systemUptime
        while !queue.isEmpty && visited < 100 && lines.joined().count < 4500 && ProcessInfo.processInfo.systemUptime - began < 0.8 {
            let node = queue.removeFirst(); visited += 1
            if secure(node) { continue }
            let role = value(node, kAXRoleAttribute) as? String ?? ""
            if [kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole, kAXHeadingRole].contains(role) {
                for attribute in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                    if let raw = value(node, attribute) as? String {
                        let line = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(900))
                        if !line.isEmpty && seen.insert(line).inserted { lines.append(line) }
                    }
                }
            }
            let children = value(node, kAXVisibleChildrenAttribute) ?? value(node, kAXChildrenAttribute)
            if let nodes = children as? [AXUIElement] { queue.append(contentsOf: nodes.prefix(30)) }
        }
        guard !lines.isEmpty else { return nil }
        let controls = MeetingPresenceReader.callControls(window, deadline: began + 1.0)
        return WorkSnapshot(app: name, window: title, text: String(lines.joined(separator: "\n").prefix(5000)),
                            draft: typed, meetingControls: controls, draftIsMessageComposer: typedInComposer)
    }
    static func windowTitle(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return "" }
        return value(window, kAXTitleAttribute) as? String ?? ""
    }
}

struct WorkInsight: Decodable {
    let shouldInterrupt: Bool
    let message: String
    let quote: String
    var analysis: String? = nil
    var replyState: String? = nil
    var replyQuote: String? = nil
    var finding: String? = nil
    static func hasUnsupportedCalendarOrder(_ message: String, evidence: String) -> Bool {
        ["早於", "晚於", "先於", "比首頁早", "比產品頁早"].contains { message.contains($0) && !evidence.contains($0) }
    }
    func addsConversationValue(in snapshot: WorkSnapshot) -> Bool {
        guard !Self.hasUnsupportedCalendarOrder(message, evidence: snapshot.evidence) else { return false }
        guard snapshot.isConversation else { return !echoesScreen }
        guard ["answered", "draft"].contains(replyState ?? ""), ["gap", "conflict"].contains(finding ?? ""),
              let replyQuote, (2...180).contains(replyQuote.count), snapshot.evidence.contains(replyQuote),
              replyQuote != quote else { return false }
        if replyState == "draft", !snapshot.draft.isEmpty, !snapshot.draft.contains(replyQuote) { return false }
        return !["還沒回覆", "尚未回覆", "記得回覆", "你沒有回"].contains(where: message.contains)
    }
    func isGrounded(in text: String) -> Bool {
        shouldInterrupt && (4...180).contains(quote.count) && text.contains(quote) && (1...220).contains(message.count)
    }
    var echoesScreen: Bool {
        let plain = message.replacingOccurrences(of: "夥伴", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return plain == quote.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) ||
            ["我看到你在", "我看到你正在", "裡面提到", "要不要我陪你", "陪你一起找"].contains(where: message.contains)
    }

}

struct ScheduledItem: Codable, Equatable {
    let id: String
    let title: String
    let due: Date
    let source: String
    var end: Date? = nil
    var invited = false
}

struct DueReminder: Equatable {
    let key: String
    let item: ScheduledItem
    let minutes: Int
    var stage: Int { minutes == 0 ? 0 : minutes <= 5 ? 5 : 15 }
    func refreshed(items: [ScheduledItem], now: Date) -> DueReminder? {
        guard let current = items.first(where: { $0.id == item.id && $0.due == item.due }) else { return nil }
        let seconds = current.due.timeIntervalSince(now)
        guard (-300...900).contains(seconds) else { return nil }
        let stage = seconds <= 0 ? 0 : seconds <= 300 ? 5 : 15
        return DueReminder(key: "\(current.id):\(Int(current.due.timeIntervalSince1970)):\(stage)",
                           item: current, minutes: max(0, Int(ceil(seconds / 60))))
    }
    func isCurrent(items: [ScheduledItem], now: Date) -> Bool {
        guard items.contains(where: { $0.id == item.id && $0.due == item.due }) else { return false }
        let seconds = item.due.timeIntervalSince(now)
        guard (-300...900).contains(seconds) else { return false }
        return stage == (seconds <= 0 ? 0 : seconds <= 300 ? 5 : 15)
    }
    func alert(note: String? = nil) -> JarvisAlert {
        let time = DateFormatter.localizedString(from: item.due, dateStyle: .short, timeStyle: .short)
        let timing = minutes == 0 ? "時間到了" : "還有 \(minutes) 分鐘"
        var text = "\(item.title)\(timing)。"
        if let note { text += "\n" + note }
        return JarvisAlert(kind: item.source == "由你確認" ? "reminder" : "meeting", key: "schedule:" + key,
                           level: stage == 0 ? .red : .orange, title: "時程提醒 · \(time)", message: text,
                           evidence: "\(item.source) · \(time)", scheduledReminder: self)
    }
}

struct ReminderPolicy {
    var sent = Set<String>()
    mutating func next(items: [ScheduledItem], now: Date) -> DueReminder? {
        for item in items.sorted(by: { $0.due < $1.due }) {
            let seconds = item.due.timeIntervalSince(now)
            guard seconds <= 900 && seconds >= -300 else { continue }
            let stage = seconds <= 0 ? 0 : seconds <= 300 ? 5 : 15
            let key = "\(item.id):\(Int(item.due.timeIntervalSince1970)):\(stage)"
            guard sent.insert(key).inserted else { continue }
            return DueReminder(key: key, item: item, minutes: max(0, Int(ceil(seconds / 60))))
        }
        return nil
    }
    static func selfCheck() {
        let now = Date(timeIntervalSince1970: 10000)
        let item = ScheduledItem(id: "test", title: "測試會議", due: now.addingTimeInterval(900), source: "測試")
        var policy = ReminderPolicy()
        assert(policy.next(items: [item], now: now)?.minutes == 15)
        assert(policy.next(items: [item], now: now.addingTimeInterval(1)) == nil)
        assert(policy.next(items: [item], now: now.addingTimeInterval(600))?.minutes == 5)
        assert(policy.next(items: [item], now: now.addingTimeInterval(900))?.minutes == 0)
        assert(policy.next(items: [item], now: now.addingTimeInterval(901)) == nil)
        assert(policy.next(items: [item], now: now.addingTimeInterval(2000)) == nil)
        print("PASS: 15/5/0-minute reminder deduplication")
    }
}

@MainActor
final class WorkCalendar {
    let store = EKEventStore()
    var status = "行事曆尚未授權"
    var events: [ScheduledItem] = []
    var onChange: (() -> Void)?
    private var refreshing = false
    var canRead: Bool {
        if #available(macOS 14, *) { return EKEventStore.authorizationStatus(for: .event) == .fullAccess }
        return EKEventStore.authorizationStatus(for: .event) == .authorized
    }
    func request() async throws {
        let allowed: Bool
        if #available(macOS 14, *) { allowed = try await store.requestFullAccessToEvents() }
        else { allowed = try await store.requestAccess(to: .event) }
        status = allowed ? "行事曆已授權" : "行事曆未允許讀取"
        refresh()
    }
    func refresh() {
        guard canRead else { events = []; status = "行事曆尚未授權"; onChange?(); return }
        guard !refreshing else { return }
        refreshing = true
        Task {
            let result = await Task.detached(priority: .utility) { Self.readEvents() }.value
            defer { refreshing = false; onChange?() }
            guard canRead else { events = []; status = "行事曆尚未授權"; return }
            events = result.items
            status = "已讀 \(result.count) 個行事曆，7 天內 \(events.count) 場活動；僅含 macOS 已同步的帳號"
        }
    }
    nonisolated private static func readEvents() -> (items: [ScheduledItem], count: Int) {
        let store = EKEventStore()
        let calendars = store.calendars(for: .event)
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-300), end: now.addingTimeInterval(7 * 86400), calendars: calendars)
        let events = store.events(matching: predicate).filter { event in
            !event.isAllDay && event.status != .canceled && event.attendees?.first(where: { $0.isCurrentUser })?.participantStatus != .declined
        }.sorted { $0.startDate < $1.startDate }.prefix(100).map {
            ScheduledItem(id: $0.eventIdentifier ?? $0.calendarItemIdentifier, title: $0.title ?? "未命名會議",
                          due: $0.startDate, source: "行事曆：\($0.calendar.title)", end: $0.endDate,
                          invited: $0.attendees?.contains { !$0.isCurrentUser } ?? false)
        }
        return (events, calendars.count)
    }
}

@MainActor
extension PetApp {
    var axReadable: Bool { workContentEnabled && AXIsProcessTrusted() }
    var screenReadable: Bool { screenContentEnabled && ScreenReader.granted }
    var currentWorkEvidence: String {
        guard observing, sessionAvailable, axReadable || screenReadable,
              Date().timeIntervalSince(snapshotTime) < 60, let workSnapshot,
              ScreenReader.target()?.pid == workSnapshotPID || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier else { return "未提供" }
        return workSnapshot.evidence
    }
    func draftToneIsCurrent(_ expected: WorkSnapshot, now: Date = Date()) -> Bool {
        guard observing, sessionAvailable, axReadable,
              (0..<20).contains(now.timeIntervalSince(snapshotTime)),
              let pid = workSnapshotPID,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              ScreenReader.target()?.pid == pid,
              let current = workSnapshot, current.window == expected.window,
              let previousPhrase = Sentinel.draftToneFinding(expected)?.phrase else { return false }
        return Sentinel.draftToneFinding(current)?.phrase == previousPhrase
    }
    func clearWorkSnapshot() {
        contextTask?.cancel(); contextTask = nil
        workSnapshot = nil; analyzedSnapshot = nil; snapshotTime = .distantPast; workSnapshotPID = nil
        lastScreenRecallRevision = nil
        withdrawStaleContextAlerts(now: Date())
    }
    func sampleWorkContext(now: TimeInterval, idle: TimeInterval) {
        guard axReadable || screenReadable else {
            contentStatus = workContentEnabled || screenContentEnabled ? "等待 macOS 輔助使用／螢幕錄製授權" : "工作內容觀察尚未啟用"
            clearWorkSnapshot(); return
        }
        guard let target = ScreenReader.target(), let app = NSRunningApplication(processIdentifier: target.pid),
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
        if workSnapshotPID != nil && workSnapshotPID != target.pid { clearWorkSnapshot() }
        let viaAX = axReadable && WorkObserver.supports(id: id) && target.appTop
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        let viaScreen = screenReadable && !ScreenReader.skipped.contains(id)
        guard viaAX || viaScreen else {
            contentStatus = "\(app.localizedName ?? id)：只觀察操作訊號，未讀取文字"; return
        }
        guard now - lastContextSample >= 5, contextTask == nil else { return }
        guard idle >= 1.5 && idle < 120 else {
            if workSnapshot == nil { contentStatus = "等待操作停頓一下，再讀取工作文字" }
            return
        }
        lastContextSample = now
        let pid = app.processIdentifier, name = app.localizedName ?? id
        contextTask = Task { [weak self] in
            var snapshot = viaAX ? await Task.detached(priority: .utility) { WorkObserver.read(pid: pid, id: id, name: name) }.value : nil
            if snapshot == nil, viaScreen { snapshot = await ScreenReader.read(target, id: id, name: name) }
            guard let self, !Task.isCancelled else { return }
            self.contextTask = nil
            guard self.observing, self.sessionAvailable, self.axReadable || self.screenReadable,
                  ScreenReader.target()?.pid == pid else { return }
            self.workSnapshot = snapshot; self.snapshotTime = Date()
            self.workSnapshotPID = snapshot == nil ? nil : pid
            if let snapshot, !snapshot.meetingControls.isEmpty {
                self.acceptMeetingPresence([.init(bundle: id, title: snapshot.window, controls: snapshot.meetingControls, sampledAt: Date())], now: Date())
            }
            self.contentStatus = snapshot.map { "已取得 \($0.app) 工作文字；只保留最近內容" } ?? "此 App 不在觀察範圍，或未提供可讀文字"
            self.refreshDashboard()
            if let snapshot, let alert = Sentinel.secretAlert(draft: snapshot.draft, app: name, bundle: id) {
                self.arbiter.submit(alert, now: Date()); self.deliverJarvis(idle: 0)
            }
            if let snapshot, let alert = Sentinel.draftAlert(draft: snapshot.draft, app: name, bundle: id, events: self.calendar.events, now: Date()) {
                self.arbiter.submit(alert, now: Date()); self.deliverJarvis(idle: 0)
            }
            if let snapshot, let alert = Sentinel.draftToneAlert(snapshot: snapshot, bundle: id, now: Date()) {
                self.arbiter.submit(alert, now: Date()); self.deliverJarvis(idle: 0)
            }
            if let snapshot, Sentinel.watchesErrors(bundle: id), let problem = Sentinel.problem(in: snapshot.text) { self.reportProblem(problem, app: name, bundle: id) }
            guard let snapshot, snapshot != self.analyzedSnapshot, !self.quiet,
                  self.modelTask == nil,
                  !self.character.isDragging else { return }
            guard self.bubble?.isVisible != true || self.screenRecallContext(snapshot).isUseful else { return }
            self.analyzeWork(snapshot)
        }
    }
    func reportProblem(_ problem: (line: String, context: String), app: String, bundle: String) {
        let key = "problem:\(bundle):\(problem.line)"
        guard !recentQuotes.contains(key), (arbiter.muted["screen-problem"] ?? .distantPast) < Date() else { return }
        recentQuotes.append(key)
        if recentQuotes.count > 30 { recentQuotes.removeFirst() }
        Task { [weak self] in
            var fix = Sentinel.commandTypo(problem.line)
            if fix == nil { fix = try? await self?.localModel.fixHint(error: problem.line, context: problem.context, app: app) }
            guard let self, self.observing else { return }
            self.arbiter.submit(Sentinel.screenProblem(line: problem.line, app: app, bundle: bundle, fix: fix), now: Date())
            self.deliverJarvis(idle: 0)
        }
    }
    func analyzeWork(_ snapshot: WorkSnapshot) {
        guard !snapshot.isConversation || companionProfile.reviewReplies else { analyzedSnapshot = snapshot; return }
        modelStatus = "本機模型正在理解工作情境"
        refreshDashboard()
        modelTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.modelTask = nil; self.refreshStatus() } }
            do {
                if try await self.reviewScreenRecall(snapshot) { return }
                guard self.bubble?.isVisible != true else { return }
                let insight = try await self.localModel.insight(snapshot: snapshot, evidence: self.observationEvidence)
                guard !Task.isCancelled, self.observing, self.sessionAvailable, self.axReadable || self.screenReadable else { return }
                self.modelStatus = "\(self.modelName) 已連線"
                self.modelConnected = true
                guard insight.shouldInterrupt else {
                    self.analyzedSnapshot = snapshot
                    self.contentStatus = "已看過 \(snapshot.app) 的最近文字；這次安靜陪伴"
                    return
                }
                guard insight.isGrounded(in: snapshot.evidence) else {
                    self.analyzedSnapshot = snapshot
                    self.contentStatus = "模型未提供可核對原文，已略過這次提醒"; return
                }
                guard insight.addsConversationValue(in: snapshot) else {
                    self.analyzedSnapshot = snapshot
                    self.contentStatus = "模型未提出可核對的雙方差異或新判斷，已略過這次提醒"; return
                }
                let key = snapshot.app + snapshot.window + insight.quote
                guard !self.recentQuotes.contains(key), self.workSnapshot == snapshot,
                      Date().timeIntervalSince(self.snapshotTime) < 60, !self.quiet,
                      self.bubble?.isVisible != true, !self.character.isDragging,
                      ScreenReader.target()?.pid == self.workSnapshotPID else { return }
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
                guard idle >= 1.5 && idle < 120 else { self.analyzedSnapshot = nil; return }
                self.recentQuotes.append(key)
                self.analyzedSnapshot = snapshot
                if self.recentQuotes.count > 30 { self.recentQuotes.removeFirst() }
                self.activity.recordInteraction(at: ProcessInfo.processInfo.systemUptime)
                self.appendObservation("待你確認的工作建議\n來源：\(snapshot.app)／\(snapshot.window)\n原文：\(insight.quote)\n\(insight.analysis.map { "判斷：\($0.prefix(300))\n" } ?? "")\(insight.message)")
                self.stopWalking(); self.setPose(.thinking, duration: 4)
                self.showBubble(insight.message, title: "工作建議 · 待確認", action: "看原文依據", selector: #selector(self.showActivity), autoHide: 22, tone: .notice)
            } catch {
                guard !Task.isCancelled else { return }
                if error is CancellationError { return }
                self.modelStatus = "情境分析未完成；時程仍照表提醒"
                self.modelConnected = false
                self.lastModelProbe = ProcessInfo.processInfo.systemUptime
                self.contentStatus = "這次沒有取得可用的模型判斷，不猜測工作內容"
                self.analyzedSnapshot = nil
            }
        }
    }
    @objc func toggleWorkContent() {
        cancelReply()
        workContentEnabled.toggle()
        preferences.set(workContentEnabled, forKey: "workContentEnabled")
        clearWorkSnapshot()
        modelTask?.cancel(); modelTask = nil
        if workContentEnabled && !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        contentStatus = workContentEnabled ? (AXIsProcessTrusted() ? "已啟用；切到工作 App，停下操作後讀取文字" : "請在系統設定 → 隱私權與安全性 → 輔助使用允許 Desktop Partner") : "工作內容觀察已關閉"
        refreshDashboard()
    }
    @objc func toggleScreenContent() {
        cancelReply()
        screenContentEnabled.toggle()
        preferences.set(screenContentEnabled, forKey: "screenContentEnabled")
        clearWorkSnapshot()
        modelTask?.cancel(); modelTask = nil
        if screenContentEnabled && !ScreenReader.granted { ScreenReader.requestAccess() }
        contentStatus = screenContentEnabled ? (ScreenReader.granted ? "已啟用螢幕觀察；停下操作後辨識滑鼠所在螢幕的視窗文字" : "請在系統設定 → 隱私權與安全性 → 螢幕錄製允許 Desktop Partner") : "螢幕觀察已關閉"
        refreshDashboard()
    }
    @objc func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func connectCalendar() {
        Task {
            do { try await calendar.request() }
            catch { calendar.status = "行事曆授權失敗：\(error.localizedDescription)" }
            lastCalendarRefresh = Date()
            refreshDashboard()
        }
    }
    func restoreReminders() {
        if let data = preferences.data(forKey: "confirmedReminders"),
           let saved = try? JSONDecoder().decode([ScheduledItem].self, from: data) {
            confirmedReminders = saved.filter { $0.due > Date().addingTimeInterval(-300) }
        }
        reminders.sent = Set(preferences.stringArray(forKey: "sentReminderKeys") ?? [])
        calendar.refresh(); lastCalendarRefresh = Date()
    }
    var currentNewsHeadlines: [String] {
        newsHeadlinesDay == NewsPolicy.dayKey(Date()) ? newsHeadlines : []
    }
    func pollNews() {
        if newsHeadlinesDay != NewsPolicy.dayKey(Date()) { newsHeadlines = [] }
        guard chatterModes.contains(.news), newsTask == nil, Date().timeIntervalSince(lastNewsFetch) >= 3600 else { return }
        lastNewsFetch = Date()
        let day = NewsPolicy.dayKey(Date())
        newsTask = Task { [weak self] in
            let headlines = await fetchNewsHeadlines()
            guard let self, !Task.isCancelled, day == NewsPolicy.dayKey(Date()) else { self?.newsTask = nil; return }
            self.newsHeadlines = headlines
            self.newsHeadlinesDay = day
            self.newsTask = nil
        }
    }
    func pollReminders() {
        sampleMeetingPresence(now: Date())
        if Date().timeIntervalSince(lastCalendarRefresh) >= 60 {
            calendar.refresh(); lastCalendarRefresh = Date()
        }
        queueDueReminders(now: Date())
        pollTodayContext(now: Date())
    }
    func refreshVisibleScheduledReminder(now: Date) {
        guard displayedAlertPanel === bubble, bubble?.isVisible == true,
              let alert = jarvis.current, let reminder = alert.scheduledReminder else { return }
        guard !meetingAttendance.hasJoined(reminder.item, now: now),
              let latest = reminder.refreshed(items: confirmedReminders + calendar.events, now: now),
              let updated = undismissedAlert(latest.alert(note: meetingNote(for: latest.item))) else {
            bubbleTimer?.invalidate(); bubbleRotationTimer?.invalidate()
            bubbleView?.finishTyping(); bubble?.orderOut(nil)
            jarvis.current = nil; jarvis.currentPage = 0; displayedAlertPanel = nil
            return
        }
        reminders.sent.insert(latest.key)
        arbiter.filterPending { pending in
            guard let other = pending.scheduledReminder else { return pending }
            return other.item.id == latest.item.id && other.item.due == latest.item.due ? nil : pending
        }
        jarvis.interruptedAlerts.removeAll {
            $0.alert.scheduledReminder?.item.id == latest.item.id && $0.alert.scheduledReminder?.item.due == latest.item.due
        }
        jarvis.current = updated
        if alert.level != updated.level {
            showCurrentAlertPage(now: now)
        } else if bubbleView?.fullText != updated.message {
            bubbleView?.update(updated.message)
            placeBubble()
        }
        if reminder.key != latest.key { markScheduledAlertDelivered(updated) }
    }
    func queueDueReminders(now: Date) {
        guard meetingPresenceTask == nil else { return }
        let items = confirmedReminders + calendar.events
        while let reminder = reminders.next(items: items, now: now) {
            guard !meetingAttendance.hasJoined(reminder.item, now: now) else { continue }
            arbiter.submit(reminder.alert(note: meetingNote(for: reminder.item)), now: now)
        }
        let relevantIDs = Set(items.map { "\($0.id):\(Int($0.due.timeIntervalSince1970))" })
        reminders.sent = reminders.sent.filter { key in
            !["0", "5", "15"].contains(String(key.split(separator: ":").last ?? "")) || relevantIDs.contains { key.hasPrefix($0 + ":") }
        }
    }
    func scheduledAlertIsCurrent(_ alert: JarvisAlert, now: Date = Date()) -> Bool {
        if let item = alert.scheduledReminder?.item ?? alert.meetingOccurrence,
           meetingAttendance.hasJoined(item, now: now) { return false }
        if let item = alert.meetingOccurrence,
           !calendar.events.contains(where: { $0.id == item.id && $0.due == item.due }) { return false }
        guard let reminder = alert.scheduledReminder else { return true }
        return reminder.isCurrent(items: confirmedReminders + calendar.events, now: now)
    }
    func markScheduledAlertDelivered(_ alert: JarvisAlert) {
        guard let reminder = alert.scheduledReminder else { return }
        var delivered = Set(preferences.stringArray(forKey: "sentReminderKeys") ?? [])
        delivered.insert(reminder.key)
        preferences.set(Array(delivered), forKey: "sentReminderKeys")
    }
    func addReminder(title raw: String, due: Date) -> (ok: Bool, message: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 100, due > Date() else { return (false, "請填 1–100 字的事項，並選擇未來時間。") }
        guard !confirmedReminders.contains(where: { $0.title == title && abs($0.due.timeIntervalSince(due)) < 60 }) else {
            return (false, "同一件事與時間已經在提醒清單。")
        }
        confirmedReminders.removeAll { $0.due < Date().addingTimeInterval(-300) }
        confirmedReminders.append(ScheduledItem(id: UUID().uuidString, title: title, due: due, source: "由你確認"))
        saveReminders(); refreshDashboard()
        return (true, "已新增。會在 15 分鐘前、5 分鐘前及到點提醒。")
    }
    func removeReminder(id: String) {
        confirmedReminders.removeAll { $0.id == id }
        saveReminders(); refreshDashboard()
    }
    func saveReminders() {
        if let data = try? JSONEncoder().encode(confirmedReminders) { preferences.set(data, forKey: "confirmedReminders") }
    }
    @objc func resumeReminderDelivery() {
        if !observing { toggleObservation() }
        if quiet { toggleQuiet() }
        refreshDashboard()
    }
    @objc func showWorkSettings() { showDashboard(.today) }
    @objc func refreshCalendar() {
        calendar.refresh(); lastCalendarRefresh = Date(); refreshDashboard()
    }
}
