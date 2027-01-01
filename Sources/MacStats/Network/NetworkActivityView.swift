import AppKit
import Charts
import StatsCore
import SwiftUI

// UI layer: content of the Network Activity window (docs/kb/product-spec.md section 12).

enum NetworkTab: Hashable { case apps, events }

/// Time texts with seconds, for the window ("10:42:13", "Yesterday 10:42:13", "Dec 8, 10:42:13").
enum NetTime {
    static func clock(_ t: Double) -> String {
        Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .standard)
    }

    static func when(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        let cal = Calendar.current
        if cal.isDateInToday(d) { return clock(t) }
        if cal.isDateInYesterday(d) { return "Yesterday " + clock(t) }
        return d.formatted(date: .abbreviated, time: .standard)
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded())
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min \(s % 60) s" }
        return "\(s / 3600) h \((s % 3600) / 60) min"
    }
}

struct NetworkActivityView: View {
    @Environment(AppModel.self) var model
    @State private var tab: NetworkTab = .apps

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NetworkHeader(tab: $tab)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
            Divider()
            switch tab {
            case .apps: NetAppsPane()
            case .events: NetEventsPane()
            }
        }
        .frame(minWidth: 680, idealWidth: 860, minHeight: 460, idealHeight: 600)
    }
}

// MARK: Header

struct NetworkHeader: View {
    @Binding var tab: NetworkTab
    @Environment(AppModel.self) var model

