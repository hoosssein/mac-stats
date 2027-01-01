import Foundation

// Model layer: high network activity detection and per-app network history.
// See docs/kb/product-spec.md section 12 and docs/kb/configuration.md section 6.

/// Finds periods of high network activity. The rule (docs/kb/product-spec.md section 12.2):
///
/// - Start: the last `windowSeconds` moved more than `thresholdBytes`, and the window's average rate is at
///   least `normalFactor` times the normal rate. 0 turns the second check off.
/// - End: the window's average rate falls below half of the start level. This gap stops flicker.
/// - Normal rate: a slow moving average of the total rate (10 min time constant). During an event it
///   moves even slower (30 min), so a long download stays one event, but steady traffic that lasts
///   about half an hour becomes the new normal.
public struct HighActivityDetector: Sendable, Equatable {
    public enum Change: Sendable, Equatable {
        /// High activity began. `since` is when traffic started to rise inside the window.
        case started(since: Double)
        case ended
    }

    public static let normalTimeConstant: Double = 600
    public static let eventTimeConstant: Double = 1800

    public var thresholdBytes: Double
    public var windowSeconds: Double
    public var normalFactor: Double
    public private(set) var isHigh = false
    /// Bytes moved inside the window.
    public private(set) var windowBytes: Double = 0
    /// The learned normal rate in bytes per second.
    public private(set) var normalRate: Double = 0
    private var samples: [Sample] = []
    private var lastAt: Double?

    struct Sample: Sendable, Equatable { var t: Double; var bytes: Double; var rate: Double }

    public init(thresholdBytes: Double = 10_000_000, windowSeconds: Double = 20, normalFactor: Double = 3) {
        self.thresholdBytes = max(1, thresholdBytes)
        self.windowSeconds = max(1, windowSeconds)
        self.normalFactor = max(0, normalFactor)
    }

    /// The rate at which one app alone would reach the threshold (for example 10 MB / 20 s = 500 KB/s).
    public var heavyRate: Double { thresholdBytes / windowSeconds }

    /// The window average rate that starts an event right now.
    public var startRate: Double { max(heavyRate, normalFactor * normalRate) }

    /// The window's average rate.
    public var windowRate: Double { windowBytes / windowSeconds }

    /// Adds the total rate (bytes per second) measured at time `t`, covering the time since the last call.
    public mutating func add(rate: Double, at t: Double) -> Change? {
        let dt = lastAt.map { min(10, max(0, t - $0)) } ?? 1
        lastAt = t
        let r = max(0, rate)
        samples.append(Sample(t: t, bytes: r * dt, rate: r))
        samples.removeAll { t - $0.t >= windowSeconds }
        windowBytes = samples.reduce(0) { $0 + $1.bytes }

        // Decide with the normal rate from before this sample, then learn from it.
        let start = startRate
        var change: Change?
        if !isHigh, windowBytes > thresholdBytes, windowRate >= start {
            isHigh = true
            let riseLevel = max(1.5 * normalRate, 0.2 * heavyRate)
            change = .started(since: samples.first { $0.rate > riseLevel }?.t ?? t)
        } else if isHigh, windowRate < 0.5 * start {
            isHigh = false
            change = .ended
        }
        let tau = isHigh ? HighActivityDetector.eventTimeConstant : HighActivityDetector.normalTimeConstant
        normalRate += (r - normalRate) * (1 - exp(-dt / tau))
        return change
    }

    /// New limits keep the current state and the learned normal rate.
    public mutating func configure(thresholdBytes: Double, windowSeconds: Double, normalFactor: Double) {
        self.thresholdBytes = max(1, thresholdBytes)
        self.windowSeconds = max(1, windowSeconds)
        self.normalFactor = max(0, normalFactor)
    }
}

/// One measurement for one app.
public struct NetPoint: Sendable, Equatable, Codable {
    /// End of the measured time.
    public var t: Double
    /// Rates in bytes per second.
    public var down: Double
    public var up: Double
    /// Seconds this point stands for (the time since the previous nettop round), so bytes = rate × dt.
    public var dt: Double

