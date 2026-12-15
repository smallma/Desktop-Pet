import AppKit

enum PetTouch { case head, body, pickup, putDown }
enum PetAction: Equatable {
    case blink, groom, lookLeft, lookRight, lookAround, hop, stretch, think, roam, dash, zoomies, sleep, wake
}

struct PetBehavior {
    private(set) var touches = 0
    private(set) var lastTouch: TimeInterval = -.infinity
    private(set) var nextAction: TimeInterval = 0
    private(set) var sleeping = false
    private var lastNear: Int?
    private var lastLook: TimeInterval = -.infinity
    private var lastAction: PetAction?
    var roaming = true

    private(set) var combo = 0
    static let comboGap = 0.8, comboGoal = 10

    mutating func touch(_ touch: PetTouch, at now: TimeInterval) {
        if touch == .head || touch == .body {
            touches = now - lastTouch < 60 ? min(touches + 1, 6) : 1
            combo = now - lastTouch <= Self.comboGap ? combo + 1 : 1
        } else { combo = 0 }
        lastTouch = now; nextAction = now + 4; sleeping = false
    }
    mutating func takeCombo() -> Bool {
        guard combo >= Self.comboGoal else { return false }
        combo = 0; return true
    }
    func recentlyPetted(_ now: TimeInterval) -> Bool { touches >= 2 && now - lastTouch < 60 }

    mutating func next(at now: TimeInterval, idle: TimeInterval, near: Int?, blocked: Bool,
                       choice: Int) -> PetAction? {
        guard now.isFinite, idle.isFinite, idle >= 0 else { return nil }
        guard !blocked else { nextAction = max(nextAction, now + 1.5); return nil }
        if sleeping {
            guard idle < 5 || near != nil else { return nil }
            sleeping = false; nextAction = now + 3; lastNear = near
            return .wake
        }
        if near == nil { lastNear = nil }
        if let near, near != lastNear, now - lastLook >= 3, now - lastTouch >= 2 {
            lastNear = near; lastLook = now; nextAction = max(nextAction, now + 2.5)
            return near < 0 ? .lookLeft : .lookRight
        }
        guard now >= nextAction else { return nil }
        nextAction = now + 2.5 + Double(abs(choice) % 31) / 10
        if idle >= 60 { sleeping = true; return .sleep }
        if near != nil && !(roaming && recentlyPetted(now)) { return nil }
        var action: PetAction
        switch abs(choice) % 100 {
        case 0..<30: action = .roam
        case 30..<40: action = .hop
        case 40..<50: action = .groom
        case 50..<62: action = .lookAround
        case 62..<68: action = .stretch
        case 68..<76: action = .dash
        case 76..<79: action = .zoomies
        case 79..<85: action = .think
        default: action = .blink
        }
        if !roaming, [.roam, .dash, .zoomies].contains(action) { action = .lookAround }
        if roaming, recentlyPetted(now), near != nil { action = .roam }
        if action == lastAction { action = action == .blink ? .hop : .blink }
        lastAction = action
        return action
    }
}

struct ConversationTurn: Equatable {
    let user: String
    let assistant: String
}
struct ConversationHistory {
    private(set) var turns: [ConversationTurn] = []
    mutating func remember(question: String, answer: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !answer.isEmpty else { return }
        turns.append(ConversationTurn(user: String(question.prefix(500)), assistant: String(answer.prefix(500))))
        if turns.count > 6 { turns.removeFirst(turns.count - 6) }
    }
}