    var body: some View {
        let fmt = UnitFormatter(units: model.units)
        let tracker = model.netTracker
        let net = model.config.network
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("", selection: $tab) {
                    Text("Apps").tag(NetworkTab.apps)
                    Text("High activity").tag(NetworkTab.events)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                Spacer()
                if let r = model.live.network?.rates(target: nil) {
                    Text("↓ " + fmt.rate(r.down, network: true) + "   ↑ " + fmt.rate(r.up, network: true))
                        .font(.system(size: 13, design: .monospaced))
                        .monospacedDigit()
                }
            }
            if let e = tracker.currentEvent {
                HStack(spacing: 6) {
                    Circle().fill(Theme.heat(1)).frame(width: 8, height: 8)
                    Text("High network activity now · since \(NetTime.clock(e.startedAt)) · \(fmt.bytes(e.bytes)) so far"
                         + (e.firstHeavyApp.map { " · first heavy app: \($0.name)" } ?? ""))
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            Group {
                if let reason = model.netTrackingReason {
                    Text("Tracking apps because \(reason)" + (tracker.trackingSince.map { " · since \(NetTime.clock($0))" } ?? "") + ".")
                } else {
                    Text("Not tracking apps right now. Tracking starts when you open a Mac Stats menu or this window, or when high activity starts.")
                }
                if net.detectHighActivity {
                    let factor = net.normalFactor > 0 ? " and \(net.normalFactor)× your normal traffic" : ""
                    Text("High activity: more than \(net.highActivityMB) MB in \(net.highActivitySeconds) s\(factor). "
                         + "Normal now: \(fmt.rate(tracker.detector.normalRate, network: true)). "
                         + "Last \(net.highActivitySeconds) s: \(fmt.bytes(tracker.detector.windowBytes)).")
                } else {
                    Text("High activity detection is off (Settings › Network).")
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: Apps

/// One line of the apps table.
struct NetAppRow: Identifiable {
    let id: String
    /// Live: rates in bytes per second. Period: bytes moved in the period.
    let down: Double
    let up: Double
    let total: Double
    let peak: Double
    let peakAt: Double
    let firstSeen: Double
    /// When the app first reached the heavy rate (in the period, in period mode); infinity = never (sorts last).
    let heavySince: Double
    var downHeat: Double = 0
    var upHeat: Double = 0

    var name: String { id }

    init(_ r: NetAppRecord) {
        id = r.name
        down = r.downBps
        up = r.upBps
        total = r.total
        peak = r.peakBps
        peakAt = r.peakAt
        firstSeen = r.firstSeen
        heavySince = r.firstHeavyAt ?? .infinity
    }

    init(_ r: NetAppRecord, period s: NetPeriodStat) {
        id = r.name
        down = s.down
        up = s.up
        total = s.total
        peak = s.peakBps
        peakAt = s.peakAt
        firstSeen = r.firstSeen
        heavySince = s.heavyFrom ?? .infinity
    }
}

struct NetAppsPane: View {
    @Environment(AppModel.self) var model
    /// The order the rows keep, live and for the picked period. Set once when you click a column header or the
    /// sort button; updates never move rows. Apps seen for the first time are added at the end.
    @State private var liveOrder: [String] = []
    @State private var periodOrder: [String] = []
    @State private var sortOrder: [KeyPathComparator<NetAppRow>] = []
    @State private var selection: NetAppRow.ID?
    @State private var filter = ""
    @State private var range: ChartRange = .m15

    /// Per-app stats for the picked period, by app name. Nil = live mode.
    private var periodStats: [String: NetPeriodStat]? {
        guard let p = model.networkPeriod else { return nil }
        let list = model.netTracker.periodStats(from: p.lowerBound, to: p.upperBound)
        return Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func rows(_ stats: [String: NetPeriodStat]?) -> [NetAppRow] {
        let tracker = model.netTracker
        var list: [NetAppRow]
        if let stats {
            // Period: only apps that moved data in it. Apps new to the period go at the end, biggest first.
            var names = periodOrder.filter { stats[$0] != nil }
            let known = Set(names)
            names += stats.values.filter { !known.contains($0.name) }
                .sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }.map(\.name)
            list = names.compactMap { n in
                guard let r = tracker.apps[n], let s = stats[n] else { return nil }
                return NetAppRow(r, period: s)
            }
        } else {
            var names = liveOrder.filter { tracker.apps[$0] != nil }
            let known = Set(names)
            names += tracker.order.filter { !known.contains($0) }
            list = names.compactMap { tracker.apps[$0] }.map { NetAppRow($0) }
        }
        if !filter.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        // Live rates under 500 B/s show as "0 KB/s"; they count as zero for the colors too.
        let floor = stats == nil ? HeatNumber.floor : 1
        let dh = Heat.levels(list.map { $0.down >= floor ? $0.down : 0 })
        let uh = Heat.levels(list.map { $0.up >= floor ? $0.up : 0 })
        for i in list.indices {
            list[i].downHeat = dh[i]
            list[i].upHeat = uh[i]
        }
        return list
    }

    var body: some View {
        @Bindable var model = model
        let fmt = UnitFormatter(units: model.units)
        let stats = periodStats
        let inPeriod = stats != nil
        let current = rows(stats)
        let floor = inPeriod ? 1 : HeatNumber.floor
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter apps", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                if let p = model.networkPeriod, let stats {
                    PeriodSummary(period: p, total: stats.values.reduce(0) { $0 + $1.total },
                                  measured: model.netTracker.coverage(from: p.lowerBound, to: p.upperBound), fmt: fmt)
                } else {
                    Text("\(model.netTracker.apps.count) apps · order stays put; click a column to sort once")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if inPeriod {
                    Button("Show live") { model.networkPeriod = nil }
                }
                Button(inPeriod ? "Sort by data" : "Sort by live usage") {
                    let ids = current.sorted { ($0.down + $0.up, $1.name) > ($1.down + $1.up, $0.name) }.map(\.id)
                    if inPeriod { periodOrder = ids } else { liveOrder = ids }
                }
                Button("Clear") {
                    model.clearNetworkApps()
                    model.networkPeriod = nil
                    liveOrder = []
                    periodOrder = []
                    selection = nil
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Table(current, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("App", value: \.id) { r in
                    HStack(spacing: 6) {
                        InitialIcon(name: r.name)
                        Text(r.name).lineLimit(1).truncationMode(.middle)
                    }
                    .opacity(r.down + r.up > 0 ? 1 : 0.55)
                }
                .width(min: 140, ideal: 190)
                TableColumn(LocalizedStringKey(inPeriod ? "Downloaded" : "Download"), value: \.down) { r in
                    HeatNumber(text: inPeriod ? fmt.bytes(r.down) : fmt.rate(r.down, network: true),
                               value: r.down, heat: r.downHeat, floor: floor)
                }
                .width(min: 70, ideal: 88)
                TableColumn(LocalizedStringKey(inPeriod ? "Uploaded" : "Upload"), value: \.up) { r in
                    HeatNumber(text: inPeriod ? fmt.bytes(r.up) : fmt.rate(r.up, network: true),
                               value: r.up, heat: r.upHeat, floor: floor)
                }
                .width(min: 70, ideal: 88)
                TableColumn(LocalizedStringKey(inPeriod ? "In period" : "Total"), value: \.total) { r in
                    Text(fmt.bytes(r.total)).font(Theme.mono).monospacedDigit()
                }
                .width(min: 60, ideal: 76)
                TableColumn("Peak", value: \.peak) { r in
                    Text(r.peak > 0 ? "\(fmt.rate(r.peak, network: true)) at \(NetTime.clock(r.peakAt))" : "–")
                        .font(Theme.mono).monospacedDigit().lineLimit(1)
                }
                .width(min: 110, ideal: 150)
                TableColumn(LocalizedStringKey(inPeriod ? "Heavy from" : "Heavy since"), value: \.heavySince) { r in
                    Text(r.heavySince.isFinite ? NetTime.clock(r.heavySince) : "–")
                        .font(Theme.mono).monospacedDigit()
                        .foregroundStyle(r.heavySince.isFinite ? Theme.heat(1) : Color.secondary)
                }
                .width(min: 76, ideal: 92)
                TableColumn("First seen", value: \.firstSeen) { r in
                    Text(NetTime.clock(r.firstSeen)).font(Theme.mono).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 76, ideal: 92)
            }
            .onChange(of: sortOrder) { _, order in
                guard !order.isEmpty else { return }
                let ids = current.sorted(using: order).map(\.id)
                if inPeriod { periodOrder = ids } else { liveOrder = ids }
            }
            .onChange(of: model.networkPeriod) { _, p in
                // A new period starts sorted by data moved in it (biggest first); then its order stays.
                periodOrder = p.map { model.netTracker.periodStats(from: $0.lowerBound, to: $0.upperBound).map(\.name) } ?? []
            }
            .frame(minHeight: 200)

            Divider()
            AppHistoryPanel(appName: selection, range: $range, period: $model.networkPeriod)
                .frame(height: 230)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }
}

/// The line above the table while a period is picked: when, how long, how much, and how much of it was measured.
struct PeriodSummary: View {
    let period: ClosedRange<Double>
    let total: Double
    let measured: Double
    let fmt: UnitFormatter

    var body: some View {
        let length = period.upperBound - period.lowerBound
        let partly = measured < length * 0.9
        HStack(spacing: 6) {
            Image(systemName: "clock").foregroundStyle(Color.accentColor)
            Text("\(NetTime.when(period.lowerBound)) – \(NetTime.clock(period.upperBound)) · \(NetTime.duration(length)) · apps moved \(fmt.bytes(total))")
                .font(.system(size: 11.5, weight: .semibold))
            if partly {
                Text("· apps measured for \(NetTime.duration(measured)) of it")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .help("Per-app tracking was off for part of this period, so app totals cover only the measured time.")
            }
        }
        .lineLimit(1)
    }
}

/// A live number colored by its heat (green = lowest, red = highest). Zero, or too small to show, is plain gray.
struct HeatNumber: View {
    static let floor: Double = 500

    let text: String
    let value: Double
    let heat: Double
    var floor: Double = HeatNumber.floor

    var body: some View {
        let shown = value >= floor
        Text(text)
            .font(Theme.mono.weight(shown ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(shown ? Theme.heat(heat) : Color.secondary)
    }
}

/// The download and upload history of the selected app, or of all traffic when nothing is selected.
/// Dragging on the chart picks a period; the table above then shows each app's data for it.
struct AppHistoryPanel: View {
    let appName: String?
    @Binding var range: ChartRange
    @Binding var period: ClosedRange<Double>?
    @Environment(AppModel.self) var model

    private static let ranges: [ChartRange] = [.m5, .m15, .h1]

    var body: some View {
        let fmt = UnitFormatter(units: model.units)
        let hint = period == nil
            ? "Drag on the chart to pick a period."
            : "Drag an edge to change the period. Click the chart to go back to live."
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let name = appName, let r = model.netTracker.apps[name] {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    Text(appLine(r, fmt)).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("All traffic").font(.system(size: 13, weight: .semibold))
                    Text("Select an app to see its own history.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $range) {
                    ForEach(AppHistoryPanel.ranges, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
            NetRateChart(points: points, units: model.units,
                         domain: (model.now - range.seconds)...model.now, selection: $period)
            Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private func appLine(_ r: NetAppRecord, _ fmt: UnitFormatter) -> String {
        var line = "total \(fmt.bytes(r.total)) · first seen \(NetTime.clock(r.firstSeen))"
            + (r.firstHeavyAt.map { " · heavy since \(NetTime.clock($0))" } ?? "")
        if let p = period {
            let s = r.stats(from: p.lowerBound, to: p.upperBound, heavyRate: model.netTracker.detector.heavyRate)
            line += " · in the period \(fmt.bytes(s.total))"
        }
        return line
    }

    private var points: [NetPoint] {
        let from = model.now - range.seconds
        if let name = appName, let r = model.netTracker.apps[name] {
            return NetPoint.downsample(r.samples.newest { $0.t >= from })
        }
        // All traffic comes from the Network item's history (the first one that covers all interfaces).
        guard let item = model.config.items.first(where: { $0.kind == .network && $0.target == nil }) else { return [] }
        let down = model.points(HistoryStore.key(item: item.id, series: "down"), range: range)
        let up = model.points(HistoryStore.key(item: item.id, series: "up"), range: range)
        let upByTime = Dictionary(up.map { ($0.t, $0.avg) }, uniquingKeysWith: max)
        return down.map { NetPoint(t: $0.t, down: $0.avg, up: upByTime[$0.t] ?? 0) }
    }
}

/// Download and upload lines over time. A gap of more than 10 s (tracking was off) breaks the lines.
/// With a `selection` binding, dragging picks a period: drag to draw it, drag an edge to move that edge,
/// click to clear it.
struct NetRateChart: View {
    let points: [NetPoint]
    let units: Units
    /// The time axis in seconds since 1970. Nil = fit the data.
    var domain: ClosedRange<Double>? = nil
    var selection: Binding<ClosedRange<Double>?>? = nil

    private enum DragMode { case new(anchor: Double), lower, upper }
    @State private var drag: DragMode?
    /// How close (in points) the pointer must be to an edge to grab it.
    private static let edgeGrab: CGFloat = 6

    private struct Mark: Identifiable {
        let id: Int
        let date: Date
        let value: Double
        let kind: String
        let segment: Int
    }

    private var marks: [Mark] {
        var out: [Mark] = []
        var segment = 0
        var last: Double?
        for p in points {
            if let l = last, p.t - l > 10 { segment += 1 }
            last = p.t
            let d = Date(timeIntervalSince1970: p.t)
            out.append(Mark(id: out.count, date: d, value: p.down, kind: "Download", segment: segment))
            out.append(Mark(id: out.count, date: d, value: p.up, kind: "Upload", segment: segment))
        }
        return out
    }

    private var xDomain: ClosedRange<Double> {
        if let domain, domain.upperBound > domain.lowerBound { return domain }
        let lo = points.first?.t ?? 0, hi = points.last?.t ?? 1
        return hi > lo ? lo...hi : (lo - 1)...(lo + 1)
    }

    var body: some View {
        let fmt = UnitFormatter(units: units)
        let xd = xDomain
        if points.isEmpty {
            Text("No data for this period yet. Apps are measured only while tracking runs.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(marks) { m in
                    LineMark(x: .value("Time", m.date), y: .value("Rate", m.value),
                             series: .value("Line", "\(m.kind) \(m.segment)"))
                        .foregroundStyle(by: .value("Direction", m.kind))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let sel = selection?.wrappedValue {
                    RectangleMark(xStart: .value("From", Date(timeIntervalSince1970: sel.lowerBound)),
                                  xEnd: .value("To", Date(timeIntervalSince1970: sel.upperBound)))
                        .foregroundStyle(Color.accentColor.opacity(0.15))
                    RuleMark(x: .value("From", Date(timeIntervalSince1970: sel.lowerBound)))
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    RuleMark(x: .value("To", Date(timeIntervalSince1970: sel.upperBound)))
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartXScale(domain: Date(timeIntervalSince1970: xd.lowerBound)...Date(timeIntervalSince1970: xd.upperBound))
            .chartForegroundStyleScale(["Download": Color.accentColor, "Upload": Color.orange])
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(fmt.axisRate(v, network: true)) }
                    }
                }
            }
            .chartLegend(position: .top, alignment: .trailing)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let selection {
                        let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .gesture(dragGesture(selection, proxy: proxy, plot: plot, domain: xd))
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let p):
                                    if let cur = selection.wrappedValue, edge(nearX: p.x, cur, proxy: proxy, plot: plot) != nil {
                                        NSCursor.resizeLeftRight.set()
                                    } else {
                                        NSCursor.crosshair.set()
                                    }
                                case .ended:
                                    NSCursor.arrow.set()
                                }
                            }
                    }
                }
            }
        }
    }

    private func dragGesture(_ sel: Binding<ClosedRange<Double>?>, proxy: ChartProxy, plot: CGRect,
                             domain: ClosedRange<Double>) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let t = time(atX: v.location.x, proxy: proxy, plot: plot, domain: domain)
                if drag == nil {
                    if let cur = sel.wrappedValue, let e = edge(nearX: v.startLocation.x, cur, proxy: proxy, plot: plot) {
                        drag = e
                    } else {
                        drag = .new(anchor: time(atX: v.startLocation.x, proxy: proxy, plot: plot, domain: domain))
                    }
                }
                switch drag {
                case .new(let anchor)?:
                    guard abs(v.translation.width) >= 3 else { return }
                    sel.wrappedValue = NetRateChart.span(anchor, t)
                case .lower?:
                    guard let cur = sel.wrappedValue else { return }
                    if t > cur.upperBound { drag = .upper }   // dragged past the other edge
                    sel.wrappedValue = NetRateChart.span(t, cur.upperBound)
                case .upper?:
                    guard let cur = sel.wrappedValue else { return }
                    if t < cur.lowerBound { drag = .lower }
                    sel.wrappedValue = NetRateChart.span(cur.lowerBound, t)
                case nil:
                    break
                }
            }
            .onEnded { v in
                // A click without a drag clears the period.
                if case .new? = drag, abs(v.translation.width) < 3 { sel.wrappedValue = nil }
                drag = nil
            }
    }

    /// A period of at least one second, whichever way it was dragged.
    static func span(_ a: Double, _ b: Double) -> ClosedRange<Double> {
        let lo = min(a, b), hi = max(a, b)
        return hi - lo >= 1 ? lo...hi : lo...(lo + 1)
    }

    /// The time under an x position, kept inside the chart's time axis.
    private func time(atX x: CGFloat, proxy: ChartProxy, plot: CGRect, domain: ClosedRange<Double>) -> Double {
        let local = min(max(x - plot.minX, 0), plot.width)
        let t = proxy.value(atX: local, as: Date.self)?.timeIntervalSince1970 ?? domain.lowerBound
        return min(max(t, domain.lowerBound), domain.upperBound)
    }

    /// The period edge within `edgeGrab` points of x, if any.
    private func edge(nearX x: CGFloat, _ cur: ClosedRange<Double>, proxy: ChartProxy, plot: CGRect) -> DragMode? {
        let local = x - plot.minX
        let dLo = proxy.position(forX: Date(timeIntervalSince1970: cur.lowerBound)).map { abs($0 - local) } ?? .infinity
        let dHi = proxy.position(forX: Date(timeIntervalSince1970: cur.upperBound)).map { abs($0 - local) } ?? .infinity
        guard min(dLo, dHi) <= NetRateChart.edgeGrab else { return nil }
        return dLo <= dHi ? .lower : .upper
    }
}

// MARK: High activity events

struct NetEventsPane: View {
    @Environment(AppModel.self) var model
    @State private var selection: NetActivityEvent.ID?
    @State private var confirmClear = false

    var body: some View {
        let fmt = UnitFormatter(units: model.units)
        let events = Array(model.netTracker.events.reversed())
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(events.count) high activity period\(events.count == 1 ? "" : "s") · newest first · kept after restart")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Clear…") { confirmClear = true }.disabled(events.isEmpty)
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if events.isEmpty {
                Text("No high network activity yet. When more than \(model.config.network.highActivityMB) MB moves in \(model.config.network.highActivitySeconds) s, Mac Stats records which apps caused it.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else {
                List(selection: $selection) {
                    ForEach(events) { e in
                        EventRow(event: e, fmt: fmt).tag(e.id)
                    }
                }
                .frame(minHeight: 160)
                Divider()
                EventDetail(event: events.first { $0.id == selection } ?? events.first!, fmt: fmt)
                    .frame(height: 240)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .confirmationDialog("Clear all high activity periods?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                model.clearNetworkEvents()
                selection = nil
            }
        } message: {
            Text("A period that is still going on is kept.")
        }
    }
}

struct EventRow: View {
    let event: NetActivityEvent
    let fmt: UnitFormatter

    var body: some View {
        let e = event
        let end = e.endedAt ?? Date().timeIntervalSince1970
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if e.isOngoing {
                    Text("NOW").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.heat(1)))
                }
                Text(NetTime.when(e.startedAt) + (e.endedAt.map { " – " + NetTime.clock($0) } ?? ""))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(NetTime.duration(end - e.startedAt)).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Text("\(fmt.bytes(e.bytes)) · peak \(fmt.rate(e.peakBps, network: true)) at \(NetTime.clock(e.peakAt))"
                 + (e.firstHeavyApp.map { " · first heavy app: \($0.name)" } ?? (e.topApps.first.map { " · top app: \($0.name)" } ?? "")))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// The apps of one event, biggest first, and the total traffic around it.
struct EventDetail: View {
    let event: NetActivityEvent
    let fmt: UnitFormatter
    @Environment(AppModel.self) var model

    var body: some View {
        let apps = event.topApps
        let heat = Heat.levels(apps.map(\.bytes))
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Apps in this period").font(.system(size: 12.5, weight: .semibold))
                if apps.isEmpty {
                    Text("No app was measured. Tracking starts when high activity is found, so very short periods can end first.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text("App"); Text("Data"); Text("Peak"); Text("Heavy from")
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        ForEach(Array(apps.prefix(8).enumerated()), id: \.element.id) { i, a in
                            GridRow {
                                Text(a.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading)
                                HeatNumber(text: fmt.bytes(a.bytes), value: a.bytes, heat: heat[i], floor: 1)
                                Text(fmt.rate(a.peakBps, network: true)).font(Theme.mono).monospacedDigit()
                                Text(a.heavyFrom.map(NetTime.clock) ?? "–").font(Theme.mono).monospacedDigit()
                            }
                            .font(.system(size: 12))
                        }
                    }
                    if apps.count > 8 {
                        Text("+ \(apps.count - 8) more").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 420, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text("All traffic around it").font(.system(size: 12.5, weight: .semibold))
                NetRateChart(points: aroundPoints, units: model.units)
            }
        }
    }

    /// Total traffic from one minute before to one minute after the event, from the Network item's history.
    private var aroundPoints: [NetPoint] {
        guard let item = model.config.items.first(where: { $0.kind == .network && $0.target == nil }) else { return [] }
        let from = event.startedAt - 60
        let to = (event.endedAt ?? model.now) + 60
        let span = model.now - from
        guard let range = ChartRange.allCases.first(where: { $0.seconds >= span }) else { return [] }
        let down = model.points(HistoryStore.key(item: item.id, series: "down"), range: range)
        let up = model.points(HistoryStore.key(item: item.id, series: "up"), range: range)
        let upByTime = Dictionary(up.map { ($0.t, $0.avg) }, uniquingKeysWith: max)
        return down.filter { $0.t >= from && $0.t <= to }.map { NetPoint(t: $0.t, down: $0.avg, up: upByTime[$0.t] ?? 0) }
    }
}
