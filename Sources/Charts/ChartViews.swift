import SwiftUI

struct ChartView: View {
    let style: ChartStyle
    let focus: FileNode
    let slices: [ChartSlice]

    var body: some View {
        switch style {
        case .donut: DonutChart(focus: focus, slices: slices)
        case .sunburst: SunburstChart(focus: focus, slices: slices)
        case .treemap: TreemapChart(slices: slices)
        case .bars: BarsChart(slices: slices)
        }
    }
}

/// Shared hover and click handling for the charts that hit-test by geometry.
private struct ChartInteraction: ViewModifier {
    @EnvironmentObject private var store: StorageStore
    let hit: (CGPoint) -> ChartSlice?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let key = hit(p)?.id
                    if store.hoveredKey != key { store.hoveredKey = key }
                case .ended:
                    store.hoveredKey = nil
                }
            }
            .gesture(SpatialTapGesture().onEnded { value in
                store.activate(hit(value.location)?.node)
            })
    }
}

private struct CenterLabel: View {
    @EnvironmentObject private var store: StorageStore
    let focus: FileNode
    let slices: [ChartSlice]
    var compact = false

    var body: some View {
        let hovered = slices.first { $0.id == store.hoveredKey }
        let name = hovered?.name ?? store.selected?.displayName ?? focus.displayName
        let size = hovered?.size ?? store.selected?.size ?? focus.size
        VStack(spacing: 3) {
            Text(Bytes.format(size))
                .font(.system(size: compact ? 17 : 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Text(name)
                .font(.system(size: compact ? 10 : 12))
                .foregroundStyle(Theme.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let hovered, let node = hovered.node, node.canDrill, !compact {
                Text("Click to open")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: compact ? 84 : 130)
        .allowsHitTesting(false)
    }
}

struct DonutChart: View {
    @EnvironmentObject private var store: StorageStore
    let focus: FileNode
    let slices: [ChartSlice]

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let rect = CGRect(x: (geo.size.width - side) / 2, y: (geo.size.height - side) / 2, width: side, height: side)
            let arcs = Polar.arcs(slices, inner: 0.58, outer: 0.94)
            ZStack {
                ForEach(arcs) { arc in
                    let hot = store.hoveredKey == arc.slice.id || (store.selected != nil && store.selected === arc.slice.node)
                    let dim = store.hoveredKey != nil && !hot
                    let shape = RingSector(start: arc.start, end: arc.end, inner: arc.inner, outer: hot ? 1.0 : arc.outer)
                    shape.fill(arc.slice.color.opacity(dim ? 0.55 : 1))
                        .overlay(shape.stroke(Color.black, lineWidth: 2))
                        .frame(width: side, height: side)
                        .position(x: rect.midX, y: rect.midY)
                }
                CenterLabel(focus: focus, slices: slices)
                    .position(x: rect.midX, y: rect.midY)
            }
            .modifier(ChartInteraction { p in
                let (a, r) = Polar.locate(p, in: rect)
                return arcs.first { $0.contains(angle: a, radius: min(r, 0.99)) && r <= 1.0 }?.slice
            })
            .animation(.easeOut(duration: 0.16), value: store.hoveredKey)
        }
    }
}

struct SunburstChart: View {
    @EnvironmentObject private var store: StorageStore
    let focus: FileNode
    let slices: [ChartSlice]

    private func rings() -> [Arc] {
        let inner = Polar.arcs(slices, inner: 0.30, outer: 0.62)
        var outer: [Arc] = []
        for arc in inner {
            guard let node = arc.slice.node, !node.children.isEmpty, arc.end - arc.start > 0.03 else { continue }
            let subs = SliceBuilder.slices(for: node, limit: 7).enumerated().map { i, s in
                ChartSlice(id: s.id, node: s.node, name: s.name, size: s.size,
                      color: arc.slice.color.opacity(0.88 - Double(i) * 0.07), fraction: s.fraction)
            }
            outer += Polar.arcs(subs, from: arc.start, to: arc.end, inner: 0.64, outer: 0.97)
        }
        return inner + outer
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let rect = CGRect(x: (geo.size.width - side) / 2, y: (geo.size.height - side) / 2, width: side, height: side)
            let arcs = rings()
            ZStack {
                ForEach(arcs) { arc in
                    let hot = store.hoveredKey == arc.slice.id
                    let dim = store.hoveredKey != nil && !hot
                    let shape = RingSector(start: arc.start, end: arc.end, inner: arc.inner, outer: hot ? arc.outer + 0.025 : arc.outer)
                    shape.fill(arc.slice.color.opacity(dim ? 0.5 : 1))
                        .overlay(shape.stroke(Color.black, lineWidth: 1.5))
                        .frame(width: side, height: side)
                        .position(x: rect.midX, y: rect.midY)
                }
                CenterLabel(focus: focus, slices: arcs.map(\.slice), compact: true)
                    .position(x: rect.midX, y: rect.midY)
            }
            .modifier(ChartInteraction { p in
                let (a, r) = Polar.locate(p, in: rect)
                return arcs.first { $0.contains(angle: a, radius: r) }?.slice
            })
            .animation(.easeOut(duration: 0.16), value: store.hoveredKey)
        }
    }
}

struct TreemapChart: View {
    @EnvironmentObject private var store: StorageStore
    let slices: [ChartSlice]

    var body: some View {
        GeometryReader { geo in
            let rects = Treemap.layout(slices.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            let cells = Array(zip(slices, rects))
            ZStack(alignment: .topLeading) {
                ForEach(cells, id: \.0.id) { slice, rect in
                    let hot = store.hoveredKey == slice.id
                    let dim = store.hoveredKey != nil && !hot
                    let r = rect.insetBy(dx: 1.5, dy: 1.5)
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(slice.color.opacity(dim ? 0.45 : (hot ? 1 : 0.85)))
                        if r.width > 64 && r.height > 36 {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slice.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                Text(Bytes.format(slice.size)).font(.system(size: 10)).monospacedDigit().opacity(0.8)
                            }
                            .foregroundStyle(Color.black.opacity(0.82))
                            .padding(6)
                        }
                    }
                    .frame(width: max(r.width, 0), height: max(r.height, 0))
                    .offset(x: r.minX, y: r.minY)
                }
            }
            .modifier(ChartInteraction { p in
                cells.first { $0.1.contains(p) }?.0
            })
            .animation(.easeOut(duration: 0.16), value: store.hoveredKey)
        }
    }
}

struct BarsChart: View {
    @EnvironmentObject private var store: StorageStore
    let slices: [ChartSlice]

    var body: some View {
        let largest = Double(slices.map(\.size).max() ?? 1)
        VStack(spacing: 6) {
            ForEach(slices) { slice in
                let hot = store.hoveredKey == slice.id
                HStack(spacing: 10) {
                    Text(slice.name)
                        .font(.system(size: 11))
                        .foregroundStyle(hot ? Theme.text : Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: 104, alignment: .trailing)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(slice.color.opacity(store.hoveredKey != nil && !hot ? 0.5 : 1))
                            .frame(width: max(g.size.width * Double(slice.size) / max(largest, 1), 3))
                    }
                    .frame(height: 16)
                    Text(Bytes.format(slice.size))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 62, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { store.hoveredKey = slice.id } else if store.hoveredKey == slice.id { store.hoveredKey = nil }
                }
                .onTapGesture { store.activate(slice.node) }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .animation(.easeOut(duration: 0.16), value: store.hoveredKey)
    }
}
