import Foundation

// Model layer: content of the breakdown panels (rows with ›). See docs/kb/product-spec.md section 5.

public struct ListRow: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var sub: String?
    public var value: String
    /// Key in the per-app spark store (nil = no sparkline).
    public var sparkKey: String?
    /// Live heat of the value: 0 = lowest shown (green), 1 = highest shown (red). Nil = no color.
    public var heat: Double?
    /// The row keeps its slot but has no live value right now.
    public var idle = false
    /// Processes with the same name shown as one row ("× 3"). 1 = a single process.
    public var count = 1

    public init(id: String, name: String, sub: String? = nil, value: String, sparkKey: String? = nil, count: Int = 1) {
        self.id = id; self.name = name; self.sub = sub; self.value = value; self.sparkKey = sparkKey; self.count = count
    }
}

public struct BarRow: Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    /// 0–1. Over 0.65 draws in warning color, over 0.85 in critical color.
    public var fraction: Double
    public var text: String

    public init(id: String, label: String, fraction: Double, text: String) {
        self.id = id; self.label = label; self.fraction = fraction; self.text = text
    }
}

public struct BarGroup: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var rows: [BarRow]

    public init(name: String, rows: [BarRow]) { self.name = name; self.rows = rows }
}

public struct KeyValue: Sendable, Equatable, Identifiable {
    public var id: String { key }
    public var key: String
    public var value: String

    public init(_ key: String, _ value: String) { self.key = key; self.value = value }
}

public enum BreakdownAction: String, Sendable, Equatable {
    case scanFolders, cancelScan, openNetworkWindow, refreshPublicIP
}

public struct BreakdownModel: Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        case list([ListRow])
        case bars([BarGroup])
        case keyValue([KeyValue])
    }

    public var title: String
    public var subtitle: String
    public var content: Content
    /// History series to draw as a small chart above key-value lines, and its period.
    public var chartKey: String?
    public var chartRange: ChartRange = .h1
    public var chartMax: Double?
    public var moreCount = 0
    public var emptyText: String?
    public var note: String?
    public var action: BreakdownAction?
    /// The label size for bar rows ("P1" is short, volume names are long).
    public var wideLabels = false
    /// Ranked lists always show this many row slots, so the panel keeps one size (0 = as many as rows).
    public var fixedRows = 0
    /// Rows have a second line (interfaces, disks); fixed slots then use the taller row height.
    public var twoLineRows = false

    public init(title: String, subtitle: String, content: Content) {
        self.title = title; self.subtitle = subtitle; self.content = content
    }
}

public struct BreakdownPresenter: Sendable {
    public let item: ItemConfig
    public let state: LiveState
    public let fmt: UnitFormatter
    public let history: HistoryStore
    public let now: Double
    public let folders: FolderScanState
    public let sampleSeconds: Double
    /// Stable row order per ranked list (see `StableRanking`). A list without one is sorted by value.
    public let rankings: [BreakdownKind: StableRanking]

    public init(item: ItemConfig, state: LiveState, units: Units, history: HistoryStore, now: Double,
                folders: FolderScanState = FolderScanState(), sampleSeconds: Double = 2,
                rankings: [BreakdownKind: StableRanking] = [:]) {
        self.item = item; self.state = state; self.fmt = UnitFormatter(units: units)
        self.history = history; self.now = now; self.folders = folders; self.sampleSeconds = sampleSeconds
        self.rankings = rankings
    }

    /// Lists whose rows keep a stable order and get heat colors (docs/kb/product-spec.md section 5.1).
    public static let rankedKinds: Set<BreakdownKind> = [.cpuProcesses, .memoryProcesses, .diskProcesses,
                                                          .netApps, .gpuApps, .interfaces, .perDisk]

    /// Values below this show as zero ("0 KB/s", "0.0%"), so they get no heat color.
    public static func heatFloor(_ kind: BreakdownKind) -> Double {
        switch kind {
        case .netApps, .interfaces, .diskProcesses, .perDisk: return 500
        case .cpuProcesses: return 0.05
        case .gpuApps: return 0.5
        default: return 0
        }
    }

