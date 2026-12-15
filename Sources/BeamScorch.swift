import AppKit
import QuartzCore

struct BeamScorchPlan {
    enum Phase { case burning, ashes, restoring, finished }
    static let headOverlap: CGFloat = 32
    let frame: CGRect
    let centerX: CGFloat
    let beamSeconds: Double
    let burnEndsAt: Double
    let restoreStartsAt: Double
    let endsAt: Double
    let reducedMotion: Bool

    init?(screen: CGRect, mouth: CGPoint, beamSeconds: Double, reducedMotion: Bool = false) {
        guard [screen.minX, screen.minY, screen.width, screen.height, mouth.x, mouth.y].allSatisfy(\.isFinite),
              screen.width > 0, screen.height > 0, screen.contains(mouth),
              beamSeconds.isFinite, beamSeconds > 0, beamSeconds <= 10 else { return nil }
        guard screen.maxY - mouth.y >= 16 else { return nil }
        let bottom = mouth.y - Self.headOverlap
        let hit = CGRect(x: mouth.x - 124, y: bottom, width: 248,
                         height: max(0, screen.maxY - bottom)).intersection(screen)
        guard !hit.isNull, hit.height >= 16 else { return nil }
        frame = hit; centerX = mouth.x - hit.minX
        self.beamSeconds = beamSeconds; self.reducedMotion = reducedMotion
        burnEndsAt = beamSeconds + 0.8
        restoreStartsAt = burnEndsAt + 2
        endsAt = restoreStartsAt + 0.35
    }
    func phase(at time: Double) -> Phase {
        if time < burnEndsAt { return .burning }
        if time < restoreStartsAt { return .ashes }
        if time < endsAt { return .restoring }
        return .finished
    }
    func opacity(at time: Double) -> CGFloat {
        time < restoreStartsAt ? 1 : CGFloat(max(0, 1 - (time - restoreStartsAt) / 0.35))
    }
    func edge(at y: CGFloat, right: Bool) -> CGFloat {
        centerX + (right ? 1 : -1) * (56 + 5 * sin(y * 0.071) + 3 * sin(y * 0.173 + (right ? 2 : 0)))
    }
    var damagePath: CGPath {
        let path = CGMutablePath(), height = frame.height
        let samples = stride(from: CGFloat(0), to: height, by: 12).map { $0 } + [height]
        path.move(to: CGPoint(x: edge(at: 0, right: false), y: 0))
        for y in samples.dropFirst() { path.addLine(to: CGPoint(x: edge(at: y, right: false), y: y)) }
        for y in samples.reversed() { path.addLine(to: CGPoint(x: edge(at: y, right: true), y: y)) }
        path.closeSubpath(); return path
    }
}

