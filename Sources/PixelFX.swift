import AppKit
import QuartzCore

@MainActor
final class PixelFX {
    static let names = ["slash", "spin", "disc", "impact", "lightning", "plasma-blue", "plasma-red"]
    private static var cache: [String: PixelFX] = [:]
    private struct Sheet: Decodable {
        struct Entry: Decodable {
            struct Rect: Decodable { let x, y, w, h: Int }
            let frame: Rect
        }
        struct Meta: Decodable {
            struct Size: Decodable { let w, h: Int }
            struct Info: Decodable { let fps: Double; let pivot: [Double] }
            let size: Size
            let pixelfx: Info
        }
        let frames: [Entry]
        let meta: Meta
    }
    let image: CGImage
    let rects: [CGRect]
    let size: CGSize
    let pivot: CGPoint
    let duration: Double

    static func load(_ name: String) -> PixelFX? {
        guard names.contains(name) else { return nil }
        if let cached = cache[name] { return cached }
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("Effects/PixelFX"),
              let fx = PixelFX(directory: root, name: name) else { return nil }
        cache[name] = fx
        return fx
    }

    init?(directory: URL, name: String) {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name + ".json")),
              let sheet = try? JSONDecoder().decode(Sheet.self, from: data),
              let image = NSImage(contentsOf: directory.appendingPathComponent(name + ".png"))?
                .cgImage(forProposedRect: nil, context: nil, hints: nil),
              sheet.meta.size.w == image.width, sheet.meta.size.h == image.height,
              image.width <= 4096, image.height <= 4096,
              !sheet.frames.isEmpty, sheet.frames.count <= 256,
              sheet.meta.pixelfx.fps.isFinite, (1...60).contains(sheet.meta.pixelfx.fps),
              sheet.meta.pixelfx.pivot.count == 2,
              sheet.meta.pixelfx.pivot.allSatisfy(\.isFinite),
              let first = sheet.frames.first?.frame,
              sheet.frames.allSatisfy({ e in
                  let f = e.frame
                  return f.w == first.w && f.h == first.h && f.w > 0 && f.h > 0 &&
                    f.x >= 0 && f.y >= 0 && f.x <= image.width - f.w && f.y <= image.height - f.h
              }) else { return nil }
        self.image = image
        size = CGSize(width: first.w, height: first.h)
        pivot = CGPoint(x: sheet.meta.pixelfx.pivot[0], y: Double(first.h) - sheet.meta.pixelfx.pivot[1])
        guard (0...size.width).contains(pivot.x), (0...size.height).contains(pivot.y) else { return nil }
        let w = Double(image.width), h = Double(image.height)
        rects = sheet.frames.map { e in
            let f = e.frame
            return CGRect(x: Double(f.x) / w, y: 1 - Double(f.y + f.h) / h,
                          width: Double(f.w) / w, height: Double(f.h) / h)
        }
        duration = Double(rects.count) / sheet.meta.pixelfx.fps
    }

    func layer(at point: CGPoint, scale: CGFloat, face: Double = 1,
               start: CFTimeInterval = CACurrentMediaTime(), seconds: Double? = nil,
               travel: CGFloat = 0) -> CALayer {
        let life = seconds ?? duration
        let layer = CALayer(); layer.name = "pixelfx"
        layer.contents = image; layer.contentsRect = rects[0]
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.anchorPoint = CGPoint(x: pivot.x / size.width, y: pivot.y / size.height)
        layer.position = point
        layer.setAffineTransform(CGAffineTransform(scaleX: (face < 0 ? -1 : 1) * scale, y: scale))
        layer.magnificationFilter = .nearest; layer.minificationFilter = .nearest
        layer.opacity = 0
        let frames = CAKeyframeAnimation(keyPath: "contentsRect")
        frames.values = rects.map { NSValue(rect: $0) }
        frames.keyTimes = rects.indices.map { NSNumber(value: Double($0) / Double(rects.count)) }
        frames.calculationMode = .discrete; frames.duration = life
        frames.beginTime = start; frames.fillMode = .forwards; frames.isRemovedOnCompletion = false
        layer.add(frames, forKey: "pixelfx.frames")
        let visibility = CAKeyframeAnimation(keyPath: "opacity")
        visibility.values = [0, 1, 1, 0]; visibility.keyTimes = [0, 0.015, 0.8, 1]
        visibility.beginTime = start; visibility.duration = life
        visibility.fillMode = .forwards; visibility.isRemovedOnCompletion = false
        layer.add(visibility, forKey: "pixelfx.visibility")
        if travel != 0 {
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = point.x; move.toValue = point.x + (face < 0 ? -travel : travel)
            move.beginTime = start; move.duration = life
            move.timingFunction = CAMediaTimingFunction(name: .easeIn)
            move.fillMode = .forwards; move.isRemovedOnCompletion = false
            layer.add(move, forKey: "pixelfx.travel")
        }
        return layer
    }
}

@MainActor
extension PetApp {
    @discardableResult
    func showPixelFX(_ name: String, at point: NSPoint, face: Double = 1, count: Int = 1,
                     scale: CGFloat = 3, seconds: Double? = nil, travel: CGFloat = 0) -> Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let fx = PixelFX.load(name),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? pet.screen else { return false }
        pixelFXPanels.removeAll { !$0.isVisible }
        while pixelFXPanels.count >= 4 { pixelFXPanels.removeFirst().close() }
        let panel = floating(size: screen.frame.size); panel.ignoresMouseEvents = true
        panel.setFrameOrigin(screen.frame.origin)
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)); view.wantsLayer = true
        panel.contentView = view
        let root = view.layer!; root.masksToBounds = true
        let local = CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY)
        let now = CACurrentMediaTime(), life = seconds ?? fx.duration, n = min(4, max(1, count))
        for index in 0..<n {
            let layer = fx.layer(at: local, scale: scale, face: face,
                                 start: now + Double(index) * 0.09, seconds: life, travel: travel)
            if name == "slash" { layer.transform = CATransform3DRotate(layer.transform, CGFloat(index) * 0.45, 0, 0, 1) }
            root.addSublayer(layer)
        }
        panel.order(.above, relativeTo: pet.windowNumber)
        pixelFXPanels.append(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + life + Double(n - 1) * 0.09 + 0.05) { [weak self, weak panel] in
            guard let panel else { return }
            panel.close()
            self?.pixelFXPanels.removeAll { $0 === panel }
        }
        return true
    }
}