    public init(t: Double, down: Double, up: Double, dt: Double = 1) {
        self.t = t; self.down = down; self.up = up; self.dt = dt
    }
    public var total: Double { down + up }
}

/// One app's network use inside a chosen period (docs/kb/product-spec.md section 12.3).
public struct NetPeriodStat: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Bytes moved in the period.
    public var down: Double = 0
    public var up: Double = 0
    public var peakBps: Double = 0
    public var peakAt: Double = 0
    /// The first time in the period that the app moved data at the heavy rate.
    public var heavyFrom: Double?

    public init(name: String) { self.name = name }
    public var total: Double { down + up }
}

/// What Mac Stats knows about one app's network use while tracking ran.
public struct NetAppRecord: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var firstSeen: Double
    public var lastActive: Double
    public var downBps: Double = 0
    public var upBps: Double = 0
    public var totalDown: Double = 0
    public var totalUp: Double = 0
    public var peakBps: Double = 0
    public var peakAt: Double = 0
    /// The first time this app alone moved data at the "heavy" rate.
    public var firstHeavyAt: Double?
    public var samples: RingBuffer<NetPoint>

    public init(name: String, firstSeen: Double, capacity: Int) {
        self.name = name; self.firstSeen = firstSeen; self.lastActive = firstSeen
        samples = RingBuffer(capacity: max(2, capacity))
    }

    public var rate: Double { downBps + upBps }
    public var total: Double { totalDown + totalUp }

    /// What this app moved between `from` and `to` (both included), from its samples.
    public func stats(from: Double, to: Double, heavyRate: Double) -> NetPeriodStat {
        var s = NetPeriodStat(name: name)
        // Oldest first, so the first heavy sample is the earliest one.
        for p in samples.newest(while: { $0.t >= from }) where p.t <= to {
            s.down += p.down * p.dt
            s.up += p.up * p.dt
            if p.total > s.peakBps { s.peakBps = p.total; s.peakAt = p.t }
            if p.total >= heavyRate, s.heavyFrom == nil { s.heavyFrom = p.t }
        }
        return s
    }

    public static func == (a: NetAppRecord, b: NetAppRecord) -> Bool {
        a.name == b.name && a.firstSeen == b.firstSeen && a.lastActive == b.lastActive && a.downBps == b.downBps
            && a.upBps == b.upBps && a.totalDown == b.totalDown && a.totalUp == b.totalUp && a.peakBps == b.peakBps
            && a.peakAt == b.peakAt && a.firstHeavyAt == b.firstHeavyAt && a.samples.count == b.samples.count
            && a.samples.last == b.samples.last
    }
}

/// One app's share of a high activity event.
public struct NetEventApp: Sendable, Equatable, Codable, Identifiable {
    public var id: String { name }
    public var name: String
    public var bytes: Double
    public var peakBps: Double
    public var peakAt: Double
    /// When this app first moved data at the heavy rate during the event.
    public var heavyFrom: Double?

    public init(name: String, bytes: Double = 0, peakBps: Double = 0, peakAt: Double = 0, heavyFrom: Double? = nil) {
        self.name = name; self.bytes = bytes; self.peakBps = peakBps; self.peakAt = peakAt; self.heavyFrom = heavyFrom
    }
}

/// A period of high network activity.
public struct NetActivityEvent: Sendable, Equatable, Codable, Identifiable {
    public var id: Double { detectedAt }
    /// When traffic started to rise (inside the detection window).
    public var startedAt: Double
    /// When the threshold was crossed.
    public var detectedAt: Double
    /// Nil while the event is still going on.
    public var endedAt: Double?
    /// The last sample that belonged to the event (used to close it if the app quits).
    public var lastSeenAt: Double
    /// All interfaces (no VPN tunnels), from detection to end.
    public var bytes: Double
    public var peakBps: Double
    public var peakAt: Double
    public var apps: [NetEventApp]

    public init(startedAt: Double, detectedAt: Double, bytes: Double = 0) {
        self.startedAt = startedAt; self.detectedAt = detectedAt; self.bytes = bytes
        lastSeenAt = detectedAt; peakBps = 0; peakAt = detectedAt; apps = []
    }

    public var isOngoing: Bool { endedAt == nil }