    /// The smallest live value that can take a free slot in a ranked list.
    public static func joinAbove(_ kind: BreakdownKind) -> Double {
        switch kind {
        case .cpuProcesses: return 0.05
        case .gpuApps: return 0.5
        // Interfaces and disks are few and all of them matter, so an idle one still gets a slot.
        case .interfaces, .perDisk: return -1
        default: return 0
        }
    }

    private func key(_ series: String) -> String { HistoryStore.key(item: item.id, series: series) }

    private var waiting: String { "Collecting…" }

    public func model(_ kind: BreakdownKind) -> BreakdownModel {
        switch kind {
        case .perCore: return perCore
        case .cpuProcesses: return processes(by: .cpu)
        case .loadAverage: return loadAverage
        case .cpuSensors: return cpuSensors
        case .memoryPressure: return memoryPressure
        case .memoryProcesses: return processes(by: .memory)
        case .swap: return swap
        case .interfaces: return interfaces
        case .netApps: return netApps
        case .netTotals: return netTotals
        case .publicIP: return publicIP
        case .gpuApps: return gpuApps
        case .gpuMemory: return gpuMemory
        case .perDisk: return perDisk
        case .diskProcesses: return processes(by: .disk)
        case .diskOperations: return diskOperations
        case .volumes: return volumes
        case .largestFolders: return largestFolders
        case .diskTrend: return diskTrend
        }
    }

    /// Cuts a list to the item's "Rows in breakdown panels" and sets the "+ N more" count.
    private func limited(_ m: BreakdownModel) -> BreakdownModel {
        let limit = max(1, item.breakdownRows)
        guard case .list(let rows) = m.content, rows.count > limit else { return m }
        var out = m
        out.content = .list(Array(rows.prefix(limit)))
        out.moreCount = rows.count - limit
        return out
    }

    /// The candidates of a ranked list, or nil while there is no data yet.
    public func candidates(_ kind: BreakdownKind) -> [RankCandidate]? {
        switch kind {
        case .cpuProcesses: return processCandidates(.cpu)
        case .memoryProcesses: return processCandidates(.memory)
        case .diskProcesses: return processCandidates(.disk)
        case .netApps: return netAppCandidates
        case .gpuApps: return gpuAppCandidates
        case .interfaces: return interfaceCandidates
        case .perDisk: return diskCandidates
        default: return nil
        }
    }

    /// Fills a ranked list: stable slot order when a ranking exists (else biggest first), heat colors,
    /// a fixed number of slots and the "+ N more" count.
    private func ranked(_ m: BreakdownModel, _ kind: BreakdownKind, _ list: [RankCandidate]) -> BreakdownModel {
        var out = m
        let limit = max(1, item.breakdownRows)
        let join = BreakdownPresenter.joinAbove(kind)
        var pairs: [(row: ListRow, value: Double)]
        if let r = rankings[kind], !r.isEmpty {
            pairs = r.rows(live: list)
            out.moreCount = r.moreCount
        } else {
            let eligible = list.filter { $0.value > join }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            pairs = eligible.prefix(limit).map { ($0.row, $0.value) }
            out.moreCount = max(0, eligible.count - limit)
        }
        let floor = BreakdownPresenter.heatFloor(kind)
        let heat = Heat.levels(pairs.map { $0.value < floor ? 0 : $0.value })
        out.content = .list(zip(pairs, heat).map { p, h in
            var row = p.row
            row.heat = row.idle || p.value < floor ? nil : h
            return row
        })
        out.fixedRows = limit
        return out
    }

    // MARK: CPU

