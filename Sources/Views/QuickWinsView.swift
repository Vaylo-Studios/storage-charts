import SwiftUI

/// Things that are safe to clear because they come back on their own:
/// dependency folders, build output and caches.
struct QuickWinsView: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        let total = store.quickWins.reduce(Int64(0)) { $0 + $1.node.size }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Bytes.format(total)) you can clear safely")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Dependency folders, build output and caches. Each one rebuilds on its own the next time it is needed.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button {
                    store.confirmingCleanAll = true
                } label: {
                    Text("Clean all")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.quickWins.isEmpty || store.busy)
            }

            if store.quickWins.isEmpty {
                Text("Nothing rebuildable over \(Bytes.format(Cleanup.minimumSize)) was found.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.quickWins) { target in
                            QuickWinRow(target: target, fraction: Double(target.node.size) / Double(max(total, 1)))
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

private struct QuickWinRow: View {
    @EnvironmentObject private var store: StorageStore
    let target: CleanTarget
    let fraction: Double
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(PathText.short(target.node.path))
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.head)
                Text(target.contentsOnly ? "\(target.reason). Empties the folder, keeps it." : target.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Bytes.format(target.node.size))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
            IconButton(symbol: "magnifyingglass", help: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([target.node.url])
            }
            Button {
                store.trash(target: target)
            } label: {
                Text(target.contentsOnly ? "Empty" : "Trash")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(hovering ? Theme.danger : Theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .disabled(store.busy)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .background(alignment: .leading) {
            GeometryReader { g in Theme.warning.opacity(0.07).frame(width: g.size.width * fraction) }
        }
    }
}