    /// Apps by bytes, biggest first.
    public var topApps: [NetEventApp] { apps.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name } }

    /// The app that reached the heavy rate first (the likely cause).
    public var firstHeavyApp: NetEventApp? {
        apps.filter { $0.heavyFrom != nil }.min { $0.heavyFrom! < $1.heavyFrom! }
    }
}

/// Per-app network history and high activity events.
/// Feed it interface totals all the time (`recordTotal`) and per-app rates while tracking runs (`recordApps`).
public struct NetActivityTracker: Sendable, Equatable {
    public static let maxEvents = 100
    /// One point per nettop run (about 1.3 s), so 3000 points cover a bit more than an hour.
    public static let samplesPerApp = 3000
    /// Apps quiet for longer than this are forgotten.
    public static let forgetAfter: Double = 3600

    public var detector: HighActivityDetector
    public private(set) var apps: [String: NetAppRecord] = [:]
    /// App names in the order they were first seen (the window's stable order).
    public private(set) var order: [String] = []
    /// Newest last. The last one may be ongoing.
    public private(set) var events: [NetActivityEvent] = []
    /// When per-app tracking last started (nil = not tracking).
    public private(set) var trackingSince: Double?
    /// One point per nettop round: the sum over all apps, and the time the round stands for.
    /// It tells which parts of a period were measured.
    public private(set) var rounds = RingBuffer<NetPoint>(capacity: NetActivityTracker.samplesPerApp)
    private var lastTotalAt: Double?

    public init(detector: HighActivityDetector = HighActivityDetector()) {
        self.detector = detector
    }

    public var currentEvent: NetActivityEvent? { events.last.flatMap { $0.isOngoing ? $0 : nil } }

    public mutating func restore(events saved: [NetActivityEvent]) {
        // Events saved as ongoing ended when the app quit; close them at their last known time.
        events = saved.suffix(NetActivityTracker.maxEvents).map { e in
            var e = e
            if e.endedAt == nil { e.endedAt = max(e.detectedAt, e.lastSeenAt) }
            return e
        }
    }

    /// Interface totals: `rate` in bytes per second, measured at time `t`. Returns the detector change.
    @discardableResult
    public mutating func recordTotal(rate: Double, at t: Double) -> HighActivityDetector.Change? {
        let dt = lastTotalAt.map { min(10, max(0, t - $0)) } ?? 1
        lastTotalAt = t
        let bytes = rate * dt
        let change = detector.add(rate: rate, at: t)
        switch change {
        case .started(let since)?:
            events.append(NetActivityEvent(startedAt: since, detectedAt: t, bytes: detector.windowBytes))
            if events.count > NetActivityTracker.maxEvents { events.removeFirst(events.count - NetActivityTracker.maxEvents) }
        case .ended?:
            if let i = events.indices.last, events[i].isOngoing { events[i].endedAt = t }
        case nil:
            if let i = events.indices.last, events[i].isOngoing { events[i].bytes += bytes }
        }
        if let i = events.indices.last, events[i].isOngoing {
            events[i].lastSeenAt = t
            if rate > events[i].peakBps { events[i].peakBps = rate; events[i].peakAt = t }
        }
        return change
    }

    public mutating func startTracking(at t: Double) {
        if trackingSince == nil { trackingSince = t }
    }

    public mutating func stopTracking() { trackingSince = nil }

