import SwiftUI

enum ChartStyle: String, CaseIterable, Identifiable {
    case donut, sunburst, treemap, bars
    var id: String { rawValue }

    var title: String {
        switch self {
        case .donut: return "Donut"
        case .sunburst: return "Sunburst"
        case .treemap: return "Treemap"
        case .bars: return "Bars"
        }
    }

    var symbol: String {
        switch self {
        case .donut: return "chart.pie.fill"
        case .sunburst: return "sun.max.fill"
        case .treemap: return "square.grid.2x2.fill"
        case .bars: return "chart.bar.fill"
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.24, green: 0.42, blue: 1.0)
    static let surface = Color.white.opacity(0.06)
    static let hairline = Color.white.opacity(0.09)
    static let text = Color(white: 0.92)
    static let secondary = Color(white: 0.56)
    static let tertiary = Color(white: 0.34)
    static let danger = Color(red: 0.94, green: 0.27, blue: 0.27)
    static let success = Color(red: 0.06, green: 0.73, blue: 0.51)
    static let warning = Color(red: 0.96, green: 0.62, blue: 0.04)

    static let palette: [Color] = [
        Color(red: 0.24, green: 0.42, blue: 1.00),
        Color(red: 0.13, green: 0.76, blue: 0.93),
        Color(red: 0.06, green: 0.73, blue: 0.51),
        Color(red: 0.64, green: 0.90, blue: 0.21),
        Color(red: 0.96, green: 0.62, blue: 0.04),
        Color(red: 0.98, green: 0.45, blue: 0.09),
        Color(red: 0.94, green: 0.27, blue: 0.27),
        Color(red: 0.93, green: 0.28, blue: 0.60),
        Color(red: 0.66, green: 0.33, blue: 0.97),
        Color(red: 0.39, green: 0.40, blue: 0.95),
        Color(red: 0.08, green: 0.72, blue: 0.65),
    ]
    static let other = Color(white: 0.30)
    static let small = Color(white: 0.40)
    static let system = Color(white: 0.52)
}

struct ChartSlice: Identifiable {
    let id: String
    let node: FileNode?
    let name: String
    let size: Int64
    let color: Color
    let fraction: Double
}

enum SliceBuilder {
    static let otherKey = "other"

    static func slices(for node: FileNode, limit: Int = 11) -> [ChartSlice] {
        let kids = node.children.filter { $0.size > 0 }
        let total = Double(max(kids.reduce(0) { $0 + $1.size }, 1))
        var out: [ChartSlice] = []
        var colorIndex = 0
        let shown = kids.count > limit ? Array(kids.prefix(limit - 1)) : kids
        for k in shown {
            out.append(ChartSlice(id: k.key, node: k, name: k.displayName, size: k.size,
                             color: color(for: k, index: &colorIndex), fraction: Double(k.size) / total))
        }
        if kids.count > limit {
            let rest = kids.dropFirst(limit - 1).reduce(Int64(0)) { $0 + $1.size }
            out.append(ChartSlice(id: otherKey, node: nil, name: "\(kids.count - limit + 1) more items", size: rest,
                             color: Theme.other, fraction: Double(rest) / total))
        }
        return out
    }

    private static func color(for node: FileNode, index: inout Int) -> Color {
        switch node.kind {
        case .smallItems: return Theme.small
        case .systemData: return Theme.system
        default:
            defer { index += 1 }
            return Theme.palette[index % Theme.palette.count]
        }
    }

    /// Color for any child of `node`, matching the chart. Children rolled into
    /// "Other" share its gray.
    static func colorMap(_ slices: [ChartSlice]) -> [String: Color] {
        Dictionary(uniqueKeysWithValues: slices.map { ($0.id, $0.color) })
    }
}

/// A slice placed on a ring, angles in radians clockwise from 12 o'clock.
struct Arc: Identifiable {
    let slice: ChartSlice
    let start: Double
    let end: Double
    let inner: CGFloat
    let outer: CGFloat
    var id: String { slice.id + "@\(inner)" }

    func contains(angle: Double, radius: CGFloat) -> Bool {
        radius >= inner && radius <= outer && angle >= start && angle < end
    }
}

enum Polar {
    /// Angle (0 at 12 o'clock, clockwise) and radius as a fraction of `rect`'s half width.
    static func locate(_ p: CGPoint, in rect: CGRect) -> (angle: Double, radius: CGFloat) {
        let dx = p.x - rect.midX
        let dy = p.y - rect.midY
        var a = atan2(Double(dy), Double(dx)) + .pi / 2
        if a < 0 { a += 2 * .pi }
        let r = sqrt(dx * dx + dy * dy) / (rect.width / 2)
        return (a, r)
    }

    static func arcs(_ slices: [ChartSlice], from start: Double = 0, to end: Double = 2 * .pi,
                     inner: CGFloat, outer: CGFloat) -> [Arc] {
        var cursor = start
        let span = end - start
        return slices.map { s in
            let a = Arc(slice: s, start: cursor, end: cursor + span * s.fraction, inner: inner, outer: outer)
            cursor = a.end
            return a
        }
    }
}

struct RingSector: Shape {
    var start: Double
    var end: Double
    var inner: CGFloat
    var outer: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(inner, outer) }
        set { inner = newValue.first; outer = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let a0 = Angle(radians: start - .pi / 2)
        let a1 = Angle(radians: end - .pi / 2)
        var p = Path()
        p.addArc(center: c, radius: r * outer, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: c, radius: r * inner, startAngle: a1, endAngle: a0, clockwise: true)
        p.closeSubpath()
        return p
    }
}

enum Treemap {
    /// Squarified treemap (Bruls, Huizing, van Wijk). Values must be sorted
    /// largest first.
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 1, rect.height > 1 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { max($0 * scale, 0.0001) }
        var remaining = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            var row = [areas[i]]
            var j = i + 1
            while j < areas.count {
                let next = row + [areas[j]]
                if worst(next, side) <= worst(row, side) { row = next; j += 1 } else { break }
            }
            let sum = row.reduce(0, +)
            if remaining.width >= remaining.height {
                let w = CGFloat(sum / Double(remaining.height))
                var y = remaining.minY
                for (k, a) in row.enumerated() {
                    let h = CGFloat(a) / w
                    result[i + k] = CGRect(x: remaining.minX, y: y, width: w, height: h)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + w, y: remaining.minY, width: max(remaining.width - w, 0), height: remaining.height)
            } else {
                let h = CGFloat(sum / Double(remaining.width))
                var x = remaining.minX
                for (k, a) in row.enumerated() {
                    let w = CGFloat(a) / h
                    result[i + k] = CGRect(x: x, y: remaining.minY, width: w, height: h)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + h, width: remaining.width, height: max(remaining.height - h, 0))
            }
            i = j
        }
        return result
    }

    private static func worst(_ row: [Double], _ side: Double) -> Double {
        let s = row.reduce(0, +)
        guard let mx = row.max(), let mn = row.min(), s > 0, mn > 0 else { return .infinity }
        let w2 = side * side
        return max(w2 * mx / (s * s), (s * s) / (w2 * mn))
    }
}
