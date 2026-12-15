import AppKit
import SwiftUI

enum NotifyMoves {
    struct Notice: Identifiable { let id, title, group: String; let level: AlertLevel }
    struct Move: Identifiable, Equatable { let id, title: String; var big = false }

    static let groups = ["訊息", "會議", "安全", "系統", "工作節奏", "簡報"]
    static let notices: [Notice] = [
        Notice(id: "inbox", title: "高優先 Teams／Outlook", group: "訊息", level: .red),
        Notice(id: "backlog", title: "斷線期間漏掉的訊息", group: "訊息", level: .orange),
        Notice(id: "followup", title: "該追的回覆", group: "訊息", level: .green),
        Notice(id: "meeting", title: "會議 15／5 分鐘前及開始", group: "會議", level: .red),
        Notice(id: "reminder", title: "自己新增的時程提醒", group: "會議", level: .orange),
        Notice(id: "missed-meeting", title: "會議開始了還沒進", group: "會議", level: .orange),
        Notice(id: "clash", title: "會議撞期", group: "會議", level: .orange),
        Notice(id: "secret", title: "草稿裡有密碼或金鑰", group: "安全", level: .red),
        Notice(id: "draft-check", title: "送出前再看一下", group: "安全", level: .orange),
        Notice(id: "draft-tone", title: "送出前核對用字", group: "安全", level: .orange),
        Notice(id: "battery", title: "電量低", group: "系統", level: .orange),
        Notice(id: "disk", title: "磁碟快滿", group: "系統", level: .orange),
        Notice(id: "network", title: "網路斷了", group: "系統", level: .orange),
        Notice(id: "feed", title: "收不到 Teams／Outlook", group: "系統", level: .orange),
        Notice(id: "screen-problem", title: "畫面上出現錯誤", group: "系統", level: .orange),
        Notice(id: "cpu", title: "有程式狂吃 CPU", group: "系統", level: .green),
        Notice(id: "unsaved", title: "太久沒存檔", group: "工作節奏", level: .orange),
        Notice(id: "break", title: "連續工作太久", group: "工作節奏", level: .green),
        Notice(id: "late", title: "比平常晚很多", group: "工作節奏", level: .green),
        Notice(id: "brief-morning", title: "今日簡報", group: "簡報", level: .green),
        Notice(id: "brief-noon", title: "下午進度", group: "簡報", level: .green),
        Notice(id: "brief-wrap", title: "今天收尾", group: "簡報", level: .green),
        Notice(id: "brief-welcome", title: "回座：你不在的時候", group: "簡報", level: .green),
    ]
    static let levels: [AlertLevel] = [.red, .orange, .green]
    static func levelID(_ level: AlertLevel) -> String { "level:\(["green", "orange", "red"][level.rawValue])" }
    static func levelTitle(_ level: AlertLevel) -> String { ["綠色提醒", "橙色注意", "紅色警示"][level.rawValue] }

    static let common: [Move] = [
        Move(id: "pose:attention", title: "注意姿勢"), Move(id: "think", title: "思考"), Move(id: "hop", title: "小跳"),
        Move(id: "celebrate", title: "慶祝撒花"), Move(id: "affection", title: "理毛"), Move(id: "turnBody", title: "轉身看看"),
        Move(id: "jump", title: "跳起來"), Move(id: "none", title: "不做動作"),
    ]
    @MainActor static func specials(_ atlas: PetAtlas?) -> [Move] {
        guard let atlas else { return [Move(id: "alert", title: "警示")] }
        let own = atlas.specials.filter { $0.hidden != true }.map {
            Move(id: $0.clip == "alert" ? "alert" : PetView.specialPrefix + $0.clip, title: $0.title,
                 big: atlas.clips[$0.clip]?.blast != nil)
        }
        return own.contains { $0.id == "alert" } ? own : [Move(id: "alert", title: "警示")] + own
    }

    static func id(for alert: JarvisAlert) -> String {
        if alert.kind.hasPrefix("inbox:") { return "inbox" }
        guard alert.kind == "brief" else { return alert.kind }
        let prefix = String(alert.key.prefix { $0 != "-" })
        return ["welcome": "brief-welcome", "noon": "brief-noon", "wrap": "brief-wrap"][prefix] ?? "brief-morning"
    }
    static func builtin(_ id: String, level: AlertLevel) -> String {
        switch level {
        case .red: return "alert"
        case .orange: return "pose:attention"
        case .green: return id.hasPrefix("brief-") ? "hop" : "think"
        }
    }
    static func resolve(_ id: String, level: AlertLevel, saved: [String: String], available: Set<String>) -> String {
        for pick in [saved[id], saved[levelID(level)]] {
            if let pick, available.contains(pick) { return pick }
        }
        return builtin(id, level: level)
    }

    static func key(_ skin: String) -> String { "notifyMoves.\(skin)" }
    static func saved(_ skin: String, in defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key(skin)) as? [String: String] ?? [:]
    }
    static func save(_ move: String?, for id: String, skin: String, in defaults: UserDefaults) {
        var all = saved(skin, in: defaults)
        all[id] = move
        defaults.set(all, forKey: key(skin))
    }
}

// MARK: - App side