    /// One nettop round: rates per app over the last `interval` seconds, measured at time `t`.
    public mutating func recordApps(_ stats: [NetAppStat], at t: Double, interval: Double = 1) {
        let heavy = detector.heavyRate
        var merged: [String: (down: Double, up: Double)] = [:]
        for s in stats {
            merged[s.name, default: (0, 0)].down += s.downBps
            merged[s.name, default: (0, 0)].up += s.upBps
        }
        let ongoing = events.indices.last.flatMap { events[$0].isOngoing ? $0 : nil }
        // Apps first seen in the same round are added biggest first, so the order does not depend on chance.
        let round = merged.sorted { a, b in
            let ra = a.value.down + a.value.up, rb = b.value.down + b.value.up
            return ra != rb ? ra > rb : a.key < b.key
        }
        for (name, r) in round {
            if apps[name] == nil {
                apps[name] = NetAppRecord(name: name, firstSeen: t, capacity: NetActivityTracker.samplesPerApp)
                order.append(name)
            }
            // Changed in place: copying a record would also copy its sample buffer.
            NetActivityTracker.add(&apps[name]!, down: r.down, up: r.up, at: t, interval: interval, heavy: heavy)
            let rate = r.down + r.up
            if let i = ongoing, rate > 0 {
                var j = events[i].apps.firstIndex { $0.name == name } ?? -1
                if j < 0 {
                    events[i].apps.append(NetEventApp(name: name))
                    j = events[i].apps.count - 1
                }
                events[i].apps[j].bytes += rate * interval
                if rate > events[i].apps[j].peakBps { events[i].apps[j].peakBps = rate; events[i].apps[j].peakAt = t }
                if rate >= heavy, events[i].apps[j].heavyFrom == nil { events[i].apps[j].heavyFrom = t }
            }
        }
        // Apps that did not show up this round are idle now.
        for name in order where merged[name] == nil {
            guard let rate = apps[name]?.rate, rate != 0 else { continue }
            NetActivityTracker.add(&apps[name]!, down: 0, up: 0, at: t, interval: interval, heavy: heavy)
        }
        rounds.append(NetPoint(t: t, down: merged.values.reduce(0) { $0 + $1.down },
                               up: merged.values.reduce(0) { $0 + $1.up }, dt: interval))
        forgetQuietApps(now: t)
    }

    /// Apps that moved data between `from` and `to`, biggest first.
    public func periodStats(from: Double, to: Double) -> [NetPeriodStat] {
        records.map { $0.stats(from: from, to: to, heavyRate: detector.heavyRate) }
            .filter { $0.total > 0 }
            .sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
    }

    /// How many seconds of `from`...`to` were measured (per-app tracking was on).
    public func coverage(from: Double, to: Double) -> Double {
        let measured = rounds.newest { $0.t >= from }.filter { $0.t <= to }.reduce(0) { $0 + $1.dt }
        return min(max(0, to - from), measured)
    }

    private static func add(_ r: inout NetAppRecord, down: Double, up: Double, at t: Double, interval: Double, heavy: Double) {
        r.downBps = down
        r.upBps = up
        r.totalDown += down * interval
        r.totalUp += up * interval
        let rate = down + up
        if rate > 0 { r.lastActive = t }
        if rate > r.peakBps { r.peakBps = rate; r.peakAt = t }
        if rate >= heavy, r.firstHeavyAt == nil { r.firstHeavyAt = t }
        r.samples.append(NetPoint(t: t, down: down, up: up, dt: interval))
    }

    private mutating func forgetQuietApps(now t: Double) {
        let old = order.filter { (apps[$0].map { t - $0.lastActive } ?? .infinity) > NetActivityTracker.forgetAfter }
        guard !old.isEmpty else { return }
        let drop = Set(old)
        for name in drop { apps[name] = nil }
        order.removeAll { drop.contains($0) }
    }

    /// Records in first-seen order.
    public var records: [NetAppRecord] { order.compactMap { apps[$0] } }

    public mutating func clearApps() {
        apps = [:]
        order = []
        rounds.removeAll()
    }

    public mutating func clearEvents() {
        if let e = currentEvent { events = [e] } else { events = [] }
    }
}

extension NetPoint {
    /// Keeps at most `maxPoints` points by taking the highest download and upload of each bucket,
    /// so short spikes stay visible (Swift Charts gets slow above a few hundred points).
    public static func downsample(_ points: [NetPoint], maxPoints: Int = 300) -> [NetPoint] {
        guard maxPoints > 0, points.count > maxPoints else { return points }
        let size = Int((Double(points.count) / Double(maxPoints)).rounded(.up))
        return stride(from: 0, to: points.count, by: size).map { start in
            let bucket = points[start..<min(points.count, start + size)]
            return NetPoint(t: bucket.last!.t, down: bucket.map(\.down).max() ?? 0, up: bucket.map(\.up).max() ?? 0)
        }
    }
}