    private var perCore: BreakdownModel {
        guard let c = state.cpu else {
            var m = BreakdownModel(title: "Per core", subtitle: "% busy", content: .bars([]))
            m.emptyText = waiting
            return m
        }
        let bar = { (core: CoreLoad) in BarRow(id: core.name, label: core.name, fraction: core.usage / 100, text: fmt.percent(core.usage)) }
        var groups: [BarGroup] = []
        let p = c.cores.filter(\.isPerformance), e = c.cores.filter { !$0.isPerformance }
        if !p.isEmpty && !e.isEmpty {
            groups = [BarGroup(name: "Performance cores", rows: p.map(bar)), BarGroup(name: "Efficiency cores", rows: e.map(bar))]
        } else {
            groups = [BarGroup(name: "Cores", rows: c.cores.map(bar))]
        }
        return BreakdownModel(title: "Per core", subtitle: "% busy, last \(Int(sampleSeconds)) s", content: .bars(groups))
    }

    private enum ProcessSort { case cpu, memory, disk }

    private func processes(by sort: ProcessSort) -> BreakdownModel {
        let title = "Top processes"
        let subtitle: String
        let kind: BreakdownKind
        switch sort {
        case .cpu: subtitle = "by CPU · % of one core · last \(Int(sampleSeconds)) s"; kind = .cpuProcesses
        case .memory: subtitle = "by memory footprint"; kind = .memoryProcesses
        case .disk: subtitle = "bytes read + written · last \(Int(sampleSeconds)) s"; kind = .diskProcesses
        }
        var m = BreakdownModel(title: title, subtitle: subtitle, content: .list([]))
        m.fixedRows = max(1, item.breakdownRows)
        m.note = sort == .cpu
            ? "Processes owned by other users (root) cannot be measured one by one. They are shown together as one line."
            : "Processes owned by other users (root) are not included."
        guard let list = processCandidates(sort) else {
            m.emptyText = waiting
            return m
        }
        m = ranked(m, kind, list)
        if case .list(let rows) = m.content, rows.isEmpty { m.emptyText = "Nothing to show right now." }
        return m
    }

    /// Processes grouped by name: one row per app, with the number of processes.
    private func processCandidates(_ sort: ProcessSort) -> [RankCandidate]? {
        guard let snap = state.processes else { return nil }
        struct Group { var cpu = 0.0, memory = 0.0, read = 0.0, write = 0.0, count = 0 }
        var groups: [String: Group] = [:]
        for p in snap.processes {
            var g = groups[p.name] ?? Group()
            g.cpu += p.cpu; g.memory += p.memory; g.read += p.readBps; g.write += p.writeBps; g.count += 1
            groups[p.name] = g
        }
        var out: [RankCandidate] = groups.map { name, g in
            switch sort {
            case .cpu:
                return RankCandidate(key: name, value: g.cpu,
                                     row: ListRow(id: name, name: name, value: fmt.processPercent(g.cpu),
                                                  sparkKey: "cpu:\(name)", count: g.count))
            case .memory:
                return RankCandidate(key: name, value: g.memory,
                                     row: ListRow(id: name, name: name, value: fmt.bytes(g.memory),
                                                  sparkKey: "mem:\(name)", count: g.count))
            case .disk:
                let v = g.read >= g.write ? "R " + fmt.rate(g.read) : "W " + fmt.rate(g.write)
                return RankCandidate(key: name, value: g.read + g.write,
                                     row: ListRow(id: name, name: name, value: v, sparkKey: "disk:\(name)", count: g.count))
            }
        }
        if sort == .cpu, snap.otherCPU >= 0.5 {
            let key = "·other"
            out.append(RankCandidate(key: key, value: snap.otherCPU,
                                     row: ListRow(id: key, name: "System and other users", sub: "processes we cannot measure",
                                                  value: fmt.processPercent(snap.otherCPU))))
        }
        return out
    }

