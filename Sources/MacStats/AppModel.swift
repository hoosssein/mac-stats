import AppKit
import os
import Observation
import ServiceManagement
import StatsCore
import StatsKit
import SwiftUI

/// One series of a chart: its spec and its points.
struct ChartSeries: Identifiable {
    var id: String { spec.key }
    let spec: SeriesSpec
    let points: [ChartPoint]
}

/// UI layer (state): the app's single source of state. Owns the config, live values, history and the
/// sampling loop. Views read it; changes go through `update(_:)` so side effects (save, appearance,
/// history settings, menu bar) always run.
@MainActor
@Observable
final class AppModel {
    private(set) var config: AppConfig
    private(set) var live = LiveState()
    private(set) var history: HistoryStore
    private(set) var sparks: [String: AppSparkStore] = [:]
    private(set) var folderScan = FolderScanState()
    private(set) var now: Double = Date().timeIntervalSince1970
    private(set) var historyFileSize: Double = 0
    var optionKeyDown = false
    var screenLocked = false
    /// Breakdown panels that are open right now (set by the panel controller).
    private(set) var openBreakdowns: Set<BreakdownKind> = []
    /// Stable row order of the open ranked lists (docs/kb/product-spec.md section 5.1).
    private(set) var rankings: [BreakdownKind: StableRanking] = [:]
    /// Per-app network history and high activity events (docs/kb/product-spec.md section 12).
    private(set) var netTracker = NetActivityTracker()
    /// Why per-app network tracking runs right now. Nil = it does not run.
    private(set) var netTrackingReason: String?
    private(set) var networkWindowOpen = false
    /// Items that are unusually busy right now, by item id (docs/kb/product-spec.md section 2.4).
    private(set) var busy: [String: BusyState] = [:]
    /// The period picked on the Network Activity chart (seconds since 1970). Nil = the table shows live values.
    var networkPeriod: ClosedRange<Double>?

    @ObservationIgnored private let store = ConfigStore()
    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private let netTop = NetTopSampler()
    @ObservationIgnored let database = HistoryDatabase()
    @ObservationIgnored private let folderScanner = FolderScan()
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var netTopTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var forceDiskUsage = true
    /// Newest saved bucket start per series and tier (series close buckets at different times).
    @ObservationIgnored private var lastSaved: [String: [Int: Double]] = [:]
    @ObservationIgnored private var lastHistorySave: Double = 0
    @ObservationIgnored private var sparkRecordedAt: [String: Double] = [:]
    /// Modification time of config.json as last read or written by the app; a different time means a hand edit.
    @ObservationIgnored private var configFileDate: Date?
    @ObservationIgnored private var configCheckedAt: Double = 0
    @ObservationIgnored private var onBattery = false
    @ObservationIgnored private var batteryCheckedAt: Double = 0
    @ObservationIgnored private var openBreakdownItems: [BreakdownKind: String] = [:]
    @ObservationIgnored private var menusOpen = false
    @ObservationIgnored private var menusClosedAt: Double?
    @ObservationIgnored private var lastNetAppsAt: Double?
    @ObservationIgnored private let eventStore = NetEventStore()
    @ObservationIgnored private let publicIPLookup = PublicIPLookup()
    /// The local addresses when the public IP was last asked; a change means a new network.
    @ObservationIgnored private var publicIPLocalKey: String?
    @ObservationIgnored private var eventsDirty = false
    @ObservationIgnored private var busyDetectors: [String: BusyDetector] = [:]
    /// Called when an item becomes busy or calm, so the menu bar can add or remove it.
    @ObservationIgnored var onBusyChange: (() -> Void)?
    /// Opens the Network Activity window (set by the app delegate).
    @ObservationIgnored var openNetworkWindow: (() -> Void)?
    /// Called after every config change with the old and new config.
    @ObservationIgnored var onConfigChange: ((AppConfig, AppConfig) -> Void)?
    /// Called after each sampling round.
    @ObservationIgnored var onTick: (() -> Void)?

    init() {
        let store = ConfigStore()
        let c = store.load()
        config = c
        history = HistoryStore(keepDays: c.history.keepDays)
        configFileDate = store.modificationDate
        netTracker.detector.configure(thresholdBytes: c.network.thresholdBytes,
                                      windowSeconds: Double(c.network.highActivitySeconds),
                                      normalFactor: Double(c.network.normalFactor))
        live.publicIP.enabled = c.network.publicIP != .off
    }

