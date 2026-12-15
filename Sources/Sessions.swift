import AppKit

struct SessionRow: Decodable {
    let agent: String
    let id: String
    let project: String?
    let title: String?
    let link: String?
    let state: String
    let reason: String?
    let cost: Double?
    let mtime: Double?

    static let order = ["needs", "maybe", "running", "idle"]
    var waiting: Bool { state == "needs" || state == "maybe" }
    var name: String { [title, project].compactMap { $0 }.first { !$0.isEmpty } ?? id }

    var url: URL? {
        guard let link else { return nil }
        if agent == "claude", link.range(of: #"^local_[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil {
            return URL(string: "claude://code/continue?session=\(link)")
        }
        if agent == "codex", link.range(of: #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#, options: .regularExpression) != nil {
            return URL(string: "codex://threads/\(link)")
        }
        return nil
    }

    static func shown(_ rows: [SessionRow], since: Double) -> [SessionRow] {
        rows.filter { $0.waiting || ($0.mtime ?? 0) >= since }
            .sorted { a, b in
                let x = order.firstIndex(of: a.state) ?? 9, y = order.firstIndex(of: b.state) ?? 9
                return x != y ? x < y : (a.mtime ?? 0) > (b.mtime ?? 0)
            }
    }

}

@MainActor
final class SessionWatch {
    var rows: [SessionRow] = []
    var busy = false
    var alerted = Set<String>()
    var badge: NSButton?
    var list: FloatingPanel?
    var pending: URL?
    var shape = ""
    var timer: Timer?
}

extension SessionRow {
    static let scanner = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/mods/session-status/hooks/scan.js")

    static func node() -> URL? {
        let fm = FileManager.default
        var found = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].filter { fm.isExecutableFile(atPath: $0) }
        let nvm = fm.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        let versions = (try? fm.contentsOfDirectory(atPath: nvm.path)) ?? []
        found += versions.sorted().reversed().map { nvm.appendingPathComponent("\($0)/bin/node").path }
            .filter { fm.isExecutableFile(atPath: $0) }
        return found.first.map(URL.init(fileURLWithPath:))
    }

    static func scan() -> [SessionRow]? {
        guard let node = node() else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = node
        process.arguments = [scanner.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return try? JSONDecoder().decode([SessionRow].self, from: data)
    }
}