    private var loadAverage: BreakdownModel {
        guard let c = state.cpu else {
            var m = BreakdownModel(title: "Load average", subtitle: "runnable threads", content: .keyValue([]))
            m.emptyText = waiting
            return m
        }
        var m = BreakdownModel(title: "Load average", subtitle: "runnable threads, last 1 h", content: .keyValue([
            KeyValue("1 min", String(format: "%.2f", c.load1)),
            KeyValue("5 min", String(format: "%.2f", c.load5)),
            KeyValue("15 min", String(format: "%.2f", c.load15)),
            KeyValue("Processes", fmt.count(Double(c.processCount))),
            KeyValue("Threads", c.threadCount > 0 ? fmt.count(Double(c.threadCount)) : "–"),
            KeyValue("Uptime", TimeLabels.duration(c.uptime)),
        ]))
        m.chartKey = key("load")
        return m
    }

    private var cpuSensors: BreakdownModel {
        var m = BreakdownModel(title: "Temperature and clock", subtitle: "optional add-on",
                               content: .keyValue([KeyValue("Status", "Not in version 1")]))
        m.note = "Needs private SMC and IOReport access. Planned as an opt-in add-on, not part of version 1."
        return m
    }

    // MARK: Memory

    private var memoryPressure: BreakdownModel {
        guard let mem = state.memory else {
            var m = BreakdownModel(title: "Memory pressure", subtitle: "last 1 h", content: .keyValue([]))
            m.emptyText = waiting
            return m
        }
        var kv: [KeyValue] = []
        let now = mem.pressurePercent.map { fmt.percent($0) + " · " } ?? ""
        kv.append(KeyValue("Now", now + mem.pressure.title.lowercased()))
        if let peak = history.points(key("pressure"), range: .h1, now: self.now).map(\.max).max() {
            kv.append(KeyValue("Peak (1 h)", fmt.percent(peak)))
        }
        kv.append(KeyValue("Page-ins", fmt.count(mem.pageIns)))
        kv.append(KeyValue("Page-outs", fmt.count(mem.pageOuts)))
        var m = BreakdownModel(title: "Memory pressure", subtitle: "last 1 h · green / yellow / red", content: .keyValue(kv))
        m.chartKey = mem.pressurePercent == nil ? nil : key("pressure")
        m.chartMax = 100
        m.note = "Uses the same three levels as Activity Monitor."
        return m
    }

    private var swap: BreakdownModel {
        guard let mem = state.memory else {
            var m = BreakdownModel(title: "Swap", subtitle: "memory written to disk", content: .keyValue([]))
            m.emptyText = waiting
            return m
        }
        return BreakdownModel(title: "Swap", subtitle: "memory written to disk", content: .keyValue([
            KeyValue("Used", "\(fmt.bytes(mem.swapUsed)) of \(fmt.bytes(mem.swapTotal))"),
            KeyValue("Swap-ins", fmt.count(mem.swapIns)),
            KeyValue("Swap-outs", fmt.count(mem.swapOuts)),
            KeyValue("Compressions", fmt.count(mem.compressions)),
            KeyValue("Decompressions", fmt.count(mem.decompressions)),
        ]))
    }

    // MARK: Network

    private var interfaces: BreakdownModel {
        var m = BreakdownModel(title: "Interfaces", subtitle: "live rate per interface", content: .list([]))
        m.fixedRows = max(1, item.breakdownRows)
        m.twoLineRows = true
        guard let list = interfaceCandidates else {
            m.emptyText = waiting
            return m
        }
        m = ranked(m, .interfaces, list)
        if case .list(let rows) = m.content, rows.isEmpty { m.emptyText = "No active interfaces." }
        return m
    }

    private var interfaceCandidates: [RankCandidate]? {
        guard let n = state.network else { return nil }
        return n.interfaces.map { i in
            var sub = [i.bsdName]
            if let ip = i.ipv4 { sub.append(ip) }
            if i.linkBitsPerSecond > 0 { sub.append(fmt.count(i.linkBitsPerSecond / 1e6) + " Mbps") }
            return RankCandidate(key: i.bsdName, value: i.downBps + i.upBps,
                                 row: ListRow(id: i.bsdName, name: i.displayName, sub: sub.joined(separator: " · "),
                                              value: fmt.rate(i.downBps + i.upBps, network: true), sparkKey: "if:\(i.bsdName)"))
        }
    }