@MainActor
extension PetApp {
    var speechBlocked: Bool {
        quiet || !sessionAvailable || character.isDragging || bubble?.isVisible == true ||
        dashboardInUse ||
        petMenuOpen || manualReplyActive || perimeterSprint != nil
    }
    var dashboardInUse: Bool { NSApp.isActive && work?.isKeyWindow == true }
    var interactionBlocked: Bool { speechBlocked || character.animationTimer != nil }
    func tickBehavior(now: TimeInterval, mouse: NSPoint, idle: TimeInterval) {
        let nearby = pet.frame.insetBy(dx: -75, dy: -55).contains(mouse)
        let side: Int? = nearby ? (mouse.x < pet.frame.midX ? -1 : 1) : nil
        behavior.roaming = roaming
        guard let action = behavior.next(at: now, idle: idle, near: side, blocked: interactionBlocked,
                                         choice: Int.random(in: 0..<1000)) else { return }
        poseReset?.invalidate()
        switch action {
        case .sleep: character.pose = .sleeping
        case .wake:
            character.pose = .idle
            character.play("wake", completion: settleAfterInteraction)
        case .blink: character.play("idle", completion: settleAfterInteraction)
        case .groom: character.play("affection", completion: settleAfterInteraction)
        case .lookLeft, .lookRight:
            character.play("turn", look: action == .lookLeft ? -0.7 : 0.7, completion: settleAfterInteraction)
        case .lookAround: character.play("turn", completion: settleAfterInteraction)
        case .hop: character.play("hop", completion: settleAfterInteraction)
        case .stretch: character.play("stretch", completion: settleAfterInteraction)
        case .think: character.play("think", completion: settleAfterInteraction)
        case .roam: wander(toward: behavior.recentlyPetted(now) ? mouse : nil)
        case .dash: wander(running: true)
        case .zoomies: zoomies()
        }
    }
    func wander(toward point: NSPoint? = nil, running: Bool = false) {
        guard let area = pet.screen?.visibleFrame else { return }
        let origin = pet.frame.origin
        var target: NSPoint
        if let point {
            target = NSPoint(x: point.x - pet.frame.width / 2, y: origin.y)
        } else {
            let distance = running ? Double.random(in: 200...380) : Double.random(in: 60...180)
            let rising = origin.y < area.midY
            let slope = Double.random(in: 0...1) < 0.45 ? Double.random(in: 0.35...0.7) * (rising ? 1 : -1) : 0
            let left = pet.frame.midX > area.midX ? Double.random(in: 0...1) < 0.7 : Double.random(in: 0...1) < 0.3
            let angle = atan(slope)
            target = NSPoint(x: origin.x + (left ? -1 : 1) * cos(angle) * distance, y: origin.y + sin(angle) * distance)
        }
        travel(to: target, running: running)
    }
    func travel(to point: NSPoint, running: Bool, then: (() -> Void)? = nil) {
        guard perimeterSprint == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let area = pet.screen?.visibleFrame else { return }
        let start = pet.frame.origin
        let target = boundedOrigin(point, size: pet.frame.size, in: area)
        let dx = target.x - start.x, dy = target.y - start.y, distance = hypot(dx, dy)
        guard distance > 12 else { then?(); return }
        character.play(running ? "run" : "walk", mirrored: abs(dx) < 1 ? character.facingLeft : dx < 0,
                       distance: distance, heading: dy / distance, onProgress: { [weak self] progress in
            self?.pet.setFrameOrigin(NSPoint(x: start.x + dx * progress, y: start.y + dy * progress))
        }, completion: then ?? settleAfterInteraction)
    }
    @objc func zoomies() {
        guard let area = pet.screen?.visibleFrame else { return }
        poseReset?.invalidate(); quiet = false; hideBubble()
        let first: CGFloat = pet.frame.midX > area.midX ? -1 : 1
        let y = pet.frame.minY
        travel(to: NSPoint(x: pet.frame.minX + first * 420, y: y), running: true) { [weak self] in
            guard let self else { return }
            self.travel(to: NSPoint(x: self.pet.frame.minX - first * 520, y: y), running: true) { [weak self] in
                self?.character.play("hop", completion: self?.settleAfterInteraction)
            }
        }
    }
    var settleAfterInteraction: () -> Void {
        { [weak self] in
            guard let self else { return }
            self.character.pose = self.quiet || self.behavior.sleeping ? .sleeping : .idle
        }
    }
    func handlePetTouch(_ touch: PetTouch) {
        if touch == .head || touch == .body, character.clipName == "alert" { return }
        let now = ProcessInfo.processInfo.systemUptime
        behavior.touch(touch, at: now)
        poseReset?.invalidate()
        if touch == .pickup {
            hideBubble()
            character.pose = .attention
            return
        }
        if behavior.takeCombo() {
            hideBubble()
            character.play("alert", completion: settleAfterInteraction)
            return
        }
        let message: String
        switch touch {
        case .head:
            message = ["嗯，這個位置可以。", "再摸兩下，我就要開心到轉圈了。", "今天的摸頭額度，先幫你加一點。"][(behavior.touches - 1) % 3]
        case .body:
            message = behavior.touches > 1 ? "有點癢，換摸頭試試。" : "那裡是肚子，輕一點。"
        case .putDown:
            message = "新位置已就緒。"
        case .pickup: return
        }
        character.play("affection", touch: touch, completion: settleAfterInteraction)
        guard !quiet, !manualReplyActive, now - lastTouchSpeech >= 4, bubble?.isVisible != true else { return }
        lastTouchSpeech = now
        showBubble(message, title: touch == .putDown ? "坐好了" : touch == .head ? "摸摸頭" : "摸摸肚子",
                   action: "聊一下", selector: #selector(showActivity), autoHide: 5)
    }
    func offerInvitation(_ message: String) {
        guard !speechBlocked else { return }
        stopWalking()
        setPose(.attention, duration: 2)
        showBubble(message, title: "剛才留意到的操作", action: "繼續聊", selector: #selector(showActivity), autoHide: 18)
        invitationMessage = message
        let now = ProcessInfo.processInfo.systemUptime
        lastCasualSpeech = now
        chatter.keepAway(from: now, by: 90)
    }
    @objc func dismissBubble() {
        invitationMessage = nil
        if manualReplyActive { cancelReply() }
        if displayedAlertPanel === bubble { finishCurrentAlert(); return }
        hideBubble()
    }
    @objc func cancelReply() {
        guard manualReplyActive else { return }
        brainState.pending?.cancel(); brainState.pending = nil
        modelTask?.cancel(); modelTask = nil
        manualReplyActive = false; partialReply = ""
        modelStatus = "已停止這次回覆"
        hideBubble()
        character?.pose = quiet ? .sleeping : .idle
        refreshDashboard()
    }
    @objc func clearConversation() {
        cancelReply()
        conversation = ConversationHistory()
        observationLog = []; partialReply = ""
        refreshDashboard()
    }
}
