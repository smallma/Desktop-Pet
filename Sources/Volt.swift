import AppKit
import QuartzCore

@MainActor
extension PetApp {
    func showVolt(near body: NSPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(body) }) ?? NSScreen.main else { return }
        let size = NSSize(width: 640, height: 760), floor = CGPoint(x: 320, y: 150)
        let dir: CGFloat = body.x > screen.frame.midX ? -1 : 1
        let wanted = NSPoint(x: body.x + dir * 250 - floor.x, y: body.y - 90 - floor.y)
        let origin = NSPoint(x: min(max(wanted.x, screen.frame.minX), screen.frame.maxX - size.width),
                             y: min(max(wanted.y, screen.frame.minY), screen.frame.maxY - size.height))
        let panel = floating(size: size); panel.ignoresMouseEvents = true
        panel.setFrameOrigin(origin)
        let view = NSView(frame: NSRect(origin: .zero, size: size)); view.wantsLayer = true
        panel.contentView = view; panel.order(.above, relativeTo: pet.windowNumber)
        let root = view.layer!, now = CACurrentMediaTime()
        let ground = CGPoint(x: floor.x + wanted.x - origin.x, y: floor.y + wanted.y - origin.y)
        let cage = CGPoint(x: ground.x, y: ground.y + 95), pod = CGPoint(x: ground.x, y: min(size.height - 70, ground.y + 520))
        let pour = 0.5, release = 2.3, end = 2.75
        if let fx = PixelFX.load("lightning") {
            root.addSublayer(fx.layer(at: ground, scale: 2.2, start: now + 0.044, seconds: 1.8))
        }
        let core = NSColor(red: 0.96, green: 0.98, blue: 1, alpha: 1), haze = NSColor(red: 0.62, green: 0.84, blue: 1, alpha: 1)
        let gold = NSColor(red: 1, green: 0.74, blue: 0.3, alpha: 1)

        func timeline(_ l: CALayer, _ path: String, _ values: [Any], _ times: [Double]) {
            let a = CAKeyframeAnimation(keyPath: path); a.values = values
            a.keyTimes = times.map { NSNumber(value: $0 / end) }; a.duration = end
            a.beginTime = now; a.fillMode = .both; a.isRemovedOnCompletion = false; l.add(a, forKey: path)
        }
        func flicker(_ l: CAShapeLayer, _ paths: [CGPath], every: Double) {
            l.path = paths[0]
            let a = CAKeyframeAnimation(keyPath: "path"); a.values = paths; a.calculationMode = .discrete
            a.duration = every * Double(paths.count); a.repeatCount = .infinity; a.beginTime = now
            l.add(a, forKey: "flicker")
        }
        func wire(_ width: CGFloat, glow: NSColor = haze) -> [CAShapeLayer] {
            [(width * 4, glow.withAlphaComponent(0.28)), (width, core)].map { w, c in
                let s = CAShapeLayer(); s.fillColor = nil; s.strokeColor = c.cgColor; s.lineWidth = w
                s.lineJoin = .miter; s.lineCap = .round; root.addSublayer(s); return s
            }
        }
        func jag(_ a: CGPoint, _ b: CGPoint, steps: Int, jitter: CGFloat, into p: CGMutablePath) {
            p.move(to: a)
            let dx = b.x - a.x, dy = b.y - a.y, len = max(1, hypot(dx, dy)), nx = -dy / len, ny = dx / len
            for k in 1..<steps {
                let t = CGFloat(k) / CGFloat(steps), j = CGFloat.random(in: -jitter...jitter)
                p.addLine(to: CGPoint(x: a.x + dx * t + nx * j, y: a.y + dy * t + ny * j))
            }
            p.addLine(to: b)
        }

        let podImage = SkinPackages.resourceURL(character.skin, relativePath: "props/pod.png")
            .flatMap { NSImage(contentsOf: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        let podLayer = CALayer(); podLayer.bounds = CGRect(x: 0, y: 0, width: 92, height: 90); podLayer.position = pod
        if let podImage { podLayer.contents = podImage; podLayer.contentsGravity = .resizeAspect }
        else { podLayer.backgroundColor = NSColor(white: 0.75, alpha: 1).cgColor; podLayer.cornerRadius = 6 }
        if dir < 0 { podLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
        root.addSublayer(podLayer)
        timeline(podLayer, "opacity", [0, 1, 1, 0], [0, 0.2, release + 0.1, end])
        timeline(podLayer, "position.y", [pod.y + 40, pod.y, pod.y, pod.y + 6, pod.y + 30], [0, 0.25, release, release + 0.08, end])
        let muzzle = CGPoint(x: pod.x, y: pod.y - 40)
        let flare = CAGradientLayer(); flare.type = .radial
        flare.colors = [core.cgColor, haze.withAlphaComponent(0.6).cgColor, NSColor.clear.cgColor]
        flare.startPoint = CGPoint(x: 0.5, y: 0.5); flare.endPoint = CGPoint(x: 1, y: 1)
        flare.bounds = CGRect(x: 0, y: 0, width: 110, height: 110); flare.position = muzzle; root.addSublayer(flare)
        timeline(flare, "opacity", [0, 0, 1, 0.7, 0.9, 0], [0, 0.2, 0.42, 1.2, release, release + 0.15])
        timeline(flare, "transform.scale", [0.2, 0.2, 1.2, 0.8, 1], [0, 0.2, 0.45, 0.6, release])
        let lock = wire(2.5)
        for l in lock { let p = CGMutablePath(); p.move(to: muzzle); p.addLine(to: ground); l.path = p }
        lock.forEach { timeline($0, "opacity", [0, 0, 1, 0], [0, 0.42, 0.46, 0.62]) }

        for band in 0..<4 {
            let paths = (0..<6).map { _ -> CGPath in
                let p = CGMutablePath()
                for _ in 0..<7 {
                    let top = CGPoint(x: muzzle.x + CGFloat.random(in: -14...14), y: muzzle.y - CGFloat.random(in: 0...60))
                    let bottom = CGPoint(x: ground.x + CGFloat.random(in: -58...58), y: ground.y + CGFloat.random(in: -6...40))
                    let mid = CGPoint(x: (top.x + bottom.x) / 2, y: top.y - (top.y - bottom.y) * CGFloat.random(in: 0.3...0.7))
                    jag(top, mid, steps: 5, jitter: 3, into: p); jag(CGPoint(x: mid.x, y: mid.y - CGFloat.random(in: 10...40)), bottom, steps: 6, jitter: 4, into: p)
                }
                return p
            }
            for l in wire(band == 0 ? 1.6 : 1) {
                flicker(l, paths, every: 0.05 + Double(band) * 0.012)
                timeline(l, "opacity", [0, 0, 1, 0.8, 1, 0], [0, pour - 0.02, pour + 0.04, 1.4, release - 0.05, release + 0.02])
            }
        }

        let r: CGFloat = 92
        for k in 0..<4 {
            for l in wire(1.3) {
                l.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
                l.position = cage; l.bounds = .zero
                let spin = CAKeyframeAnimation(keyPath: "transform.scale.x")
                spin.values = [1, 0.05, -1, 0.05, 1].map { $0 as Double }; spin.duration = 1.1; spin.repeatCount = .infinity
                spin.timeOffset = 1.1 * Double(k) / 4; spin.beginTime = now; l.add(spin, forKey: "spin")
                timeline(l, "opacity", [0, 0, 1, 0.75, 1, 0], [0, pour + 0.12, pour + 0.2, 1.5, release, release + 0.05])
            }
        }
        for (k, lat) in [-0.55, 0.0, 0.55].enumerated() {
            let y = r * CGFloat(lat), w = (r * r - y * y).squareRoot()
            for l in wire(k == 1 ? 1.6 : 1.1) {
                l.path = CGPath(ellipseIn: CGRect(x: cage.x - w, y: cage.y + y - w * 0.22, width: 2 * w, height: w * 0.44), transform: nil)
                timeline(l, "opacity", [0, 0, 1, 0.6, 1, 0], [0, pour + 0.15 + Double(k) * 0.03, pour + 0.22, 1.6, release, release + 0.05])
            }
        }
        for _ in 0..<5 {
            let paths = (0..<5).map { _ -> CGPath in
                let p = CGMutablePath(), a = CGFloat.random(in: 0..<2 * .pi), span = CGFloat.random(in: 0.6...1.4)
                let from = CGPoint(x: cage.x + cos(a) * r, y: cage.y + sin(a) * r)
                let to = CGPoint(x: cage.x + cos(a + span) * r, y: cage.y + sin(a + span) * r)
                jag(from, to, steps: 7, jitter: 14, into: p); return p
            }
            for l in wire(1.4) {
                flicker(l, paths, every: 0.07)
                timeline(l, "opacity", [0, 0, 1, 1, 0], [0, pour + 0.2, pour + 0.25, release, release + 0.03])
            }
        }

        let net = (0..<5).map { _ -> CGPath in
            let p = CGMutablePath()
            for k in 0..<9 {
                let a = CGFloat(k) / 9 * 2 * .pi + CGFloat.random(in: -0.2...0.2), reach = CGFloat.random(in: 110...190)
                jag(CGPoint(x: ground.x + cos(a) * 18, y: ground.y + sin(a) * 5),
                    CGPoint(x: ground.x + cos(a) * reach, y: ground.y + sin(a) * reach * 0.26), steps: 5, jitter: 6, into: p)
            }
            for ring in [70.0, 140.0] as [CGFloat] {
                var a = CGFloat.random(in: 0..<1), first = true
                while a < 2 * .pi {
                    let b = a + CGFloat.random(in: 0.4...0.9)
                    let pa = CGPoint(x: ground.x + cos(a) * ring, y: ground.y + sin(a) * ring * 0.26)
                    let pb = CGPoint(x: ground.x + cos(b) * ring, y: ground.y + sin(b) * ring * 0.26)
                    if first || Bool.random() { jag(pa, pb, steps: 3, jitter: 3, into: p) }
                    first = false; a = b + CGFloat.random(in: 0.1...0.4)
                }
            }
            return p
        }
        for l in wire(1.1) {
            root.insertSublayer(l, at: 0)
            flicker(l, net, every: 0.09)
            timeline(l, "opacity", [0, 0, 0.9, 0.6, 0.9, 0], [0, pour + 0.05, pour + 0.15, 1.4, release, release + 0.1])
        }

        for _ in 0..<22 {
            let b = CALayer(), w = CGFloat.random(in: 4...18)
            b.bounds = CGRect(x: 0, y: 0, width: w, height: w * CGFloat.random(in: 0.3...1))
            b.position = CGPoint(x: cage.x + CGFloat.random(in: -150...150), y: cage.y + CGFloat.random(in: -110...150))
            b.backgroundColor = (Bool.random() ? core : haze).cgColor; root.addSublayer(b)
            let blink = CAKeyframeAnimation(keyPath: "opacity"); blink.calculationMode = .discrete
            blink.values = (0..<8).map { _ in Double.random(in: 0...1) < 0.3 ? 0.9 : 0 }
            let start = pour + Double.random(in: 0...0.3)
            blink.duration = 0.48; blink.repeatDuration = release - start; blink.beginTime = now + start
            b.opacity = 0; b.add(blink, forKey: "blink")
        }
        let sparks = CAEmitterLayer(); sparks.emitterPosition = ground; sparks.emitterShape = .line
        sparks.emitterSize = CGSize(width: 110, height: 1); sparks.birthRate = 0
        sparks.emitterCells = [gold, core].map { color in
            let c = CAEmitterCell(); c.contents = Self.ember; c.birthRate = color == gold ? 90 : 30
            c.lifetime = 0.55; c.lifetimeRange = 0.25; c.velocity = 230; c.velocityRange = 120
            c.emissionLongitude = .pi / 2; c.emissionRange = 1.1; c.yAcceleration = -620
            c.scale = 0.32; c.scaleRange = 0.18; c.alphaSpeed = -1.4; c.color = color.cgColor; return c
        }
        root.addSublayer(sparks)
        DispatchQueue.main.asyncAfter(deadline: .now() + pour) { sparks.beginTime = CACurrentMediaTime(); sparks.birthRate = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + release) { sparks.birthRate = 0 }

        let pop = CAGradientLayer(); pop.type = .radial
        pop.colors = [core.cgColor, haze.withAlphaComponent(0.5).cgColor, NSColor.clear.cgColor]
        pop.startPoint = CGPoint(x: 0.5, y: 0.5); pop.endPoint = CGPoint(x: 1, y: 1)
        pop.bounds = CGRect(x: 0, y: 0, width: 360, height: 360); pop.position = cage; root.addSublayer(pop)
        timeline(pop, "opacity", [0, 0, 1, 0], [0, release, release + 0.04, release + 0.35])
        let ring = wire(3)
        for l in ring {
            l.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil); l.position = cage
            timeline(l, "opacity", [0, 0, 1, 0], [0, release, release + 0.03, release + 0.4])
            timeline(l, "transform.scale", [1, 1, 2.6], [0, release, release + 0.4])
        }
        let pixels = CAEmitterLayer(); pixels.emitterPosition = cage; pixels.emitterShape = .sphere
        pixels.emitterSize = CGSize(width: r, height: r); pixels.birthRate = 0
        let square = NSImage(size: NSSize(width: 6, height: 6), flipped: false) { rect in NSColor.white.setFill(); rect.fill(); return true }
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
        pixels.emitterCells = [core, haze].map { color in
            let c = CAEmitterCell(); c.contents = square; c.birthRate = 900; c.lifetime = 0.5; c.lifetimeRange = 0.2
            c.velocity = 260; c.velocityRange = 140; c.emissionRange = 2 * .pi; c.scale = 1; c.scaleRange = 0.6
            c.alphaSpeed = -1.8; c.color = color.cgColor; return c
        }
        root.addSublayer(pixels)
        DispatchQueue.main.asyncAfter(deadline: .now() + release) { pixels.beginTime = CACurrentMediaTime(); pixels.birthRate = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + release + 0.08) { pixels.birthRate = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + end) { panel.close() }
    }
}