    private var netApps: BreakdownModel {
        var m = BreakdownModel(title: "Top apps", subtitle: "download + upload · live", content: .list([]))
        m.fixedRows = max(1, item.breakdownRows)
        m.note = "Comes from nettop. It runs while a Mac Stats menu is open, for 2 minutes after, and during high network activity."
        m.action = .openNetworkWindow
        if !state.netAppsAvailable { m.emptyText = "Not available on this Mac."; return m }
        guard let list = netAppCandidates else { m.emptyText = waiting; return m }
        m = ranked(m, .netApps, list)
        if case .list(let rows) = m.content, rows.isEmpty { m.emptyText = "No app is using the network right now." }
        return m
    }

    private var netAppCandidates: [RankCandidate]? {
        guard let apps = state.netApps else { return nil }
        var merged: [String: (down: Double, up: Double)] = [:]
        for a in apps { merged[a.name, default: (0, 0)].down += a.downBps; merged[a.name, default: (0, 0)].up += a.upBps }
        return merged.map { name, r in
            let v = r.down >= r.up ? "↓ " + fmt.rate(r.down, network: true) : "↑ " + fmt.rate(r.up, network: true)
            return RankCandidate(key: name, value: r.down + r.up,
                                 row: ListRow(id: name, name: name, value: v, sparkKey: "net:\(name)"))
        }
    }

    private var netTotals: BreakdownModel {
        guard let n = state.network else {
            var m = BreakdownModel(title: "Totals", subtitle: "since midnight and since boot", content: .keyValue([]))
            m.emptyText = waiting
            return m
        }
        let boot = n.totalsSinceBoot
        var kv = [
            KeyValue("Downloaded today", fmt.bytes(n.todayIn)),
            KeyValue("Uploaded today", fmt.bytes(n.todayOut)),
            KeyValue("Since boot", "↓ \(fmt.bytes(boot.down)) · ↑ \(fmt.bytes(boot.up))"),
        ]
        if n.peakToday > 0 {
            kv.append(KeyValue("Peak today", fmt.rate(n.peakToday, network: true) + " at " +
                               TimeLabels.clock(Date(timeIntervalSince1970: n.peakTodayAt))))
        }
        var m = BreakdownModel(title: "Totals", subtitle: "since midnight and since boot", content: .keyValue(kv))
        m.note = "Today's totals count while Mac Stats runs."
        return m
    }

    private var publicIP: BreakdownModel {
        let local = state.network?.interfaces.first { $0.ipv4 != nil && $0.bsdName.hasPrefix("en") }?.ipv4
            ?? state.network?.interfaces.first { $0.ipv4 != nil }?.ipv4
        let p = state.publicIP
        guard p.enabled else {
            var m = BreakdownModel(title: "Public IP", subtitle: "off", content: .keyValue([
                KeyValue("Local", local ?? "–"),
                KeyValue("Public", "off"),
            ]))
            m.note = "Turn it on in Settings › Network. Mac Stats then asks a public web service for your address when you open this panel."
            return m
        }
        var publicText = "–"
        if let a = p.address { publicText = p.failed ? a + " (last known)" : a }
        else if p.isLooking { publicText = "looking up…" }
        else if p.failed { publicText = "could not check" }
        var kv = [KeyValue("Local", local ?? "–"), KeyValue(p.paths.isEmpty ? "Public" : "Public (default)", publicText)]
        for path in p.paths {
            let label = "Via " + PublicIP.label(for: path.interface, network: state.network)
            kv.append(KeyValue(label, path.address ?? (path.failed ? "no way out" : "looking up…")))
        }
        if let at = p.checkedAt { kv.append(KeyValue("Checked", TimeLabels.clock(Date(timeIntervalSince1970: at)))) }
        if let source = p.source { kv.append(KeyValue("From", source)) }
        var m = BreakdownModel(title: "Public IP", subtitle: p.isLooking ? "looking up…" : "asked when you open this panel",
                               content: .keyValue(kv))
        m.note = "Asked over HTTPS from Cloudflare (1.1.1.1), with ipify as a backup, only when you open this panel. "
            + "The answer is kept for 5 minutes. The service sees your public address and nothing else."
        if !p.isLooking { m.action = .refreshPublicIP }
        return m
    }

