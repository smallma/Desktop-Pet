import AppKit

/// Only bundled resources and synthetic inputs are used. No application delegate is started.
@MainActor
func shareChecks() throws {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }
    func check(_ result: Bool, _ label: String) throws {
        if !result { throw Failure(description: label) }
    }

    try check(ChatterBook.load() != nil, "Built-in prompts")
    ActivityPolicy.selfCheck()
    ReminderPolicy.selfCheck()
    try check(SkinPackages.bundledIDs() == ["cat"] && PetAtlas.defaultSkin == "cat", "Bundled skin")
    guard let atlas = PetAtlas() else { throw Failure(description: "Cannot decode cat atlas") }
    for name in PetAtlas.requiredClips {
        guard let clip = atlas.clips[name], !clip.frames.isEmpty, clip.duration > 0,
              clip.frames.allSatisfy({ atlas.frames[$0] != nil }) else {
            throw Failure(description: "Invalid motion: \(name)")
        }
    }

    // A display left of the origin. Transparent padding may extend past its edges.
    var bounds = PetDragBounds(area: NSRect(x: -1000, y: 20, width: 1000, height: 700))
    let drawing = NSRect(x: 20, y: 30, width: 100, height: 120)
    let lower = bounds.origin(NSPoint(x: -2000, y: -1000), drawing: drawing)
    let upper = bounds.origin(NSPoint(x: 500, y: 1000), drawing: drawing)
    try check(lower == NSPoint(x: -1016, y: -6) && upper == NSPoint(x: -124, y: 566), "Drag limits")
    bounds.pinEdges(origin: upper, drawing: drawing)
    let seated = NSRect(x: 30, y: 40, width: 80, height: 100)
    try check(bounds.origin(lower, drawing: seated) == NSPoint(x: -114, y: 576), "Pose change at edge")
    bounds.unpinEdges()
    try check(bounds.origin(lower, drawing: drawing) == lower, "Drag after release")

    let calendar = NewsPolicy.calendar
    let today = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
    let now = today.addingTimeInterval(3600)
    let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
    let expired = yesterday.addingTimeInterval(-1)
    try check(Inbox.isRecent(today, now: now) && Inbox.isRecent(yesterday, now: now), "Recent items")
    try check(!Inbox.isRecent(expired, now: now) && !Inbox.isRecent(now.addingTimeInterval(1), now: now),
              "Expired and future items")

    let request = InboxMessage(kind: "email", thread: "unit-1", sender: "source-0", subject: "請檢查",
                               text: "A", time: today, priority: "high", direction: "incoming")
    try check(Inbox.rules(request, bosses: []) == .high(Inbox.assignedCheckReason), "Review priority")
    var reply = request
    reply.direction = "outgoing"
    try check(Inbox.isOutgoing(reply) && Inbox.assignedCheck(in: reply) == nil, "Outgoing direction")
    var incoming = request
    incoming.priority = "self"
    try check(!Inbox.isOutgoing(incoming), "Incoming direction overrides legacy priority")

    let suite = "test.receipts." + UUID().uuidString
    guard let preferences = UserDefaults(suiteName: suite) else { throw Failure(description: "Test preferences") }
    defer { preferences.removePersistentDomain(forName: suite) }
    try LocalSetup.apply(Data(#"{"enable":["news","notes"],"disable":["observe"]}"#.utf8), to: preferences)
    try check(preferences.bool(forKey: "brainEnabled") && !preferences.bool(forKey: "observing")
              && preferences.stringArray(forKey: "chatterModes")?.contains("news") == true, "Local settings")
    do {
        try LocalSetup.apply(Data(#"{"enable":["observe"],"disable":["observe"]}"#.utf8), to: preferences)
        throw Failure(description: "Contradictory settings")
    } catch LocalSetup.SetupError.invalidOptions {}
    let receipts = BubbleDismissals(preferences: preferences)
    receipts.record(BubbleDismissals.source(request))
    let restored = BubbleDismissals(preferences: preferences)
    let other = InboxMessage(kind: "email", thread: request.thread, sender: request.sender,
                             subject: request.subject, text: "B", time: today, direction: "incoming")
    try check(restored.hasRead(request) && !restored.hasRead(other), "Per-item read receipt")
    try check(Inbox.pending([[request]], now: now).map(\.id) == [request.id], "Read is independent of done")
    var done = request
    done.doneAt = now
    try check(Inbox.pending([[done]], now: now).isEmpty, "Explicit completion")
    print("PASS: cat atlas, drag bounds, notification dates, message direction, priority and receipts")
}