    // MARK: Config

    var units: Units { config.general.units }

    func update(_ change: (inout AppConfig) -> Void) {
        update(save: true, change)
    }

    /// `save: false` applies a config read from disk without writing it back.
    func update(save: Bool, _ change: (inout AppConfig) -> Void) {
        let old = config
        var next = config
        change(&next)
        guard next != old else { return }
        config = next
        if next.history.keepDays != old.history.keepDays { history.setKeepDays(next.history.keepDays) }
        if next.history.perAppHistory != old.history.perAppHistory { sparks.removeAll() }
        if next.general.openAtLogin != old.general.openAtLogin { applyLoginItem() }
        if next.network != old.network {
            netTracker.detector.configure(thresholdBytes: next.network.thresholdBytes,
                                          windowSeconds: Double(next.network.highActivitySeconds),
                                          normalFactor: Double(next.network.normalFactor))
            updateNetTracking()
        }
        if next.network.publicIP != old.network.publicIP {
            live.publicIP = PublicIPState()
            live.publicIP.enabled = next.network.publicIP != .off
            if live.publicIP.enabled, openBreakdowns.contains(.publicIP) { refreshPublicIP(force: true) }
        }
        if save { scheduleSave() }
        onConfigChange?(old, next)
    }

    /// A binding that writes through `update(_:)`.
    func binding<T>(_ path: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(get: { self.config[keyPath: path] }, set: { v in self.update { $0[keyPath: path] = v } })
    }