    // MARK: GPU

    private var gpuApps: BreakdownModel {
        var m = BreakdownModel(title: "Top apps", subtitle: "share of GPU time · last 2 s", content: .list([]))
        m.fixedRows = max(1, item.breakdownRows)
        m.note = "Per-app GPU time comes from undocumented IORegistry keys. It is experimental and hides itself if the keys are missing."
        guard let apps = state.gpuApps, let list = gpuAppCandidates else { m.emptyText = waiting; return m }
        m = ranked(m, .gpuApps, list)
        if apps.isEmpty {
            m.emptyText = "Not available on this Mac."
        } else if case .list(let rows) = m.content, rows.isEmpty {
            m.emptyText = "No app is using the GPU right now."
        }
        return m
    }

    private var gpuAppCandidates: [RankCandidate]? {
        guard let apps = state.gpuApps else { return nil }
        var merged: [String: (share: Double, count: Int)] = [:]
        for a in apps { merged[a.name, default: (0, 0)].share += a.share; merged[a.name, default: (0, 0)].count += 1 }
        return merged.map { name, g in
            RankCandidate(key: name, value: g.share,
                          row: ListRow(id: name, name: name, value: fmt.percent(g.share), sparkKey: "gpu:\(name)", count: g.count))
        }
    }

    private var gpuMemory: BreakdownModel {
        guard let g = state.gpu else {
            var m = BreakdownModel(title: "GPU memory", subtitle: "memory used by the GPU", content: .keyValue([]))
            m.emptyText = "Not available on this Mac."
            return m
        }
        var kv: [KeyValue] = [KeyValue("In use", g.memoryInUse.map(fmt.bytes) ?? "–"),
                              KeyValue("Allocated", g.memoryAllocated.map(fmt.bytes) ?? "–")]
        if let peak = history.points(key("mem"), range: .m15, now: now).map(\.max).max() {
            kv.append(KeyValue("Peak (15 min)", fmt.bytes(peak)))
        }
        var m = BreakdownModel(title: "GPU memory", subtitle: "unified memory used by the GPU", content: .keyValue(kv))
        m.chartKey = g.memoryInUse == nil ? nil : key("mem")
        m.chartRange = .m15
        return m
    }

    // MARK: Disk I/O

    private var perDisk: BreakdownModel {
        var m = BreakdownModel(title: "Per disk", subtitle: "physical disks · live", content: .list([]))
        m.fixedRows = max(1, item.breakdownRows)
        m.twoLineRows = true
        guard let list = diskCandidates else {
            m.emptyText = waiting
            return m
        }
        m = ranked(m, .perDisk, list)
        if case .list(let rows) = m.content, rows.isEmpty { m.emptyText = "No disks found." }
        return m
    }

    private var diskCandidates: [RankCandidate]? {
        guard let d = state.diskIO else { return nil }
        return d.disks.map {
            RankCandidate(key: $0.name, value: $0.readBps + $0.writeBps,
                          row: ListRow(id: $0.name, name: $0.name,
                                       sub: "\($0.detail) · R \(fmt.rate($0.readBps)) · W \(fmt.rate($0.writeBps))",
                                       value: fmt.rate($0.readBps + $0.writeBps), sparkKey: "dsk:\($0.name)"))
        }
    }

