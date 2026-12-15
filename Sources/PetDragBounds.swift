import AppKit

struct PetDragBounds {
    let area: NSRect
    var left = false, right = false, bottom = false, top = false

    init(area: NSRect) { self.area = area.insetBy(dx: 4, dy: 4) }

    func origin(_ proposed: NSPoint, drawing: NSRect) -> NSPoint {
        let minX = ceil(area.minX - drawing.minX), maxX = floor(area.maxX - drawing.maxX)
        let minY = ceil(area.minY - drawing.minY), maxY = floor(area.maxY - drawing.maxY)
        return NSPoint(x: left ? minX : right ? maxX : min(max(proposed.x, minX), max(minX, maxX)),
                       y: bottom ? minY : top ? maxY : min(max(proposed.y, minY), max(minY, maxY)))
    }

    mutating func pinEdges(origin: NSPoint, drawing: NSRect) {
        let placed = drawing.offsetBy(dx: origin.x, dy: origin.y)
        left = abs(placed.minX - area.minX) < 1
        right = abs(placed.maxX - area.maxX) < 1
        bottom = abs(placed.minY - area.minY) < 1
        top = abs(placed.maxY - area.maxY) < 1
    }

    mutating func unpinEdges() {
        left = false; right = false; bottom = false; top = false
    }

    static func paintedBounds(_ image: CGImage) -> NSRect {
        let width = image.width, height = image.height
        let fallback = NSRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return fallback }
        context.draw(image, in: fallback)
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * context.bytesPerRow + x * 4 + 3] > 8 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return fallback }
        return NSRect(x: minX, y: height - maxY - 1, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
