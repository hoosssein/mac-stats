import AppKit
import StatsCore
import SwiftUI

// UI layer: colors. Matches the wireframe: item color for the main series, orange and violet for others,
// green / yellow / red for states.

extension ItemColor {
    var nsColor: NSColor {
        switch self {
        case .blue: return .systemBlue
        case .orange: return .systemOrange
        case .violet: return .systemPurple
        case .green: return .systemGreen
        case .red: return .systemRed
        }
    }

    var color: Color { Color(nsColor: nsColor) }
}

/// Merges values into at most `n` buckets, keeping each bucket's peak (for bar sparklines).
func resampleMax(_ values: [Double], to n: Int) -> [Double] {
    guard n > 0, values.count > n else { return values }
    let size = Double(values.count) / Double(n)
    return (0..<n).map { i in
        let a = Int(Double(i) * size)
        let b = min(values.count, max(a + 1, Int(Double(i + 1) * size)))
        return values[a..<b].max() ?? 0
    }
}

enum Theme {
    static func nsColor(_ tint: SeriesTint, item: ItemConfig) -> NSColor {
        switch tint {
        case .item: return item.color.nsColor
        case .orange: return item.color == .orange ? .systemYellow : .systemOrange
        case .violet: return item.color == .violet ? .systemTeal : .systemPurple
        }
    }

    static func color(_ tint: SeriesTint, item: ItemConfig) -> Color { Color(nsColor: nsColor(tint, item: item)) }

    static func pill(_ level: PillLevel) -> Color {
        switch level {
        case .ok: return .green
        case .warning: return .yellow
        case .critical: return .red
        }
    }

    /// Bar color by fill level: normal, warning over 65%, critical over 85%.
    static func barColor(_ fraction: Double, base: Color) -> Color {
        fraction > 0.85 ? .red : fraction > 0.65 ? .yellow : base
    }

    /// Live heat color for a number: 0 = green (lowest shown), 0.5 = yellow, 1 = red (highest shown).
    /// Darker in light mode and brighter in dark mode, so the text stays readable on both.
    static func heat(_ h: Double) -> Color {
        let hue = CGFloat(0.33 * (1 - min(1, max(0, h))))
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hue: hue, saturation: dark ? 0.72 : 0.9, brightness: dark ? 0.95 : 0.68, alpha: 1)
        })
    }

    /// Row heights of ranked lists with fixed slots (one line, or a name with a second line).
    static let listRowHeight: CGFloat = 24
    static let listRowHeightTwoLines: CGFloat = 36
    /// Fixed columns of list rows: the value ("↓ 999.9 MB/s" fits), then the small chart at the right edge.
    static let listValueWidth: CGFloat = 84
    static let listChartWidth: CGFloat = 40

    static let menuWidth: CGFloat = 322
    static let breakdownWidth: CGFloat = 300
    static let rowHeight: CGFloat = 23
    static let mono = Font.system(size: 11.5, design: .monospaced)
    static let monoSmall = Font.system(size: 10.5, design: .monospaced)
    static let scaleFont = Font.system(size: 8.5, design: .monospaced)
}