    private var diskOperations: BreakdownModel {
        guard let d = state.diskIO else {
            var m = BreakdownModel(title: "Operations", subtitle: "per second · all disks", content: .keyValue([]))
            m.emptyText = waiting
            return m
        }
        return BreakdownModel(title: "Operations", subtitle: "per second · all disks", content: .keyValue([
            KeyValue("Reads", fmt.count(d.readOps) + " /s"),
            KeyValue("Writes", fmt.count(d.writeOps) + " /s"),
            KeyValue("Avg read latency", String(format: "%.2f ms", d.readLatencyMs)),
            KeyValue("Avg write latency", String(format: "%.2f ms", d.writeLatencyMs)),
        ]))
    }

    // MARK: Disk usage

    private var volumes: BreakdownModel {
        guard let u = state.diskUsage, !u.volumes.isEmpty else {
            var m = BreakdownModel(title: "Volumes", subtitle: "used / total", content: .bars([]))
            m.emptyText = waiting
            return m
        }
        let row = { (v: VolumeStat) in
            BarRow(id: v.path, label: v.name, fraction: v.total > 0 ? v.used / v.total : 0,
                   text: "\(fmt.bytes(v.used)) / \(fmt.bytes(v.total))")
        }
        var groups: [BarGroup] = []
        let internalVols = u.volumes.filter(\.isInternal), externalVols = u.volumes.filter { !$0.isInternal }
        if !internalVols.isEmpty { groups.append(BarGroup(name: "Internal", rows: internalVols.map(row))) }
        if !externalVols.isEmpty { groups.append(BarGroup(name: "External", rows: externalVols.map(row))) }
        var m = BreakdownModel(title: "Volumes", subtitle: "used / total", content: .bars(groups))
        m.wideLabels = true
        return m
    }

    private var largestFolders: BreakdownModel {
        var sub = "scan on request"
        if folders.isRunning { sub = "scanning…" } else if let at = folders.finishedAt {
            sub = "last scan " + TimeLabels.clock(Date(timeIntervalSince1970: at))
            if let d = folders.duration { sub += " · took \(Int(d.rounded())) s" }
        }
        let rows = folders.results.sorted { $0.bytes > $1.bytes }.map {
            ListRow(id: $0.path, name: $0.name, value: fmt.bytes($0.bytes))
        }
        var m = BreakdownModel(title: "Largest folders", subtitle: sub, content: .list(rows))
        m.action = folders.isRunning ? .cancelScan : .scanFolders
        if rows.isEmpty { m.emptyText = folders.isRunning ? "Scanning your folders…" : "Click Scan to measure your largest folders." }
        m.note = "Scanned only when you ask. Needs Full Disk Access to look inside other apps' data."
        return limited(m)
    }

    private var diskTrend: BreakdownModel {
        let presenter = ItemPresenter(item: item, state: state, units: fmt.units, history: history, now: now)
        var kv: [KeyValue] = []
        if let perDay = presenter.trendPerDay {
            kv.append(KeyValue("Change per day", (perDay >= 0 ? "+" : "−") + fmt.bytes(abs(perDay))))
            if perDay > 0, let v = state.diskUsage?.volume(for: item.target) {
                kv.append(KeyValue("Full in", "~\(Int((v.available / perDay).rounded())) days"))
            }
            let pts = history.points(key("used"), range: .d7, now: now, maxPoints: 168)
            var jump = 0.0, at = 0.0
            for (a, b) in zip(pts, pts.dropFirst()) where b.avg - a.avg > jump { jump = b.avg - a.avg; at = b.t }
            if jump > 0 {
                let d = Date(timeIntervalSince1970: at)
                kv.append(KeyValue("Biggest jump", "+" + fmt.bytes(jump) + " · " + TimeLabels.when(d, range: .d7, now: Date(timeIntervalSince1970: now))))
            }
        } else {
            kv.append(KeyValue("Change per day", "needs 1 h of history"))
        }
        kv.append(KeyValue("Checked every", "10 min"))
        var m = BreakdownModel(title: "Trend", subtitle: "last 7 days", content: .keyValue(kv))
        m.chartKey = key("used")
        m.chartRange = .d7
        m.chartMax = presenter.chartMax
        return m
    }
}
