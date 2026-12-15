import AppKit
import QuartzCore

@MainActor
final class PerimeterSprint {
    private struct Stage {
        let panel: NSPanel
        let frame: CGRect
        let runner: CALayer
        let echoes: [CALayer]
    }
    private let atlas: PetAtlas
    private let clip: PetAtlas.Clip
    private let facesLeft: Bool
    private let finish: () -> Void
    let route: PerimeterRoute
    let spriteScale: CGFloat
    let echoCount: Int
    private let trailDelay: Double
    private var stages: [Stage] = []
    private var timer: Timer?
    private var started = CACurrentMediaTime()
    private var lapStartedAt: Double?
    private let lap: Double = 2.25
    private let tail: Double = 0.32

    var hasRunner: Bool { !stages.isEmpty }
    var displayCount: Int { stages.count }
    var afterimageLayerCount: Int { stages.reduce(0) { $0 + $1.echoes.count } }

    init?(atlas: PetAtlas, runClip: String, screen: NSScreen, facesLeft: Bool = false,
          scale: Double = 1, afterimages: Int = 3, finish: @escaping () -> Void) {
        guard let clip = atlas.clips[runClip], !clip.frames.isEmpty,
              clip.frames.allSatisfy({ atlas.frames[$0] != nil }),
              scale.isFinite, (0.25...3).contains(scale), (0...12).contains(afterimages) else { return nil }
        let frames = clip.frames.compactMap { atlas.frames[$0] }
        let halfWidth = frames.map { max($0.anchor.x, $0.size.width - $0.anchor.x) }.max()! * scale
        let above = frames.map { $0.size.height - $0.anchor.y }.max()! * scale
        let below = frames.map { $0.anchor.y }.max()! * scale
        guard let route = PerimeterRoute(screens: NSScreen.screens.map(\.frame),
                                        bodySize: CGSize(width: halfWidth * 2, height: above), bottomInset: 18 + below,
                                        startNear: CGPoint(x: screen.frame.maxX - halfWidth - 12, y: screen.frame.minY + 18 + below)) else { return nil }
        self.atlas = atlas; self.clip = clip; self.facesLeft = facesLeft; self.finish = finish
        self.route = route; spriteScale = scale; echoCount = afterimages
        let spacing = max(24, halfWidth * 2 * 0.32)
        trailDelay = Double(spacing / route.length) * lap
    }

    func start() {
        guard timer == nil, stages.isEmpty else { return }
        for frame in route.screens {
            let panel = NSPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
            panel.hasShadow = false; panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
            panel.level = .screenSaver; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
            content.wantsLayer = true; content.layer?.masksToBounds = true
            let shade = CAGradientLayer(); shade.frame = content.bounds
            shade.colors = [NSColor(calibratedRed: 0.16, green: 0.005, blue: 0.018, alpha: 0.76).cgColor,
                            NSColor(calibratedRed: 0.30, green: 0.018, blue: 0.025, alpha: 0.64).cgColor,
                            NSColor(calibratedRed: 0.12, green: 0.005, blue: 0.014, alpha: 0.79).cgColor]
            shade.locations = [0, 0.5, 1]; shade.startPoint = CGPoint(x: 0, y: 0); shade.endPoint = CGPoint(x: 1, y: 1)
            content.layer?.addSublayer(shade)
            let echoes = (0..<echoCount).map { _ in Self.spriteLayer(image: atlas.image) }
            for echo in echoes.reversed() { content.layer?.addSublayer(echo) }
            let runner = Self.spriteLayer(image: atlas.image); content.layer?.addSublayer(runner)
            panel.contentView = content; panel.alphaValue = 0; panel.orderFrontRegardless()
            stages.append(Stage(panel: panel, frame: frame, runner: runner, echoes: echoes))
        }
        started = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 1.0 / 240; self.timer = timer
        RunLoop.main.add(timer, forMode: .common); tick()
    }