    func itemBinding<T>(_ id: String, _ path: WritableKeyPath<ItemConfig, T>, fallback: T) -> Binding<T> {
        Binding(get: { self.config.item(id: id)?[keyPath: path] ?? fallback },
                set: { v in self.update { c in
                    if let i = c.index(of: id) { c.items[i][keyPath: path] = v }
                } })
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = config
        let store = self.store
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                try store.save(snapshot)
                self?.configFileDate = store.modificationDate
            } catch {
                Log.app.error("saving config.json failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Applies hand edits to config.json while the app runs (checked every 2 s).
    /// Invalid JSON is ignored: the current settings stay and an error is logged.
    private func reloadConfigIfEdited() {
        let t = Date().timeIntervalSince1970
        guard t - configCheckedAt >= 2 else { return }
        configCheckedAt = t
        guard let date = store.modificationDate, date != configFileDate else { return }
        configFileDate = date
        do {
            guard let edited = try store.loadIfValid() else { return }
            Log.app.notice("config.json changed on disk; applying it")
            update(save: false) { $0 = edited }
        } catch {
            Log.app.error("config.json changed but could not be read; keeping current settings: \(error.localizedDescription, privacy: .public)")
        }
    }

    func replaceConfig(_ c: AppConfig) { update { $0 = c } }

    /// The appearance for the app's own panels and windows. Nil follows the system.
    /// The menu bar items are not changed: they always follow the menu bar (docs/kb/product-spec.md section 8).
    var nsAppearance: NSAppearance? {
        switch config.general.appearance {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func applyLoginItem() {
        // Only an app bundle can register itself as a login item. The CI self-test never registers.
        guard Bundle.main.bundlePath.hasSuffix(".app"), SelfTest.reportPath == nil else { return }
        let service = SMAppService.mainApp
        do {
            if config.general.openAtLogin {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            Log.app.error("login item change failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Presenters and chart data

    func presenter(_ item: ItemConfig) -> ItemPresenter {
        ItemPresenter(item: item, state: live, units: units, history: history, now: now)
    }

    func breakdown(_ item: ItemConfig, _ kind: BreakdownKind) -> BreakdownModel {
        let interval = kind.needsProcesses ? 2.0 : Double(item.sampleSeconds)
        return BreakdownPresenter(item: item, state: live, units: units, history: history, now: now,
                                  folders: folderScan, sampleSeconds: interval, rankings: rankings).model(kind)
    }

    func chartSeries(_ item: ItemConfig, range: ChartRange) -> [ChartSeries] {
        item.descriptor.series.map {
            ChartSeries(spec: $0, points: history.points(HistoryStore.key(item: item.id, series: $0.key), range: range, now: now))
        }
    }

    func points(_ key: String, range: ChartRange) -> [ChartPoint] { history.points(key, range: range, now: now) }

    /// Values for the menu bar sparkline: the samples of the chart window (last 30 s, 1 min or 2 min).
    func spark(_ item: ItemConfig) -> [Double] {
        history.recent(HistoryStore.key(item: item.id, series: "main"), seconds: Double(item.menuBarChartSeconds), now: now)
    }

    func appSpark(_ key: String?) -> [Double] {
        guard let key, let colon = key.firstIndex(of: ":") else { return [] }
        return sparks[String(key[..<colon])]?.series(String(key[key.index(after: colon)...])) ?? []
    }

    // MARK: Panels

    /// The open breakdown panels and the item each one belongs to.
    func setOpenBreakdowns(_ items: [BreakdownKind: String]) {
        openBreakdownItems = items
        // A list that closes starts fresh (sorted by value) the next time it opens.
        for kind in rankings.keys where items[kind] == nil { rankings[kind] = nil }
        let kinds = Set(items.keys)
        guard kinds != openBreakdowns else { return }
        if kinds.contains(.publicIP), !openBreakdowns.contains(.publicIP) { refreshPublicIP(force: false) }
        openBreakdowns = kinds
        if !kinds.contains(.gpuApps) { live.gpuApps = nil }
        updateRankings(now: Date().timeIntervalSince1970)
    }

    /// A menu opened: refresh disk usage on the next round and start per-app network tracking.
    func panelOpened() {
        forceDiskUsage = true
        menusOpen = true
        menusClosedAt = nil
        updateNetTracking()
    }

    /// All menus closed: tracking goes on for the "keep tracking" time.
    func panelsClosed() {
        guard menusOpen else { return }
        menusOpen = false
        menusClosedAt = Date().timeIntervalSince1970
        updateNetTracking()
    }

    func setNetworkWindowOpen(_ open: Bool) {
        guard open != networkWindowOpen else { return }
        networkWindowOpen = open
        if !open { networkPeriod = nil }
        updateNetTracking()
    }

    /// Feeds the live values of each open ranked list into its stable ranking.
    private func updateRankings(now t: Double) {
        for (kind, itemID) in openBreakdownItems where BreakdownPresenter.rankedKinds.contains(kind) {
            guard let item = config.item(id: itemID) else { continue }
            let p = BreakdownPresenter(item: item, state: live, units: units, history: history, now: t)
            guard let list = p.candidates(kind) else { continue }
            var r = rankings[kind] ?? StableRanking(capacity: item.breakdownRows)
            r.update(list, now: t, capacity: item.breakdownRows, joinAbove: BreakdownPresenter.joinAbove(kind))
            rankings[kind] = r
        }
    }

    // MARK: Network tracking (docs/kb/product-spec.md section 12.1)

    /// Per-app tracking (nettop) runs while a menu or the Network Activity window is open, for the
    /// "keep tracking" time after the menus close, and during high network activity.
    private func updateNetTracking() {
        let t = Date().timeIntervalSince1970
        let keep = Double(config.network.keepTrackingSeconds)
        var reason: String?
        if networkWindowOpen {
            reason = "the Network Activity window is open"
        } else if menusOpen {
            reason = "a Mac Stats menu is open"
        } else if netTracker.currentEvent != nil {
            reason = "high network activity"
        } else if let closed = menusClosedAt, t - closed < keep {
            reason = "a menu was open in the last \(TimeLabels.duration(keep))"
        }
        if reason != netTrackingReason { netTrackingReason = reason }
        if reason != nil { startNetTop(at: t) } else { stopNetTop() }
    }

    private func startNetTop(at t: Double) {
        guard netTopTask == nil else { return }
        netTracker.startTracking(at: t)
        Log.sampling.notice("per-app network tracking started")
        netTopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let netTop = self?.netTop else { return }
                let apps = await netTop.sample()
                guard !Task.isCancelled, let self else { return }
                self.applyNetApps(apps)
                // nettop itself takes about a second; a short pause keeps the samples close together.
                try? await Task.sleep(for: .seconds(apps == nil ? 3 : 0.3))
            }
        }
    }

    private func stopNetTop() {
        guard let task = netTopTask else { return }
        task.cancel()
        netTopTask = nil
        netTracker.stopTracking()
        live.netApps = nil
        live.netAppsAvailable = true
        lastNetAppsAt = nil
        Log.sampling.notice("per-app network tracking stopped")
    }

    private func applyNetApps(_ apps: [NetAppStat]?) {
        let t = Date().timeIntervalSince1970
        guard let apps else {
            // nettop failed: say so, and wait before trying again.
            live.netAppsAvailable = false
            live.netApps = []
            lastNetAppsAt = nil
            return
        }
        live.netAppsAvailable = true
        live.netApps = apps
        // Each nettop run measures one second; totals use the time since the last run.
        let interval = lastNetAppsAt.map { min(5, max(1, t - $0)) } ?? 1
        lastNetAppsAt = t
        netTracker.recordApps(apps, at: t, interval: interval)
        if netTracker.currentEvent != nil { eventsDirty = true }
        recordSparks("net", Dictionary(apps.map { ($0.name, $0.downBps + $0.upBps) }, uniquingKeysWith: +))
        updateRankings(now: t)
    }

    /// Feeds the total network rate (no VPN tunnels) into the high activity detector.
    private func detectHighActivity(_ n: NetworkSnapshot, at t: Double) {
        guard config.network.detectHighActivity else { return }
        let r = n.rates(target: nil)
        guard let change = netTracker.recordTotal(rate: r.down + r.up, at: t) else { return }
        switch change {
        case .started:
            let mb = Int(netTracker.detector.windowBytes / 1e6)
            Log.sampling.notice("high network activity started: \(mb) MB in the window")
        case .ended:
            Log.sampling.notice("high network activity ended")
        }
        eventsDirty = true
        saveEvents()
        updateNetTracking()
    }

    // MARK: Busy items (docs/kb/product-spec.md section 2.4)

    /// Ids of busy items; the config decides which of them show in the menu bar.
    var autoShowCandidates: Set<String> { Set(busy.keys) }

    /// Feeds each sampled item's value into its busy detector.
    private func updateBusy(_ r: SampleResult) {
        let kinds = r.sampledKinds
        let high = netTracker.currentEvent != nil
        var changed = false
        for item in config.items where kinds.contains(item.kind) {
            guard let input = BusyRules.input(for: item, state: live, highNetworkActivity: high) else { continue }
            var d = busyDetectors[item.id] ?? BusyDetector(rule: BusyRules.rule(for: item.kind, config.autoShow))
            d.rule = BusyRules.rule(for: item.kind, config.autoShow)
            if let change = d.add(input.value, at: r.time, forced: input.forced) {
                changed = true
                Log.sampling.notice("\(item.kind.rawValue, privacy: .public) is \(change == .started ? "busy" : "calm again", privacy: .public)")
            }
            busyDetectors[item.id] = d
            if busy[item.id] != d.state { busy[item.id] = d.state }
        }
        let ids = Set(config.items.map(\.id))
        for id in busy.keys where !ids.contains(id) { busy[id] = nil; changed = true }
        busyDetectors = busyDetectors.filter { ids.contains($0.key) }
        if changed { onBusyChange?() }
    }

    /// For the CI self-test only: marks an item busy as if its rule had fired. It calms down like any busy item.
    func markBusyForSelfTest(_ id: String) {
        guard let item = config.item(id: id) else { return }
        let rule = BusyRules.rule(for: item.kind, config.autoShow)
        var d = BusyDetector(rule: rule)
        let value = BusyRules.input(for: item, state: live, highNetworkActivity: false)?.value ?? 0
        d.add(value, at: now, forced: .aboveLimit(rule.limit ?? 0))
        busyDetectors[id] = d
        busy[id] = d.state
        onBusyChange?()
    }

    private func saveEvents() {
        guard eventsDirty else { return }
        eventsDirty = false
        let events = netTracker.events
        let store = eventStore
        Task { await store.save(events) }
    }

    func clearNetworkApps() { netTracker.clearApps() }

    // MARK: Public IP (docs/kb/product-spec.md section 5.2)

    /// Asks the public IP service, unless a fresh answer for the same local network is known (`force` asks anyway).
    func refreshPublicIP(force: Bool) {
        guard config.network.publicIP != .off, !live.publicIP.isLooking else { return }
        let t = Date().timeIntervalSince1970
        let localKey = (live.network?.interfaces.compactMap(\.ipv4) ?? []).sorted().joined(separator: ",")
        if !force, !live.publicIP.failed, live.publicIP.address != nil, localKey == publicIPLocalKey,
           let at = live.publicIP.checkedAt, t - at < PublicIP.cacheSeconds { return }
        publicIPLocalKey = localKey
        live.publicIP.isLooking = true
        let lookup = publicIPLookup
        // "Each network path": every interface with an IPv4 address (Wi-Fi, Ethernet, VPN tunnels).
        let pathNames = config.network.publicIP == .eachPath
            ? (live.network?.interfaces.filter { $0.ipv4 != nil }.map(\.bsdName) ?? []) : []
        if pathNames.isEmpty { live.publicIP.paths = [] }
        Task { [weak self] in
            async let paths = lookup.lookupPaths(pathNames)
            let result = await lookup.lookup()
            let perPath = await paths
            guard let self else { return }
            self.live.publicIP.isLooking = false
            self.live.publicIP.paths = self.config.network.publicIP == .eachPath ? perPath : []
            self.live.publicIP.checkedAt = Date().timeIntervalSince1970
            if let result, self.config.network.publicIP != .off {
                self.live.publicIP.address = result.address
                self.live.publicIP.source = result.source
                self.live.publicIP.failed = false
                // The address itself is personal data and is never logged.
                Log.sampling.notice("public IP lookup answered by \(result.source, privacy: .public)")
            } else {
                self.live.publicIP.failed = true
                Log.sampling.error("public IP lookup failed")
            }
        }
    }

    func clearNetworkEvents() {
        netTracker.clearEvents()
        eventsDirty = true
        saveEvents()
    }

    var eventsFileURL: URL { eventStore.url }

    func startFolderScan() {
        guard !folderScan.isRunning else { return }
        folderScan.isRunning = true
        folderScan.results = []
        let started = Date()
        Task { [weak self] in
            guard let scanner = self?.folderScanner else { return }
            let results = await scanner.run { partial in
                Task { @MainActor [weak self] in
                    if self?.folderScan.isRunning == true { self?.folderScan.results = partial }
                }
            }
            guard let self else { return }
            self.folderScan.results = results
            self.folderScan.isRunning = false
            self.folderScan.finishedAt = Date().timeIntervalSince1970
            self.folderScan.duration = Date().timeIntervalSince(started)
        }
    }

    func cancelFolderScan() { folderScanner.cancel() }

    // MARK: Sampling loop

    func start() {
        applyLoginItem()
        loopTask = Task { [weak self] in
            await self?.loadHistory()
            while !Task.isCancelled {
                await self?.sampleOnce()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func loadHistory() async {
        await database.prune(now: Date().timeIntervalSince1970, keepDays: config.history.keepDays)
        let rows = await database.load()
        var grouped: [String: [Int: [Bucket]]] = [:]
        for r in rows { grouped[r.key, default: [:]][r.tier, default: []].append(r.bucket) }
        for (key, tiers) in grouped {
            for (tier, buckets) in tiers {
                history.restore(key: key, tier: tier, buckets: buckets)
                if let t = buckets.last?.t { lastSaved[key, default: [:]][tier] = t }
            }
        }
        historyFileSize = await database.fileSize()
        Log.history.notice("loaded \(rows.count) saved history buckets for \(grouped.count) series")
        netTracker.restore(events: await eventStore.load())
        Log.history.notice("loaded \(self.netTracker.events.count) network activity events")
    }

    private func makeRequest() -> Sampler.Request {
        let t = Date().timeIntervalSince1970
        if t - batteryCheckedAt > 30 { onBattery = SystemState.onBattery; batteryCheckedAt = t }
        var intervals: [MetricKind: Double] = [:]
        for item in config.items {
            let s = onBattery ? config.general.onBattery.seconds(onPower: item.sampleSeconds) : item.sampleSeconds
            intervals[item.kind] = min(intervals[item.kind] ?? .infinity, Double(s))
        }
        if intervals[.diskUsage] != nil { intervals[.diskUsage] = 600 }
        // High activity detection needs the network totals even without a Network item.
        if config.network.detectHighActivity, intervals[.network] == nil { intervals[.network] = 2 }
        // CPU totals are needed to compute "System and other users".
        let processPanel = openBreakdowns.contains { $0.needsProcesses }
        let processInterval: Double? = processPanel ? 2 : (config.history.perAppHistory == .off ? nil : 5)
        if processInterval != nil, intervals[.cpu] == nil { intervals[.cpu] = 1 }
        let force = forceDiskUsage
        forceDiskUsage = false
        return Sampler.Request(intervals: intervals, processInterval: processInterval,
                               gpuApps: openBreakdowns.contains(.gpuApps), forceDiskUsage: force)
    }

    private func sampleOnce() async {
        reloadConfigIfEdited()
        let result = await sampler.sample(makeRequest())
        apply(result)
        onTick?()
    }

    private func apply(_ r: SampleResult) {
        if live.time == 0 {
            let kinds = r.sampledKinds.map(\.rawValue).sorted().joined(separator: ", ")
            Log.sampling.notice("first sample: \(kinds, privacy: .public)")
        }
        now = r.time
        if let c = r.cpu { live.cpu = c }
        if let m = r.memory { live.memory = m }
        if let n = r.network { live.network = n }
        if let g = r.gpu { live.gpu = g }
        if let d = r.diskIO { live.diskIO = d }
        if let u = r.diskUsage { live.diskUsage = u }
        if let p = r.processes {
            live.processes = p
            recordSparks("cpu", Dictionary(p.processes.map { ($0.name, $0.cpu) }, uniquingKeysWith: +))
            recordSparks("mem", Dictionary(p.processes.map { ($0.name, $0.memory) }, uniquingKeysWith: max))
            recordSparks("disk", Dictionary(p.processes.map { ($0.name, $0.readBps + $0.writeBps) }, uniquingKeysWith: +))
        }
        if openBreakdowns.contains(.gpuApps), let g = r.gpuApps {
            live.gpuApps = g
            recordSparks("gpu", Dictionary(g.map { ($0.name, $0.share) }, uniquingKeysWith: +))
        }
        if let n = r.network {
            recordSparks("if", Dictionary(n.interfaces.map { ($0.bsdName, $0.downBps + $0.upBps) }, uniquingKeysWith: +))
        }
        if let d = r.diskIO {
            recordSparks("dsk", Dictionary(d.disks.map { ($0.name, $0.readBps + $0.writeBps) }, uniquingKeysWith: +))
        }
        live.time = r.time
        if let n = r.network { detectHighActivity(n, at: r.time) }
        updateBusy(r)
        updateRankings(now: r.time)
        updateNetTracking()

        let kinds = r.sampledKinds
        var values: [String: Double] = [:]
        for item in config.items where kinds.contains(item.kind) {
            for (k, v) in presenter(item).historyValues { values[HistoryStore.key(item: item.id, series: k)] = v }
        }
        if !values.isEmpty { history.record(values, at: r.time) }
        saveHistoryIfDue()
    }

    /// Per-app sparklines keep one point every 5 s, so the buffer covers exactly the chosen window.
    private func recordSparks(_ group: String, _ values: [String: Double]) {
        guard config.history.perAppHistory != .off || !openBreakdowns.isEmpty else { return }
        let t = Date().timeIntervalSince1970
        guard t - (sparkRecordedAt[group] ?? 0) >= 4.5 else { return }
        sparkRecordedAt[group] = t
        let seconds = max(config.history.perAppHistory.seconds, 120)
        let capacity = Int(seconds / 5)
        if sparks[group]?.capacity != capacity { sparks[group] = AppSparkStore(capacity: capacity) }
        sparks[group]!.record(values, keepTop: 20)
    }

    private func saveHistoryIfDue() {
        guard now - lastHistorySave >= 30 else { return }
        lastHistorySave = now
        saveEvents()
        var rows: [HistoryDatabase.Row] = []
        for u in history.unsaved(after: lastSaved) {
            rows.append(HistoryDatabase.Row(key: u.key, tier: u.tier, bucket: u.bucket))
            lastSaved[u.key, default: [:]][u.tier] = max(lastSaved[u.key]?[u.tier] ?? -.infinity, u.bucket.t)
        }
        let db = database
        let keepDays = config.history.keepDays
        let t = now
        Task { [weak self] in
            await db.save(rows)
            if Int(t) % 3600 < 30 { await db.prune(now: t, keepDays: keepDays) }
            let size = await db.fileSize()
            self?.historyFileSize = size
        }
    }

    func deleteAllHistory() {
        history.removeAll()
        sparks.removeAll()
        lastSaved = [:]
        netTracker.clearApps()
        clearNetworkEvents()
        Task { [weak self] in
            guard let db = self?.database else { return }
            await db.deleteAll()
            let size = await db.fileSize()
            self?.historyFileSize = size
        }
    }
}
