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
    let down: Double
    let up: Double
    let total: Double
    let peak: Double
    let peakAt: Double
    let firstSeen: Double
    /// When the app first reached the heavy rate; infinity = never (sorts last).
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
}

struct NetAppsPane: View {
    @Environment(AppModel.self) var model
    /// The order the rows keep. Set once when you click a column header or "Sort by live usage";
    /// live updates never move rows. Apps seen for the first time are added at the end.
    @State private var frozenOrder: [String] = []
    @State private var sortOrder: [KeyPathComparator<NetAppRow>] = []
    @State private var selection: NetAppRow.ID?
    @State private var filter = ""
    @State private var range: ChartRange = .m15

    private var rows: [NetAppRow] {
        let tracker = model.netTracker
        var names = frozenOrder.filter { tracker.apps[$0] != nil }
        let known = Set(names)
        names += tracker.order.filter { !known.contains($0) }
        var list = names.compactMap { tracker.apps[$0] }.map(NetAppRow.init)
        if !filter.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        // Rates under 500 B/s show as "0 KB/s"; they count as zero for the colors too.
        let dh = Heat.levels(list.map { $0.down >= HeatNumber.floor ? $0.down : 0 })
        let uh = Heat.levels(list.map { $0.up >= HeatNumber.floor ? $0.up : 0 })
        for i in list.indices {
            list[i].downHeat = dh[i]
            list[i].upHeat = uh[i]
        }
        return list
    }

    var body: some View {
        let fmt = UnitFormatter(units: model.units)
        let current = rows
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter apps", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                Text("\(model.netTracker.apps.count) apps · order stays put; click a column to sort once")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Sort by live usage") {
                    frozenOrder = current.sorted { ($0.down + $0.up, $1.name) > ($1.down + $1.up, $0.name) }.map(\.id)
                }
                Button("Clear") {
                    model.clearNetworkApps()
                    frozenOrder = []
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
                TableColumn("Download", value: \.down) { r in
                    HeatNumber(text: fmt.rate(r.down, network: true), value: r.down, heat: r.downHeat)
                }
                .width(min: 70, ideal: 88)
                TableColumn("Upload", value: \.up) { r in
                    HeatNumber(text: fmt.rate(r.up, network: true), value: r.up, heat: r.upHeat)
                }
                .width(min: 70, ideal: 88)
                TableColumn("Total", value: \.total) { r in
                    Text(fmt.bytes(r.total)).font(Theme.mono).monospacedDigit()
                }
                .width(min: 60, ideal: 76)
                TableColumn("Peak", value: \.peak) { r in
                    Text(r.peak > 0 ? "\(fmt.rate(r.peak, network: true)) at \(NetTime.clock(r.peakAt))" : "–")
                        .font(Theme.mono).monospacedDigit().lineLimit(1)
                }
                .width(min: 110, ideal: 150)
                TableColumn("Heavy since", value: \.heavySince) { r in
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
                frozenOrder = current.sorted(using: order).map(\.id)
            }
            .frame(minHeight: 200)

            Divider()
            AppHistoryPanel(appName: selection, range: $range)
                .frame(height: 210)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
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
struct AppHistoryPanel: View {
    let appName: String?
    @Binding var range: ChartRange
    @Environment(AppModel.self) var model

    private static let ranges: [ChartRange] = [.m5, .m15, .h1]

    var body: some View {
        let fmt = UnitFormatter(units: model.units)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let name = appName, let r = model.netTracker.apps[name] {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    Text("total \(fmt.bytes(r.total)) · first seen \(NetTime.clock(r.firstSeen))"
                         + (r.firstHeavyAt.map { " · heavy since \(NetTime.clock($0))" } ?? ""))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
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
            NetRateChart(points: points, units: model.units)
        }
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
struct NetRateChart: View {
    let points: [NetPoint]
    let units: Units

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

    var body: some View {
        let fmt = UnitFormatter(units: units)
        if points.isEmpty {
            Text("No data for this period yet. Apps are measured only while tracking runs.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart(marks) { m in
                LineMark(x: .value("Time", m.date), y: .value("Rate", m.value),
                         series: .value("Line", "\(m.kind) \(m.segment)"))
                    .foregroundStyle(by: .value("Direction", m.kind))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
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
        }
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
