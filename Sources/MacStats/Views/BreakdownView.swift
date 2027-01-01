import StatsCore
import SwiftUI

/// UI layer: a breakdown panel (list, bars or key-value lines). See docs/kb/product-spec.md section 5.
struct BreakdownView: View {
    let level: Int
    let itemID: String
    let kind: BreakdownKind

    @Environment(AppModel.self) var model

    var body: some View {
        Group {
            if let item = model.config.item(id: itemID) {
                content(item, model.breakdown(item, kind))
            } else {
                Text("This item was removed.").foregroundStyle(.secondary).padding(12)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(width: Theme.breakdownWidth)
    }

    @ViewBuilder
    private func content(_ item: ItemConfig, _ m: BreakdownModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(m.title).font(.system(size: 13, weight: .semibold))
                Text(m.subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1).padding(.bottom, 4)

            if let key = m.chartKey {
                let pts = model.points(key, range: m.chartRange)
                let mx = m.chartMax ?? Scale.niceMax((pts.map(\.max).max() ?? 0) * 1.1)
                Sparkline(values: pts.map(\.avg), color: item.color.color, maxValue: mx,
                          scale: (scaleText(key, mx, item), scaleText(key, 0, item)))
                    .frame(height: 44)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }

            switch m.content {
            case .list(let rows):
                if m.fixedRows > 0 {
                    // A fixed number of slots: the panel keeps one size while rows come and go.
                    let height = m.twoLineRows ? Theme.listRowHeightTwoLines : Theme.listRowHeight
                    let charts = rows.contains { $0.sparkKey != nil }
                    VStack(spacing: 0) {
                        ForEach(rows) { row in listRow(row, item, chartColumn: charts).frame(height: height) }
                        ForEach(rows.count..<max(rows.count, m.fixedRows), id: \.self) { _ in
                            Color.clear.frame(height: height)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if rows.isEmpty, let empty = m.emptyText {
                            Text(empty).font(.system(size: 12)).foregroundStyle(.secondary)
                                .padding(.horizontal, 8).padding(.vertical, 6)
                        }
                    }
                } else {
                    let charts = rows.contains { $0.sparkKey != nil }
                    ForEach(rows) { row in listRow(row, item, chartColumn: charts).padding(.vertical, 4) }
                }
            case .bars(let groups):
                ForEach(groups) { g in
                    Text(g.name.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                    ForEach(g.rows) { r in
                        HStack(spacing: 8) {
                            Text(r.label).font(Theme.mono).lineLimit(1).frame(width: m.wideLabels ? 92 : 30, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Theme.barColor(r.fraction, base: item.color.color))
                                        .frame(width: geo.size.width * CGFloat(min(1, max(0, r.fraction))))
                                }
                            }
                            .frame(height: 7)
                            Text(r.text).font(Theme.mono).monospacedDigit().lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                    }
                }
            case .keyValue(let kv):
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(kv) { pair in
                        GridRow {
                            Text(pair.key).foregroundStyle(.secondary)
                            Text(pair.value).font(.system(size: 12, design: .monospaced)).monospacedDigit()
                                .gridColumnAlignment(.trailing)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            if m.fixedRows > 0 {
                // Always there, so the panel does not grow when the count appears.
                Text(m.moreCount > 0 ? "+ \(m.moreCount) more · change in item settings" : " ")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 4)
            } else if m.moreCount > 0 {
                Text("+ \(m.moreCount) more · change in item settings")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 4)
            }
            if let empty = m.emptyText, isEmpty(m.content), m.fixedRows == 0 {
                Text(empty).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 6)
            }
            if let action = m.action {
                Button(actionTitle(action)) {
                    switch action {
                    case .scanFolders: model.startFolderScan()
                    case .cancelScan: model.cancelFolderScan()
                    case .openNetworkWindow: model.openNetworkWindow?()
                    case .refreshPublicIP: model.refreshPublicIP(force: true)
                    }
                }
                .controlSize(.small)
                .padding(.horizontal, 8)
                .padding(.top, 6)
            }
            if let note = m.note {
                Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1).padding(.horizontal, 8).padding(.top, 8)
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
            }
        }
    }

    private func actionTitle(_ a: BreakdownAction) -> String {
        switch a {
        case .scanFolders: return "Scan now"
        case .cancelScan: return "Cancel scan"
        case .openNetworkWindow: return "Open Network Activity…"
        case .refreshPublicIP: return "Check again"
        }
    }

    /// One list row. The value is colored by its live heat (green = lowest shown, red = highest shown);
    /// a row with no live value keeps its place but is dimmed.
    /// The value and the chart are fixed-width columns (value first, chart at the right edge), so they line up
    /// in every row, whatever the value's length ("–" or "↓ 12.3 MB/s"). `chartColumn` keeps the chart's space
    /// in rows without a chart when other rows of the list have one.
    private func listRow(_ row: ListRow, _ item: ItemConfig, chartColumn: Bool) -> some View {
        HStack(spacing: 8) {
            InitialIcon(name: row.name)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    if row.count > 1 {
                        Text("×\(row.count)").font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize()
                    }
                }
                if let sub = row.sub {
                    Text(sub).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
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
            if chartColumn {
                Group {
                    if row.sparkKey != nil {
                        Sparkline(values: model.appSpark(row.sparkKey), color: item.color.color)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: Theme.listChartWidth, height: 14)
            }
        }
        .font(.system(size: 12.5))
        .opacity(row.idle ? 0.45 : 1)
        .padding(.horizontal, 8)
        .help(ProcessCatalog.describe(row.name) ?? "")
    }

    private func isEmpty(_ c: BreakdownModel.Content) -> Bool {
        switch c {
        case .list(let r): return r.isEmpty
        case .bars(let g): return g.allSatisfy { $0.rows.isEmpty }
        case .keyValue(let kv): return kv.isEmpty
        }
    }

    /// Scale text for the small charts in key-value panels.
    private func scaleText(_ key: String, _ v: Double, _ item: ItemConfig) -> String {
        let fmt = UnitFormatter(units: model.units)
        if key.hasSuffix(".load") { return String(format: v == v.rounded() ? "%.0f" : "%.1f", v) }
        if key.hasSuffix(".pressure") { return fmt.axisPercent(v) }
        return fmt.axisBytes(v)
    }
}
