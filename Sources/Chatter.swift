import AppKit

enum ChatterMode: String, CaseIterable, Identifiable {
    case banter, jokes, flirt, praise, urgent, drama, news, surprise
    var id: String { rawValue }
    var title: String {
        switch self {
        case .banter: return "幹話"
        case .jokes: return "冷笑話"
        case .flirt: return "撩妹"
        case .praise: return "誇誇"
        case .urgent: return "緊迫盯人"
        case .drama: return "中二戲精"
        case .news: return "時事嘴"
        case .surprise: return "驚喜彩蛋"
        }
    }
    var blurb: String {
        switch self {
        case .banter: return "沒營養但很療癒的幹話"
        case .jokes: return "先出題，幾秒後揭曉答案"
        case .flirt: return "土味情話，撩你一下"
        case .praise: return "誇你，不接受反駁"
        case .urgent: return "催你專心，跺腳督促"
        case .drama: return "戲很多的內心獨白"
        case .news: return "拿今天的新聞標題講兩句（會連網抓 Google News 標題，只下載不上傳）"
        case .surprise: return "看時段和 App 冒出彩蛋"
        }
    }
    var symbol: String {
        switch self {
        case .banter: return "quote.bubble"
        case .jokes: return "face.smiling"
        case .flirt: return "heart"
        case .praise: return "hand.thumbsup"
        case .urgent: return "timer"
        case .drama: return "theatermasks"
        case .news: return "newspaper"
        case .surprise: return "gift"
        }
    }
    var motion: String? {
        switch self {
        case .banter: return nil
        case .jokes, .news: return "think"
        case .flirt: return "affection"
        case .praise: return "celebrate"
        case .urgent: return "jump"
        case .drama: return "stretch"
        case .surprise: return "hop"
        }
    }
    var toneWord: String {
        switch self {
        case .banter: return "幹話"
        case .jokes: return "冷笑話"
        case .flirt: return "俏皮的土味情話（不肉麻、不露骨）"
        case .praise: return "誇獎"
        case .urgent: return "督促專心"
        case .drama: return "中二戲精"
        case .news: return "聊時事"
        case .surprise: return "看時段給驚喜"
        }
    }
    static let defaults: Set<ChatterMode> = [.banter, .jokes, .praise, .surprise]
}

enum ChatterLevel: String, CaseIterable, Identifiable {
    case rare, often, chatty
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rare: return "偶爾"
        case .often: return "常常"
        case .chatty: return "話癆"
        }
    }
    var interval: ClosedRange<TimeInterval> {
        switch self {
        case .rare: return 720...1200
        case .often: return 300...540
        case .chatty: return 120...240
        }
    }
    var casualGap: TimeInterval {
        switch self {
        case .rare: return 600
        case .often: return 150
        case .chatty: return 60
        }
    }
}

struct ChatterLine: Decodable, Equatable {
    let text: String
    var punchline: String?
    var move: String?
    init(text: String, punchline: String? = nil, move: String? = nil) {
        self.text = text; self.punchline = punchline; self.move = move
    }
    private enum Keys: String, CodingKey { case text, q, a, move }
    init(from decoder: Decoder) throws {
        if let plain = try? decoder.singleValueContainer().decode(String.self) { self.init(text: plain); return }
        let c = try decoder.container(keyedBy: Keys.self)
        let move = try c.decodeIfPresent(String.self, forKey: .move)
        if let q = try c.decodeIfPresent(String.self, forKey: .q) {
            self.init(text: q, punchline: try c.decode(String.self, forKey: .a), move: move)
        } else {
            self.init(text: try c.decode(String.self, forKey: .text), move: move)
        }
    }
}

struct ChatterBook: Decodable {
    struct Context: Decodable { let when: String; let lines: [String] }
    let banter, jokes, flirt, praise, urgent, drama: [ChatterLine]
    let news: [String]
    let context: [Context]
    let skins: [String: [ChatterLine]]
    let personas: [String: String]?