@MainActor
final class BeamScorchView: NSView {
    private struct Random {
        var state: UInt64 = 0x63A7_1D45_28B9_0C11
        mutating func unit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / 9_007_199_254_740_992
        }
        mutating func value(_ low: Double, _ high: Double) -> CGFloat { CGFloat(low + (high - low) * unit()) }
    }
    private struct Tile {
        let rect: CGRect
        let ignitesAt: Double, breaksAt: Double
        let vx, vy, rotation: CGFloat
    }
    private struct Particle {
        let origin: CGPoint, vx: CGFloat, vy: CGFloat, size: CGFloat
        let birth: Double, life: Double, spark: Bool
    }
    let plan: BeamScorchPlan
    private let damage: CGPath
    private var tiles: [Tile] = []
    private var particles: [Particle] = []
    private var textures: [Int: CGImage] = [:]
    var elapsed: Double = 0 { didSet { needsDisplay = true } }
    var particleCount: Int { particles.count }
    var tileCount: Int { tiles.count }
    var hasSnapshot: Bool { !textures.isEmpty }

    init(plan: BeamScorchPlan) {
        self.plan = plan; damage = plan.damagePath
        super.init(frame: CGRect(origin: .zero, size: plan.frame.size))
        wantsLayer = true; layer?.masksToBounds = true
        var random = Random()
        let size: CGFloat = 24
        for y in stride(from: CGFloat(0), to: bounds.height, by: size) {
            for x in stride(from: CGFloat(0), to: bounds.width, by: size) {
                let rect = CGRect(x: x, y: y, width: min(size, bounds.width - x), height: min(size, bounds.height - y))
                guard damage.contains(CGPoint(x: rect.midX, y: rect.midY)) else { continue }
                let arrival = Double(rect.midY / max(1, bounds.height)) * 0.16
                let ignition = arrival + 0.04 + random.unit() * 0.1
                tiles.append(Tile(rect: rect, ignitesAt: ignition, breaksAt: ignition + 0.16 + random.unit() * 0.22,
                                  vx: random.value(-75, 75), vy: random.value(30, 105), rotation: random.value(-4, 4)))
            }
        }
        guard !plan.reducedMotion else { return }
        let count = min(560, max(120, Int(bounds.height / 2)))
        for index in 0..<count {
            let spark = index % 3 == 0, y = random.value(0, Double(bounds.height))
            let left = plan.edge(at: y, right: false), right = plan.edge(at: y, right: true)
            particles.append(Particle(origin: CGPoint(x: random.value(Double(left), Double(right)), y: y),
                vx: random.value(-60, 60), vy: spark ? random.value(85, 190) : random.value(20, 75),
                size: spark ? random.value(1, 2.4) : random.value(1.5, 4), birth: random.unit() * plan.beamSeconds,
                life: spark ? 0.45 : 0.8, spark: spark))
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSnapshot(_ image: CGImage) {
        guard elapsed < min(0.65, plan.burnEndsAt) else { return }
        let sx = CGFloat(image.width) / bounds.width, sy = CGFloat(image.height) / bounds.height
        textures = [:]
        for (index, tile) in tiles.enumerated() {
            let r = tile.rect
            let pixels = CGRect(x: r.minX * sx, y: (bounds.height - r.maxY) * sy,
                                width: r.width * sx, height: r.height * sy).integral
            if let fragment = image.cropping(to: pixels) { textures[index] = fragment }
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        render(in: context, at: elapsed)
    }
    func render(in context: CGContext, at time: Double) {
        guard time >= 0, plan.phase(at: time) != .finished else { return }
        context.saveGState(); defer { context.restoreGState() }
        context.clip(to: bounds); context.setAlpha(plan.opacity(at: time))
        let front = min(1, time / 0.16), heat = max(0, 1 - time / plan.burnEndsAt)
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height * front))
        context.addPath(damage); context.setFillColor(NSColor(white: 0.055, alpha: 1).cgColor); context.fillPath()
        if heat > 0 {
            context.addPath(damage); context.setStrokeColor(NSColor(red: 1, green: 0.24, blue: 0.025, alpha: heat * 0.8).cgColor)
            context.setLineWidth(4); context.strokePath()
        }
        context.restoreGState()
        guard !plan.reducedMotion else { return }
        for (index, tile) in tiles.enumerated() {
            let age = time - tile.breaksAt, life = 0.8
            guard age < life else { continue }
            let r = tile.rect
            context.saveGState()
            if age < 0 {
                context.addPath(damage); context.clip()
                if let texture = textures[index] { context.draw(texture, in: r) }
                let char = max(0, min(1, (time - tile.ignitesAt) / max(0.01, tile.breaksAt - tile.ignitesAt)))
                if textures[index] != nil && char > 0 {
                    context.setFillColor(NSColor(white: 0.07, alpha: char * 0.94).cgColor); context.fill(r)
                }
            } else {
                let a = CGFloat(age), fade = CGFloat(1 - age / life), shrink = 0.2 + 0.8 * fade
                context.setAlpha(plan.opacity(at: time) * fade)
                context.translateBy(x: r.midX + tile.vx * a, y: r.midY + tile.vy * a - 95 * a * a)
                context.rotate(by: tile.rotation * a); context.scaleBy(x: shrink, y: shrink)
                let local = CGRect(x: -r.width / 2, y: -r.height / 2, width: r.width, height: r.height)
                if let texture = textures[index] { context.draw(texture, in: local) }
                context.setFillColor(NSColor(white: 0.14, alpha: 0.9).cgColor); context.fill(local)
            }
            context.restoreGState()
        }
        for particle in particles {
            let age = time - particle.birth
            guard age >= 0, age < particle.life else { continue }
            let a = CGFloat(age), fade = CGFloat(1 - age / particle.life)
            let x = particle.origin.x + particle.vx * a + sin(a * 8) * 5
            let y = particle.origin.y + particle.vy * a - (particle.spark ? 45 : 80) * a * a
            context.setFillColor((particle.spark
                ? NSColor(red: 1, green: 0.4 + fade * 0.4, blue: 0.08, alpha: fade)
                : NSColor(white: 0.48 + fade * 0.18, alpha: fade * 0.9)).cgColor)
            context.saveGState(); context.translateBy(x: x, y: y); context.rotate(by: a * particle.vx * 0.04)
            context.fill(CGRect(x: -particle.size / 2, y: -particle.size / 2,
                                width: particle.size, height: particle.size * (particle.spark ? 2.5 : 0.6)))
            context.restoreGState()
        }
    }
}

