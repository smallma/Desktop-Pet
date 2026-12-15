import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum DashboardSection: String, CaseIterable, Identifiable {
    case today, messages, timeline, brain, conversation, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "今天"
        case .messages: return "Teams／Outlook"
        case .timeline: return "時間軸"
        case .conversation: return "對話"
        case .brain: return "第二大腦"
        case .settings: return "設定"
        }
    }
    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .messages: return "tray.full"
        case .timeline: return "clock"
        case .conversation: return "bubble.left.and.bubble.right"
        case .brain: return "brain"
        case .settings: return "gearshape"
        }
    }
}

enum MessageFilter: String, CaseIterable, Identifiable {
    case needsMe = "待處理", all = "全部", high = "高優先", teams = "Teams", email = "Outlook"
    var id: String { rawValue }
}

extension Color {
    static let petAccent = Color(red: 0.18, green: 0.5, blue: 0.47)
    static let petRed = Color(red: 0.9, green: 0.28, blue: 0.3)
    static let petAmber = Color(red: 0.85, green: 0.55, blue: 0.08)
}

@MainActor
final class DashboardModel: ObservableObject {
    weak var app: PetApp?
    @Published var section: DashboardSection = .today
    @Published var tick = 0
    @Published var models: [LocalModelInfo] = []
    @Published var pickedModel = ""
    @Published var modelBusy = false
    @Published var modelNote = ""
    @Published var messageActionNote = ""
    @Published var skins: [String] = [PetAtlas.defaultSkin]
    @Published var pickedSkin = PetAtlas.defaultSkin
    @Published var skinNote = ""
    @Published var draft = ""
    @Published var reminderTitle = ""
    @Published var reminderDate = Date().addingTimeInterval(3600)
    @Published var reminderNote = "只排你確認的時間；日期不確定就先不加。"
    @Published var bosses = ""
    @Published var thread: String?
    @Published var focusedMessageID: String?
    @Published var filter = MessageFilter.all
    @Published var day = ""
    @Published var brainQuery = ""
    @Published var brainResults: [BrainHit] = []
    @Published var brainBusy = false
    @Published var brainNote = ""
    @Published var brainHealth: BrainHealth?
    @Published var brainChecking = false

    func refresh() { tick &+= 1 }
    func searchBrain() {
        let query = brainQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let app, !query.isEmpty, !brainBusy else { return }
        brainBusy = true; brainNote = "查詢中…"
        let started = Date()
        Task {
            let found = await app.brain.find(query, limit: 8)
            brainResults = found.hits
            brainNote = "\(found.hits.count) 筆 · 來源：\(found.source) · \(Int(Date().timeIntervalSince(started) * 1000)) 毫秒"
                + (found.source == "OpenViking" ? "" : "（OpenViking 太慢或沒結果，改用 Vault 關鍵字）")
            brainBusy = false
        }
    }
    func checkBrain() {
        guard let app, !brainChecking else { return }
        brainChecking = true
        Task { brainHealth = await app.brain.health(); brainChecking = false }
    }
    func loadModels() {
        guard let app else { return }
        Task {
            do {
                models = try await app.localModel.listModels()
                if pickedModel.isEmpty || !models.contains(where: { $0.key == pickedModel }) { pickedModel = app.modelKey }
            } catch { modelNote = "讀不到 LM Studio 的模型清單，確認 LM Studio 有開啟。" }
        }
    }
    func applyModel() {
        guard let app, !modelBusy else { return }
        modelBusy = true
        modelNote = "載入中，第一次載入大模型可能要一分鐘…"
        let key = pickedModel
        Task {
            do { modelNote = try await app.switchModel(to: key) }
            catch { modelNote = "切換失敗：\(error.localizedDescription)" }
            modelBusy = false
            loadModels()
        }
    }
    func applySkin() {
        guard let app else { return }
        skinNote = app.applySkin(pickedSkin) ? "已切換。" : "找不到這套造型，維持原本的。"
    }
    func importSkin() {
        guard let app else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.message = "選擇桌面夥伴造型 ZIP"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let id = try SkinPackages.install(from: url)
            skins = PetAtlas.availableSkins()
            pickedSkin = id
            skinNote = app.applySkin(id) ? "已匯入並切換：\(PetAtlas.displayName(of: id))。" : "已匯入，但切換失敗。"
        } catch { skinNote = "匯入失敗：\(error.localizedDescription)" }
    }
    func exportSkin() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(pickedSkin).zip"
        panel.message = "匯出目前選擇的角色造型與動作"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SkinPackages.export(pickedSkin, to: url)
            skinNote = "已匯出：\(url.lastPathComponent)。"
        } catch { skinNote = "匯出失敗：\(error.localizedDescription)" }
    }
}

@MainActor
final class Dashboard {
    let model = DashboardModel()
    private(set) var panel: CompanionWindow?
    private var timer: Timer?
    init(owner: PetApp) {
        model.app = owner
        model.bosses = owner.preferences.string(forKey: "inboxBosses") ?? ""
        model.skins = PetAtlas.availableSkins()
        model.pickedSkin = owner.character?.skin ?? PetAtlas.defaultSkin
    }
    func prepare() {
        guard panel == nil else { return }
        let window = CompanionWindow(title: "桌面夥伴", size: NSSize(width: 1120, height: 760))
        window.styleMask.insert(.resizable)
        window.contentMinSize = NSSize(width: 980, height: 640)
        window.contentView = NSHostingView(rootView: DashboardView(model: model).environment(\.locale, Locale(identifier: "zh_TW")))
        window.center()
        panel = window
    }
    func show(_ section: DashboardSection) {
        prepare()
        model.section = section
        model.refresh(); model.loadModels()
        if panel?.isMiniaturized == true { panel?.deminiaturize(nil) }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.panel?.isVisible == true else { timer.invalidate(); self?.timer = nil; return }
                self.model.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    func refresh() { if panel?.isVisible == true { model.refresh() } }
}

// MARK: - Shell

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 200)
            Divider()
            Group {
                switch model.section {
                case .today: TodayPage(model: model)
                case .messages: MessagesPage(model: model)
                case .timeline: TimelinePage(model: model)
                case .conversation: ConversationPage(model: model)
                case .brain: BrainPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct Sidebar: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "pawprint.fill").foregroundStyle(Color.petAccent)
                Text("桌面夥伴").font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 14)
            ForEach(DashboardSection.allCases) { section in
                let selected = model.section == section
                Button { model.section = section } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol).frame(width: 18)
                        Text(section.title)
                        Spacer()
                        if section == .messages, let count = model.app?.inbox?.important, count > 0 {
                            Text("\(count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.petRed))
                        }
                    }
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.petAccent.opacity(0.2) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            SidebarStatus(model: model)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