    private static func spriteLayer(image: CGImage) -> CALayer {
        let layer = CALayer(); layer.contents = image; layer.contentsGravity = .resize
        layer.magnificationFilter = .linear; layer.minificationFilter = .linear; layer.opacity = 0
        return layer
    }

    private func tick() {
        let now = CACurrentMediaTime(), elapsed = now - started
        if lapStartedAt == nil && elapsed > 4 { stop(); return }
        let running = lapStartedAt.map { now - $0 }
        if let running, running >= lap + tail { stop(); return }
        let entrance = min(1, elapsed / 0.18), exit = running.map { min(1, (lap + tail - $0) / tail) } ?? 1
        for stage in stages { stage.panel.alphaValue = max(0, min(entrance, exit)) }
        guard let running else { return }
        let frameTime = min(lap, running), sample = route.sample(frameTime / lap)
        guard let frame = atlas.frames[clip.frames[frameIndex(at: frameTime)]] else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for stage in stages {
            configure(stage.runner, frame: frame, sample: sample, stage: stage.frame, opacity: 1)
            for (index, echo) in stage.echoes.enumerated() {
                let behind = max(0, running - Double(index + 1) * trailDelay)
                let time = min(lap, behind), trail = route.sample(time / lap)
                guard let drawing = atlas.frames[clip.frames[frameIndex(at: time)]] else { continue }
                let opacity = behind >= lap ? 0 : Float(0.46 * pow(0.76, Double(index)))
                configure(echo, frame: drawing, sample: trail, stage: stage.frame, opacity: opacity)
            }
        }
        CATransaction.commit()
    }

    private func frameIndex(at time: Double) -> Int {
        guard clip.duration > 0 else { return 0 }
        var remaining = time.truncatingRemainder(dividingBy: clip.duration)
        for (index, seconds) in clip.secs.enumerated() {
            if remaining < seconds { return index }
            remaining -= seconds
        }
        return clip.frames.count - 1
    }

    func beginLap() {
        guard timer != nil, lapStartedAt == nil else { return }
        lapStartedAt = CACurrentMediaTime(); tick()
    }

    private func configure(_ layer: CALayer, frame: PetAtlas.Frame, sample: PerimeterRoute.Sample,
                           stage: CGRect, opacity: Float) {
        layer.contentsRect = frame.rect; layer.bounds = CGRect(origin: .zero, size: frame.size)
        layer.anchorPoint = CGPoint(x: frame.anchor.x / frame.size.width, y: frame.anchor.y / frame.size.height)
        layer.position = CGPoint(x: sample.point.x - stage.minX, y: sample.point.y - stage.minY)
        layer.transform = CATransform3DMakeScale(sample.leftward != facesLeft ? -spriteScale : spriteScale, spriteScale, 1)
        layer.opacity = opacity
    }

    func writeLayout(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload: [String: Any] = ["screens": route.screens.map { [$0.minX, $0.minY, $0.width, $0.height] },
                                     "route": route.points.map { [$0.x, $0.y] }, "length": route.length,
                                     "scale": spriteScale, "afterimages": echoCount, "components": route.componentCount,
                                     "lapSeconds": lap]
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("perimeter-layout.json"))
    }

    func captureOverlays(to directory: URL) throws {
        for (index, stage) in stages.enumerated() {
            guard let layer = stage.panel.contentView?.layer else { continue }
            let ratio = min(1, 1400 / stage.frame.width)
            guard let context = CGContext(data: nil, width: Int(stage.frame.width * ratio), height: Int(stage.frame.height * ratio),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.scaleBy(x: ratio, y: ratio); layer.render(in: context)
            if let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try png.write(to: directory.appendingPathComponent("perimeter-overlay-\(index + 1).png"))
            }
        }
    }

    func stop() {
        guard timer != nil else { return }
        timer?.invalidate(); timer = nil
        for stage in stages { stage.panel.close() }
        stages.removeAll(); finish()
    }
}