@MainActor
final class BeamScorch {
    let plan: BeamScorchPlan
    let view: BeamScorchView
    private(set) var panel: FloatingPanel?
    private var timer: Timer?
    private var captureTask: Task<Void, Never>?
    private var started = 0.0
    private var didStart = false
    private var finish: ((BeamScorch) -> Void)?
    var isRunning: Bool { timer != nil }

    init(plan: BeamScorchPlan, finish: @escaping (BeamScorch) -> Void) {
        self.plan = plan; view = BeamScorchView(plan: plan); self.finish = finish
    }
    func start(below window: Int, capture: (() async -> CGImage?)? = nil) {
        guard !didStart else { return }; didStart = true
        let panel = FloatingPanel(contentRect: plan.frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = false; panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view; panel.order(.below, relativeTo: window); self.panel = panel
        started = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.advance(to: CACurrentMediaTime() - self.started) }
        }
        timer.tolerance = 1.0 / 240; self.timer = timer; RunLoop.main.add(timer, forMode: .common)
        if let capture {
            captureTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled else { return }
                guard let image = await capture(), !Task.isCancelled, let self, self.isRunning else { return }
                self.view.setSnapshot(image)
            }
        }
    }
    func advance(to elapsed: Double) {
        guard timer != nil else { return }
        if plan.phase(at: elapsed) == .finished { stop() }
        else { view.elapsed = elapsed }
    }
    func stop() {
        captureTask?.cancel(); captureTask = nil; timer?.invalidate(); timer = nil
        panel?.close(); panel = nil
        let completion = finish; finish = nil; completion?(self)
    }
}

@MainActor
extension PetApp {
    func scorchBeam(screen: NSScreen, mouth: CGPoint, seconds: Double, below window: Int) {
        beamScorch?.stop(); beamScorch = nil
        guard sessionAvailable,
              let plan = BeamScorchPlan(screen: screen.frame, mouth: mouth, beamSeconds: seconds,
                                       reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else { return }
        let effect = BeamScorch(plan: plan) { [weak self] finished in
            if self?.beamScorch === finished { self?.beamScorch = nil }
        }
        beamScorch = effect
        effect.start(below: window) {
            guard #available(macOS 14.0, *), ScreenReader.granted else { return nil }
            return await Self.snapshot(screen, area: plan.frame)
        }
    }
}
