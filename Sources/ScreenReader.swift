import AppKit
import ScreenCaptureKit
import Vision

enum ScreenReader {
    static let skipped: Set<String> = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords", "com.apple.systempreferences", "com.apple.loginwindow",
        "com.apple.SecurityAgent"]
    static var granted: Bool { CGPreflightScreenCaptureAccess() }

    struct Target: Equatable {
        let pid: pid_t, windowID: CGWindowID
        let appTop: Bool
    }
    static func pick(_ windows: [[String: Any]], cursor: CGPoint, screen: CGRect, own: pid_t) -> Target? {
        let normal = windows.compactMap { w -> (pid: pid_t, id: CGWindowID, frame: CGRect)? in
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let raw = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw), frame.width >= 200, frame.height >= 100 else { return nil }
            return (pid, id, frame)
        }
        guard let hit = normal.first(where: { $0.frame.contains(cursor) })
                ?? normal.first(where: { $0.frame.intersects(screen) && screen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) })
        else { return nil }
        return Target(pid: hit.pid, windowID: hit.id, appTop: normal.first { $0.pid == hit.pid }?.id == hit.id)
    }
    static func target() -> Target? {
        let mouse = NSEvent.mouseLocation
        guard let main = NSScreen.screens.first, let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return nil }
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height) }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return pick(list, cursor: CGPoint(x: mouse.x, y: main.frame.maxY - mouse.y), screen: flip(screen.frame),
                    own: ProcessInfo.processInfo.processIdentifier)
    }

    static func read(_ target: Target, id: String, name: String) async -> WorkSnapshot? {
        guard granted, !skipped.contains(id) else { return nil }
        guard #available(macOS 14.0, *) else { return nil }
        let windowID = target.windowID
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == windowID }),
              window.frame.width >= 200, window.frame.height >= 100 else { return nil }
        let config = SCStreamConfiguration()
        let scale = min(2, 2400 / window.frame.width)
        config.width = Int(window.frame.width * scale); config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                                     configuration: config) else { return nil }
        let text = recognize(image)
        guard !text.isEmpty else { return nil }
        return WorkSnapshot(app: name, window: window.title ?? "無視窗標題", text: String(text.prefix(5000)))
    }

    static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func requestAccess() {
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
}

extension Sentinel {
    static let problemPattern = try! NSRegularExpression(pattern:
        #"(?i)(\b(error|fatal|exception|traceback|panic)\b\s*[:\]!]|\bBUILD FAILED\b|\bFAILED\b|npm ERR!|segmentation fault|command not found|permission denied|uncaught \w+|(錯誤|失敗|異常)\s*[:：])"#)

    static let liveOutputApps: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "io.alacritty", "com.github.wez.wezterm",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode", "com.sublimetext.4"]
    static func watchesErrors(bundle: String) -> Bool { liveOutputApps.contains(bundle) || bundle.hasPrefix("com.jetbrains.") }
    static func matches(_ line: Substring) -> Bool {
        problemPattern.firstMatch(in: String(line), range: NSRange(line.startIndex..., in: line)) != nil
    }
    static func problem(in text: String) -> (line: String, context: String)? {
        let lines = text.split(separator: "\n")
        guard let i = lines.lastIndex(where: matches) else { return nil }
        let context = lines[max(0, i - 4)...min(lines.count - 1, i + 3)].map { redact(String($0)) }.joined(separator: "\n")
        return (String(redact(lines[i].trimmingCharacters(in: .whitespaces)).prefix(70)), String(context.prefix(900)))
    }
    static func screenProblem(line: String, app: String, bundle: String, fix: String?) -> JarvisAlert {
        JarvisAlert(kind: "screen-problem", key: "screen-problem-\(bundle)-\(line)", level: .orange,
                    title: fix == nil ? "畫面上有錯誤" : "畫面上有錯誤 · 建議改法",
                    message: "\(app) 出現「\(line)」。" + (fix ?? "先看一下再繼續？"),
                    evidence: "\(app) 前景視窗的辨識文字含錯誤訊息；改法是建議，未替你執行")
    }
    static func commandTypo(_ line: String, commands: () -> [String] = installedCommands) -> String? {
        let match = [#"command not found:\s*(\S+)"#, #"(\S+):\s*command not found"#].lazy.compactMap {
            try! NSRegularExpression(pattern: $0).firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
        }.first
        guard let match, let r = Range(match.range(at: 1), in: line) else { return nil }
        let typed = String(line[r]).trimmingCharacters(in: CharacterSet(charactersIn: "'\"`:"))
        guard typed.count >= 3 else { return nil }
        let rank = { (c: String) in (distance(typed, c), c.first == typed.first ? 0 : 1, c.count, c) }
        let best = commands().filter { (1...2).contains(distance(typed, $0)) }.min { rank($0) < rank($1) }.map { ($0, 0) }
        return best.map { "是不是要打 `\($0.0)`？（把 \(typed) 改成 \($0.0) 再跑一次）" }
    }
    static func installedCommands() -> [String] {
        let dirs = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/local/bin", "/opt/homebrew/bin"]
        let builtins = ["cd", "echo", "export", "source", "alias", "history", "which", "type", "exit"]
        return Array(Set(dirs.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] } + builtins))
    }
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 2 else { return 3 }
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var d = (0...a.count).map { i in (0...b.count).map { j in i == 0 ? j : j == 0 ? i : 0 } }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }

}
