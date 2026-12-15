import AppKit
import QuartzCore

struct PetAtlas {
    struct Frame {
        let rect: CGRect; let size: CGSize; let anchor: CGPoint
        var canMirror: Bool = true
    }
    struct Beam: Decodable {
        enum Color: String, Decodable {
            case blue, red
            var light: NSColor {
                switch self {
                case .blue: return NSColor(red: 0.35, green: 0.75, blue: 1, alpha: 1)
                case .red: return NSColor(red: 1, green: 0.08, blue: 0.04, alpha: 1)
                }
            }
        }
        let at: Int; let secs: Double; let x: Double?; let y: Double?
        let color: Color?
        var tint: Color { color ?? .blue }
    }
    struct Blast: Decodable { let at: Int; let boom: Int; let respawn: Int? }
    struct Warp: Decodable { let at: Int; let to: Double?; let corner: Int?; let lift: Double? }
    struct Dive: Decodable { let at: Int; let to: String }
    struct Effect: Decodable, Equatable { let at: Int; let fx: String; let n: Int?; let text: String?; var x: Double? = nil; var y: Double? = nil }
    struct Special: Decodable, Equatable {
        let title: String
        let clip: String
        let hub: String?
        var hidden: Bool? = nil
        var screenRoute: String? = nil
        var runClip: String? = nil
        var runFacing: String? = nil
        var front: Bool? = nil
        var runScale: Double? = nil
        var afterimages: Int? = nil
    }
    struct Clip {
        let frames: [String], secs: [Double], lift: [Double], scale: [Double], loop: Bool, stride: Double
        var beam: Beam? = nil
        var blast: Blast? = nil
        var warps: [Warp] = []
        var dives: [Dive] = []
        var fx: [Effect] = []
        var duration: Double { secs.reduce(0, +) }
    }
    private struct File: Decodable {
        struct F: Decodable { let x, y, w, h, ax, ay: Double; let front: Bool? }
        struct C: Decodable { let frames: [String]; let fps: Double?; let secs: [Double]?; let lift: [Double]?; let scale: [Double]?; let loop: Bool?; let stride: Double?; let beam: Beam?; let blast: Blast?; let warp: [Warp]?; let dive: [Dive]?; let fx: [Effect]? }
        let scale: Double; let size: [Double]; let frames: [String: F]; let clips: [String: C]
        let name: String?; let specials: [Special]?; let moves: [String: String]?; let crossfade: Bool?
    }
    let image: CGImage
    let frames: [String: Frame]
    let clips: [String: Clip]
    let name: String
    let specials: [Special]
    let moves: [String: String]
    let legacyCues: Bool
    let crossfade: Bool
    static let requiredClips = ["sitTurn", "rise", "turnAround", "walk", "run", "jump", "stretch", "groom", "lookLeft",
                                "lookRight", "lookUp", "blink", "pet", "poke", "alert", "idle", "play", "sleepDown",
                                "sleepLoop", "wake", "dangle", "land"]
    static let defaultSkin = "cat"
    static let skinKey = "petSkin"

    static func availableSkins(bundle: Bundle = .main, installedRoot: URL? = nil) -> [String] {
        let ids = SkinPackages.availableIDs(bundle: bundle, installedRoot: installedRoot)
        return ids.isEmpty ? [defaultSkin] : ids
    }

    static func displayName(of skin: String, bundle: Bundle = .main) -> String {
        struct Named: Decodable { let name: String? }
        guard let directory = SkinPackages.directory(skin, bundle: bundle) else { return skin }
        if let name = SkinPackages.manifest(in: directory)?.name { return name }
        let url = directory.appendingPathComponent("pet-atlas.json")
        guard
              let data = try? Data(contentsOf: url), let named = try? JSONDecoder().decode(Named.self, from: data) else { return skin }
        return named.name ?? skin
    }

    static func thumbnail(for skin: String, bundle: Bundle = .main) -> NSImage? {
        SkinPackages.resourceURL(skin, relativePath: "thumbnail.png", bundle: bundle).flatMap { NSImage(contentsOf: $0) }
    }

    init?(skin: String = PetAtlas.defaultSkin, bundle: Bundle = .main, installedRoot: URL? = nil) {
        guard let directory = SkinPackages.directory(skin, bundle: bundle, installedRoot: installedRoot) else { return nil }
        self.init(directory: directory, skin: skin, manifest: SkinPackages.manifest(in: directory))
    }

    init?(directory: URL, skin: String, manifest: SkinPackages.Manifest?) {
        let json = directory.appendingPathComponent("pet-atlas.json")
        let png = directory.appendingPathComponent("pet-atlas.png")
        guard manifest == nil || (manifest?.formatVersion == 1 && manifest?.id == skin),
              let data = try? Data(contentsOf: json), let file = try? JSONDecoder().decode(File.self, from: data),
              file.size.count == 2, file.scale.isFinite, file.scale > 0,
              file.size.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 8192 }),
              file.size[0] * file.size[1] <= 30_000_000,
              let image = NSImage(contentsOf: png)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              Double(image.width) == file.size[0], Double(image.height) == file.size[1] else { return nil }
        let (s, W, H) = (file.scale, file.size[0], file.size[1])
        self.image = image
        guard file.frames.count <= 4096, file.clips.count <= 256, file.frames.values.allSatisfy({ f in
            [f.x, f.y, f.w, f.h, f.ax, f.ay].allSatisfy(\.isFinite) &&
            f.x >= 0 && f.y >= 0 && f.w > 0 && f.h > 0 && f.x + f.w <= W && f.y + f.h <= H &&
            f.ax >= 0 && f.ax <= f.w && f.ay >= 0 && f.ay <= f.h &&
            max(f.ax, f.w - f.ax) / s <= 150 && f.h / s <= 290
        }) else { return nil }
        let frames = file.frames.mapValues {
            Frame(rect: CGRect(x: $0.x / W, y: 1 - ($0.y + $0.h) / H, width: $0.w / W, height: $0.h / H),
                  size: CGSize(width: $0.w / s, height: $0.h / s), anchor: CGPoint(x: $0.ax / s, y: ($0.h - $0.ay) / s),
                  canMirror: $0.front != true)
        }
        var allFrames = frames
        let poseSlots = ["rest": "look00", "stand": "rise11", "attention": "alert01", "happy": "pet06",
                         "held": "carry00", "fall": "carry04", "moveStop": "walk05"]
        for (slot, source) in manifest?.poses ?? [:] {
            guard let target = poseSlots[slot], let drawn = frames[source] else { return nil }
            allFrames[target] = drawn
        }
        guard poseSlots.values.allSatisfy({ allFrames[$0] != nil }) else { return nil }
        self.frames = allFrames
        var clips: [String: Clip] = [:]
        for (name, c) in file.clips {
            let secs = c.secs ?? Array(repeating: 1 / (c.fps ?? 12), count: c.frames.count)
            let lift = c.lift ?? Array(repeating: 0, count: c.frames.count)
            let scale = c.scale ?? Array(repeating: 1.0, count: c.frames.count)
            let stride = c.stride ?? 9
            let supportedFX: Set<String> = ["dust", "shake", "wave", "ring", "sparkles", "hearts", "badge", "squash",
                                            "twirl", "aura", "volt", "impact", "slashes", "tilt"]
            guard !c.frames.isEmpty, c.frames.count <= 512, secs.count == c.frames.count,
                  secs.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 10 }),
                  lift.count == c.frames.count, lift.allSatisfy({ $0.isFinite && abs($0) <= 1000 }),
                  scale.count == c.frames.count, scale.allSatisfy({ $0.isFinite && (0.2...3).contains($0) }),
                  stride.isFinite && stride >= 1 && stride <= 1000, c.frames.allSatisfy({ frames[$0] != nil }),
                  c.beam.map({ c.frames.indices.contains($0.at) && $0.secs.isFinite && $0.secs > 0 &&
                      ($0.x?.isFinite ?? true) && ($0.y?.isFinite ?? true) }) ?? true,
                  c.blast.map({ $0.at < $0.boom && c.frames.indices.contains($0.boom) && c.frames.indices.contains($0.respawn ?? $0.boom) && ($0.respawn ?? Int.max) > $0.boom }) ?? true,
                  (c.warp ?? []).allSatisfy({ c.frames.indices.contains($0.at) && ($0.to?.isFinite ?? true) && ($0.lift?.isFinite ?? true) }),
                  (c.dive ?? []).allSatisfy({ c.frames.indices.contains($0.at) && ["sky", "ground"].contains($0.to) }),
                  (c.fx ?? []).allSatisfy({ c.frames.indices.contains($0.at) && supportedFX.contains($0.fx) &&
                      ($0.n.map { (-100...100).contains($0) } ?? true) && ($0.text?.count ?? 0) <= 12 }) else { return nil }
            clips[name] = Clip(frames: c.frames, secs: secs, lift: lift, scale: scale,
                               loop: c.loop ?? false, stride: stride, beam: c.beam, blast: c.blast,
                               warps: (c.warp ?? []).filter { c.frames.indices.contains($0.at) },
                               dives: (c.dive ?? []).filter { c.frames.indices.contains($0.at) },
                               fx: (c.fx ?? []).filter { c.frames.indices.contains($0.at) })
        }
        for (action, source) in manifest?.actions ?? [:] {
            guard Self.requiredClips.contains(action), let authored = clips[source] else { return nil }
            clips[action] = authored
        }
        guard Self.requiredClips.allSatisfy({ clips[$0] != nil }),
              ["lookLeft", "lookRight", "lookUp"].allSatisfy({ (clips[$0]?.frames.count ?? 0) >= 3 }),
              (clips["wake"]?.frames.count ?? 0) >= (clips["sleepDown"]?.frames.count ?? Int.max) else { return nil }
        if manifest != nil {
            guard (file.specials ?? []).allSatisfy({ special in
                      clips[special.clip] != nil && ["sit", "stand", nil].contains(special.hub) &&
                      ["left", "right", nil].contains(special.runFacing) &&
                      (special.runScale.map { $0.isFinite && (0.25...3).contains($0) } ?? true) &&
                      (special.afterimages.map { (0...12).contains($0) } ?? true) &&
                      (special.screenRoute == nil ||
                       (special.screenRoute == "perimeter" && special.runClip.flatMap { clips[$0] } != nil))
                  }),
                  (file.moves ?? [:]).allSatisfy({ clips[$0.value] != nil }),
                  ["walk", "run"].allSatisfy({ key in
                      guard let travel = clips[key] else { return false }
                      return travel.beam == nil && travel.blast == nil && travel.warps.isEmpty && travel.dives.isEmpty
                  }) else { return nil }
        }
        self.clips = clips
        name = manifest?.name ?? file.name ?? skin
        specials = (file.specials ?? []).filter { clips[$0.clip] != nil }
        moves = (file.moves ?? [:]).filter { clips[$0.value] != nil }
        legacyCues = manifest?.legacyCues ?? true
        crossfade = file.crossfade ?? true
    }
}

