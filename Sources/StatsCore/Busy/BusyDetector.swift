import Foundation

// Model layer: finds when a resource is unusually busy, so a hidden item can show itself in the menu bar.
// See docs/kb/product-spec.md section 2.4.

/// Why an item counts as busy.
public enum BusyReason: Sendable, Equatable {
    /// At or above a fixed limit, for example CPU at 60% or more.
    case aboveLimit(Double)
    /// At least this many times the learned normal value.
    case aboveNormal(factor: Double)
    /// At least this much above the learned normal value (memory, disk space: values that cannot triple).
    case jump(Double)
    /// High network activity (docs/kb/product-spec.md section 12.2).
    case highNetworkActivity
    /// macOS reports memory pressure as warning or critical.
    case memoryPressure
}

/// A busy item: since when, why, the value that made it busy and its normal value then.
public struct BusyState: Sendable, Equatable {
    public var since: Double
    public var reason: BusyReason
    public var value: Double
    public var normal: Double

    public init(since: Double, reason: BusyReason, value: Double, normal: Double) {
        self.since = since; self.reason = reason; self.value = value; self.normal = normal
    }
}

/// When a value counts as busy. Any rule that is set is enough.
public struct BusyRule: Sendable, Equatable {
    /// Busy at or above this value.
    public var limit: Double?
    /// Busy at `factor` × normal or more (0 = off) ...
    public var factor: Double
    /// Busy at normal + `jump` or more (nil = off) ...
    public var jump: Double?
    /// ... but only when the value is also at least `floor` (tiny values never count).
    public var floor: Double
    /// The rule must hold this long before the item shows.
    public var sustain: Double
    /// The value must stay below `calmRatio` of the start level this long before the item hides again.
    public var keep: Double
    public var calmRatio: Double

    public init(limit: Double? = nil, factor: Double = 0, jump: Double? = nil, floor: Double = 0,
                sustain: Double = 10, keep: Double = 60, calmRatio: Double = 0.8) {
        self.limit = limit; self.factor = factor; self.jump = jump; self.floor = floor
        self.sustain = sustain; self.keep = keep; self.calmRatio = calmRatio
    }

    /// The first rule the value meets, or nil.
    public func reason(for v: Double, normal: Double) -> BusyReason? {
        if let limit, v >= limit { return .aboveLimit(limit) }
        if factor > 0, normal > 0, v >= floor, v >= factor * normal { return .aboveNormal(factor: factor) }
        if let jump, v >= floor, v >= normal + jump { return .jump(jump) }
        return nil
    }
}

/// Learns the normal value of one item and says when it becomes busy and calm again.
///
/// - Normal value: a slow moving average (10 min time constant). While busy it moves slower (30 min), so a long
///   busy period stays one period, and hours of steady load slowly become the new normal.
/// - Start: a rule must hold for `sustain` seconds without a break, so short spikes do not count.
/// - End: the value must stay calm (below `calmRatio` of every start level) for `keep` seconds.
public struct BusyDetector: Sendable, Equatable {
    public static let normalTimeConstant: Double = 600
    public static let busyTimeConstant: Double = 1800

    public var rule: BusyRule
    public private(set) var normal: Double?
    public private(set) var state: BusyState?
    private var candidateSince: Double?
    private var calmSince: Double?
    private var lastAt: Double?

    public init(rule: BusyRule) { self.rule = rule }

    public var isBusy: Bool { state != nil }

    public enum Change: Sendable, Equatable { case started, ended }

    /// Adds one value measured at time `t`. `forced` is a reason from outside (memory pressure, network activity).
    @discardableResult
    public mutating func add(_ v: Double, at t: Double, forced: BusyReason? = nil) -> Change? {
        let dt = lastAt.map { max(0, t - $0) } ?? 0
        lastAt = t
        // The first value is the starting normal, so nothing counts as "above normal" at launch.
        let base = normal ?? v
        var change: Change?

        if var s = state {
            let calm = forced == nil && rule.reason(for: v / rule.calmRatio, normal: base) == nil
            if calm {
                if calmSince == nil { calmSince = t }
                if t - calmSince! >= rule.keep {
                    state = nil
                    calmSince = nil
                    change = .ended
                }
            } else {
                calmSince = nil
                s.value = v
                state = s
            }
        } else if let reason = forced ?? rule.reason(for: v, normal: base) {
            if candidateSince == nil { candidateSince = t }
            if forced != nil || t - candidateSince! >= rule.sustain {
                state = BusyState(since: candidateSince!, reason: reason, value: v, normal: base)
                candidateSince = nil
                calmSince = nil
                change = .started
            }
        } else {
            candidateSince = nil
        }

        let tau = isBusy ? BusyDetector.busyTimeConstant : BusyDetector.normalTimeConstant
        normal = base + (v - base) * (1 - exp(-dt / tau))
        return change
    }

    /// Ends a busy period at once (for example when its item was removed).
    public mutating func reset() {
        state = nil
        candidateSince = nil
        calmSince = nil
    }
}