    static func load(bundle: Bundle = .main) -> ChatterBook? {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DesktopPetShare/chatter.json")
        if !CommandLine.arguments.contains("--self-check"), let data = try? Data(contentsOf: file),
           let custom = try? JSONDecoder().decode(ChatterBook.self, from: data) { return custom }
        return ChatterBook(banter: [.init(text: "貓咪值班中。"), .init(text: "今日任務：保衛鍵盤。")],
            jokes: [.init(text: "貓咪最喜歡鍵盤上的哪個鍵？", punchline: "空白鍵，剛好放兩隻腳。")],
            flirt: [.init(text: "今天的呼嚕聲，留給你。")], praise: [.init(text: "送你一個貓掌印！")],
            urgent: [.init(text: "先完成手上的一件事。")], drama: [.init(text: "伸懶腰的時刻到了！")],
            news: ["今日標題：{headline}"], context: [], skins: ["cat": [.init(text: "喵！", move: "jump")]], personas: nil)
    }
    func pool(_ mode: ChatterMode) -> [ChatterLine] {
        switch mode {
        case .banter: return banter
        case .jokes: return jokes
        case .flirt: return flirt
        case .praise: return praise
        case .urgent: return urgent
        case .drama: return drama
        case .news, .surprise: return []
        }
    }

    static func matches(_ when: String, date: Date, app: String?, calendar: Calendar = .current) -> Bool {
        let weekday = calendar.component(.weekday, from: date), hour = calendar.component(.hour, from: date)
        switch when {
        case "mon": return weekday == 2
        case "fri": return weekday == 6
        case "weekend": return weekday == 1 || weekday == 7
        default:
            if when.hasPrefix("hour:") {
                let bounds = when.dropFirst(5).split(separator: "-").compactMap { Int($0) }
                return bounds.count == 2 && hour >= bounds[0] && hour < bounds[1]
            }
            if when.hasPrefix("app:"), let app, !app.isEmpty {
                return when.dropFirst(4).split(separator: "|").contains { app.localizedCaseInsensitiveContains($0) }
            }
            return false
        }
    }

    static func usableHeadlines(_ raw: [String]) -> [String] {
        raw.compactMap { title -> String? in
            var text = title
            if let dash = title.range(of: " - ", options: .backwards) { text = String(title[..<dash.lowerBound]) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != "Google 新聞", text.count <= 40,
                  !sensitive.contains(where: text.contains) else { return nil }
            return text
        }
    }
    static let sensitive = ["死", "亡", "殺", "屍", "命案", "車禍", "墜", "罹難", "受傷", "重傷", "傷者", "刺傷", "槍", "爆炸",
                            "火警", "火災", "地震", "颱風", "水災", "災情", "性侵", "猥褻", "霸凌", "自殺", "輕生", "綁架", "毒品",
                            "中毒", "癌", "病毒", "疫情", "戰爭", "開戰", "飛彈", "空襲", "攻擊", "劫", "恐怖", "驚悚", "虐",
                            "失蹤", "溺", "詐騙", "判刑", "起訴", "羈押", "逮捕", "警方", "員警", "選舉", "大選", "罷免", "立委",
                            "立法院", "總統", "國民黨", "民進黨", "民眾黨", "藍白", "綠營", "藍營", "議員", "抗議", "示威"]
}

struct ChatterState {
    private(set) var nextAt: TimeInterval?
    private(set) var recent: [String] = []
    static let recentLimit = 160

    init(recent: [String] = []) { self.recent = Array(recent.suffix(Self.recentLimit)) }

    mutating func schedule(from now: TimeInterval, level: ChatterLevel, first: Bool = false,
                           using rng: inout some RandomNumberGenerator) {
        let range = first ? 60.0...120 : level.interval
        nextAt = now + .random(in: range, using: &rng)
    }
    mutating func postpone(_ now: TimeInterval) { nextAt = now + 30 }
    mutating func keepAway(from now: TimeInterval, by gap: TimeInterval) {
        if let next = nextAt, next < now + gap { nextAt = now + gap }
    }

    struct Pick { let mode: ChatterMode; let line: ChatterLine }

