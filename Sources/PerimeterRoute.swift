import Foundation
import CoreGraphics

struct PerimeterRoute {
    struct Sample { let point: CGPoint; let leftward: Bool }
    private struct Vertex: Hashable { let x: Int; let y: Int }
    private struct Edge { let from: Vertex; let to: Vertex }
    let screens: [CGRect]
    let points: [CGPoint]
    let length: CGFloat
    let componentCount: Int
    let halfWidth: CGFloat
    let above: CGFloat
    let below: CGFloat

    init?(screens input: [CGRect], bodySize: CGSize, bottomInset: CGFloat = 18,
          startNear: CGPoint? = nil) {
        var screens: [CGRect] = []
        for rect in input where rect.width > 0 && rect.height > 0 && !screens.contains(rect) { screens.append(rect) }
        guard !screens.isEmpty, bodySize.width > 0, bodySize.height > 0 else { return nil }
        let halfWidth = bodySize.width / 2 + 12, above = bodySize.height + 12, below = bottomInset
        let xs = Array(Set(screens.flatMap { [$0.minX - halfWidth, $0.minX + halfWidth,
                                             $0.maxX - halfWidth, $0.maxX + halfWidth] })).sorted()
        let ys = Array(Set(screens.flatMap { [$0.minY - above, $0.minY + below,
                                             $0.maxY - above, $0.maxY + below] })).sorted()
        guard xs.count > 1, ys.count > 1 else { return nil }
        let width = xs.count - 1, height = ys.count - 1
        var occupied = Array(repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let p = CGPoint(x: (xs[x] + xs[x + 1]) / 2, y: (ys[y] + ys[y + 1]) / 2)
                let footprint = CGRect(x: p.x - halfWidth, y: p.y - below,
                                       width: halfWidth * 2, height: above + below)
                occupied[y * width + x] = Self.covered(footprint, by: screens)
            }
        }
        func filled(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && x < width && y >= 0 && y < height && occupied[y * width + x]
        }
        var edges: [Edge] = []
        for y in 0..<height {
            for x in 0..<width where filled(x, y) {
                if !filled(x, y - 1) { edges.append(Edge(from: Vertex(x: x, y: y), to: Vertex(x: x + 1, y: y))) }
                if !filled(x + 1, y) { edges.append(Edge(from: Vertex(x: x + 1, y: y), to: Vertex(x: x + 1, y: y + 1))) }
                if !filled(x, y + 1) { edges.append(Edge(from: Vertex(x: x + 1, y: y + 1), to: Vertex(x: x, y: y + 1))) }
                if !filled(x - 1, y) { edges.append(Edge(from: Vertex(x: x, y: y + 1), to: Vertex(x: x, y: y))) }
            }
        }
        var outgoing: [Vertex: [Int]] = [:]
        for (index, edge) in edges.enumerated() { outgoing[edge.from, default: []].append(index) }
        func point(_ vertex: Vertex) -> CGPoint { CGPoint(x: xs[vertex.x], y: ys[vertex.y]) }
        func turn(_ previous: Edge, _ next: Edge) -> Int {
            let a = CGPoint(x: previous.to.x - previous.from.x, y: previous.to.y - previous.from.y)
            let b = CGPoint(x: next.to.x - next.from.x, y: next.to.y - next.from.y)
            let cross = a.x * b.y - a.y * b.x, dot = a.x * b.x + a.y * b.y
            return cross < 0 ? 0 : dot > 0 ? 1 : cross > 0 ? 2 : 3
        }
        var used: Set<Int> = [], loops: [[CGPoint]] = []
        for first in edges.indices where !used.contains(first) {
            var index = first, loop = [point(edges[first].from)]
            while !used.contains(index) {
                used.insert(index)
                let edge = edges[index]; loop.append(point(edge.to))
                if edge.to == edges[first].from { break }
                let candidates = (outgoing[edge.to] ?? []).filter { !used.contains($0) }
                guard let next = candidates.min(by: { turn(edge, edges[$0]) < turn(edge, edges[$1]) }) else { break }
                index = next
            }
            guard loop.first == loop.last, loop.count >= 4 else { continue }
            let area = zip(loop, loop.dropFirst()).reduce(CGFloat(0)) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            if area > 0 { loops.append(Self.simplified(loop)) }
        }
        guard !loops.isEmpty else { return nil }
        let contourCount = loops.count
        let near = startNear ?? CGPoint(x: screens.map(\.maxX).max()!, y: screens.map(\.minY).min()!)
        var cursor = near, points: [CGPoint] = []
        while !loops.isEmpty {
            let choices = loops.map { Self.rotated($0, nearest: cursor) }
            let selected = choices.indices.min { Self.distance(choices[$0][0], cursor) < Self.distance(choices[$1][0], cursor) }!
            let loop = choices[selected]
            if points.isEmpty { points = loop } else { points.append(contentsOf: loop) }
            cursor = loop.last!; loops.remove(at: selected)
        }
        if points.last != points.first { points.append(points[0]) }
        let length = zip(points, points.dropFirst()).reduce(CGFloat(0)) { $0 + Self.distance($1.0, $1.1) }
        guard length > 0 else { return nil }
        self.screens = screens; self.points = points; self.length = length
        self.componentCount = contourCount
        self.halfWidth = halfWidth; self.above = above; self.below = below
    }

    func sample(_ progress: Double) -> Sample {
        var remaining = CGFloat(min(1, max(0, progress))) * length
        for i in 0..<points.count - 1 {
            let a = points[i], b = points[i + 1], d = Self.distance(a, b)
            guard d > 0 else { continue }
            if remaining <= d || i == points.count - 2 {
                let t = min(1, remaining / d)
                var dx = b.x - a.x
                if abs(dx) < 0.001 {
                    for offset in 1..<points.count {
                        let previous = (i - offset + points.count - 1) % (points.count - 1)
                        let candidate = points[previous + 1].x - points[previous].x
                        if abs(candidate) > 0.001 { dx = candidate; break }
                    }
                }
                return Sample(point: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), leftward: dx < 0)
            }
            remaining -= d
        }
        return Sample(point: points[0], leftward: false)
    }

    func footprint(at p: CGPoint) -> CGRect {
        CGRect(x: p.x - halfWidth, y: p.y - below, width: halfWidth * 2, height: above + below)
    }

    static func covered(_ rect: CGRect, by screens: [CGRect]) -> Bool {
        var uncovered = [rect]
        for screen in screens {
            var next: [CGRect] = []
            for piece in uncovered {
                let hit = piece.intersection(screen)
                if hit.isNull || hit.width <= 0 || hit.height <= 0 { next.append(piece); continue }
                if hit.minY > piece.minY { next.append(CGRect(x: piece.minX, y: piece.minY, width: piece.width, height: hit.minY - piece.minY)) }
                if hit.maxY < piece.maxY { next.append(CGRect(x: piece.minX, y: hit.maxY, width: piece.width, height: piece.maxY - hit.maxY)) }
                if hit.minX > piece.minX { next.append(CGRect(x: piece.minX, y: hit.minY, width: hit.minX - piece.minX, height: hit.height)) }
                if hit.maxX < piece.maxX { next.append(CGRect(x: hit.maxX, y: hit.minY, width: piece.maxX - hit.maxX, height: hit.height)) }
            }
            uncovered = next.filter { $0.width > 0.0001 && $0.height > 0.0001 }
            if uncovered.isEmpty { return true }
        }
        return uncovered.isEmpty
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    private static func simplified(_ closed: [CGPoint]) -> [CGPoint] {
        let vertices = Array(closed.dropLast())
        let result = vertices.indices.compactMap { i -> CGPoint? in
            let a = vertices[(i + vertices.count - 1) % vertices.count], b = vertices[i], c = vertices[(i + 1) % vertices.count]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            return abs(cross) < 0.0001 ? nil : b
        }
        return result.isEmpty ? closed : result + [result[0]]
    }
    private static func rotated(_ closed: [CGPoint], nearest p: CGPoint) -> [CGPoint] {
        let vertices = Array(closed.dropLast())
        let index = vertices.indices.min { distance(vertices[$0], p) < distance(vertices[$1], p) }!
        let result = Array(vertices[index...]) + Array(vertices[..<index])
        return result + [result[0]]
    }
}