struct PetPose: Equatable {
    var frame = "look00"
    var lift = 0.0
    var dx = 0.0
    var sx = 1.0, sy = 1.0
    var rot = 0.0
    var pivot = 0.0
    var blend: String?
    var blendAmount = 0.0
}

struct PetSpring {
    let k: Double, c: Double
    var x = 0.0, v = 0.0
    mutating func kick(_ dv: Double) { v += dv }
    mutating func step(to target: Double, dt: Double) {
        guard dt > 0 else { return }
        let n = Int((dt / 0.004).rounded(.up)), h = dt / Double(n)
        for _ in 0..<n { v += (-k * (x - target) - c * v) * h; x += v * h }
    }
    func settled(at target: Double) -> Bool { abs(x - target) < 0.003 && abs(v) < 0.03 }
}

enum PetHub { case sit, sideSit, stand, sleep, held }

private enum Step {
    case clip(String, from: Int, to: Int, speed: Double)
    case hold(String, secs: Double)
    case travel(run: Bool, distance: Double, heading: Double)
    case fall(from: Double)
    case flip
    case hub(PetHub)
    case effect(() -> Void)
}

private final class Motion {
    let name: String?, mirrored: Bool, look: Double?, touch: PetTouch?
    let started: Double
    var steps: [Step], index = 0, stepStart: Double
    var fired = Set<String>()
    var travelCue: (clip: String, step: Int)?
    let progress: ((Double) -> Void)?, completion: (() -> Void)?
    var reported = -1.0
    init(name: String?, steps: [Step], at time: Double, mirrored: Bool = false, look: Double? = nil, touch: PetTouch? = nil,
         progress: ((Double) -> Void)? = nil, completion: (() -> Void)? = nil) {
        self.name = name; self.steps = steps; started = time; stepStart = time
        self.mirrored = mirrored; self.look = look; self.touch = touch
        self.progress = progress; self.completion = completion
    }
    func once(_ key: String) -> Bool { fired.insert("\(index):\(key)").inserted }
    var moving: Bool { if index < steps.count, case .travel = steps[index] { return true }; return false }
}

private func clamp(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(b, max(a, v)) }