    mutating func pick(book: ChatterBook, modes: Set<ChatterMode>, date: Date, app: String?, skin: String,
                       headlines: [String], using rng: inout some RandomNumberGenerator) -> Pick? {
        typealias Item = (key: String, line: ChatterLine)
        var options: [ChatterMode: [Item]] = [:]
        for mode in modes {
            var items: [Item]
            switch mode {
            case .news:
                let usable = ChatterBook.usableHeadlines(headlines)
                guard let template = book.news.randomElement(using: &rng) else { continue }
                items = usable.map { Item(key: "news:" + $0, line: ChatterLine(text: template.replacingOccurrences(of: "{headline}", with: $0))) }
            case .surprise:
                let context: [Item] = book.context.filter { ChatterBook.matches($0.when, date: date, app: app) }
                    .flatMap { c in c.lines.enumerated().map { Item(key: "ctx:\(c.when):\($0.offset)", line: ChatterLine(text: $0.element)) } }
                let own: [Item] = (book.skins[skin] ?? []).enumerated().map { Item(key: "skin:\(skin):\($0.offset)", line: $0.element) }
                let freshContext = context.filter { !recent.contains($0.key) }
                items = !freshContext.isEmpty && Double.random(in: 0..<1, using: &rng) < 0.65 ? context : context + own
            default:
                items = book.pool(mode).enumerated().map { Item(key: "\(mode.rawValue):\($0.offset)", line: $0.element) }
            }
            if !items.isEmpty { options[mode] = items }
        }
        guard let mode = options.keys.sorted(by: { $0.rawValue < $1.rawValue }).randomElement(using: &rng),
              let items = options[mode] else { return nil }
        let fresh = items.filter { !recent.contains($0.key) }
        let chosen = fresh.isEmpty
            ? items.min { (recent.firstIndex(of: $0.key) ?? 0) < (recent.firstIndex(of: $1.key) ?? 0) }
            : fresh.randomElement(using: &rng)
        guard let chosen else { return nil }
        recent.removeAll { $0 == chosen.key }
        recent.append(chosen.key)
        if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
        return Pick(mode: mode, line: chosen.line)
    }
}

@MainActor
extension PetApp {
    func tickChatter(now: TimeInterval, idle: TimeInterval) {
        var rng = SystemRandomNumberGenerator()
        guard let due = chatter.nextAt else { chatter.schedule(from: now, level: chatterLevel, first: true, using: &rng); return }
        guard now >= due else { return }
        guard observing, !quiet, !speechBlocked, idle < 300, modelTask == nil else { chatter.postpone(now); return }
        chatter.schedule(from: now, level: chatterLevel, using: &rng)
        guard let base = currentWhisperEvidence(), base != lastWhisperEvidence else { return }
        modelTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.modelTask = nil; self.refreshStatus() } }
            let evidence = base + (await self.whisperNotes(for: base))
            do {
                let insight = try await self.localModel.workWhisper(evidence: evidence)
                guard !Task.isCancelled, self.observing, !self.quiet else { return }
                self.modelConnected = true
                self.modelStatus = "\(self.modelName) 已連線"
                self.lastWhisperEvidence = base
                guard insight.shouldInterrupt else {
                    self.appendObservation("工作耳語 · 地端模型已檢查新來源，這次不打擾")
                    return
                }
                guard insight.isGrounded(in: evidence) else {
                    self.modelStatus = "模型回覆缺乏可核對原文；工作耳語已略過"
                    self.appendObservation("工作耳語 · 模型回覆缺乏可核對原文，已略過")
                    return
                }
                guard
                      let message = try LocalModelClient.activityMessage(insight, evidence: evidence),
                      !self.speechBlocked, self.currentWhisperEvidence() == base else { return }
                let key = "whisper:" + insight.quote
                guard !self.recentQuotes.contains(key) else { return }
                self.recentQuotes.append(key)
                if self.recentQuotes.count > 30 { self.recentQuotes.removeFirst() }
                self.appendObservation("工作耳語 · 地端模型\n原文：\(insight.quote)\n\(message)")
                self.showBubble(message, title: "工作耳語 · 待確認", action: "看原文依據",
                                selector: #selector(self.showActivity), autoHide: 22, tone: .notice)
                self.setPose(.thinking, duration: 4)
            } catch {
                guard !Task.isCancelled else { return }
                if error is CancellationError { return }
                if error is LocalReplyError {
                    self.modelConnected = true
                    self.modelStatus = "模型回覆缺乏可核對依據；工作耳語已略過"
                    self.lastWhisperEvidence = base
                } else {
                    self.modelConnected = false
                    self.modelStatus = "本機模型未連線；工作耳語暫停"
                    self.lastModelProbe = ProcessInfo.processInfo.systemUptime
                }
            }
        }
    }

    func currentWhisperEvidence() -> String? {
        let screen = currentWorkEvidence
        guard screen != "未提供", workSnapshot?.isConversation != true else { return nil }
        return screen
    }

    @discardableResult
    func speakChatter(overDashboard: Bool = false, casualFallback: Bool = false) -> Bool {
        guard let book = chatterBook, !manualReplyActive else { return false }
        var rng = SystemRandomNumberGenerator()
        let app = observing ? NSWorkspace.shared.frontmostApplication?.localizedName : nil
        let modes = casualFallback ? chatterModes.intersection([.banter, .jokes, .drama]) : chatterModes
        guard let pick = chatter.pick(book: book, modes: modes, date: Date(), app: app, skin: character.skin,
                                      headlines: currentNewsHeadlines, using: &rng) else { return false }
        preferences.set(chatter.recent, forKey: "chatterRecent")
        let now = ProcessInfo.processInfo.systemUptime
        activity.recordInteraction(at: now)
        lastCasualSpeech = now
        stopWalking()
        poseReset?.invalidate()
        let line = ChatterLine(text: LocalModelClient.addressed(pick.line.text), punchline: pick.line.punchline, move: pick.line.move)
        if let answer = line.punchline {
            pendingPunchline = (line.text, answer)
            showBubble(line.text, title: pick.mode.title, action: "答案是？", selector: #selector(revealPunchline),
                       autoHide: 14, overDashboard: overDashboard)
            punchlineTimer?.invalidate()
            punchlineTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.revealPunchline() }
            }
        } else {
            showBubble(line.text, title: pick.mode.title, action: "再來一句", selector: #selector(chatterAgain),
                       autoHide: min(14, 6 + Double(line.text.count) * 0.12), overDashboard: overDashboard)
        }
        playChatterMotion(line.move ?? pick.mode.motion, urgent: pick.mode == .urgent)
        appendObservation("主動閒聊 · \(pick.mode.title)\n\(line.text)\(line.punchline.map { "\n\($0)" } ?? "")")
        return true
    }

    func persona(for skin: String) -> String {
        chatterBook?.personas?[skin] ?? "桌面角色「\(PetAtlas.displayName(of: skin))」；用我或角色名稱自稱，不猜未提供的背景"
    }

    var chatterTone: String {
        let words = ChatterMode.allCases.filter(chatterModes.contains).map(\.toneWord)
        return words.isEmpty ? "陪伴" : words.joined(separator: "、")
    }
    static let chatterClock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_TW"); f.dateFormat = "EEEE ah:mm"
        return f
    }()

    func speakInstead(of notice: ActivityNotice) {
        guard !speechBlocked else { return }
        if notice.casual {
            if companionProfile.playful { _ = speakChatter(casualFallback: true) }
            return
        }
        offerInvitation(notice.fallback)
    }

    private func playChatterMotion(_ name: String?, urgent: Bool) {
        let motion = urgent && Int.random(in: 0..<5) == 0 ? "alert" : name
        guard let motion else { setPose(.happy, duration: 3); return }
        if motion == "affection" { character.play(motion, touch: .head, completion: settleAfterInteraction) }
        else { character.play(motion, completion: settleAfterInteraction) }
    }

    @objc func revealPunchline() {
        punchlineTimer?.invalidate(); punchlineTimer = nil
        guard let (question, answer) = pendingPunchline else { return }
        pendingPunchline = nil
        guard bubble?.isVisible == true else { return }
        showBubble("\(question)\n答：\(answer)", title: ChatterMode.jokes.title, action: "再來一句", selector: #selector(chatterAgain),
                   autoHide: 9, overDashboard: true)
        character.play("celebrate", completion: settleAfterInteraction)
    }

    @objc func chatterAgain() {
        punchlineTimer?.invalidate(); pendingPunchline = nil
        if !speakChatter(overDashboard: true) { hideBubble() }
    }

    func setChatter(_ mode: ChatterMode, on: Bool) {
        if on { chatterModes.insert(mode) } else { chatterModes.remove(mode) }
        preferences.set(chatterModes.map(\.rawValue).sorted(), forKey: "chatterModes")
        if mode == .news && !on {
            newsTask?.cancel()
            newsHeadlines = []
            arbiter.removePending(kind: "online")
        }
        refreshDashboard()
    }
    func setChatterLevel(_ level: ChatterLevel) {
        chatterLevel = level
        preferences.set(level.rawValue, forKey: "chatterLevel")
        var rng = SystemRandomNumberGenerator()
        chatter.schedule(from: ProcessInfo.processInfo.systemUptime, level: level, using: &rng)
        refreshDashboard()
    }
}