struct SidebarStatus: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            VStack(alignment: .leading, spacing: 6) {
                Dot(text: app.observing ? (app.quiet ? "安靜陪伴" : "觀察中") : "已暫停",
                    color: app.observing ? (app.quiet ? .petAmber : .petAccent) : .secondary)
                Dot(text: app.modelName, color: app.modelConnected ? .petAccent : .petRed)
            }
            .padding(.horizontal, 10).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Building blocks

struct Dot: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.13)))
    }
}

struct Card<Content: View, Accessory: View>: View {
    let title: String
    let accessory: Accessory
    let content: Content
    init(_ title: String, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title; self.accessory = accessory(); self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                accessory
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.07)))
    }
}
extension Card where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title, accessory: { EmptyView() }, content: content) }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

struct Empty: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }
}

struct Bar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.06))
                Capsule().fill(Color.petAccent.opacity(0.55)).frame(width: max(4, geometry.size.width * fraction))
            }
        }
        .frame(height: 6)
    }
}

func shortTime(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
        ? DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)
        : DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
}

struct PriorityTag: View {
    let message: InboxMessage
    var body: some View {
        if Inbox.isOutgoing(message) {
            Chip(text: "你", color: .petAccent)
        } else {
            switch message.priority {
            case "high": Chip(text: "高優先", color: .petRed)
            case "self": Chip(text: "待重新判讀", color: .petAmber)
            default: Chip(text: "一般", color: .secondary)
            }
        }
    }
}

struct LogEntry: Identifiable {
    let id: Int
    let time: String, headline: String, body: String
    init(_ index: Int, _ raw: String) {
        id = index
        let lines = raw.components(separatedBy: "\n")
        time = lines.first ?? ""
        headline = lines.count > 1 ? lines[1] : ""
        body = lines.dropFirst(2).joined(separator: "\n")
    }
    var important: Bool { ["Jarvis 警示", "Jarvis 注意", "高優先", "時程提醒", "工作建議"].contains { headline.contains($0) } }
}

// MARK: - 今天

struct TodayPage: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            let conversations = app.inbox?.store.conversations() ?? []
            let log = app.observationLog.enumerated().map { LogEntry($0.offset, $0.element) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeader(title: "今天", subtitle: DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none))
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            NeedsYouCard(model: model, conversations: conversations, log: log)
                            UpcomingCard(model: model)
                        }
                        VStack(spacing: 16) {
                            LastSaidCard(model: model, log: log)
                            TimeSpentCard(summary: DaySummary(app.timeline.segments(on: Date())))
                        }
                    }
                }
                .padding(24)
            }
        }
    }
}

