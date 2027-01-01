import Foundation

// Model layer: what "busy" means for each kind of item, and the text that explains it.
// See docs/kb/product-spec.md section 2.4 and docs/kb/configuration.md section 1.6.

public enum BusyRules {
    /// The rule for an item kind, with the user's auto-show settings.
    public static func rule(for kind: MetricKind, _ c: AutoShowConfig) -> BusyRule {
        let keep = Double(c.keepSeconds)
        let factor = Double(c.normalFactor)
        switch kind {
        case .cpu, .gpu:
            // A fixed limit, or a jump to several times the normal load (but at least 30%).
            return BusyRule(limit: Double(c.cpuPercent), factor: factor, floor: 30, sustain: 10, keep: keep)
        case .memory:
            // Memory use is always high, so it cannot triple: look for 15 points above normal, and macOS pressure.
            return BusyRule(jump: 15, floor: 0, sustain: 10, keep: keep)
        case .diskIO:
            // Disks differ a lot in speed: several times the normal rate (at least 20 MB/s), or 300 MB/s.
            return BusyRule(limit: 300_000_000, factor: factor, floor: 20_000_000, sustain: 10, keep: keep)
        case .diskUsage:
            // Sampled every 10 minutes: 90% full, or 2 points fuller than normal. No waiting.
            return BusyRule(limit: 90, jump: 2, floor: 0, sustain: 0, keep: 0)
        case .network:
            // Only high network activity (docs/kb/product-spec.md section 12.2) counts.
            return BusyRule(sustain: 0, keep: keep)
        }
    }

    /// The value watched for an item, and a reason from outside, or nil when there is no data yet.
    public static func input(for item: ItemConfig, state: LiveState, highNetworkActivity: Bool)
        -> (value: Double, forced: BusyReason?)? {
        switch item.kind {
        case .cpu:
            return state.cpu.map { ($0.total, nil) }
        case .gpu:
            return state.gpu.map { ($0.device, nil) }
        case .memory:
            guard let m = state.memory, m.total > 0 else { return nil }
            let v = m.pressurePercent ?? m.used / m.total * 100
            return (v, m.pressure == .normal ? nil : .memoryPressure)
        case .diskIO:
            return state.diskIO.map { ($0.readBps + $0.writeBps, nil) }
        case .diskUsage:
            guard let v = state.diskUsage?.volume(for: item.target), v.total > 0 else { return nil }
            return (v.used / v.total * 100, nil)
        case .network:
            guard let n = state.network else { return nil }
            let r = n.rates(target: item.target)
            return (r.down + r.up, highNetworkActivity ? .highNetworkActivity : nil)
        }
    }

    /// The breakdown that lists what uses the resource most.
    public static func processKind(for kind: MetricKind) -> BreakdownKind {
        switch kind {
        case .cpu: return .cpuProcesses
        case .memory: return .memoryProcesses
        case .network: return .netApps
        case .gpu: return .gpuApps
        case .diskIO, .diskUsage: return .diskProcesses
        }
    }

    /// One short line: the value now and why it counts as busy.
    public static func text(_ s: BusyState, item: ItemConfig, units: Units) -> String {
        let fmt = UnitFormatter(units: units)
        func show(_ v: Double) -> String {
            switch item.kind {
            case .cpu, .gpu, .memory: return fmt.percent(v)
            case .diskUsage: return fmt.percent(v) + " full"
            case .diskIO: return fmt.rate(v)
            case .network: return fmt.rate(v, network: true)
            }
        }
        let what = item.kind == .memory ? "Memory pressure" : item.name
        switch s.reason {
        case .aboveLimit(let limit):
            return "\(what) \(show(s.value)) · over the \(show(limit)) limit"
        case .aboveNormal:
            let times = s.normal > 0 ? s.value / s.normal : 0
            return "\(what) \(show(s.value)) · \(String(format: "%.0f", times))× its normal \(show(s.normal))"
        case .jump:
            return "\(what) \(show(s.value)) · up from its normal \(show(s.normal))"
        case .memoryPressure:
            return "macOS reports memory pressure · \(fmt.percent(s.value))"
        case .highNetworkActivity:
            return "High network activity · \(show(s.value)) now"
        }
    }
}