@MainActor
extension PetApp {
    func startSessions() {
        guard FileManager.default.fileExists(atPath: SessionRow.scanner.path) else { return }
        let badge = NSButton(title: "", target: self, action: #selector(toggleSessionList))
        badge.bezelStyle = .inline
        badge.font = .systemFont(ofSize: 11, weight: .semibold)
        badge.setAccessibilityLabel("Sessions 清單")
        pet.contentView?.addSubview(badge)
        sessionWatch.badge = badge
        let previous = character.onVisualBoundsChange
        character.onVisualBoundsChange = { [weak self] in
            previous?()
            self?.placeSessionViews()
        }
        sessionWatch.timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSessions() }
        }
        refreshSessions()
    }

    func refreshSessions() {
        guard sessionAvailable, !sessionWatch.busy else { return }
        sessionWatch.busy = true
        Task.detached {
            let rows = SessionRow.scan()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.sessionWatch.busy = false
                guard let rows else { return }
                self.sessionWatch.rows = rows
                self.renderSessions()
                self.announceWaiting(rows.filter { $0.state == "needs" })
            }
        }
    }

    private var sessionsSince: Double { Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000 }

    func renderSessions() {
        guard let badge = sessionWatch.badge else { return }
        let rows = sessionWatch.rows
        let waiting = rows.filter(\.waiting).count
        let running = rows.filter { $0.state == "running" }.count
        let text = waiting > 0 ? "● \(waiting) 個 session 等你" : running > 0 ? "● \(running) 個執行中" : "Sessions"
        let color: NSColor = waiting > 0 ? NSColor(red: 0.91, green: 0.47, blue: 0.55, alpha: 1)
            : running > 0 ? NSColor(red: 0.44, green: 0.81, blue: 0.59, alpha: 1) : .secondaryLabelColor
        badge.attributedTitle = NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: badge.font!])
        badge.sizeToFit()
        badge.frame.size.width += 12
        placeSessionViews()
        let shape = rows.map { "\($0.id)\($0.state)\($0.reason ?? "")" }.joined()
        if sessionWatch.list?.isVisible == true, shape != sessionWatch.shape { showSessionList() }
        sessionWatch.shape = shape
    }

    func placeSessionViews() {
        guard let badge = sessionWatch.badge, let content = pet.contentView else { return }
        let head = character.visibleSpriteBounds.offsetBy(dx: character.frame.minX, dy: character.frame.minY)
        let y = min(head.maxY + 2, content.bounds.height - badge.frame.height)
        badge.setFrameOrigin(NSPoint(x: max(0, min(head.midX - badge.frame.width / 2, content.bounds.width - badge.frame.width)), y: y))
        if let list = sessionWatch.list, list.isVisible, let area = pet.screen?.visibleFrame {
            let anchor = pet.convertToScreen(badge.convert(badge.bounds, to: nil))
            let size = list.frame.size
            var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + 4)
            if origin.y + size.height > area.maxY { origin.y = anchor.minY - size.height - 4 }
            list.setFrameOrigin(boundedOrigin(origin, size: size, in: area))
        }
    }

    @objc func toggleSessionList() {
        if sessionWatch.list?.isVisible == true { sessionWatch.list?.orderOut(nil); return }
        hideBubble()
        showSessionList()
        refreshSessions()
    }

    func showSessionList() {
        let rows = SessionRow.shown(sessionWatch.rows, since: sessionsSince).prefix(12)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        let header = NSTextField(labelWithString: rows.isEmpty ? "今天沒有 session" : "Sessions · 點一列跳過去")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .secondaryLabelColor
        stack.addArrangedSubview(header)
        let looks: [String: NSColor] = [
            "needs": NSColor(red: 0.91, green: 0.47, blue: 0.55, alpha: 1),
            "maybe": NSColor(red: 0.91, green: 0.66, blue: 0.36, alpha: 1),
            "running": NSColor(red: 0.44, green: 0.81, blue: 0.59, alpha: 1)]
        for row in rows {
            let line = NSMutableAttributedString()
            let font = NSFont.systemFont(ofSize: 12)
            line.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: looks[row.state] ?? NSColor.tertiaryLabelColor, .font: font]))
            line.append(NSAttributedString(string: row.agent == "codex" ? "Codex  " : "Claude ", attributes: [
                .foregroundColor: row.agent == "codex" ? NSColor(red: 0.37, green: 0.66, blue: 0.83, alpha: 1) : NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)]))
            line.append(NSAttributedString(string: String(row.name.prefix(28)), attributes: [.foregroundColor: NSColor.labelColor, .font: font]))
            if let reason = row.reason, !reason.isEmpty, row.state != "idle" {
                line.append(NSAttributedString(string: "  " + String(reason.prefix(24)), attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 11)]))
            }
            let button = NSButton(title: "", target: self, action: #selector(openSessionRow(_:)))
            button.isBordered = false
            button.alignment = .left
            button.attributedTitle = line
            button.toolTip = row.url == nil ? "這個 session 沒有可開的連結" : "在 \(row.agent == "codex" ? "Codex" : "Claude") 打開"
            button.isEnabled = row.url != nil
            button.identifier = NSUserInterfaceItemIdentifier(row.url?.absoluteString ?? "")
            stack.addArrangedSubview(button)
        }
        let box = NSVisualEffectView()
        box.material = .popover
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.masksToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                                     stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                                     stack.topAnchor.constraint(equalTo: box.topAnchor),
                                     stack.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        let size = stack.fittingSize
        let panel = sessionWatch.list ?? floating(size: size)
        panel.hasShadow = true
        panel.contentView = box
        panel.setContentSize(NSSize(width: max(220, size.width), height: size.height))
        sessionWatch.list = panel
        panel.orderFrontRegardless()
        placeSessionViews()
    }

    @objc func openSessionRow(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw),
              ["claude", "codex"].contains(url.scheme ?? "") else { return }
        NSWorkspace.shared.open(url)
        sessionWatch.list?.orderOut(nil)
    }

    @objc func openPendingSession() {
        hideBubble()
        if let url = sessionWatch.pending { NSWorkspace.shared.open(url) }
    }

    func announceWaiting(_ waiting: [SessionRow]) {
        let fresh = waiting.filter { !sessionWatch.alerted.contains($0.id) }
        sessionWatch.alerted = Set(waiting.map(\.id))
        guard let first = fresh.first else { return }
        sessionWatch.pending = first.url
        let more = fresh.count > 1 ? "（還有 \(fresh.count - 1) 個）" : ""
        showBubble("\(first.name) 在等你：\(first.reason ?? "需要你處理")\(more)",
                   title: "Session 等你", action: first.url == nil ? "看清單" : "去看看",
                   selector: first.url == nil ? #selector(toggleSessionList) : #selector(openPendingSession),
                   autoHide: 20, tone: .notice)
    }
}
