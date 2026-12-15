import AppKit
import QuartzCore
import ScreenCaptureKit

@MainActor
extension PetApp {
    func wreck(screen: NSScreen, center: NSPoint, radius r: CGFloat, start now: CFTimeInterval, boom c: Double, restore: Double,
               scorched: Bool = true) {
        wreckPanel?.close()
        let area = screen.visibleFrame
        let panel = floating(size: area.size); panel.ignoresMouseEvents = true
        panel.setFrameOrigin(area.origin)
        let view = NSView(frame: NSRect(origin: .zero, size: area.size)); view.wantsLayer = true
        panel.contentView = view
        panel.order(.below, relativeTo: blastPanels.first?.windowNumber ?? pet.windowNumber)
        wreckPanel = panel
        let world = CALayer(); world.frame = view.bounds; view.layer!.addSublayer(world)
        let under = CALayer(), tiles = CALayer(), over = CALayer()
        for layer in [under, tiles, over] { layer.frame = world.bounds; world.addSublayer(layer) }
        let hub = CGPoint(x: center.x - area.minX, y: center.y - area.minY)
        func keys(_ layer: CALayer, _ path: String, _ values: [Any], _ times: [Double], total: Double) {
            let a = CAKeyframeAnimation(keyPath: path)
            a.values = values; a.keyTimes = times.map { NSNumber(value: $0 / total) }
            a.beginTime = now; a.duration = total; a.fillMode = .both; a.isRemovedOnCompletion = false
            layer.add(a, forKey: path)
        }
        let gone = restore + 0.7

        if scorched {
            let hole = CAShapeLayer(), ash = NSColor(red: 0.05, green: 0.035, blue: 0.03, alpha: 0.97)
            hole.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r), transform: nil)
            hole.fillColor = ash.cgColor
            hole.shadowColor = ash.cgColor; hole.shadowRadius = 28; hole.shadowOpacity = 1; hole.shadowOffset = .zero
            hole.shadowPath = hole.path
            hole.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r); hole.position = hub
            for _ in 0..<10 {
                let e = CALayer(), s = CGFloat.random(in: 8...26), a = CGFloat.random(in: 0..<2 * .pi), d = r * CGFloat.random(in: 0.1...0.85)
                e.bounds = CGRect(x: 0, y: 0, width: s, height: s); e.cornerRadius = s / 2
                e.position = CGPoint(x: r + cos(a) * d, y: r + sin(a) * d)
                e.backgroundColor = NSColor(red: 1, green: CGFloat.random(in: 0.25...0.5), blue: 0.08, alpha: 0.8).cgColor
                e.shadowColor = e.backgroundColor; e.shadowRadius = s; e.shadowOpacity = 1; e.shadowOffset = .zero
                e.shadowPath = CGPath(ellipseIn: e.bounds, transform: nil)
                hole.addSublayer(e)
                keys(e, "opacity", [0, 0, 1, 0.2, 0], [0, c, c + 0.1, c + 1.6, c + 3], total: gone)
            }
            let rim = CAShapeLayer()
            rim.path = CGPath(ellipseIn: CGRect(x: r * 0.06, y: r * 0.06, width: r * 1.88, height: r * 1.88), transform: nil)
            rim.fillColor = nil; rim.strokeColor = NSColor(red: 1, green: 0.45, blue: 0.12, alpha: 1).cgColor; rim.lineWidth = 6
            rim.shadowColor = rim.strokeColor; rim.shadowRadius = 14; rim.shadowOpacity = 1; rim.shadowOffset = .zero
            rim.shadowPath = rim.path?.copy(strokingWithWidth: 6, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
            hole.addSublayer(rim)
            keys(rim, "opacity", [0, 0, 1, 0], [0, c, c + 0.1, c + 2.2], total: gone)
            under.addSublayer(hole)
            keys(hole, "opacity", [0, 0, 1, 1, 0], [0, c, c + 0.02, restore, gone], total: gone)
        } else {
            let ground = CGPoint(x: hub.x, y: hub.y)
            let tan = NSColor(red: 0.8, green: 0.74, blue: 0.64, alpha: 1)
            let dust = CAEmitterLayer(); dust.emitterPosition = ground; dust.emitterShape = .line
            dust.emitterSize = CGSize(width: r * 0.5, height: 1); dust.birthRate = 0
            func billow(_ heading: CGFloat, spread: CGFloat, speed: CGFloat, rise: CGFloat, rate: Float) -> CAEmitterCell {
                let cell = CAEmitterCell(); cell.contents = Self.puff; cell.birthRate = rate
                cell.lifetime = 1.4; cell.lifetimeRange = 0.4; cell.velocity = speed; cell.velocityRange = speed * 0.45
                cell.emissionLongitude = heading; cell.emissionRange = spread; cell.yAcceleration = rise
                cell.scale = 1.1; cell.scaleRange = 0.5; cell.scaleSpeed = 1.5; cell.spinRange = 1
                cell.alphaSpeed = -0.65; cell.color = tan.withAlphaComponent(0.55).cgColor; return cell
            }
            let chips = CAEmitterCell(); chips.contents = Self.chip; chips.birthRate = 160; chips.lifetime = 1.1
            chips.velocity = r * 1.1; chips.velocityRange = r * 0.5; chips.emissionLongitude = .pi / 2; chips.emissionRange = 1.2
            chips.yAcceleration = -1100; chips.spinRange = 12; chips.scale = 0.9; chips.scaleRange = 0.6
            chips.color = NSColor(red: 0.35, green: 0.32, blue: 0.29, alpha: 1).cgColor; chips.alphaSpeed = -0.5
            dust.emitterCells = [billow(0, spread: 0.3, speed: r * 1.1, rise: 70, rate: 90), billow(.pi, spread: 0.3, speed: r * 1.1, rise: 70, rate: 90),
                                 billow(.pi / 2, spread: 0.7, speed: r * 0.7, rise: -260, rate: 70), chips]
            over.addSublayer(dust)
            DispatchQueue.main.asyncAfter(deadline: .now() + c) { dust.beginTime = CACurrentMediaTime(); dust.birthRate = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + c + 0.22) { dust.birthRate = 0 }
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -r * 0.9, y: -r * 0.13, width: r * 1.8, height: r * 0.26), transform: nil)
            ring.position = ground; ring.fillColor = nil; ring.lineWidth = 28; ring.strokeColor = tan.withAlphaComponent(0.6).cgColor
            over.addSublayer(ring)
            keys(ring, "opacity", [0, 0, 0.9, 0], [0, c, c + 0.04, c + 0.7], total: gone)
            keys(ring, "transform.scale", [0.1, 0.1, 1.35], [0, c, c + 0.7], total: gone)
            keys(ring, "lineWidth", [40, 40, 4], [0, c, c + 0.7], total: gone)
        }
        let cracks = CAShapeLayer(), path = CGMutablePath()
        for k in 0..<18 {
            let a = CGFloat(k) / 18 * 2 * .pi + CGFloat.random(in: -0.15...0.15)
            let from = r * (scorched ? 0.95 : 0.12)
            var p = CGPoint(x: hub.x + cos(a) * from, y: hub.y + sin(a) * from), heading = a
            path.move(to: p)
            for _ in 0..<Int.random(in: 4...7) {
                heading += CGFloat.random(in: -0.5...0.5)
                let step = r * CGFloat.random(in: 0.06...0.12)
                p = CGPoint(x: p.x + cos(heading) * step, y: p.y + sin(heading) * step)
                path.addLine(to: p)
            }
        }
        cracks.path = path; cracks.fillColor = nil; cracks.lineWidth = 2.2; cracks.lineJoin = .miter
        cracks.strokeColor = NSColor(white: 0.05, alpha: 0.9).cgColor
        cracks.strokeEnd = 0
        under.addSublayer(cracks)
        keys(cracks, "opacity", [0, 0, 1, 1, 0], [0, c, c + 0.02, restore, gone], total: gone)
        keys(cracks, "strokeEnd", [0, 0, 1], [0, c, c + 0.25], total: gone)

        let shakes = scorched ? 14 : 10, amp = scorched ? 22.0 : 28.0, settle = scorched ? 0.9 : 0.55
        let jolt: [Double] = (0..<shakes).map { i in i == 0 || i == shakes - 1 ? 0 : (i % 2 == 0 ? 1 : -1) * amp * (1 - Double(i) / Double(shakes)) }
        let shakeTimes = [0] + (0..<shakes).map { c + settle * Double($0) / Double(shakes - 1) }
        keys(world, "transform.translation.x", [0.0] + jolt, shakeTimes, total: gone)
        keys(world, "transform.translation.y", [0.0] + jolt.map { $0 * -0.6 }, shakeTimes, total: gone)
        for panel in blastPanels {
            guard let layer = panel.contentView?.layer?.sublayers?.first else { continue }
            keys(layer, "transform.translation.x", [0.0] + jolt, shakeTimes, total: gone)
            keys(layer, "transform.translation.y", [0.0] + jolt.map { $0 * -0.6 }, shakeTimes, total: gone)
        }

        guard #available(macOS 14.0, *), ScreenReader.granted else { return }
        Task { @MainActor [weak self, weak panel] in
            guard let image = await Self.snapshot(screen, area: area), let self, let panel, self.wreckPanel === panel,
                  CACurrentMediaTime() < now + c - 0.05 else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let base = CALayer(); base.frame = world.bounds; base.contents = image
            world.insertSublayer(base, at: 0)
            keys(base, "opacity", [1, 1, 0], [0, c + settle, c + settle + 0.05], total: gone)
            if !scorched {
                let haze = CAGradientLayer(); haze.type = .radial
                let soil = NSColor(red: 0.36, green: 0.33, blue: 0.29, alpha: 1)
                haze.colors = [soil.withAlphaComponent(0.96), soil.withAlphaComponent(0.92), soil.withAlphaComponent(0)].map(\.cgColor)
                haze.locations = [0, 0.86, 1]
                haze.startPoint = CGPoint(x: 0.5, y: 0.5); haze.endPoint = CGPoint(x: 1, y: 1)
                haze.bounds = CGRect(x: 0, y: 0, width: 2.12 * r, height: 2.12 * r); haze.position = hub
                under.insertSublayer(haze, at: 0)
                keys(haze, "opacity", [0, 0, 1, 1, 0], [0, c, c + 0.04, restore + 0.1, restore + 0.5], total: gone)
            }
            let size = max(44, r / 11), w = area.width, h = area.height
            var y = max(0, hub.y - r)
            while y < min(h, hub.y + r) {
                var x = max(0, hub.x - r)
                while x < min(w, hub.x + r) {
                    let rect = CGRect(x: x, y: y, width: min(size, w - x), height: min(size, h - y))
                    let dx = rect.midX - hub.x, dy = rect.midY - hub.y, d = hypot(dx, dy)
                    x += size
                    guard d < r else { continue }
                    let tile = CALayer(); tile.frame = rect; tile.contents = image
                    tile.contentsRect = CGRect(x: rect.minX / w, y: rect.minY / h, width: rect.width / w, height: rect.height / h)
                    tile.borderColor = NSColor(white: 0, alpha: 0.35).cgColor; tile.borderWidth = 0.5
                    tiles.addSublayer(tile)
                    let ux = d > 1 ? dx / d : 1, uy = d > 1 ? dy / d : 0, home = NSValue(point: CGPoint(x: rect.midX, y: rect.midY))
                    if scorched {
                        let push = (1.25 - d / r) * r * CGFloat.random(in: 0.5...1.1) + 60
                        let t0 = c + Double(d / r) * 0.08, t1 = t0 + Double.random(in: 0.7...1.1)
                        let to = CGPoint(x: rect.midX + ux * push, y: rect.midY + uy * push - CGFloat.random(in: 120...320))
                        keys(tile, "position", [home, home, NSValue(point: to)], [0, t0, t1], total: gone)
                        keys(tile, "transform.rotation.z", [0, 0, Double.random(in: -4...4)], [0, t0, t1], total: gone)
                        keys(tile, "transform.scale", [1, 1, Double.random(in: 0.3...0.7)], [0, t0, t1], total: gone)
                        keys(tile, "opacity", [1, 1, 1, 0], [0, t0, (t0 + t1) / 2, t1], total: gone)
                    } else {
                        let push = (1.15 - d / r) * r * CGFloat.random(in: 0.25...0.55) + 20
                        let apex = CGPoint(x: rect.midX + ux * push * 0.6, y: rect.midY + uy * push * 0.6 + CGFloat.random(in: 60...170))
                        let land = CGPoint(x: rect.midX + ux * push, y: rect.midY + uy * push - CGFloat.random(in: 10...60))
                        let t0 = c + Double(d / r) * 0.06, back = restore + Double(d / r) * 0.12
                        let times = [0, t0, t0 + 0.22, t0 + 0.55, back, back + 0.35]
                        keys(tile, "position", [home, home, NSValue(point: apex), NSValue(point: land), NSValue(point: land), home], times, total: gone)
                        let turn = Double.random(in: -1.1...1.1)
                        keys(tile, "transform.rotation.z", [0, 0, turn * 0.5, turn, turn, 0], times, total: gone)
                        keys(tile, "transform.scale", [1, 1, 1.06, 0.92, 0.92, 1], times, total: gone)
                        keys(tile, "opacity", [1, 1, 0], [0, restore + 0.5, gone], total: gone)
                    }
                }
                y += size
            }
            CATransaction.commit()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + gone) { [weak self, weak panel] in
            panel?.close()
            if let self, self.wreckPanel === panel { self.wreckPanel = nil }
        }
    }

    static let puff = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
        NSGradient(colors: [.white, NSColor(white: 1, alpha: 0.6), .clear])?.draw(in: NSBezierPath(ovalIn: rect), relativeCenterPosition: .zero)
        return true
    }.cgImage(forProposedRect: nil, context: nil, hints: nil)
    static let chip = NSImage(size: NSSize(width: 8, height: 6), flipped: false) { rect in
        NSColor.white.setFill(); NSBezierPath(rect: rect).fill(); return true
    }.cgImage(forProposedRect: nil, context: nil, hints: nil)

    @available(macOS 14.0, *)
    static func snapshot(_ screen: NSScreen, area: CGRect) async -> CGImage? {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let config = SCStreamConfiguration(), f = screen.frame
        config.sourceRect = CGRect(x: area.minX - f.minX, y: f.maxY - area.maxY, width: area.width, height: area.height)
        config.width = Int(area.width * screen.backingScaleFactor); config.height = Int(area.height * screen.backingScaleFactor)
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), configuration: config)
    }
}

@MainActor
extension PetApp {
    func quake(at feet: NSPoint, in secs: Double) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(feet) }) ?? NSScreen.main else { return }
        let r = (screen.frame.width * screen.frame.height / (6 * .pi)).squareRoot()
        wreck(screen: screen, center: feet, radius: r, start: CACurrentMediaTime(), boom: secs, restore: secs + 2, scorched: false)
    }
}
