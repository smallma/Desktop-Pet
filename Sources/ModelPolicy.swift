import Foundation

actor LocalInferenceQueue {
    enum Priority: Int, Comparable, Sendable {
        case background, conversation, urgent, interactive
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }
    private struct Ticket {
        let id: UUID
        let priority: Priority
        let continuation: CheckedContinuation<Void, Error>
    }
    private var waiting: [Ticket] = []
    private var active: (id: UUID, priority: Priority)?
    private var cancelActive: (@Sendable () -> Void)?
    private var preempted = false

    func run<T: Sendable>(priority: Priority, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                if active == nil {
                    active = (id, priority); continuation.resume()
                } else {
                    waiting.append(Ticket(id: id, priority: priority, continuation: continuation))
                    if priority > active!.priority { preempted = true; cancelActive?() }
                }
            }
        } onCancel: { Task { await self.cancelWaiting(id) } }
        defer { release(id) }
        try Task.checkCancellation()
        guard !preempted else { throw CancellationError() }
        let work = Task { try await operation() }
        cancelActive = { work.cancel() }
        do {
            let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try Task.checkCancellation()
            guard !preempted else { throw CancellationError() }
            return result
        }
        catch { if work.isCancelled { throw CancellationError() }; throw error }
    }
    private func cancelWaiting(_ id: UUID) {
        if let i = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: i).continuation.resume(throwing: CancellationError())
        } else if active?.id == id { preempted = true; cancelActive?() }
    }
    private func release(_ id: UUID) {
        guard active?.id == id else { return }
        active = nil; cancelActive = nil; preempted = false
        guard let priority = waiting.map(\.priority).max(),
              let i = waiting.firstIndex(where: { $0.priority == priority }) else { return }
        let next = waiting.remove(at: i)
        active = (next.id, next.priority)
        next.continuation.resume()
    }
}

struct ScheduleCheck: Equatable {
    let start: Int, duration: Int, deadline: Int
    var finish: Int { start + duration }
    var late: Int { max(0, finish - deadline) }
    static func parse(_ text: String) -> ScheduleCheck? {
        guard text.contains("還沒開始") || text.contains("尚未開始") || text.contains("未開始"),
              !["明天", "明日", "昨天", "跨日", "隔天", "凌晨", "小時", "休息", "並行", "同時進行"].contains(where: text.contains) else { return nil }
        func matches(_ pattern: String) -> [[String]] {
            let r = try! NSRegularExpression(pattern: pattern)
            let s = text as NSString
            return r.matches(in: text, range: NSRange(location: 0, length: s.length)).map { m in
                (1..<m.numberOfRanges).map { s.substring(with: m.range(at: $0)) }
            }
        }
        let starts = matches("(?:現在|目前時間)[是為：: ]*(\\d{1,2}):(\\d{2})")
        let durations = matches("(?:需要|需|要)\\s*(\\d{1,3})\\s*分鐘")
        let deadlines = matches("(\\d{1,2}):(\\d{2})\\s*前(?:交付|完成|交|截止)")
        guard starts.count == 1, durations.count == 1, deadlines.count == 1 else { return nil }
        func minute(_ parts: [String]) -> Int? {
            guard let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
            return h * 60 + m
        }
        guard let start = minute(starts[0]), let deadline = minute(deadlines[0]), let duration = Int(durations[0][0]),
              duration > 0, deadline >= start, start + duration < 1440 else { return nil }
        return ScheduleCheck(start: start, duration: duration, deadline: deadline)
    }
    var reply: String {
        let end = String(format: "%02d:%02d", finish / 60, finish % 60)
        if late > 0 {
            return "照原定範圍來不及。剩 \(deadline - start) 分鐘、需要 \(duration) 分鐘，現在開始也要到 \(end)，晚 \(late) 分鐘。先與對方確認縮小範圍或延期，尚未確認前不能算準時。"
        }
        return "只按這段已知工時，\(end) 可完成，距期限剩 \(deadline - finish) 分鐘。這還沒計入額外修改或等待；先確認這些是否已包含在 \(duration) 分鐘內。"
    }
}

struct CompanionProfile: Codable, Equatable {
    var playful = true
    var reviewReplies = true
    var confirmedAt: Date? = nil
    static let key = "companionProfile"
    static func load(_ preferences: UserDefaults) -> Self {
        preferences.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    var evidence: String {
        "稱呼：夥伴；語言：正體中文。陪伴語氣：\(playful ? "多說幹話、荒謬比喻、角色自己的吐槽，要有變化，不必每句都提供協助" : "自然簡短")。工作：直接指出條件矛盾與下一步；\(reviewReplies ? "串聯眼前畫面與已同步的 Teams／信件，提醒可核對的舊約定、今日安排與回覆差異；已回覆不再催同一句，不確定安排保留待確認語氣" : "關閉額外的對話脈絡與今日事項提醒")。\(confirmedAt.map { "偏好確認於 " + ISO8601DateFormatter().string(from: $0) } ?? "這是預設值，尚未由使用者確認")"
    }
}

@MainActor extension PetApp {
    var companionProfile: CompanionProfile { CompanionProfile.load(preferences) }
    func setCompanionProfile(playful: Bool? = nil, reviewReplies: Bool? = nil) {
        var profile = companionProfile
        if let playful { profile.playful = playful }
        if let reviewReplies { profile.reviewReplies = reviewReplies }
        profile.confirmedAt = Date()
        preferences.set(try? JSONEncoder().encode(profile), forKey: CompanionProfile.key)
        localModel.preferenceContext = profile.evidence
        refreshDashboard()
    }
}
