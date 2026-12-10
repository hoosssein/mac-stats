#if os(macOS)
import Foundation
import StatsCore

/// Data layer: saves high network activity events to `network-events.json`, so they survive restarts.
/// Per-app rate history is not saved; it covers the last hour while Mac Stats runs.
public actor NetEventStore {
    public nonisolated let url: URL

    public static var defaultURL: URL { ConfigStore.supportDirectory.appendingPathComponent("network-events.json") }

    public init(url: URL = NetEventStore.defaultURL) {
        self.url = url
    }

    /// The saved events, oldest first. A missing or unreadable file gives no events.
    public func load() -> [NetActivityEvent] {
        guard let data = try? Data(contentsOf: url),
              let events = try? JSONDecoder().decode([NetActivityEvent].self, from: data) else { return [] }
        return events
    }

    public func save(_ events: [NetActivityEvent]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(events) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
#endif
