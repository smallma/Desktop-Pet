import AppKit
import QuartzCore

@MainActor
extension PetApp {
    func showSlashes(around point: NSPoint, count: Int, face: Double = 1) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let blade = landed(point)
        if showPixelFX("slash", at: blade, face: face, count: min(4, max(2, count / 5)), scale: 3.2) { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(blade) }) ?? pet.screen ?? NSScreen.main else { return }
        let area = screen.frame
        let panel = floating(size: area.size); panel.ignoresMouseEvents = true
        panel.setFrameOrigin(area.origin)
        let view = NSView(frame: NSRect(origin: .zero, size: area.size)); view.wantsLayer = true
        panel.contentView = view; panel.order(.above, relativeTo: pet.windowNumber)
        let root = view.layer!, now = CACurrentMediaTime()
        let origin = CGPoint(x: blade.x - area.minX, y: blade.y - area.minY), dir = CGFloat(face < 0 ? -1 : 1)
        let glow = Self.bladeGlow, core = Self.bladeCore
        let red = NSColor(red: 1, green: 0.12, blue: 0.3, alpha: 1), cyan = NSColor(red: 0, green: 0.9, blue: 1, alpha: 1)
        func keys(_ l: CALayer, _ path: String, _ values: [Any], _ times: [Double], from t0: Double, total: Double,
                  timing: CAMediaTimingFunction? = nil) {
            let a = CAKeyframeAnimation(keyPath: path); a.values = values
            a.keyTimes = times.map { NSNumber(value: $0 / total) }; a.duration = total
            if let timing { a.timingFunctions = Array(repeating: timing, count: max(1, values.count - 1)) }
            a.beginTime = now + t0; a.fillMode = .both; a.isRemovedOnCompletion = false; l.add(a, forKey: path)
        }
        func crescent(_ radius: CGFloat, thick: CGFloat, span: CGFloat) -> CGPath {
            let p = CGMutablePath()
            p.addArc(center: .zero, radius: radius, startAngle: -span / 2, endAngle: span / 2, clockwise: false)
            p.addArc(center: CGPoint(x: -thick, y: 0), radius: radius, startAngle: span / 2, endAngle: -span / 2, clockwise: true)
            p.closeSubpath(); return p
        }
        func anaglyph(_ path: CGPath, split: CGFloat, in parent: CALayer) {
            for (color, dx, alpha) in [(red, -split, 0.75), (cyan, split, 0.75)] as [(NSColor, CGFloat, CGFloat)] {
                let s = CAShapeLayer(); s.path = path; s.fillColor = color.withAlphaComponent(alpha).cgColor
                s.position = CGPoint(x: dx, y: 0); parent.addSublayer(s)
            }
            let halo = CAShapeLayer(); halo.path = path; halo.fillColor = nil
            halo.strokeColor = glow.withAlphaComponent(0.45).cgColor; halo.lineWidth = 7; halo.lineJoin = .round
            let body = CAShapeLayer(); body.path = path; body.fillColor = core.cgColor
            body.strokeColor = glow.cgColor; body.lineWidth = 1.2
            parent.addSublayer(halo); parent.addSublayer(body)
        }

        let cuts = max(6, count / 2)
        for k in 0..<cuts {
            let p = CGMutablePath(), c = CGPoint(x: origin.x + dir * CGFloat.random(in: 0...150), y: origin.y + CGFloat.random(in: -70...90))
            if k % 3 == 2 {
                let a = CGFloat.random(in: 0..<CGFloat.pi), l = CGFloat.random(in: 200...340)
                p.move(to: CGPoint(x: c.x - cos(a) * l / 2, y: c.y - sin(a) * l / 2)); p.addLine(to: CGPoint(x: c.x + cos(a) * l / 2, y: c.y + sin(a) * l / 2))
            } else {
                let a0 = CGFloat.random(in: 0..<2 * .pi)
                p.addArc(center: c, radius: CGFloat.random(in: 60...150), startAngle: a0, endAngle: a0 + CGFloat.random(in: 1.2...2.2), clockwise: Bool.random())
            }
            for (width, color) in [(4.0, glow.withAlphaComponent(0.5)), (1.4, core)] as [(CGFloat, NSColor)] {
                let s = CAShapeLayer(); s.path = p; s.fillColor = nil; s.strokeColor = color.cgColor; s.lineWidth = width; s.lineCap = .round
                s.strokeEnd = 0; root.addSublayer(s)
                let t0 = Double(k) * 0.025
                keys(s, "strokeEnd", [0, 1], [0, 0.04], from: t0, total: 0.26)
                keys(s, "strokeStart", [0, 0, 1], [0, 0.05, 0.26], from: t0, total: 0.26)
            }
        }

        let waves = max(10, count + 6), launch = 0.12
        for k in 0..<waves {
            let t0 = launch + Double(k) * 0.04, life = Double.random(in: 0.42...0.6)
            let wave = CALayer(); wave.position = CGPoint(x: origin.x + dir * 30, y: origin.y); wave.opacity = 0
            anaglyph(crescent(60, thick: 13, span: 2.3), split: 3.5, in: wave)
            root.addSublayer(wave)
            let a = CGFloat.random(in: -0.9...0.9) + (dir > 0 ? 0 : .pi)
            let reach = max(area.width, area.height) * CGFloat.random(in: 0.35...0.75)
            let end = CGPoint(x: wave.position.x + cos(a) * reach, y: wave.position.y + sin(a) * reach * 0.8)
            let accelerate = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.9, 0.6)
            keys(wave, "position", [NSValue(point: wave.position), NSValue(point: end)], [0, life], from: t0, total: life, timing: accelerate)
            let spin = a + CGFloat.random(in: -0.5...0.5)
            keys(wave, "transform", [CATransform3DRotate(CATransform3DMakeScale(0.25, 0.25, 1), spin, 0, 0, 1),
                                     CATransform3DRotate(CATransform3DMakeScale(7, 7, 1), spin + CGFloat.random(in: -0.4...0.4), 0, 0, 1)]
                                    .map { NSValue(caTransform3D: $0) }, [0, life], from: t0, total: life, timing: accelerate)
            keys(wave, "opacity", [0, 1, 1, 0], [0, 0.03, life * 0.7, life], from: t0, total: life)
        }

        let hit = launch + Double(waves) * 0.04 + 0.3
        let jolt: [Double] = (0..<8).map { (i: Int) -> Double in
            guard i > 0, i < 7 else { return 0 }
            let side: Double = i % 2 == 0 ? 1 : -1
            return side * 16 * (1 - Double(i) / 8)
        }
        keys(root, "transform.translation.x", jolt, (0..<8).map { Double($0) * 0.04 }, from: hit, total: 0.28)
        DispatchQueue.main.asyncAfter(deadline: .now() + hit + 0.7) { panel.close() }
    }
}