struct NeedsYouCard: View {
    @ObservedObject var model: DashboardModel
    let conversations: [[InboxMessage]]
    let log: [LogEntry]
    var body: some View {
        let work = Inbox.workItems(conversations, now: Date(), muted: model.app?.arbiter.muted ?? [:])
        let highs = Inbox.digest(work.filter { $0.state == .needsMe }.map(\.latestRequest))
        let replied = work.filter { $0.state == .replied }
        let alerts = log.filter { $0.headline.hasPrefix("Jarvis 警示") || $0.headline.hasPrefix("Jarvis 注意") }.prefix(3)
        let quiet = conversations.flatMap { $0 }.filter { $0.priority == "low" && Calendar.current.isDateInToday($0.time) }.count
        Card("需要你處理", accessory: { if !highs.isEmpty { Chip(text: "\(highs.count)", color: .petRed) } }) {
            if highs.isEmpty && replied.isEmpty && alerts.isEmpty {
                Empty(text: quiet > 0 ? "沒有急事。另外有 \(quiet) 則一般訊息先收起來了，可到 Teams／Outlook 頁看。"
                                      : "沒有急事，也沒有警示。")
            }
            ForEach(highs.prefix(5), id: \.id) { message in
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        model.thread = message.thread; model.filter = .all; model.section = .messages
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: message.kind == "teams" ? "bubble.left.and.bubble.right.fill" : "envelope.fill")
                                .foregroundStyle(Color.petRed).frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(message.headline).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                ForEach(Array((message.points ?? []).prefix(3).enumerated()), id: \.offset) { _, point in
                                    Text("• " + point).font(.system(size: 12)).lineLimit(1)
                                }
                                Text("\(message.sender) · \(shortTime(message.time)) · \(message.reason)")
                                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button("處理了") { model.app?.markDone(message) }.buttonStyle(.link)
                }
            }
            if !replied.isEmpty {
                Text("已回覆、是否完成仍待確認：\(replied.count) 件")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                ForEach(replied.prefix(2), id: \.thread) { item in
                    Button("\(item.latestRequest.who)：\(item.latestRequest.ask)") {
                        model.thread = item.thread; model.filter = .all; model.section = .messages
                    }.buttonStyle(.link)
                }
            }
            ForEach(Array(alerts)) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.petAmber).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.headline.replacingOccurrences(of: "Jarvis ", with: "")).font(.system(size: 13, weight: .medium))
                        Text(entry.time).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct LastSaidCard: View {
    @ObservedObject var model: DashboardModel
    let log: [LogEntry]
    var body: some View {
        Card("牠剛剛說", accessory: {
            Button("去對話") { model.section = .conversation }.buttonStyle(.link)
        }) {
            if let entry = log.first {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(entry.time) · \(entry.headline)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    let lines = entry.body.components(separatedBy: "\n").filter { !$0.isEmpty }
                    ForEach(Array(lines.prefix(6).enumerated()), id: \.offset) { _, line in
                        if ["依據：", "觀察事實：", "工作內容：", "判斷："].contains(where: line.hasPrefix) {
                            Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                        } else {
                            Text(line).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Empty(text: "牠還沒開口。觀察到值得說的事、或你問牠問題時，會出現在這裡。")
            }
        }
    }
}

struct UpcomingCard: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            let items = (app.confirmedReminders + app.calendar.events).filter { $0.due > Date().addingTimeInterval(-300) && $0.due < Date().addingTimeInterval(86400) }
                .sorted { $0.due < $1.due }
            Card("接下來") {
                if !app.calendar.canRead {
                    HStack {
                        Text("行事曆還沒授權，看不到會議。").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("連接行事曆") { app.connectCalendar() }
                    }
                }
                if items.isEmpty { Empty(text: "接下來 24 小時沒有會議或提醒。") }
                ForEach(items.prefix(6), id: \.id) { item in
                    let personal = app.confirmedReminders.contains { $0.id == item.id }
                    HStack(spacing: 10) {
                        Text(shortTime(item.due)).font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 74, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13)).lineLimit(1)
                            Text(personal ? "你加的提醒" : item.source).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if personal { Button("取消") { app.removeReminder(id: item.id) }.buttonStyle(.link) }
                    }
                }
                Divider()
                TextField("提醒標題", text: $model.reminderTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                HStack(spacing: 8) {
                    DatePicker("", selection: $model.reminderDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden().datePickerStyle(.compact)
                    Spacer()
                    Button("新增提醒", action: add)
                }
                Text(model.reminderNote).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
    private func add() {
        guard let app = model.app else { return }
        let result = app.addReminder(title: model.reminderTitle, due: model.reminderDate)
        model.reminderNote = result.message
        if result.ok { model.reminderTitle = "" }
    }
}

struct TimeSpentCard: View {
    let summary: DaySummary
    var title = "今天的時間"
    var body: some View {
        Card(title, accessory: {
            Text(spoken(summary.active)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        }) {
            if summary.titles.isEmpty && summary.apps.isEmpty {
                Empty(text: "今天還沒有紀錄。觀察開著時，每 5 秒記一次你在用哪個軟體、視窗名稱是什麼。")
            } else {
                let rows = summary.titles.isEmpty ? summary.apps : summary.titles
                let top = rows.first?.seconds ?? 1
                ForEach(Array(rows.prefix(6).enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.name).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text(spoken(row.seconds)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Bar(fraction: row.seconds / top)
                    }
                }
                if let focus = summary.focus, focus.seconds >= 300 {
                    Text("最長一段專注：\(spoken(focus.seconds))在 \(focus.app)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Teams／Outlook

struct MessagesPage: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            let all = app.inbox?.store.conversations() ?? []
            let pendingThreads = Set(app.pendingMessages().map(\.thread))
            let shown = all.filter { thread in
                switch model.filter {
                case .needsMe: return thread.last.map { pendingThreads.contains($0.thread) } ?? false
                case .all: return true
                case .high: return thread.contains { $0.priority == "high" }
                case .teams: return thread.last?.kind == "teams"
                case .email: return thread.last?.kind == "email"
                }
            }
            let unconfirmed = shown.flatMap { $0 }.filter {
                $0.doneAt == nil && !Inbox.isOutgoing($0)
            }
            VStack(alignment: .leading, spacing: 0) {
                SyncBar(model: model)
                HStack {
                    Text(model.messageActionNote.isEmpty ? "標記已處理只更新這則訊息，不影響新訊息。" : model.messageActionNote)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("全部標記已處理（\(unconfirmed.count)）") { app.confirmMessages(unconfirmed) }
                        .disabled(unconfirmed.isEmpty)
                        .help("確認目前篩選中的所有訊息，包含已回覆與暫緩項目；不會替你回覆 Teams 或 Outlook。")
                }.padding(.horizontal, 24).padding(.bottom, 12)
                Divider()
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Picker("", selection: $model.filter) {
                            ForEach(MessageFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().padding(12)
                        if shown.isEmpty {
                            Empty(text: all.isEmpty ? "還沒有收到訊息。Power Automate 把 JSON 放進 本機匯入 的 alerts 資料夾後，會在 10 秒內出現在這裡。"
                                                    : "這個篩選沒有對話。").padding(.horizontal, 16)
                            Spacer()
                        } else {
                            List(selection: $model.thread) {
                                ForEach(shown, id: \.last!.thread) { thread in
                                    ConversationRow(thread: thread).tag(thread.last!.thread)
                                }
                            }
                            .listStyle(.inset)
                        }
                    }
                    .frame(width: 340)
                    Divider()
                    if let id = model.thread, let thread = all.first(where: { $0.last?.thread == id }) {
                        ThreadDetail(model: model, thread: thread).id(id)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "tray").font(.system(size: 28)).foregroundStyle(.tertiary)
                            Text("選一個對話，看完整脈絡與判斷理由").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
    }
}

struct SyncBar: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            let failed = ((try? FileManager.default.contentsOfDirectory(atPath: InboxWatcher.dropFolder.appendingPathComponent("failed").path)) ?? [])
                .filter { $0.hasSuffix(".json") }.count
            HStack(alignment: .center, spacing: 16) {
                PageHeader(title: "Teams／Outlook", subtitle: "本機匯入 · \(app.inbox?.status ?? "尚未啟動")")
                Spacer()
                if failed > 0 { Chip(text: "\(failed) 個檔案無法解析", color: .petAmber) }
                Button("收件資料夾") { NSWorkspace.shared.open(InboxWatcher.dropFolder) }
                Button("本機記憶") { if let dir = app.inbox?.store.directory { NSWorkspace.shared.open(dir) } }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
    }
}

struct ConversationRow: View {
    let thread: [InboxMessage]
    var body: some View {
        let last = thread.last!
        let from = thread.last(where: { !Inbox.isOutgoing($0) }) ?? last
        let high = thread.contains { $0.priority == "high" && $0.doneAt == nil && !Inbox.isOutgoing($0) }
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: last.kind == "teams" ? "bubble.left.and.bubble.right" : "envelope")
                .foregroundStyle(high ? Color.petRed : .secondary).frame(width: 18).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(from.sender).font(.system(size: 13, weight: high ? .semibold : .regular)).lineLimit(1)
                    Spacer()
                    Text(shortTime(last.time)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                if !last.subject.isEmpty { Text(last.subject).font(.system(size: 12)).lineLimit(1) }
                Text(last.summary.isEmpty ? last.text : last.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ThreadDetail: View {
    @ObservedObject var model: DashboardModel
    let thread: [InboxMessage]
    var body: some View {
        if let app = model.app, let last = thread.last {
            let kind = "inbox:\(last.thread)"
            let muted = (app.arbiter.muted[kind] ?? .distantPast) > Date()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(last.subject.isEmpty ? "Teams 對話" : last.subject).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                        Text(Set(thread.map(\.sender)).sorted().joined(separator: "、")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    let unconfirmed = thread.filter { $0.doneAt == nil && !Inbox.isOutgoing($0) }
                    Button("此對話標記已處理") { app.confirmMessages(unconfirmed) }.disabled(unconfirmed.isEmpty)
                    Button(last.kind == "teams" ? "開 Teams" : "開 Outlook") { app.openMessagingApp(teams: last.kind == "teams") }
                    Button(muted ? "取消靜音" : "這個對話靜音") { muted ? app.unmute(kind) : app.mute(kind) }
                }
                .padding(20)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(thread.reversed()), id: \.id) { message in
                                MessageCard(message: message, confirm: { app.markDone(message) })
                            }
                            Text("這裡只留最近 20 則、最多存 30 天。收件資料夾中的檔案處理完就刪掉了。")
                                .font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                        .padding(20)
                    }
                    .onAppear {
                        if let id = model.focusedMessageID { proxy.scrollTo(id, anchor: .top) }
                    }
                    .onChange(of: model.focusedMessageID) { id in
                        if let id { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
        }
    }
}

struct MessageCard: View {
    let message: InboxMessage
    var confirm: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(message.sender).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(shortTime(message.time)).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if message.doneAt != nil { Chip(text: "已處理", color: .secondary) }
                else if !Inbox.isOutgoing(message), let confirm {
                    Button("標記已處理", action: confirm).controlSize(.small)
                }
                PriorityTag(message: message)
            }
            if !message.summary.isEmpty {
                Text("摘要：\(message.summary)").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.petRed)
            }
            ForEach(Array((message.points ?? []).enumerated()), id: \.offset) { _, point in
                Text("• " + point).font(.system(size: 12)).foregroundStyle(Color.petRed)
            }
            Text(message.text + (message.clipped ? "…" : "")).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if message.clipped {
                Text("Outlook 只傳來信件前 255 字，後面要到 Outlook 看全文。").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.petAmber)
            }
            Text("為什麼這樣標：\(message.priority == "self" && !Inbox.isOutgoing(message) ? "舊版以寄件人誤判為本人送出，尚待重新判讀" : message.reason)")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(message.priority == "high" && message.doneAt == nil ? Color.petRed.opacity(0.45) : Color.primary.opacity(0.07)))
    }
}

// MARK: - 時間軸

struct TimelinePage: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            let days = Array(app.timeline.days.reversed())
            let key = days.contains(model.day) ? model.day : (days.first ?? "")
            let date = DateFormatter.dayKey.date(from: key) ?? Date()
            let segments = app.timeline.segments(on: date)
            let summary = DaySummary(segments)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom) {
                        PageHeader(title: "時間軸", subtitle: "只記錄你在用哪個軟體、視窗名稱是什麼；不會存你打的字。最多留 30 天，只存在這台 Mac。")
                        Spacer()
                        if !days.isEmpty {
                            Picker("日期", selection: Binding(get: { key }, set: { model.day = $0 })) {
                                ForEach(days, id: \.self) { Text($0).tag($0) }
                            }
                            .frame(width: 180)
                        }
                        Button("在 Finder 顯示") { NSWorkspace.shared.open(app.timeline.directory) }
                    }
                    if segments.isEmpty {
                        Card("這天") { Empty(text: "這天沒有紀錄。") }
                    } else {
                        HStack(spacing: 12) {
                            Chip(text: "活躍 \(spoken(summary.active))", color: .petAccent)
                            if let first = summary.first, let last = summary.last {
                                Chip(text: "\(shortTime(first)) – \(shortTime(last))", color: .secondary)
                            }
                            if let focus = summary.focus { Chip(text: "最長專注 \(spoken(focus.seconds))・\(focus.app)", color: .secondary) }
                        }
                        HStack(alignment: .top, spacing: 16) {
                            TimeSpentCard(summary: summary, title: "時間最多")
                            Card("App") {
                                let top = summary.apps.first?.seconds ?? 1
                                ForEach(Array(summary.apps.prefix(8).enumerated()), id: \.offset) { _, row in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(row.name).font(.system(size: 12))
                                            Spacer()
                                            Text(spoken(row.seconds)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Bar(fraction: row.seconds / top)
                                    }
                                }
                            }
                        }
                        Card("明細") {
                            ForEach(Array(segments.reversed().enumerated()), id: \.offset) { _, segment in
                                HStack(spacing: 12) {
                                    Text("\(shortTime(segment.start)) – \(DateFormatter.localizedString(from: segment.end, dateStyle: .none, timeStyle: .short))")
                                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                                    Text(segment.app).font(.system(size: 12, weight: .medium)).frame(width: 120, alignment: .leading).lineLimit(1)
                                    Text(segment.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Text("\(max(1, Int(segment.seconds / 60))) 分").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
        }
    }
}

extension DateFormatter {
    static let dayKey: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
}

// MARK: - 第二大腦

struct BrainPage: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom) {
                        PageHeader(title: "第二大腦", subtitle: "兩個來源：本機收藏（選用本機資料庫）與 AI 記憶庫（Obsidian＋OpenViking）。桌寵只讀不寫，不上雲。")
                        Spacer()
                        Button("在 Obsidian 開啟") { NSWorkspace.shared.open(URL(string: "obsidian://open?vault=Notes")!) }
                        Button("重新檢查") { model.checkBrain() }
                    }
                    let saved = app.brain.library.entries()
                    Card("本機收藏", accessory: {
                        Button("顯示資料夾") { NSWorkspace.shared.open(URL(fileURLWithPath: BookmarkLibrary.defaultPath).deletingLastPathComponent()) }.buttonStyle(.link)
                    }) {
                        if saved.isEmpty {
                            Empty(text: app.brain.library.available ? "讀不到收藏資料庫，macOS 可能還沒允許桌寵讀「文件」資料夾。" : "找不到 本機收藏庫 的資料庫。")
                        } else {
                            let latest = saved.map(\.captured).max() ?? ""
                            HStack(spacing: 16) {
                                Dot(text: "\(saved.count) 筆", color: .petAccent)
                                Dot(text: "重要度 4 以上 \(saved.filter { $0.importance >= 4 }.count) 筆", color: .secondary)
                                Dot(text: "最新：\(latest.prefix(10))", color: .secondary)
                                Dot(text: "待整理 \(saved.filter { !$0.reviewed }.count) 筆", color: saved.contains { !$0.reviewed } ? .petAmber : .secondary)
                            }
                            Text("每天 10:00–18:00 之間挑一則存超過 7 天、重要度 4 以上的回顧一次（跟收藏庫網頁的「回推」同一套挑法）；你問問題、或在相關視窗待一陣子時也會一起搜。")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    BrainHealthCard(health: model.brainHealth, checking: model.brainChecking)
                    Card("搜尋") {
                        HStack(spacing: 8) {
                            TextField("搜尋筆記關鍵字", text: $model.brainQuery)
                                .textFieldStyle(.roundedBorder).onSubmit { model.searchBrain() }
                            if model.brainBusy { ProgressView().controlSize(.small) }
                            Button("搜尋") { model.searchBrain() }
                                .disabled(model.brainBusy || model.brainQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if !model.brainNote.isEmpty { Text(model.brainNote).font(.system(size: 11)).foregroundStyle(.secondary) }
                        ForEach(model.brainResults) { hit in BrainHitRow(hit: hit) }
                    }
                    Card("牠最近主動查了什麼") {
                        if app.brainState.lookups.isEmpty {
                            Empty(text: "還沒有。你在同一個視窗待 45 秒、工作耳語檢查新來源、或行事曆有接下來 24 小時的會議時，牠會去翻筆記，結果（包括沒說的原因）列在這裡。")
                        }
                        ForEach(Array(app.brainState.lookups.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                        }
                    }
                    if !app.brainState.sources.isEmpty {
                        Card("剛才對話參考的筆記（\(app.brainState.source)）") { ForEach(app.brainState.sources) { hit in BrainHitRow(hit: hit) } }
                    }
                }
                .padding(24)
            }
            .onAppear { if model.brainHealth == nil { model.checkBrain() } }
        }
    }
}

struct BrainHealthCard: View {
    let health: BrainHealth?
    let checking: Bool
    var body: some View {
        Card("AI 記憶庫（OpenViking）", accessory: { if checking { ProgressView().controlSize(.small) } }) {
            if let health {
                let stale = health.isStale(at: Date())
                HStack(spacing: 16) {
                    Dot(text: health.online ? "OpenViking 服務可回應" : "OpenViking 沒有回應（127.0.0.1:1933）", color: health.online ? .petAccent : .petRed)
                    if health.online { Dot(text: "\(health.memories) 則記憶", color: .secondary) }
                    if health.lastLearned != nil {
                        Dot(text: "最近可見記憶寫入：\(health.lastWriteLabel)",
                            color: stale ? .petRed : .petAccent)
                    }
                }
                if !health.problem.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(health.problem).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.petRed)
                        Text("請核對該時段日誌與後續萃取任務結果；單次模型連線成功不代表記憶已完成寫入。")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else if health.online {
                    Text(health.learningStatus(at: Date()))
                        .font(.system(size: 11)).foregroundStyle(stale ? Color.petAmber : .secondary)
                }
            } else {
                Empty(text: checking ? "檢查中…" : "還沒檢查。")
            }
        }
    }
}

struct BrainHitRow: View {
    let hit: BrainHit
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(hit.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Chip(text: hit.kindName, color: hit.kind == "link" ? .petAmber : hit.kind == "memory" ? .petAccent : .secondary)
                Spacer()
                Text("相關度 \(Int(hit.score * 100))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                if let link = hit.open { Button(hit.kind == "link" ? "看原文" : "在 Obsidian 開啟") { NSWorkspace.shared.open(link) }.buttonStyle(.link).font(.system(size: 11)) }
            }
            Text(hit.plain).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 對話

struct ConversationPage: View {
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    PageHeader(title: "對話", subtitle: "本機模型可整理近期工作與時間軸。")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 18)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if app.conversation.turns.isEmpty && app.partialReply.isEmpty {
                                    Empty(text: "還沒有對話。")
                                }
                                ForEach(Array(app.conversation.turns.enumerated()), id: \.offset) { _, turn in
                                    ChatBubble(text: turn.user, mine: true)
                                    ChatBubble(text: turn.assistant, mine: false)
                                }
                                if !app.partialReply.isEmpty { ChatBubble(text: app.partialReply, mine: false) }
                                if !app.brainState.sources.isEmpty {
                                    HStack(spacing: 8) {
                                        Image(systemName: "brain").font(.system(size: 11)).foregroundStyle(Color.petAccent)
                                        Text("參考筆記").font(.system(size: 11)).foregroundStyle(.secondary)
                                        ForEach(app.brainState.sources) { hit in
                                            Button(hit.title) { if let link = hit.open { NSWorkspace.shared.open(link) } }
                                                .buttonStyle(.link).font(.system(size: 11)).disabled(hit.open == nil)
                                        }
                                    }
                                }
                                Color.clear.frame(height: 1).id("end")
                            }
                            .padding(20)
                        }
                        .onChange(of: app.conversation.turns.count + app.partialReply.count) { _ in proxy.scrollTo("end") }
                    }
                    Divider()
                    HStack(spacing: 8) {
                        TextField("跟牠說話…", text: $model.draft).textFieldStyle(.roundedBorder).onSubmit(send)
                        if app.manualReplyActive { Button("停止") { app.cancelReply() } }
                        Button("送出", action: send).disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("清除") { app.clearConversation() }.help("清除這次啟動的對話與觀察紀錄")
                    }
                    .padding(14)
                }
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("觀察紀錄").font(.system(size: 13, weight: .semibold)).padding(16)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            let log = app.observationLog.enumerated().map { LogEntry($0.offset, $0.element) }
                            if log.isEmpty { Empty(text: "這次啟動還沒有紀錄。關掉桌寵就清空。") }
                            ForEach(log) { entry in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(entry.time).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                                        Text(entry.headline).font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(entry.important ? Color.petRed : .primary).lineLimit(1)
                                    }
                                    if !entry.body.isEmpty {
                                        Text(entry.body).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(5).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                }
                .frame(width: 320)
            }
        }
    }
    private func send() {
        guard let app = model.app else { return }
        let text = model.draft
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.draft = ""
        app.ask(text)
    }
}

