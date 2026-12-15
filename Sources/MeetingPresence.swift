import AppKit
import ApplicationServices

struct MeetingWindowEvidence: Equatable {
    let bundle: String
    let title: String
    let controls: [String]
    let sampledAt: Date
    static func normalized(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    static func controlKind(_ text: String) -> String? {
        let value = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let exit = ["leave", "leave meeting", "leave call", "hang up", "end call", "離開", "離開會議", "離開通話", "掛斷", "結束通話", "退出會議"]
        if exit.contains(where: { value == $0 || value.hasPrefix($0 + " (") || value.hasPrefix($0 + "（") }) { return "leave" }
        if value.range(of: "(?i)^(mute|unmute|microphone|turn (on|off) (the )?microphone|麥克風|靜音|取消靜音|開啟麥克風|關閉麥克風)(?:$|[ ,，:：（(])", options: .regularExpression) != nil { return "mic" }
        if value.range(of: "(?i)^(camera|video|start video|stop video|turn (on|off) (the )?camera|相機|攝影機|開啟攝影機|關閉攝影機|開啟相機|關閉相機)(?:$|[ ,，:：（(])", options: .regularExpression) != nil { return "camera" }
        return nil
    }
    var isInCall: Bool {
        let knownApp = Sentinel.meetingApps.contains(bundle) || WorkObserver.browsers.contains(bundle)
        let kinds = Set(controls.compactMap(Self.controlKind))
        return knownApp && kinds.contains("leave") && (kinds.contains("mic") || kinds.contains("camera"))
    }
    func matches(_ event: ScheduledItem, now: Date) -> Bool {
        guard isInCall, sampledAt <= now, now.timeIntervalSince(sampledAt) <= 15,
              event.source != "由你確認", now >= event.due.addingTimeInterval(-900),
              now < (event.end ?? event.due.addingTimeInterval(3600)) else { return false }
        let name = Self.normalized(event.title), window = Self.normalized(title)
        let generic = ["meeting", "call", "teams", "microsoftteams", "zoom", "會議", "通話"]
        guard name.count >= 2, !generic.contains(name) else { return false }
        return window.contains(name)
    }
}

struct MeetingAttendance {
    private(set) var joined: [String: Date] = [:]
    static func key(_ item: ScheduledItem) -> String { item.id + ":" + String(item.due.timeIntervalSince1970) }
    func hasJoined(_ item: ScheduledItem, now: Date) -> Bool { (joined[Self.key(item)] ?? .distantPast) > now }
    mutating func observe(_ windows: [MeetingWindowEvidence], items: [ScheduledItem], now: Date) {
        let current = Set(items.map(Self.key))
        joined = joined.filter { $0.value > now && current.contains($0.key) }
        for event in items where windows.contains(where: { $0.matches(event, now: now) }) {
            joined[Self.key(event)] = event.end ?? event.due.addingTimeInterval(3600)
        }
    }
}

enum MeetingPresenceReader {
    struct App: Sendable { let pid: pid_t; let bundle: String }
    static func read(_ apps: [App], now: Date) -> [MeetingWindowEvidence] {
        guard AXIsProcessTrusted() else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.8
        var result: [MeetingWindowEvidence] = []
        for item in apps {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            let app = AXUIElementCreateApplication(item.pid)
            AXUIElementSetMessagingTimeout(app, 0.04)
            let windows = WorkObserver.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
            for window in windows.prefix(4) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                let title = WorkObserver.value(window, kAXTitleAttribute) as? String ?? ""
                let controls = callControls(window, deadline: deadline)
                let evidence = MeetingWindowEvidence(bundle: item.bundle, title: title, controls: controls, sampledAt: now)
                if evidence.isInCall { result.append(evidence) }
            }
        }
        return result
    }
    static func callControls(_ window: AXUIElement, deadline: TimeInterval) -> [String] {
        var queue = [window], controls: [String] = [], visited = 0
        while !queue.isEmpty, visited < 500, ProcessInfo.processInfo.systemUptime < deadline {
            let node = queue.removeFirst(); visited += 1
            if WorkObserver.secure(node) { continue }
            let role = WorkObserver.value(node, kAXRoleAttribute) as? String ?? ""
            if [kAXButtonRole, kAXMenuButtonRole, kAXCheckBoxRole].contains(role),
               (WorkObserver.value(node, kAXEnabledAttribute) as? Bool) != false {
                for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                    if let label = WorkObserver.value(node, attribute) as? String,
                       MeetingWindowEvidence.controlKind(label) != nil { controls.append(label) }
                }
            }
            let children = WorkObserver.value(node, kAXVisibleChildrenAttribute) ?? WorkObserver.value(node, kAXChildrenAttribute)
            if let children = children as? [AXUIElement] { queue.append(contentsOf: children.prefix(60)) }
        }
        return controls
    }
}

@MainActor
extension PetApp {
    func sampleMeetingPresence(now: Date) {
        guard observing, sessionAvailable, axReadable, meetingPresenceTask == nil,
              now.timeIntervalSince(lastMeetingPresenceSample) >= 5 else { return }
        lastMeetingPresenceSample = now
        guard calendar.events.contains(where: {
            now >= $0.due.addingTimeInterval(-900) && now < ($0.end ?? $0.due.addingTimeInterval(3600))
        }) else { return }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> MeetingPresenceReader.App? in
            guard let bundle = app.bundleIdentifier, Sentinel.meetingApps.contains(bundle) else { return nil }
            return .init(pid: app.processIdentifier, bundle: bundle)
        }
        guard !apps.isEmpty else { return }
        meetingPresenceTask = Task { [weak self] in
            let windows = await Task.detached(priority: .utility) { MeetingPresenceReader.read(apps, now: now) }.value
            guard let self else { return }
            self.meetingPresenceTask = nil
            guard self.observing, self.sessionAvailable, self.axReadable else { return }
            self.acceptMeetingPresence(windows, now: Date())
            self.queueDueReminders(now: Date())
            self.deliverJarvis(idle: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!))
        }
    }
    func acceptMeetingPresence(_ windows: [MeetingWindowEvidence], now: Date) {
        let before = meetingAttendance.joined
        meetingAttendance.observe(windows, items: calendar.events, now: now)
        guard before != meetingAttendance.joined else { return }
        arbiter.filterPending { scheduledAlertIsCurrent($0, now: now) ? $0 : nil }
        jarvis.interruptedAlerts.removeAll { !scheduledAlertIsCurrent($0.alert, now: now) }
        if let alert = jarvis.current, !scheduledAlertIsCurrent(alert, now: now) {
            if displayedAlertPanel === bubble {
                let panel = bubble
                finishCurrentAlert()
                panel?.orderOut(nil)
            }
            else { jarvis.current = nil }
        }
        let newlyJoined = meetingAttendance.joined.keys.filter { before[$0] == nil }.count
        if newlyJoined > 0 { appendObservation("會議狀態 · 已核對離開及麥克風／攝影機控制項與行事曆標題，撤回 \(newlyJoined) 場已入會的參加提醒。") }
    }
}