@MainActor
final class PetView: NSView {
    static let walkSpeed = 75.0, runSpeed = 250.0
    static func skidFrames(_ stop: PetAtlas.Clip) -> Int { max(1, (stop.frames.count + 1) / 2) }
    static let rest = "look00", stand = "rise11"
    static let motions: Set<String> = ["idle", "affection", "turn", "turnBody", "walk", "run", "jump", "hop", "stretch",
                                       "think", "alert", "celebrate", "wake"]
    static let specialPrefix = "special:"
    static let requiredClips = PetAtlas.requiredClips
    private static let bridges: Set<String> = ["sitTurn", "rise", "sleepDown", "wake", "land"]
    private(set) var atlas: PetAtlas?
    var skin: String
    private let installedRoot: URL?
    private let ground = 12.0, heldLift = 30.0
    private let sprite = CALayer(), blendSprite = CALayer(), groundShadow = CAShapeLayer(), effects = CALayer()
    private var squash = PetSpring(k: 320, c: 12), tilt = PetSpring(k: 220, c: 9)
    private var motion: Motion?
    private(set) var hub = PetHub.sit
    private var bridge: (clip: String, index: Int)?
    private var settleAt = 0.0
    private var renderTimer: Timer?
    private var lastTick: TimeInterval = 0
    private var suspended = false
    private var busyUntil = 0.0
    private var gaze = (x: 0.0, y: 0.0), gazeTime = 0.0, gazeFade: (from: String, start: Double)?, gazeDrawing = PetView.rest, gazeBranch = 1, gazeLevel = 0, blinkUntil = 0.0, nextBlink = 0.0, nextZ = 0.0, nextThought = 0.0
    private var gazeFrameTime = -Double.infinity
    private var hoverUntil = 0.0, hovering = false
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragBounds: PetDragBounds?
    private var paintedFrames: [String: NSRect] = [:]
    private var dragSample = (time: 0.0, x: 0.0), dragLean = 0.0, heldSince = 0.0
    private(set) var isDragging = false
    private(set) var face = 1.0
    private(set) var shown = PetPose()
    private var lastReportedSpriteBounds = NSRect.zero
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime } {
        didSet { lastTick = now() }
    }
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var pointer: (() -> NSPoint?)?
    var pose: Pose = .idle { didSet {
        if oldValue != pose || motion != nil { stopAnimation() }
        if oldValue != pose { enter(pose) }
        startTimer()
    } }
    var onPet: (() -> Void)?
    var onTouch: ((PetTouch) -> Void)?
    var onMove: (() -> Void)?
    var onVisualBoundsChange: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var onHover: ((Bool) -> Void)?
    var onBeam: ((NSPoint, Double, PetAtlas.Beam.Color) -> Void)?
    var onBlast: ((_ body: NSPoint, _ feet: NSPoint, _ charge: Double, _ respawn: Double?) -> Void)?
    var onWarp: ((_ warp: PetAtlas.Warp, _ face: Double, _ first: Bool) -> Void)?
    var onSlashes: ((_ body: NSPoint, _ count: Int, _ face: Double) -> Void)?
    var onDive: ((_ up: Bool) -> Void)?
    var onQuake: ((_ feet: NSPoint, _ secs: Double) -> Void)?
    var onVolt: ((_ body: NSPoint) -> Void)?
    var onAura: ((_ body: NSPoint, _ direction: Double) -> Void)?
    var onTwirl: ((_ hand: NSPoint, _ direction: Double) -> Void)?
    var onImpact: ((_ feet: NSPoint) -> Void)?
    var busy: Bool { motion != nil || isDragging || now() < busyUntil }
    var animationTimer: Timer? { busy ? renderTimer : nil }
    var renderingSuspended: Bool { suspended }
    var hasLiveRenderTimer: Bool { renderTimer?.isValid == true }
    var clipName: String? { motion?.name }
    var motionStart: Double? { motion?.started }
    var facingLeft: Bool { face < 0 }

    init(skin: String? = nil, installedRoot: URL? = nil) {
        let saved = skin ?? UserDefaults.standard.string(forKey: PetAtlas.skinKey) ?? PetAtlas.defaultSkin
        self.installedRoot = installedRoot
        let selected = PetAtlas(skin: saved, installedRoot: installedRoot)
        self.skin = selected == nil ? PetAtlas.defaultSkin : saved
        atlas = selected ?? PetAtlas(skin: PetAtlas.defaultSkin, installedRoot: installedRoot)
        super.init(frame: NSRect(x: 0, y: 28, width: 300, height: 302))
        wantsLayer = true
        layer?.masksToBounds = false
        groundShadow.path = CGPath(ellipseIn: CGRect(x: -56, y: -7, width: 112, height: 14), transform: nil)
        groundShadow.fillColor = NSColor(red: 0.08, green: 0.1, blue: 0.14, alpha: 0.22).cgColor
        sprite.contents = atlas?.image; blendSprite.contents = atlas?.image
        for sub in [groundShadow, sprite, blendSprite, effects] { layer?.addSublayer(sub) }
        setAccessibilityElement(true); setAccessibilityRole(.button)
        setAccessibilityLabel("桌寵，點擊互動，拖曳移動")
        lastTick = now()
        render(PetPose(), at: lastTick)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @discardableResult
    func switchSkin(to name: String) -> Bool {
        guard let loaded = PetAtlas(skin: name, installedRoot: installedRoot) else { return false }
        motion = nil; bridge = nil; hub = .sit
        skin = name; atlas = loaded
        paintedFrames.removeAll(); dragBounds = nil
        sprite.contents = atlas?.image; blendSprite.contents = atlas?.image
        UserDefaults.standard.set(name, forKey: PetAtlas.skinKey)
        gazeDrawing = Self.rest; gazeFade = nil; gazeLevel = 0; gazeFrameTime = -Double.infinity
        shown = PetPose(frame: Self.rest)
        render(shown, at: lastTick)
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { renderTimer?.invalidate(); renderTimer = nil }
        else { lastTick = now(); startTimer() }
    }
    private func startTimer() {
        let interval = busy ? 1.0 / 60 : 1.0 / 30
        guard !suspended else { return }
        if let renderTimer, renderTimer.isValid, renderTimer.timeInterval == interval { return }
        renderTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.advance(to: self.now())
            }
        }
        timer.tolerance = interval / 8; renderTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func setSuspended(_ value: Bool) {
        suspended = value
        if value { renderTimer?.invalidate(); renderTimer = nil }
        else { lastTick = now(); startTimer() }
    }

    func restoreVisiblePose(_ pose: Pose, suspended: Bool) {
        if atlas == nil {
            atlas = PetAtlas(skin: skin, installedRoot: installedRoot) ??
                PetAtlas(skin: PetAtlas.defaultSkin, installedRoot: installedRoot)
        }
        wantsLayer = true
        motion = nil; bridge = nil; hub = .sit
        dragBounds = nil
        squash = PetSpring(k: squash.k, c: squash.c)
        tilt = PetSpring(k: tilt.k, c: tilt.c)
        gazeDrawing = Self.rest; gazeFade = nil; gazeLevel = 0
        self.pose = pose
        isHidden = false; alphaValue = 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.isHidden = false; layer?.opacity = 1
        for sub in [groundShadow, sprite, blendSprite, effects] where sub.superlayer !== layer {
            layer?.addSublayer(sub)
        }
        sprite.isHidden = false
        sprite.contents = atlas?.image; blendSprite.contents = atlas?.image
        CATransaction.commit()
        setSuspended(suspended)
        render(PetPose(), at: now())
        needsDisplay = true
    }

    func renderingIssues(at time: TimeInterval) -> [String] {
        var issues: [String] = []
        if suspended { issues.append("renderer-suspended") }
        if !hasLiveRenderTimer { issues.append("render-timer-stopped") }
        if time - lastTick > 2 { issues.append("render-heartbeat-stale") }
        if atlas == nil || sprite.contents == nil { issues.append("sprite-image-missing") }
        if sprite.superlayer !== layer || isHidden || alphaValue < 0.99 ||
            layer?.isHidden == true || (layer?.opacity ?? 0) < 0.99 || sprite.isHidden {
            issues.append("sprite-layer-hidden")
        }
        return issues
    }

    func stopAnimation() {
        motion = nil
        busyUntil = now() + 0.8
    }
    func play(_ name: String, mirrored: Bool = false, duration: TimeInterval? = nil, distance: Double = 0,
              heading: Double = 0, look: Double? = nil, touch: PetTouch? = nil,
              onProgress: ((Double) -> Void)? = nil, completion: (() -> Void)? = nil) {
        guard Self.motions.contains(name) || name.hasPrefix(Self.specialPrefix),
              distance.isFinite, heading.isFinite, look?.isFinite ?? true else { return }
        if let active = motion, active.name == name, active.mirrored == mirrored, active.look == look, active.touch == touch { return }
        let time = now()
        if !isDragging, touch != .putDown { dragBounds = nil }
        let steps = reduceMotion ? [] : plan(name, mirrored: mirrored, distance: abs(distance), heading: clamp(heading, -1, 1),
                                             look: look, touch: touch)
        if reduceMotion { hub = .sit; bridge = nil }
        motion = Motion(name: name, steps: steps, at: time, mirrored: mirrored, look: look, touch: touch,
                        progress: onProgress, completion: completion)
        startTimer()
    }

    func playSpecial(_ special: PetAtlas.Special, completion: (() -> Void)? = nil) {
        play(Self.specialPrefix + special.clip, completion: completion)
    }
    private func plan(_ name: String, mirrored: Bool, distance: Double, heading: Double, look: Double?, touch: PetTouch?) -> [Step] {
        if !name.hasPrefix(Self.specialPrefix), let own = atlas?.moves[name] {
            return plan(Self.specialPrefix + own, mirrored: mirrored, distance: distance, heading: heading, look: look, touch: touch)
        }
        if name.hasPrefix(Self.specialPrefix) {
            let clipName = String(name.dropFirst(Self.specialPrefix.count))
            guard atlas?.clips[clipName] != nil else { return [] }
            let special = atlas?.specials.first { $0.clip == clipName }
            let target: PetHub = special?.hub == "stand" ? .stand : .sit
            let facing = special?.front == true ? 1 : roomyFacing(clipName)
            if target == .stand { return route(to: target, facing: facing) + clip(clipName) + [.hub(target)] }
            return route(to: target) + (facing != face ? [.flip] : []) + clip(clipName) + [.hub(target)]
        }
        switch name {
        case "walk", "run":
            let run = name == "run", dir = mirrored ? -1.0 : 1.0
            var steps = route(to: .stand, facing: dir, speed: run ? 1.5 : 1.1)
            steps.append(.travel(run: run, distance: distance, heading: heading))
            if run { steps.append(.effect { [weak self] in self?.dust(4, side: dir); self?.tilt.kick(3 * dir) }) }
            if run, let stop = atlas?.clips["runStop"] {
                steps += [.clip("runStop", from: Self.skidFrames(stop), to: stop.frames.count - 1, speed: 1), .hub(.stand)]
            } else { steps += [.hold(run ? "walk05" : Self.stand, secs: run ? 0.2 : 0.1), .hub(.stand)] }
            return steps
        case "jump": return route(to: .stand, facing: pointerSide ?? face) + clip("jump") + [.hub(.stand)]
        case "stretch": return route(to: .stand, facing: pointerSide ?? face) + clip("stretch") + [.hub(.stand)]
        case "affection":
            switch touch {
            case .head?: return route(to: .sit) + clip("pet")
            case .body?: return route(to: .sit) + clip("poke")
            case .putDown?, .pickup?: return route(to: .sit)
            case nil: return route(to: .sit) + clip("groom")
            }
        case "turn":
            if look != nil || pointerSide != nil { return route(to: .sit) }
            return route(to: .sit) + ["lookLeft", "lookRight"].flatMap { side -> [Step] in
                [.clip(side, from: 0, to: last(side), speed: 1), .hold(frame(side, last(side)), secs: 0.55), .clip(side, from: last(side), to: 0, speed: 1.3)]
            }
        case "think":
            return route(to: .sit) + [.effect { [weak self] in self?.badge("…") }, .clip("lookUp", from: 0, to: last("lookUp"), speed: 1),
                                      .hold(frame("lookUp", last("lookUp")), secs: 1.6), .clip("lookUp", from: last("lookUp"), to: 0, speed: 1.2)]
        case "idle": return route(to: .sit) + clip("idle")
        case "turnBody":
            let toward = pointerSide.map { $0 != face } ?? mirrored
            let turn = last("sitTurn"), away: [Step] = toward ? [.flip] : []
            return route(to: .sit) + away + [.clip("sitTurn", from: 0, to: turn, speed: 0.8), .hub(.sideSit),
                                             .hold(frame("sitTurn", turn), secs: 0.9),
                                             .clip("sitTurn", from: turn, to: 0, speed: 0.9), .hub(.sit)] + away +
                (pointerSide != nil ? [] : ["lookLeft", "lookRight"]).flatMap { side -> [Step] in
                    [.clip(side, from: 0, to: last(side), speed: 1), .hold(frame(side, last(side)), secs: 0.4), .clip(side, from: last(side), to: 0, speed: 1.3)]
                }
        case "hop": return route(to: .sit) + clip("play")
        case "celebrate":
            return route(to: .sit) + [.effect { [weak self] in self?.sparkles(10, y: 110) }] + clip("play") +
                [.effect { [weak self] in self?.hearts(2); self?.sparkles(6, y: 60) }]
        case "alert": return route(to: .sit) + clip("alert")
        case "wake":
            if hub == .sleep || bridge?.clip == "sleepDown" || bridge?.clip == "wake" {
                return route(to: .sit) + [.effect { [weak self] in self?.badge("!") }]
            }
            return route(to: .sit) + [.effect { [weak self] in self?.badge("!"); self?.squash.kick(-4) },
                                      .hold("alert01", secs: 0.5)]
        default: return []
        }
    }
    private func roomyFacing(_ clip: String) -> Double {
        let want = pointerSide ?? face
        guard atlas?.clips[clip]?.fx.contains(where: { ["aura", "slashes", "twirl"].contains($0.fx) }) == true, let window else { return want }
        let x = window.convertPoint(toScreen: convert(NSPoint(x: catX, y: 0), to: nil)).x
        guard let screen = (NSScreen.screens.first { $0.frame.minX <= x && x < $0.frame.maxX && $0.frame.intersects(window.frame) }
                            ?? window.screen)?.visibleFrame else { return want }
        return Self.facing(want: want, x: x, minX: screen.minX, maxX: screen.maxX, need: Self.auraReach)
    }
    nonisolated static let auraReach: CGFloat = 400
    nonisolated static func facing(want: Double, x: CGFloat, minX: CGFloat, maxX: CGFloat, need: CGFloat) -> Double {
        let room = { (side: Double) in side > 0 ? maxX - x : x - minX }
        return room(want) >= need || room(-want) <= room(want) ? want : -want
    }
    private func clip(_ name: String) -> [Step] {
        [.clip(name, from: 0, to: (atlas?.clips[name]?.frames.count ?? 1) - 1, speed: 1)]
    }
    private func frame(_ clip: String, _ index: Int) -> String { atlas?.clips[clip]?.frames[index] ?? Self.rest }

    private func route(to target: PetHub, facing want: Double? = nil, speed: Double = 1) -> [Step] {
        var steps: [Step] = [], at = hub, f = face
        let wantsSide = target == .stand
        let turn = last("sitTurn"), rise = last("rise"), down = last("sleepDown"), around = last("turnAround")
        if let b = bridge {
            switch b.clip {
            case "sitTurn":
                steps.append(.clip("sitTurn", from: b.index, to: wantsSide ? turn : 0, speed: speed)); at = wantsSide ? .sideSit : .sit
            case "rise":
                steps.append(.clip("rise", from: b.index, to: wantsSide ? rise : 0, speed: speed)); at = wantsSide ? .stand : .sideSit
            case "sleepDown":
                if target == .sleep { steps.append(.clip("sleepDown", from: b.index, to: down, speed: speed)); at = .sleep }
                else { steps.append(.clip("wake", from: down - b.index, to: down, speed: speed)); at = .sit }
            case "wake":
                if target == .sleep { steps.append(.clip("sleepDown", from: down - b.index, to: down, speed: speed)); at = .sleep }
                else { steps.append(.clip("wake", from: b.index, to: down, speed: speed)); at = .sit }
            case "land": steps.append(.clip("land", from: b.index, to: last("land"), speed: speed)); at = .sit
            default: break
            }
            steps.append(.hub(at))
        }
        for _ in 0..<8 {
            let facingOK = want.map { $0 == f } ?? true
            if at == target && (target != .stand || facingOK) { break }
            switch (at, target) {
            case (.held, _):
                steps += [.fall(from: heldLift), .clip("land", from: 0, to: last("land"), speed: 1)]; at = .sit
            case (.sleep, _):
                steps.append(.clip("wake", from: 0, to: down, speed: speed)); at = .sit
            case (.sit, .sleep):
                steps.append(.clip("sleepDown", from: 0, to: down, speed: 1)); at = .sleep
            case (.sit, .stand):
                if !facingOK { steps.append(.flip); f = -f }
                steps.append(.clip("sitTurn", from: 0, to: turn, speed: speed)); at = .sideSit
            case (.sideSit, .stand):
                if !facingOK { steps.append(.clip("sitTurn", from: turn, to: 0, speed: speed)); at = .sit }
                else { steps.append(.clip("rise", from: 0, to: rise, speed: speed)); at = .stand }
            case (.stand, .stand):
                steps += [.clip("turnAround", from: 0, to: around, speed: speed), .flip, .clip("turnAround", from: around, to: 0, speed: speed)]
                f = -f
            case (.stand, _):
                steps.append(.clip("rise", from: rise, to: 0, speed: speed)); at = .sideSit
            case (.sideSit, _):
                steps.append(.clip("sitTurn", from: turn, to: 0, speed: speed)); at = .sit
            default: break
            }
            steps.append(.hub(at))
        }
        return steps
    }
    private func last(_ clip: String) -> Int { max(0, (atlas?.clips[clip]?.frames.count ?? 1) - 1) }
    private func enter(_ pose: Pose) {
        switch pose {
        case .attention: squash.kick(-4); badge("!")
        case .happy: squash.kick(-3); sparkles(6)
        case .sleeping: break
        case .thinking: badge("…"); nextThought = now() + 2.4
        case .idle, .blink: break
        }
    }

    func advance(to time: TimeInterval) {
        guard !suspended, time.isFinite, time >= lastTick else { return }
        let dt = min(0.05, time - lastTick); lastTick = time
        var next = PetPose(), lean = 0.0
        var finished: Motion?
        if isDragging {
            next = cycle("dangle", time - heldSince)
            next.lift = heldLift; next.pivot = Double(atlas?.frames[next.frame]?.size.height ?? 150)
            lean = clamp(-dragLean * 0.0014, -0.4, 0.4)
        } else {
            if motion == nil, let drive = drive(at: time) { motion = drive }
            if let active = motion {
                if let p = step(active, time) {
                    next = p; gaze = (0, 0); gazeLevel = 0; gazeDrawing = Self.rest; gazeTime = time; gazeFade = nil
                }
                else { finished = active; motion = nil; busyUntil = time + 0.8; next = restingPose(at: time) }
            } else {
                next = restingPose(at: time)
            }
        }
        if reduceMotion {
            squash = PetSpring(k: squash.k, c: squash.c); tilt = PetSpring(k: tilt.k, c: tilt.c)
        } else {
            squash.step(to: 0, dt: dt); tilt.step(to: lean, dt: dt)
            if !squash.settled(at: 0) || !tilt.settled(at: lean) { busyUntil = max(busyUntil, time + 0.1) }
        }
        render(next, at: time)
        if let window, let dragBounds {
            let origin = dragBounds.origin(window.frame.origin, drawing: dragDrawingBounds)
            if origin != window.frame.origin {
                window.setFrameOrigin(origin)
                onVisualBoundsChange?()
            }
            if !isDragging, motion == nil, time >= busyUntil, hub != .held,
               squash.settled(at: 0), tilt.settled(at: 0) {
                self.dragBounds?.unpinEdges()
            }
        }
        updatePointerTransparency(time)
        if let finished {
            if finished.reported < 1 { finished.progress?(1) }
            finished.completion?()
        }
        startTimer()
    }

    private func drive(at time: Double) -> Motion? {
        let target: PetHub = pose == .sleeping ? .sleep : hub == .stand && pose == .idle && time < settleAt ? .stand : .sit
        let want = pointerSide ?? face
        guard bridge != nil || hub != target || (hub == .stand && want != face) else { return nil }
        if reduceMotion { hub = target; bridge = nil; return nil }
        let steps = route(to: target, facing: want)
        return steps.isEmpty ? nil : Motion(name: nil, steps: steps, at: time)
    }

    private func step(_ m: Motion, _ time: Double) -> PetPose? {
        guard let atlas else { return nil }
        while m.index < m.steps.count {
            let t = time - m.stepStart
            switch m.steps[m.index] {
            case .flip:
                face = -face; squash.kick(2.5); m.index += 1; continue
            case .hub(let h):
                if h == .stand { settleAt = time + .random(in: 1.4...3.2) }
                hub = h; bridge = nil; m.index += 1; continue
            case .effect(let fire):
                if m.once("fx") { fire() }
                m.index += 1; continue
            case let .clip(name, from, to, speed):
                guard let clip = atlas.clips[name] else { m.index += 1; continue }
                let dir = to >= from ? 1 : -1, count = abs(to - from) + 1
                var elapsed = t, k = 0
                while k < count, elapsed >= clip.secs[from + k * dir] / speed { elapsed -= clip.secs[from + k * dir] / speed; k += 1 }
                if dir > 0 {
                    for i in from...(from + min(k, count - 1)) where m.once("\(name)\(i)") {
                        if atlas.legacyCues { cue(name, i) }
                        for effect in clip.fx where effect.at == i { run(effect, on: clip.frames[i]) }
                        if let beam = clip.beam, beam.at == i { fire(beam, from: clip.frames[i]) }
                        for warp in clip.warps where warp.at == i { onWarp?(warp, face, warp.at == clip.warps.first?.at) }
                        for dive in clip.dives where dive.at == i {
                            if dive.to == "sky", let hit = clip.fx.first(where: { $0.fx == "impact" && $0.at > i }), let window {
                                let feet = window.convertPoint(toScreen: convert(NSPoint(x: bounds.midX + shown.dx, y: ground), to: nil))
                                onQuake?(feet, clip.secs[i..<hit.at].reduce(0, +) / speed)
                            }
                            onDive?(dive.to == "sky")
                        }
                        if let blast = clip.blast, blast.at == i {
                            detonate(from: clip.frames[i], charge: clip.secs[blast.at..<blast.boom].reduce(0, +) / speed,
                                     respawn: blast.respawn.map { clip.secs[blast.at..<$0].reduce(0, +) / speed })
                        }
                    }
                }
                if k >= count { m.stepStart += (0..<count).reduce(0) { $0 + clip.secs[from + $1 * dir] / speed }; m.index += 1; continue }
                let i = from + k * dir, frac = elapsed / (clip.secs[i] / speed)
                bridge = Self.bridges.contains(name) ? (name, i) : nil
                let j = min(max(i + dir, 0), clip.frames.count - 1)
                let lift = clip.lift[i] + (clip.lift[j] - clip.lift[i]) * frac
                let scale = clip.scale[i] + (clip.scale[j] - clip.scale[i]) * frac
                return PetPose(frame: clip.frames[i], lift: lift, sx: scale, sy: scale)
            case let .hold(frame, secs):
                if t >= secs { m.stepStart += secs; m.index += 1; continue }
                return PetPose(frame: frame)
            case let .travel(run, distance, heading):
                let top = run ? Self.runSpeed : Self.walkSpeed, ramp = min(run ? 0.4 : 0.3, distance / top)
                let total = distance / top + ramp
                if t >= total || distance < 1 { report(m, 1); m.stepStart += max(0, total); m.index += 1; continue }
                let u = total - t
                let s = t < ramp ? top * t * t / (2 * ramp) : u < ramp ? distance - top * u * u / (2 * ramp) : top * ramp / 2 + top * (t - ramp)
                let speed = t < ramp ? top * t / ramp : u < ramp ? top * u / ramp : top
                report(m, clamp(s / distance))
                if run, u < ramp, let stop = atlas.clips["runStop"] {
                    let skid = Self.skidFrames(stop)
                    return PetPose(frame: stop.frames[min(skid - 1, Int((1 - u / ramp) * Double(skid)))], rot: heading * 0.22 * face)
                }
                let gallop = run && speed > 120
                let name = gallop ? "run" : "walk"
                guard let clip = atlas.clips[name] else { return nil }
                let n = clip.frames.count, travelledStep = Int(s / clip.stride), i = travelledStep % n
                let start = m.travelCue?.clip == name ? (m.travelCue!.step + 1) : travelledStep
                if start <= travelledStep {
                    for travelled in start...travelledStep {
                        let drawing = travelled % n
                        for effect in clip.fx where effect.at == drawing { self.run(effect, on: clip.frames[drawing]) }
                    }
                }
                m.travelCue = (name, travelledStep)
                if gallop, i == 0, m.once("dust\(Int(s / (clip.stride * Double(n))))") { dust(2, side: -face) }
                return PetPose(frame: clip.frames[i], rot: heading * 0.22 * face)
            case .fall(let from):
                let lift = from - 0.5 * 2400 * t * t
                if lift <= 0 {
                    m.stepStart += (2 * from / 2400).squareRoot(); m.index += 1
                    squash.kick(6); dust(5); continue
                }
                return PetPose(frame: "carry04", lift: lift)
            }
        }
        return nil
    }
    private func cycle(_ name: String, _ t: Double) -> PetPose {
        guard let clip = atlas?.clips[name], clip.duration > 0 else { return PetPose() }
        var e = t.truncatingRemainder(dividingBy: clip.duration), i = 0
        while i < clip.frames.count - 1, e >= clip.secs[i] { e -= clip.secs[i]; i += 1 }
        return PetPose(frame: clip.frames[i], sx: clip.scale[i], sy: clip.scale[i])
    }
    private func cue(_ clip: String, _ i: Int) {
        switch (clip, i) {
        case ("jump", 3): squash.kick(-4); dust(3)
        case ("jump", 8): squash.kick(5); dust(6)
        case ("land", 1): squash.kick(3)
        case ("pet", 2): hearts(3)
        case ("pet", 7): hearts(2)
        case ("poke", 1): badge("!"); squash.kick(-3); tilt.kick(2.5)
        case ("alert", 1): badge("!!"); ring(); squash.kick(-4)
        case ("alert", 7): ring()
        case ("play", 9): sparkles(8, y: 120)
        case ("sitTurn", 0), ("rise", 0): squash.kick(0.8)
        case ("rise", 3): squash.kick(1.2)
        default: break
        }
    }

    private func run(_ effect: PetAtlas.Effect, on frame: String? = nil) {
        let f = atlas?.frames[frame ?? shown.frame]
        func up(_ points: Double, lifted: Bool = false) -> Double {
            if let y = effect.y, let f { return shown.lift + f.size.height * y }
            return (lifted ? shown.lift : 0) + points
        }
        func ahead(_ points: Double) -> Double { effect.x.flatMap { x in f.map { $0.size.width * x } } ?? points }
        func spot(_ x: Double, _ y: Double, lifted: Bool = false) -> NSPoint? {
            guard !reduceMotion, let window else { return nil }
            return window.convertPoint(toScreen: convert(NSPoint(x: catX + face * ahead(x), y: ground + up(y, lifted: lifted)), to: nil))
        }
        switch effect.fx {
        case "dust": dust(effect.n ?? 6)
        case "shake": shake(Double(effect.n ?? 6))
        case "wave": wave(effect.n ?? 3, y: up(118))
        case "ring": ring(y: up(70))
        case "sparkles": sparkles(effect.n ?? 8, y: up(110))
        case "hearts": hearts(effect.n ?? 3, y: up(134))
        case "badge": badge(effect.text ?? "!", y: up(150))
        case "squash": squash.kick(Double(effect.n ?? 5))
        case "tilt": tilt.kick(Double(effect.n ?? 5) / 10 * face)
        case "twirl": if let hand = spot(45, 115, lifted: true) { onTwirl?(hand, face) }
        case "aura": if let p = spot(0, 80) { onAura?(p, face) }
        case "volt": if let p = spot(0, 90) { onVolt?(p) }
        case "impact": if let p = spot(0, 0) { onImpact?(p) }
        case "slashes": if let blade = spot(40, 90, lifted: true) { onSlashes?(blade, effect.n ?? 14, face) }
        default: break
        }
    }
    private func shake(_ strength: Double) {
        guard !reduceMotion, let layer else { return }
        let s = strength
        let jolt = CAKeyframeAnimation(keyPath: "transform.translation.x")
        jolt.values = [0, -s, s, -s * 0.7, s * 0.7, -s * 0.35, s * 0.35, 0]
        jolt.duration = 0.38
        layer.add(jolt, forKey: "shake")
    }
    private func wave(_ count: Int, y: Double = 118) {
        guard !reduceMotion else { return }
        for i in 0..<max(1, count) {
            let ring = CAShapeLayer()
            ring.fillColor = nil; ring.strokeColor = NSColor(red: 0.42, green: 0.78, blue: 1, alpha: 1).cgColor
            ring.position = CGPoint(x: catX, y: ground + y)
            effects.addSublayer(ring)
            let grow = CABasicAnimation(keyPath: "path")
            grow.fromValue = CGPath(ellipseIn: CGRect(x: -24, y: -14, width: 48, height: 28), transform: nil)
            grow.toValue = CGPath(ellipseIn: CGRect(x: -115, y: -60, width: 230, height: 120), transform: nil)
            let width = CABasicAnimation(keyPath: "lineWidth"); width.fromValue = 4; width.toValue = 0.5
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0
            let group = CAAnimationGroup(); group.animations = [grow, width, fade]; group.duration = 0.6
            group.beginTime = CACurrentMediaTime() + Double(i) * 0.16
            group.fillMode = .both; group.isRemovedOnCompletion = false
            ring.add(group, forKey: "wave")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 + Double(i) * 0.16) { [weak ring] in ring?.removeFromSuperlayer() }
        }
    }
    private func fire(_ beam: PetAtlas.Beam, from frame: String) {
        squash.kick(-7); tilt.kick(1.5)
        guard let f = atlas?.frames[frame], let window else { return }
        let mouth = NSPoint(x: bounds.midX + shown.dx + (f.size.width * (beam.x ?? 0.5) - f.anchor.x) * face,
                            y: ground + shown.lift + f.size.height * (beam.y ?? 1) - f.anchor.y)
        onBeam?(window.convertPoint(toScreen: convert(mouth, to: nil)), beam.secs, beam.tint)
    }

    private func detonate(from frame: String, charge: Double, respawn: Double?) {
        guard let f = atlas?.frames[frame], let window else { return }
        let feet = NSPoint(x: bounds.midX + shown.dx, y: ground + shown.lift)
        let body = NSPoint(x: feet.x, y: feet.y + f.size.height * 0.5)
        onBlast?(window.convertPoint(toScreen: convert(body, to: nil)), window.convertPoint(toScreen: convert(feet, to: nil)), charge, respawn)
    }

    private func restingPose(at time: Double) -> PetPose {
        switch hub {
        case .sleep:
            if time >= nextZ { nextZ = time + 1.6; floatZ() }
            return cycle("sleepLoop", time)
        case .stand: return PetPose(frame: Self.stand)
        case .held: return cycle("dangle", time)
        case .sit, .sideSit: break
        }
        switch pose {
        case .thinking:
            if time >= nextThought { nextThought = time + 2.4; badge("…") }
            return PetPose(frame: frame("lookUp", last("lookUp")), rot: atlas?.crossfade == false ? 0 : 0.03 * sin(time * 2.4))
        case .attention: return PetPose(frame: "alert01")
        case .happy: return PetPose(frame: "pet06")
        case .blink: return PetPose(frame: frame("blink", 0))
        case .idle, .sleeping: break
        }
        var target = (x: 0.0, y: 0.0)
        if let p = pointerInView() {
            let dx = p.x - catX, dy = p.y - (ground + 105)
            if hypot(dx, dy) > 30 {
                let r = max(1, hypot(dx / 150, dy / 110))
                target = (clamp(dx / 150 / r, -1, 1), clamp(dy / 110 / r, 0, 1))
            }
        }
        let ease = 1 - exp(-min(0.1, max(0, time - gazeTime)) / 0.09)
        gazeTime = time
        gaze.x += (target.x - gaze.x) * ease; gaze.y += (target.y - gaze.y) * ease
        let up = gaze.y > abs(gaze.x) * (gazeBranch == 2 ? 0.8 : 1.2)
        let branch = up ? 2 : gaze.x < 0 ? -1 : 1, amount = up ? gaze.y : abs(gaze.x)
        let painted = atlas?.crossfade == false
        let gazeFace = atlas?.frames[Self.rest]?.canMirror == false ? 1.0 : face
        let requestedSide = branch == 2 ? "lookUp" : Double(branch) * gazeFace < 0 ? "lookLeft" : "lookRight"
        let levels = painted ? last(requestedSide) : 2
        let turn = clamp((amount - 0.1) / 0.55, 0, 1) * Double(levels)
        var level = gazeLevel
        if painted {
            if time - gazeFrameTime >= 1.0 / 24 {
                if branch != gazeBranch && level > 0 { level -= 1 }
                else {
                    gazeBranch = branch
                    if turn > Double(level) + 0.62 { level = min(levels, level + 1) }
                    else if turn < Double(level) - 0.62 { level = max(0, level - 1) }
                }
                gazeFrameTime = time
            }
        } else {
            if branch != gazeBranch && level > 0 { level = turn > 0.6 ? 1 : 0 }
            else if turn > Double(level) + 0.62 { level += 1 }
            else if turn < Double(level) - 0.62 { level -= 1 }
            if level > 0 { gazeBranch = branch }
        }
        gazeLevel = level
        if time >= nextBlink { blinkUntil = time + 0.13; nextBlink = time + Double.random(in: 2.5...6) }
        let side = gazeBranch == 2 ? "lookUp" : Double(gazeBranch) * gazeFace < 0 ? "lookLeft" : "lookRight"
        let drawing = level == 0 ? Self.rest : frame(side, level)
        var pose = reduceMotion || painted ? PetPose(frame: drawing) : PetPose(frame: drawing, sy: 1 + gaze.y * 0.015, rot: -gaze.x * 0.03)
        if drawing != gazeDrawing && !reduceMotion && !painted {
            let from = gazeFade.map { time - $0.start < 0.06 ? $0.from : gazeDrawing } ?? gazeDrawing
            gazeFade = (from, time)
        }
        if painted { gazeFade = nil }
        gazeDrawing = drawing
        if let fade = gazeFade {
            let k = (time - fade.start) / 0.12
            if k >= 1 || fade.from == drawing { gazeFade = nil }
            else { pose.frame = fade.from; pose.blend = drawing; pose.blendAmount = k }
        }
        if pose.blend == nil && level == 0 && time < blinkUntil { pose.frame = frame("blink", 0) }
        return pose
    }
    private func report(_ m: Motion, _ value: Double) {
        guard value > m.reported else { return }
        m.reported = value; m.progress?(value)
    }

    private func render(_ p: PetPose, at time: Double) {
        guard let atlas, let f = atlas.frames[p.frame] ?? atlas.frames[Self.rest] else { return }
        let asleep = hub == .sleep && motion == nil && !isDragging
        let period = asleep ? 3.4 : 2.4, depth = asleep ? 0.022 : 0.012
        let breathe = reduceMotion ? 0 : sin(time * 2 * .pi / period) * depth
        let q = clamp(squash.x * 0.035, -0.22, 0.26)
        let sx = p.sx * (1 + q * 0.7) * (1 - breathe * 0.4), sy = p.sy * (1 - q) * (1 + breathe)
        func transform(for frame: PetAtlas.Frame) -> CATransform3D {
            var t = CATransform3DMakeTranslation(0, -p.pivot, 0)
            t = CATransform3DConcat(t, CATransform3DMakeScale(sx * (frame.canMirror ? face : 1), sy, 1))
            t = CATransform3DConcat(t, CATransform3DMakeRotation(p.rot + tilt.x, 0, 0, 1))
            return CATransform3DConcat(t, CATransform3DMakeTranslation(0, p.pivot, 0))
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sprite.contentsRect = f.rect
        sprite.bounds = CGRect(origin: .zero, size: f.size)
        sprite.anchorPoint = CGPoint(x: f.anchor.x / f.size.width, y: f.anchor.y / f.size.height)
        sprite.position = CGPoint(x: bounds.midX + p.dx, y: ground + p.lift)
        sprite.transform = transform(for: f)
        let height = clamp(p.lift / 150, 0, 0.7)
        groundShadow.position = CGPoint(x: bounds.midX + p.dx, y: ground)
        groundShadow.setAffineTransform(CGAffineTransform(scaleX: clamp(f.size.width / 140, 0.7, 1.3) * (1 - height * 0.8), y: 1 - height * 0.5))
        groundShadow.opacity = Float(1 - height)
        if atlas.crossfade, let name = p.blend, let g = atlas.frames[name], p.blendAmount > 0 {
            blendSprite.isHidden = false
            blendSprite.contentsRect = g.rect
            blendSprite.bounds = CGRect(origin: .zero, size: g.size)
            blendSprite.anchorPoint = CGPoint(x: g.anchor.x / g.size.width, y: g.anchor.y / g.size.height)
            blendSprite.position = sprite.position
            blendSprite.transform = transform(for: g)
            blendSprite.opacity = Float(min(1, p.blendAmount * 2))
            sprite.opacity = Float(min(1, (1 - p.blendAmount) * 2))
        } else {
            blendSprite.isHidden = true; sprite.opacity = 1
        }
        effects.frame = bounds
        CATransaction.commit()
        shown = p
        if onVisualBoundsChange != nil {
            let current = visibleSpriteBounds
            if abs(current.minX - lastReportedSpriteBounds.minX) > 1.5 ||
               abs(current.maxX - lastReportedSpriteBounds.maxX) > 1.5 ||
               abs(current.minY - lastReportedSpriteBounds.minY) > 1.5 ||
               abs(current.maxY - lastReportedSpriteBounds.maxY) > 1.5 {
                lastReportedSpriteBounds = current
                onVisualBoundsChange?()
            }
        }
    }
    var visibleSpriteBounds: NSRect {
        var rect = sprite.frame
        if !blendSprite.isHidden { rect = rect.union(blendSprite.frame) }
        return rect
    }
    var dragDrawingBounds: NSRect {
        func painted(_ name: String, on layer: CALayer) -> NSRect {
            guard let atlas, let f = atlas.frames[name] else { return layer.frame }
            let ink: NSRect
            if let cached = paintedFrames[name] { ink = cached }
            else {
                let crop = CGRect(x: (f.rect.minX * CGFloat(atlas.image.width)).rounded(),
                                  y: ((1 - f.rect.maxY) * CGFloat(atlas.image.height)).rounded(),
                                  width: (f.rect.width * CGFloat(atlas.image.width)).rounded(),
                                  height: (f.rect.height * CGFloat(atlas.image.height)).rounded())
                if let image = atlas.image.cropping(to: crop) {
                    let pixels = PetDragBounds.paintedBounds(image)
                    ink = NSRect(x: pixels.minX / CGFloat(image.width) * f.size.width,
                                 y: pixels.minY / CGFloat(image.height) * f.size.height,
                                 width: pixels.width / CGFloat(image.width) * f.size.width,
                                 height: pixels.height / CGFloat(image.height) * f.size.height)
                } else { ink = NSRect(origin: .zero, size: f.size) }
                paintedFrames[name] = ink
            }
            return layer.convert(ink, to: self.layer)
        }
        var rect = painted(shown.frame, on: sprite)
        if !blendSprite.isHidden, let name = shown.blend { rect = rect.union(painted(name, on: blendSprite)) }
        return convert(rect, to: nil)
    }
    func catRect() -> NSRect {
        guard let f = atlas?.frames[shown.frame] else { return NSRect(x: bounds.midX - 65, y: ground, width: 130, height: 128) }
        let left = face < 0 ? f.size.width - f.anchor.x : f.anchor.x
        let bottom = f.anchor.y * abs(shown.sy)
        return NSRect(x: bounds.midX + shown.dx - left, y: ground + shown.lift - bottom - 4,
                      width: f.size.width, height: f.size.height * abs(shown.sy) + 8)
    }
    func snapshot(scale: CGFloat = 1) -> CGImage? {
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard let layer, let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        return context.makeImage()
    }

    private var pointerSide: Double? {
        guard let p = pointerInView() else { return nil }
        let dx = p.x - catX, d = hypot(dx, p.y - (ground + 105))
        return d > 30 && abs(dx) > 30 ? (dx < 0 ? -1 : 1) : nil
    }
    private func pointerInView() -> NSPoint? {
        if let pointer { return pointer() }
        guard let window else { return nil }
        return convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }
    private func updatePointerTransparency(_ time: Double) {
        guard let window, !isDragging, let p = pointerInView() else { return }
        let overCat = catRect().contains(p)
        let overControls = window.contentView?.subviews.contains { view in
            view is NSButton && view.frame.contains(convert(p, to: window.contentView))
        } ?? false
        if overCat || (overControls && hovering) { hoverUntil = time + 1.2 }
        let hover = time < hoverUntil
        if hover != hovering { hovering = hover; onHover?(hover) }
        let ignore = !(overCat || (overControls && hovering))
        if window.ignoresMouseEvents != ignore { window.ignoresMouseEvents = ignore }
    }

    private func emit(_ layer: CALayer, at start: CGPoint, velocity: CGVector, gravity: Double = 0, life: Double,
                      delay: Double = 0, grow: Double = 1, spin: Double = 0) {
        guard !reduceMotion, effects.sublayers?.count ?? 0 < 80 else { return }
        layer.position = start; layer.opacity = 0
        effects.addSublayer(layer)
        let path = (0...8).map { i -> NSValue in
            let t = life * Double(i) / 8
            return NSValue(point: NSPoint(x: start.x + velocity.dx * t, y: start.y + velocity.dy * t + 0.5 * gravity * t * t))
        }
        let position = CAKeyframeAnimation(keyPath: "position"); position.values = path
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.08, 0.45, 1]
        let scale = CABasicAnimation(keyPath: "transform.scale"); scale.fromValue = 0.7; scale.toValue = grow
        let rotate = CABasicAnimation(keyPath: "transform.rotation.z"); rotate.fromValue = 0; rotate.toValue = spin * life
        let group = CAAnimationGroup()
        group.animations = [position, fade, scale, rotate]
        group.duration = life
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        group.fillMode = .both; group.isRemovedOnCompletion = false
        layer.add(group, forKey: "particle")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + life + 0.1) { [weak layer] in layer?.removeFromSuperlayer() }
    }
    private func shape(_ path: CGPath, _ color: NSColor) -> CAShapeLayer {
        let layer = CAShapeLayer(); layer.path = path; layer.fillColor = color.cgColor; return layer
    }
    private var catX: Double { bounds.midX + shown.dx }
    private func hearts(_ count: Int = 3, y: Double = 134) {
        for i in 0..<count {
            let s = Double.random(in: 7...11), path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: -0.9 * s))
            path.addCurve(to: CGPoint(x: 0, y: 0.45 * s), control1: CGPoint(x: -1.6 * s, y: 0.2 * s), control2: CGPoint(x: -0.6 * s, y: 1.3 * s))
            path.addCurve(to: CGPoint(x: 0, y: -0.9 * s), control1: CGPoint(x: 0.6 * s, y: 1.3 * s), control2: CGPoint(x: 1.6 * s, y: 0.2 * s))
            emit(shape(path, NSColor(red: 1, green: 0.36, blue: 0.54, alpha: 1)),
                 at: CGPoint(x: catX + .random(in: -26...26), y: ground + y),
                 velocity: CGVector(dx: .random(in: -14...14), dy: .random(in: 40...60)), life: 1.3, delay: Double(i) * 0.12,
                 spin: .random(in: -0.3...0.3))
        }
    }
    private func sparkles(_ count: Int = 8, y: Double = 90) {
        for _ in 0..<count {
            let s = Double.random(in: 4...9), path = CGMutablePath()
            for j in 0..<8 {
                let r = j % 2 == 1 ? s * 0.3 : s, a = Double(j) * .pi / 4
                let point = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if j == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            let angle = Double.random(in: 0...(2 * .pi)), speed = Double.random(in: 60...140)
            emit(shape(path, NSColor(red: 1, green: 0.79, blue: 0.24, alpha: 1)), at: CGPoint(x: catX, y: ground + y),
                 velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed + 30), gravity: -160,
                 life: .random(in: 0.5...0.9), spin: 4)
        }
    }
    private func dust(_ count: Int = 5, side: Double = 0) {
        for i in 0..<count {
            let dir = side != 0 ? side : (i % 2 == 1 ? 1.0 : -1.0), r = Double.random(in: 3.5...6.5)
            emit(shape(CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil),
                       NSColor(red: 0.47, green: 0.43, blue: 0.39, alpha: 0.45)),
                 at: CGPoint(x: catX + dir * .random(in: 20...50), y: ground + 4),
                 velocity: CGVector(dx: dir * .random(in: 20...60), dy: .random(in: 6...18)), life: .random(in: 0.4...0.7), grow: 2.5)
        }
    }
    private func text(_ string: String, size: CGFloat, color: NSColor) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = string; layer.font = NSFont.systemFont(ofSize: size, weight: .heavy); layer.fontSize = size
        layer.foregroundColor = color.cgColor; layer.alignmentMode = .center
        layer.contentsScale = window?.backingScaleFactor ?? 2
        layer.bounds = CGRect(x: 0, y: 0, width: size * 2, height: size * 1.3)
        return layer
    }
    private func floatZ() {
        emit(text("z", size: 13, color: NSColor(red: 0.36, green: 0.44, blue: 0.59, alpha: 1)),
             at: CGPoint(x: catX + 30 * face, y: ground + 70), velocity: CGVector(dx: 16 * face, dy: 26), life: 2.2, grow: 1.7)
    }
    private func ring(y: Double = 70) {
        guard !reduceMotion else { return }
        let layer = CAShapeLayer()
        layer.fillColor = nil; layer.strokeColor = NSColor(red: 0.9, green: 0.28, blue: 0.3, alpha: 1).cgColor
        layer.position = CGPoint(x: catX, y: ground + y)
        effects.addSublayer(layer)
        let grow = CABasicAnimation(keyPath: "path")
        grow.fromValue = CGPath(ellipseIn: CGRect(x: -30, y: -30, width: 60, height: 60), transform: nil)
        grow.toValue = CGPath(ellipseIn: CGRect(x: -100, y: -100, width: 200, height: 200), transform: nil)
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let width = CABasicAnimation(keyPath: "lineWidth"); width.fromValue = 3; width.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        let group = CAAnimationGroup(); group.animations = [grow, width, fade]; group.duration = 0.7
        group.fillMode = .forwards; group.isRemovedOnCompletion = false
        layer.add(group, forKey: "ring")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak layer] in layer?.removeFromSuperlayer() }
    }
    private func badge(_ kind: String, y: Double = 150) {
        guard !reduceMotion else { return }
        effects.sublayers?.filter { $0.name == "badge" }.forEach { $0.removeFromSuperlayer() }
        let container = CALayer(); container.name = "badge"
        container.position = CGPoint(x: catX + 30, y: ground + y)
        let life = kind == "…" ? 2.6 : 1.4
        if kind == "…" {
            let bubble = CAShapeLayer()
            bubble.path = CGPath(roundedRect: CGRect(x: -22, y: -13, width: 44, height: 26), cornerWidth: 13, cornerHeight: 13, transform: nil)
            bubble.fillColor = NSColor.white.cgColor
            bubble.strokeColor = NSColor(red: 0.79, green: 0.82, blue: 0.86, alpha: 1).cgColor
            container.addSublayer(bubble)
            for j in 0..<3 {
                let dot = shape(CGPath(ellipseIn: CGRect(x: -3.2, y: -3.2, width: 6.4, height: 6.4), transform: nil),
                                NSColor(red: 0.18, green: 0.44, blue: 0.42, alpha: 1))
                dot.position = CGPoint(x: -10 + j * 10, y: 0)
                let blink = CAKeyframeAnimation(keyPath: "opacity")
                blink.values = [0.3, 1, 0.3]; blink.keyTimes = [0, 0.33, 0.66]
                blink.duration = 1; blink.repeatCount = .infinity
                blink.beginTime = dot.convertTime(CACurrentMediaTime(), from: nil) + Double(j) / 3
                blink.fillMode = .backwards
                dot.add(blink, forKey: "blink")
                container.addSublayer(dot)
            }
        } else {
            let urgent = kind == "!!"
            container.addSublayer(shape(CGPath(ellipseIn: CGRect(x: -13, y: -13, width: 26, height: 26), transform: nil),
                                        urgent ? NSColor(red: 0.9, green: 0.28, blue: 0.3, alpha: 1) : NSColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 1)))
            let label = text(kind, size: 15, color: .white)
            label.position = CGPoint(x: 0, y: -1)
            container.addSublayer(label)
        }
        effects.addSublayer(container)
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.2, 1.35, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.25
        let rise = CABasicAnimation(keyPath: "position.y"); rise.fromValue = ground + y - 8; rise.toValue = ground + y; rise.duration = 0.25
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        fade.beginTime = life - 0.3; fade.duration = 0.3; fade.fillMode = .forwards
        let group = CAAnimationGroup(); group.animations = [pop, rise, fade]; group.duration = life
        group.fillMode = .forwards; group.isRemovedOnCompletion = false
        container.add(group, forKey: "badge")
        DispatchQueue.main.asyncAfter(deadline: .now() + life + 0.05) { [weak container] in container?.removeFromSuperlayer() }
    }

    override func accessibilityPerformPress() -> Bool {
        if let onTouch { onTouch(.head) } else { onPet?() }
        return true
    }
    override func rightMouseDown(with event: NSEvent) { onMenu?(event) }
    override func mouseDown(with event: NSEvent) {
        beginDrag(at: NSEvent.mouseLocation)
    }
    func beginDrag(at mouse: NSPoint) {
        guard let window else { return }
        if motion?.moving == true { onMove?() }
        dragBounds = nil
        dragStart = (mouse, window.frame.origin)
        dragSample = (now(), mouse.x); dragLean = 0
        isDragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? window?.screen
        guard let area = screen?.visibleFrame else { return }
        drag(to: mouse, in: area)
    }
    func drag(to mouse: NSPoint, in area: NSRect) {
        guard let window, var start = dragStart else { return }
        guard isDragging || hypot(mouse.x - start.mouse.x, mouse.y - start.mouse.y) >= 4 else { return }
        if !isDragging {
            isDragging = true; motion = nil; bridge = nil; hub = .held; heldSince = now(); squash.kick(-5)
            let grab = convert(window.convertPoint(fromScreen: start.mouse), from: nil).y
            let top = ground + heldLift + (atlas?.frames["carry00"]?.size.height ?? 160) - 10
            start.origin.y += grab - top; dragStart = start
            onMove?(); onTouch?(.pickup); startTimer()
            advance(to: now())
        }
        let time = now(), elapsed = max(1.0 / 120, time - dragSample.time)
        dragLean = dragLean * 0.7 + (mouse.x - dragSample.x) / elapsed * 0.3
        dragSample = (time, mouse.x)
        let origin = NSPoint(x: start.origin.x + mouse.x - start.mouse.x, y: start.origin.y + mouse.y - start.mouse.y)
        dragBounds = PetDragBounds(area: area)
        window.setFrameOrigin(dragBounds!.origin(origin, drawing: dragDrawingBounds))
    }
    override func mouseUp(with event: NSEvent) {
        if endDrag() { return }
        if let onTouch {
            let local = convert(event.locationInWindow, from: nil), rect = catRect()
            onTouch(local.y > rect.minY + rect.height * 0.55 ? .head : .body)
        } else { onPet?() }
    }
    @discardableResult
    func endDrag() -> Bool {
        guard dragStart != nil else { return true }
        let wasDragging = isDragging
        if wasDragging, let window { dragBounds?.pinEdges(origin: window.frame.origin, drawing: dragDrawingBounds) }
        dragStart = nil; isDragging = false; dragLean = 0
        if wasDragging {
            onTouch?(.putDown)
            if motion == nil { play("affection", touch: .putDown) }
        }
        return wasDragging
    }
}