struct ChatBubble: View {
    let text: String
    let mine: Bool
    var body: some View {
        HStack {
            if mine { Spacer(minLength: 80) }
            Text(text).font(.system(size: 13)).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(mine ? Color.petAccent.opacity(0.16) : Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(mine ? 0 : 0.07)))
            if !mine { Spacer(minLength: 80) }
        }
    }
}

// MARK: - 設定

struct SettingsPage: View {
    @AppStorage("resetSourceHandle") private var resetHandle = ""
    @AppStorage("inboxAliases") private var aliases = ""
    @ObservedObject var model: DashboardModel
    var body: some View {
        if let app = model.app {
            Form {
                Section("本機模型") {
                    LabeledContent("目前") {
                        HStack(spacing: 6) {
                            Circle().fill(app.modelConnected ? Color.petAccent : Color.petRed).frame(width: 7, height: 7)
                            Text("\(app.modelName) · \(app.modelConnected ? "已連線" : "未連線")")
                        }
                    }
                    Picker("切換到", selection: $model.pickedModel) {
                        ForEach(model.models) { info in
                            Text("\(info.name)　\(info.params) · \(String(format: "%.1f GB", info.sizeGB))\(info.instances.isEmpty ? "" : " · 已載入")").tag(info.key)
                        }
                    }
                    HStack {
                        Button("套用") { model.applyModel() }
                            .disabled(model.modelBusy || model.pickedModel.isEmpty || model.pickedModel == app.modelKey)
                        if model.modelBusy { ProgressView().controlSize(.small) }
                        Button("重新整理清單") { model.loadModels() }
                        Button("測試連線") { app.reconnectModel() }
                        Spacer()
                    }
                    if !model.modelNote.isEmpty { Text(model.modelNote).font(.system(size: 11)).foregroundStyle(.secondary) }
                    Text("切換時只卸載桌寵自己載入的那份；你在 LM Studio 開的模型不動。大模型比較聰明，但回話會慢。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Section("造型") {
                    HStack(spacing: 12) {
                        ForEach(model.skins, id: \.self) { name in
                            let selected = name == model.pickedSkin
                            Button {
                                model.pickedSkin = name
                                model.applySkin()
                            } label: {
                                VStack(spacing: 6) {
                                    Group {
                                        if let thumb = PetAtlas.thumbnail(for: name) {
                                            Image(nsImage: thumb).resizable().scaledToFit()
                                        } else {
                                            Image(systemName: "pawprint.fill").resizable().scaledToFit().foregroundStyle(.secondary).padding(14)
                                        }
                                    }.frame(width: 64, height: 64)
                                    Text(PetAtlas.displayName(of: name)).font(.system(size: 12, weight: selected ? .semibold : .regular))
                                }
                                .padding(8).frame(width: 88)
                                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.petAccent.opacity(0.18) : Color.clear))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.petAccent : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        Button("匯入造型…") { model.importSkin() }
                        Button("匯出所選造型…") { model.exportSkin() }
                    }
                    if !model.skinNote.isEmpty { Text(model.skinNote).font(.system(size: 11)).foregroundStyle(.secondary) }
                    Text("造型 ZIP 會包含角色的動畫圖集、動作與特效時間點、縮圖和配件；收到造型後在這裡匯入即可。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if app.character != nil { NotifyMovesSection(model: model, app: app) }
                Section("說話與工作耳語") {
                    Text("勾選的模式用於手動閒聊與操作提醒的語氣；自動工作耳語只根據可核對的工作來源。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                        ForEach(ChatterMode.allCases) { mode in
                            ChatterModeCard(mode: mode, on: app.chatterModes.contains(mode), tick: model.tick) {
                                app.setChatter(mode, on: !app.chatterModes.contains(mode))
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle("陪伴多說幹話與角色吐槽", isOn: Binding(get: { app.companionProfile.playful }, set: { app.setCompanionProfile(playful: $0) }))
                    Toggle("串聯畫面與 Teams／信件，提醒約定、今日事項與回覆差異", isOn: Binding(get: { app.companionProfile.reviewReplies }, set: { app.setCompanionProfile(reviewReplies: $0) }))
                    if let date = app.companionProfile.confirmedAt {
                        Text("偏好保存在本機 · 最後確認 " + DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Picker("工作耳語檢查頻率", selection: Binding(get: { app.chatterLevel }, set: { app.setChatterLevel($0) })) {
                        ForEach(ChatterLevel.allCases) { level in Text(level.title).tag(level) }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Button("講一句試試") { app.speakChatter(overDashboard: true) }
                            .disabled(app.chatterModes.isEmpty)
                        Spacer()
                    }
                    let range = app.chatterLevel.interval
                    Text("每 \(Int(range.lowerBound / 60))–\(Int(range.upperBound / 60)) 分鐘檢查一次；地端模型找到新重點才開口。沒有來源、離開座位或安靜陪伴時不說。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Section("網路資訊來源") {
                    TextField("額度公告來源", text: $resetHandle, prompt: Text("公開帳號，不含 @，從選單另外啟用"))
                    Text("開啟聊時事與本機觀察後，每小時最多讀取一次 Google News RSS。手動閒聊可使用當日標題。")
                    Text("今日取得 \(app.currentNewsHeadlines.count) 個標題。另有 \(app.onlineUnspokenCount) 則本機匯入的新聞待播報。")
                }
                Section("觀察與行為") {
                    Toggle("本機觀察（記錄你在用什麼軟體、閒置多久、時間軸）", isOn: Binding(get: { app.observing }, set: { _ in app.toggleObservation() }))
                    Toggle("安靜陪伴（只有紅色警示會跳出來）", isOn: Binding(get: { app.quiet }, set: { _ in app.toggleQuiet() }))
                    Toggle("讓牠到處走動", isOn: Binding(get: { app.roaming }, set: { _ in app.toggleRoaming() }))
                    Toggle("接第二大腦（對話先查你的筆記；在同一個視窗待一分鐘、有高度相關的筆記時提一句）",
                           isOn: Binding(get: { app.brainEnabled }, set: { _ in app.toggleBrain() }))
                    Toggle("讀取你在做的事（視窗上的文字、正在打的字；不會存檔）", isOn: Binding(get: { app.workContentEnabled }, set: { _ in app.toggleWorkContent() }))
                    if app.workContentEnabled && !AXIsProcessTrusted() {
                        HStack {
                            Text("需要「輔助使用」授權才讀得到。").foregroundStyle(Color.petAmber)
                            Spacer()
                            Button("前往授權") { app.openAccessibilitySettings() }
                        }
                    }
                    Toggle("看螢幕畫面（前景視窗截一張、本機辨識文字，圖片不存檔）", isOn: Binding(get: { app.screenContentEnabled }, set: { _ in app.toggleScreenContent() }))
                    if app.screenContentEnabled && !ScreenReader.granted {
                        HStack {
                            Text("需要「螢幕錄製」授權才看得到。").foregroundStyle(Color.petAmber)
                            Spacer()
                            Button("前往授權") { ScreenReader.requestAccess() }
                        }
                    }
                }
                Section("行事曆") {
                    LabeledContent("狀態") { Text(app.calendar.status).multilineTextAlignment(.trailing) }
                    Button(app.calendar.canRead ? "重新整理" : "連接行事曆") {
                        app.calendar.canRead ? app.refreshCalendar() : app.connectCalendar()
                    }
                }
                Section("Teams／Outlook（本機匯入）") {
                    TextField("我的別名", text: $aliases, prompt: Text("用逗號分隔，重新啟動後生效"))
                    Text("只放訊息副本。成功匯入後會移除收件資料夾內該份檔案。").foregroundStyle(.secondary)
                    LabeledContent("收件資料夾") {
                        HStack {
                            Text(InboxWatcher.dropFolder.path).foregroundStyle(.secondary).textSelection(.enabled)
                            Button("在 Finder 顯示") { NSWorkspace.shared.open(InboxWatcher.dropFolder) }
                        }
                    }
                    LabeledContent("狀態") { Text(app.inbox?.status ?? "尚未啟動").multilineTextAlignment(.trailing) }
                    HStack {
                        TextField("主管名單", text: $model.bosses, prompt: Text("使用逗號分隔顯示名稱"))
                        Button("儲存") { app.saveBosses(model.bosses) }
                    }
                    Text("名單上的訊息先列高優先；已回覆、原文明確結案或非本人待辦會再核對。").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Section("提醒") {
                    let muted = app.arbiter.muted.filter { $0.value > Date() }.sorted { $0.key < $1.key }
                    if muted.isEmpty { Text("沒有被靜音的提醒。").foregroundStyle(.secondary) }
                    ForEach(muted, id: \.key) { item in
                        LabeledContent(Self.label(item.key)) {
                            HStack {
                                Text("到 \(shortTime(item.value))").foregroundStyle(.secondary)
                                Button("解除") { app.unmute(item.key) }
                            }
                        }
                    }
                    Button("看今天的提醒摘要") { app.showBriefNow() }
                }
                Section("記憶與隱私") {
                    LabeledContent("時間軸") {
                        HStack {
                            Text("\(app.timeline.days.count) 天 · 保留 30 天").foregroundStyle(.secondary)
                            Button("在 Finder 顯示") { NSWorkspace.shared.open(app.timeline.directory) }
                        }
                    }
                    LabeledContent("Teams／Outlook 對話") {
                        HStack {
                            Text("\(app.inbox?.store.threads ?? 0) 個對話 · 每個最近 20 則").foregroundStyle(.secondary)
                            Button("在 Finder 顯示") { if let dir = app.inbox?.store.directory { NSWorkspace.shared.open(dir) } }
                        }
                    }
                    Text("位置：~/Library/Application Support/DesktopPetShare/（timeline、inbox）。全部只在這台 Mac。")
                        .font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("清空記憶…", role: .destructive) { app.wipeMemory() }
                }
                Section {
                    Button("離開桌寵") { app.quit() }
                }
            }
            .formStyle(.grouped)
        }
    }
    static func label(_ kind: String) -> String {
        if kind.hasPrefix("inbox:") { return "某個 Teams／Outlook 對話" }
        if kind == "brain" { return "「我記得」筆記提醒" }
        if kind == "brainHealth" { return "第二大腦健康警示" }
        if kind == "resurface" { return "每日回顧收藏" }
        return ["battery": "電池", "disk": "磁碟", "network": "網路", "cpu": "CPU", "meeting": "會議", "reminder": "自訂時程提醒", "unsaved": "未存檔",
                "break": "久坐", "late": "晚收工", "secret": "機密外洩"][kind] ?? kind
    }
}

// MARK: - App actions the dashboard calls

@MainActor
extension PetApp {
    func refreshDashboard() { dashboard.refresh() }
    var modelKey: String { preferences.string(forKey: "modelKey") ?? "" }
    private var petLoaded: [String] {
        get { preferences.stringArray(forKey: "petLoadedInstances") ?? [] }
        set { preferences.set(newValue, forKey: "petLoadedInstances") }
    }
    func restoreModel() {
        if let saved = preferences.string(forKey: "modelInstance") { localModel.model = saved }
        modelName = preferences.string(forKey: "modelName") ?? "本機模型"
        reconnectModel()
    }
    func ensureChosenModel() async throws {
        let ready = try await LocalModelRecovery.recover(key: modelKey, instance: localModel.model,
            list: { try await self.localModel.listModels() },
            start: {
                self.modelStatus = "正在恢復 LM Studio 本機伺服器"
                self.refreshDashboard()
                try await LocalModelRecovery.startServer()
            }, load: { key in
                self.modelStatus = "正在重新載入 \(self.modelName)"
                self.refreshDashboard()
                return try await self.localModel.load(key)
            })
        try Task.checkCancellation()
        localModel.model = ready.instance; modelName = ready.info.name
        preferences.set(ready.info.key, forKey: "modelKey")
        preferences.set(ready.info.name, forKey: "modelName")
        preferences.set(ready.instance, forKey: "modelInstance")
        if ready.loaded { petLoaded.append(ready.instance) }
    }
    func switchModel(to key: String) async throws -> String {
        let models = try await localModel.listModels()
        guard let info = models.first(where: { $0.key == key }) else { return "LM Studio 找不到這個模型。" }
        let old = localModel.model
        var instance = info.instances.first
        if instance == nil {
            instance = try await localModel.load(key)
            petLoaded.append(instance!)
        }
        localModel.model = instance!
        modelName = info.name
        preferences.set(key, forKey: "modelKey"); preferences.set(instance, forKey: "modelInstance"); preferences.set(info.name, forKey: "modelName")
        var note = "已切換到 \(info.name)。"
        if old != instance, old == "desktop-pet-local" || petLoaded.contains(old) {
            try? await localModel.unload(old)
            petLoaded.removeAll { $0 == old }
            note += "已卸載桌寵原本載入的模型。"
        }
        modelTask?.cancel(); modelTask = nil
        modelConnected = false
        reconnectModel()
        return note
    }
    func mute(_ kind: String) {
        arbiter.mute(kind, now: Date()); preferences.set(arbiter.muted, forKey: "jarvisMuted"); refreshDashboard()
    }
    func unmute(_ kind: String) {
        arbiter.muted.removeValue(forKey: kind); preferences.set(arbiter.muted, forKey: "jarvisMuted"); refreshDashboard()
    }
    func openMessagingApp(teams: Bool) {
        let ids = teams ? ["com.microsoft.teams2", "com.microsoft.teams"] : ["com.microsoft.Outlook"]
        if let url = ids.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

struct ChatterModeCard: View {
    let mode: ChatterMode
    let on: Bool
    let tick: Int
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: mode.symbol).font(.system(size: 15))
                    .foregroundStyle(on ? Color.petAccent : Color.secondary).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title).font(.system(size: 13, weight: on ? .semibold : .regular))
                    Text(mode.blurb).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.petAccent : Color.secondary.opacity(0.5))
            }
            .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.petAccent.opacity(0.14) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.petAccent : Color.secondary.opacity(0.25), lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.title)，\(on ? "已開啟" : "已關閉")")
    }
}