@MainActor
extension PetApp {
    var notifyMoveChoices: (common: [NotifyMoves.Move], own: [NotifyMoves.Move]) {
        (NotifyMoves.common, NotifyMoves.specials(character.atlas))
    }
    var savedNotifyMoves: [String: String] { NotifyMoves.saved(character.skin, in: preferences) }
    func setNotifyMove(_ move: String?, for id: String) {
        NotifyMoves.save(move, for: id, skin: character.skin, in: preferences)
    }
    func resetNotifyMoves() { preferences.removeObject(forKey: NotifyMoves.key(character.skin)) }
    func resolvedNotifyMove(_ id: String, level: AlertLevel, own: Bool = true) -> String {
        let choices = notifyMoveChoices
        return NotifyMoves.resolve(id, level: level, saved: savedNotifyMoves.filter { own || $0.key != id },
                                   available: Set((choices.common + choices.own).map(\.id)))
    }
    func notifyMoveTitle(_ move: String) -> String {
        let choices = notifyMoveChoices
        return (choices.own + choices.common).first { $0.id == move }?.title ?? move
    }
    func playNotifyMove(_ move: String, completion: (() -> Void)? = nil) {
        let finish = { [weak self] in self?.settleAfterInteraction(); completion?() }
        switch move {
        case "none": completion?()
        case "pose:attention": setPose(.attention, duration: 4); completion?()
        case "turnBody": character.play(move, mirrored: Bool.random(), completion: finish)
        case _ where move.hasPrefix(PetView.specialPrefix):
            if let special = character.atlas?.specials.first(where: { PetView.specialPrefix + $0.clip == move }) {
                performSpecial(special, completion: completion)
            } else { character.play("alert", completion: finish) }
        default: character.play(move, completion: finish)
        }
    }
    func isScreenNotifyMove(_ move: String) -> Bool {
        character.atlas?.specials.contains { PetView.specialPrefix + $0.clip == move && $0.screenRoute == "perimeter" } == true
    }
    func previewNotifyMove(_ move: String) {
        poseReset?.invalidate(); stopWalking()
        playNotifyMove(move)
    }
}

// MARK: - 設定頁

struct NotifyMovesSection: View {
    @ObservedObject var model: DashboardModel
    let app: PetApp
    @State private var open: Set<String> = []

    var body: some View {
        let saved = app.savedNotifyMoves, name = PetAtlas.displayName(of: app.character.skin)
        Section {
            ForEach(NotifyMoves.levels, id: \.rawValue) { level in
                row(NotifyMoves.levelTitle(level), level: level, id: NotifyMoves.levelID(level),
                    inherit: "原本的（\(app.notifyMoveTitle(NotifyMoves.builtin("", level: level)))）",
                    play: app.resolvedNotifyMove("", level: level), saved: saved)
            }
            ForEach(NotifyMoves.groups, id: \.self) { group in
                let notices = NotifyMoves.notices.filter { $0.group == group }
                let custom = notices.filter { saved[$0.id] != nil }.count
                DisclosureGroup(isExpanded: Binding(get: { open.contains(group) },
                                                    set: { if $0 { open.insert(group) } else { open.remove(group) } })) {
                    ForEach(notices) { notice in
                        let play = app.resolvedNotifyMove(notice.id, level: notice.level)
                        row(notice.title, level: notice.level, id: notice.id,
                            inherit: "跟隨等級（\(app.notifyMoveTitle(app.resolvedNotifyMove(notice.id, level: notice.level, own: false)))）",
                            play: play, saved: saved)
                    }
                } label: {
                    HStack {
                        Text(group).font(.system(size: 13, weight: .medium))
                        Text("\(notices.count) 種" + (custom > 0 ? " · \(custom) 種自訂" : "")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Text("改了就生效，每個造型各存一份。紅色、橙色的泡泡樣式不變，只換動作。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("全部還原") { app.resetNotifyMoves(); model.refresh() }.disabled(saved.isEmpty)
            }
        } header: {
            Text("通知動作 · \(name)")
        }
        .onAppear { open.formUnion(NotifyMoves.notices.filter { saved[$0.id] != nil }.map(\.group)) }
    }

    private func row(_ title: String, level: AlertLevel, id: String, inherit: String, play: String, saved: [String: String]) -> some View {
        let choices = app.notifyMoveChoices, name = PetAtlas.displayName(of: app.character.skin)
        let big = (choices.own.first { $0.id == play }?.big) == true
        return HStack(spacing: 8) {
            Circle().fill(Self.color(level)).frame(width: 7, height: 7)
            Text(title).fontWeight(saved[id] != nil ? .semibold : .regular)
            if big {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Color.petAmber)
                    .help("大招：牠會消失幾秒才回來，常跳的通知不建議")
            }
            Spacer()
            Picker(title, selection: Binding(get: { saved[id] ?? "" },
                                             set: { app.setNotifyMove($0.isEmpty ? nil : $0, for: id); model.refresh() })) {
                Text(inherit).tag("")
                Section("\(name) 專屬") {
                    ForEach(choices.own) { Text($0.title + ($0.big ? "（大招）" : "")).tag($0.id) }
                }
                Section("通用") {
                    ForEach(choices.common) { Text($0.title).tag($0.id) }
                }
            }
            .labelsHidden().fixedSize().frame(width: 230, alignment: .trailing)
            Button { app.previewNotifyMove(play) } label: { Image(systemName: "play.fill") }
                .buttonStyle(.borderless).help("在桌面上試播")
        }
    }
    static func color(_ level: AlertLevel) -> Color {
        [Color(red: 0.3, green: 0.62, blue: 0.36), Color.petAmber, Color.petRed][level.rawValue]
    }
}
