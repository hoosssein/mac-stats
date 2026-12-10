import Foundation

// Model layer: keeps the rows of a "top" list in a stable order. See docs/kb/product-spec.md section 5.1.

/// One thing that can appear in a ranked list: a stable key, the live value it is ranked by, and its row.
public struct RankCandidate: Sendable, Equatable {
    public var key: String
    public var value: Double
    public var row: ListRow

    public init(key: String, value: Double, row: ListRow) {
        self.key = key; self.value = value; self.row = row
    }
}

/// A list with a fixed number of slots whose order does not change while you look at it.
///
/// - The first fill takes the highest values, highest first.
/// - After that a member keeps its slot. Free slots are filled at the end.
/// - A member is replaced in place, never moved. This happens when it has been quiet for the hold time,
///   or when an outside candidate is clearly bigger (`replaceFactor` times the member's recent peak).
/// - A member must stay at least `minTenure` seconds, so two rows cannot swap back and forth.
public struct StableRanking: Sendable, Equatable {
    struct Member: Sendable, Equatable {
        var joinedAt: Double
        var peak: Double
        var peakAt: Double
        var lastRow: ListRow
    }

    public private(set) var capacity: Int
    /// How long a member's peak protects its slot.
    public var holdSeconds: Double
    public var minTenure: Double
    public var replaceFactor: Double
    /// Member keys in display order.
    public private(set) var slots: [String] = []
    /// Candidates above the join level that are not shown.
    public private(set) var moreCount = 0
    /// Live values of the last update, by key.
    public private(set) var values: [String: Double] = [:]
    private var members: [String: Member] = [:]

    public init(capacity: Int, holdSeconds: Double = 30, minTenure: Double = 5, replaceFactor: Double = 1.5) {
        self.capacity = max(1, capacity)
        self.holdSeconds = holdSeconds
        self.minTenure = minTenure
        self.replaceFactor = replaceFactor
    }

    /// A member's peak while it is fresh, then its live value.
    private func heldPeak(_ key: String, now: Double) -> Double {
        let live = values[key] ?? 0
        guard let m = members[key] else { return live }
        return now - m.peakAt < holdSeconds ? max(m.peak, live) : live
    }

    /// Applies one round of live values. Only candidates above `joinAbove` can take a slot.
    public mutating func update(_ candidates: [RankCandidate], now: Double, capacity newCapacity: Int? = nil,
                                joinAbove: Double = 0) {
        if let c = newCapacity, max(1, c) != capacity {
            capacity = max(1, c)
            if slots.count > capacity {
                for key in slots[capacity...] { members[key] = nil }
                slots = Array(slots.prefix(capacity))
            }
        }
        var byKey: [String: RankCandidate] = [:]
        for c in candidates { byKey[c.key] = c }
        values = byKey.mapValues(\.value)

        // Refresh members: their row and their peak.
        for key in slots {
            guard var m = members[key] else { continue }
            if let c = byKey[key] {
                m.lastRow = c.row
                if c.value >= m.peak || now - m.peakAt >= holdSeconds {
                    m.peak = c.value
                    m.peakAt = now
                }
            } else if now - m.peakAt >= holdSeconds {
                m.peak = 0
                m.peakAt = now
            }
            members[key] = m
        }

        let inSlots = Set(slots)
        var outside = byKey.values.filter { !inSlots.contains($0.key) && $0.value > joinAbove }
        outside.sort { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }

        // Fill free slots at the end, biggest first (this is also the first fill).
        var next = 0
        while slots.count < capacity, next < outside.count {
            let c = outside[next]
            slots.append(c.key)
            members[c.key] = Member(joinedAt: now, peak: c.value, peakAt: now, lastRow: c.row)
            next += 1
        }

        // Replace weak members in place.
        while next < outside.count {
            let c = outside[next]
            let weakest = slots.indices
                .filter { now - (members[slots[$0]]?.joinedAt ?? now) >= minTenure }
                .min { heldPeak(slots[$0], now: now) < heldPeak(slots[$1], now: now) }
            guard let i = weakest else { break }
            let held = heldPeak(slots[i], now: now)
            guard c.value > held * replaceFactor, c.value > held else { break }
            members[slots[i]] = nil
            slots[i] = c.key
            members[c.key] = Member(joinedAt: now, peak: c.value, peakAt: now, lastRow: c.row)
            next += 1
        }

        let shown = Set(slots)
        moreCount = byKey.values.filter { !shown.contains($0.key) && $0.value > joinAbove }.count
    }

    /// The rows in slot order. A member with no live value shows its last row, marked idle.
    public func rows(live candidates: [RankCandidate]) -> [(row: ListRow, value: Double)] {
        var byKey: [String: RankCandidate] = [:]
        for c in candidates { byKey[c.key] = c }
        return slots.compactMap { key in
            if let c = byKey[key] { return (c.row, c.value) }
            guard var row = members[key]?.lastRow else { return nil }
            row.idle = true
            row.value = "–"
            return (row, 0)
        }
    }

    public var isEmpty: Bool { slots.isEmpty }

    public mutating func reset() {
        slots = []
        members = [:]
        values = [:]
        moreCount = 0
    }
}

public enum Heat {
    /// Live heat per value: the lowest shown value is 0 (green), the highest is 1 (red).
    /// All equal: 1 when above zero (they share the top), else 0.
    public static func levels(_ values: [Double]) -> [Double] {
        guard let lo = values.min(), let hi = values.max() else { return [] }
        if hi <= 0 { return values.map { _ in 0 } }
        if hi - lo < 1e-9 { return values.map { _ in 1 } }
        return values.map { min(1, max(0, ($0 - lo) / (hi - lo))) }
    }
}
