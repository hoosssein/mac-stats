import AppKit
import StatsCore
import SwiftUI

// UI layer: the top of a busy item's menu (docs/kb/product-spec.md section 2.4).

/// Why the item is busy, and what uses the resource most, with a short "what is this?" for each process.
struct BusySection: View {
    let item: ItemConfig
    let state: BusyState

    @Environment(AppModel.self) var model

    var body: some View {
        let kind = BusyRules.processKind(for: item.kind)
        let m = model.breakdown(item, kind)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(Theme.heat(1)).frame(width: 7, height: 7)
                Text(item.showInMenuBar ? "Busy right now" : "Shown because it is busy")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text("since " + TimeLabels.clock(Date(timeIntervalSince1970: state.since)))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Text(BusyRules.text(state, item: item, units: model.units))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("USING IT MOST")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.top, 3)
            if case .list(let rows) = m.content, !rows.isEmpty {
                ForEach(rows.prefix(3)) { row in BusyProcessRow(row: row) }
            } else {
                Text(m.emptyText ?? "Collecting…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.heat(1).opacity(0.08)))
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
    }
}

/// One process: name, what it is (or a button that searches the web for it), and its live value.
struct BusyProcessRow: View {
    let row: ListRow

    var body: some View {
        let about = ProcessCatalog.describe(row.name)
        HStack(alignment: .top, spacing: 8) {
            InitialIcon(name: row.name)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    if row.count > 1 {
                        Text("×\(row.count)").font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize()
                    }
                }
                if let about {
                    Text(about)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(about)
                } else {
                    // Not in the built-in list: the browser searches for it. Mac Stats itself sends nothing.
                    Button {
                        NSWorkspace.shared.open(ProcessCatalog.searchURL(for: row.name))
                    } label: {
                        Label("Search the web", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 10.5))
                }
            }
            Spacer(minLength: 4)
            Text(row.value)
                .font(Theme.mono.weight(row.heat == nil ? .regular : .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(row.heat.map(Theme.heat) ?? Color.primary)
                .frame(width: Theme.listValueWidth, alignment: .trailing)
        }
        .font(.system(size: 12))
        .opacity(row.idle ? 0.45 : 1)
    }
}
