import Foundation

// Model layer: the whole user configuration. Defaults must match docs/kb/configuration.md.
// Decoding is lenient: a missing key falls back to its default, so old files keep working.

public struct ItemConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: MetricKind
    /// Network: interface BSD name (nil = all interfaces). Disk usage: volume path (nil = boot volume "/").
    public var target: String?
    /// Custom name for copies, for example "Disk usage · T7". Nil = the kind's name.
    public var customName: String?
    public var showInMenuBar: Bool
    public var showInMenu: Bool
    public var displayMode: DisplayMode
    public var summaryStyle: SummaryStyle
    public var showLabel: Bool
    public var valueShown: Int
    public var menuBarChartSeconds: Int
    public var menuRange: ChartRange
    public var sampleSeconds: Int
    public var breakdownRows: Int
    public var color: ItemColor
    /// Custom short label for copies, for example "T7". Nil = the kind's label.
    public var customLabel: String?
    /// When the item is not in the menu bar, it shows there by itself while busy (docs/kb/product-spec.md section 2.4).
    public var autoShow: Bool = true

    public var descriptor: MetricDescriptor { .of(kind) }
    public var name: String { customName ?? descriptor.name }
    public var label: String { customLabel ?? descriptor.label }

    public static func make(kind: MetricKind, id: String, target: String? = nil,
                            showInMenuBar: Bool, showInMenu: Bool = true,
                            name: String? = nil, label: String? = nil) -> ItemConfig {
        let d = MetricDescriptor.of(kind)
        return ItemConfig(id: id, kind: kind, target: target, customName: name,
                          showInMenuBar: showInMenuBar, showInMenu: showInMenu,
                          displayMode: d.defaultMode, summaryStyle: d.defaultSummary,
                          showLabel: true, valueShown: 0, menuBarChartSeconds: 60,
                          menuRange: d.defaultRange, sampleSeconds: 1, breakdownRows: 8,
                          color: d.defaultColor, customLabel: label)
    }

    public init(id: String, kind: MetricKind, target: String?, customName: String?,
                showInMenuBar: Bool, showInMenu: Bool, displayMode: DisplayMode, summaryStyle: SummaryStyle,
                showLabel: Bool, valueShown: Int, menuBarChartSeconds: Int, menuRange: ChartRange,
                sampleSeconds: Int, breakdownRows: Int, color: ItemColor, customLabel: String?, autoShow: Bool = true) {
        self.id = id; self.kind = kind; self.target = target; self.customName = customName
        self.showInMenuBar = showInMenuBar; self.showInMenu = showInMenu
        self.displayMode = displayMode; self.summaryStyle = summaryStyle; self.showLabel = showLabel
        self.valueShown = valueShown; self.menuBarChartSeconds = menuBarChartSeconds; self.menuRange = menuRange
        self.sampleSeconds = sampleSeconds; self.breakdownRows = breakdownRows; self.color = color
        self.customLabel = customLabel
        self.autoShow = autoShow
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, target, customName, showInMenuBar, showInMenu, displayMode, summaryStyle, showLabel,
             valueShown, menuBarChartSeconds, menuRange, sampleSeconds, breakdownRows, color, customLabel, autoShow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(MetricKind.self, forKey: .kind)
        let id = try c.decode(String.self, forKey: .id)
        let base = ItemConfig.make(kind: kind, id: id, showInMenuBar: false)
        self.id = id
        self.kind = kind
        target = try c.decodeIfPresent(String.self, forKey: .target)
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? base.showInMenuBar
        showInMenu = try c.decodeIfPresent(Bool.self, forKey: .showInMenu) ?? base.showInMenu
        displayMode = (try? c.decodeIfPresent(DisplayMode.self, forKey: .displayMode)) ?? base.displayMode
        summaryStyle = (try? c.decodeIfPresent(SummaryStyle.self, forKey: .summaryStyle)) ?? base.summaryStyle
        showLabel = try c.decodeIfPresent(Bool.self, forKey: .showLabel) ?? base.showLabel
        valueShown = try c.decodeIfPresent(Int.self, forKey: .valueShown) ?? base.valueShown
        menuBarChartSeconds = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .menuBarChartSeconds)) ?? nil,
                                                 ItemConfig.menuBarChartSecondsOptions, base.menuBarChartSeconds)
        menuRange = (try? c.decodeIfPresent(ChartRange.self, forKey: .menuRange)) ?? base.menuRange
        sampleSeconds = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .sampleSeconds)) ?? nil,
                                           ItemConfig.sampleSecondsOptions, base.sampleSeconds)
        breakdownRows = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .breakdownRows)) ?? nil,
                                           ItemConfig.breakdownRowsOptions, base.breakdownRows)
        color = (try? c.decodeIfPresent(ItemColor.self, forKey: .color)) ?? base.color
        customLabel = try c.decodeIfPresent(String.self, forKey: .customLabel)
        autoShow = (try? c.decodeIfPresent(Bool.self, forKey: .autoShow)) ?? true
        if !base.descriptor.valueOptions.indices.contains(valueShown) { valueShown = 0 }
    }

    // Allowed values (docs/kb/configuration.md section 2). Anything else falls back to the default.
    public static let menuBarChartSecondsOptions = [30, 60, 120]
    public static let sampleSecondsOptions = [1, 2, 5]
    public static let breakdownRowsOptions = [5, 8, 12]

    static func allowed(_ value: Int?, _ options: [Int], _ fallback: Int) -> Int {
        guard let value, options.contains(value) else { return fallback }
        return value
    }
}

/// Decodes one array element and keeps nil instead of failing the whole array.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public struct MenuConfig: Codable, Equatable, Sendable {
    public var clickOpens: ClickOpens = .itemMenu
    public var showOtherMetrics: Bool = true
    public var listStyle: ListStyle = .compactRows
    public var sideMenuOpens: SideMenuOpens = .onHover
    public var cardOpens: CardOpens = .beside
    public var overviewColumns: Int = 2
    public var overviewCard: OverviewCard = .full
    public var overviewRange: ChartRange = .m15

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MenuConfig()
        clickOpens = (try? c.decodeIfPresent(ClickOpens.self, forKey: .clickOpens)) ?? d.clickOpens
        showOtherMetrics = (try? c.decodeIfPresent(Bool.self, forKey: .showOtherMetrics)) ?? d.showOtherMetrics
        listStyle = (try? c.decodeIfPresent(ListStyle.self, forKey: .listStyle)) ?? d.listStyle
        sideMenuOpens = (try? c.decodeIfPresent(SideMenuOpens.self, forKey: .sideMenuOpens)) ?? d.sideMenuOpens
        cardOpens = (try? c.decodeIfPresent(CardOpens.self, forKey: .cardOpens)) ?? d.cardOpens
        overviewColumns = min(3, max(1, (try? c.decodeIfPresent(Int.self, forKey: .overviewColumns)) ?? d.overviewColumns))
        overviewCard = (try? c.decodeIfPresent(OverviewCard.self, forKey: .overviewCard)) ?? d.overviewCard
        overviewRange = (try? c.decodeIfPresent(ChartRange.self, forKey: .overviewRange)) ?? d.overviewRange
    }
}

public struct GeneralConfig: Codable, Equatable, Sendable {
    public var appearance: Appearance = .system
    public var chartValues: ChartValues = .off
    public var menuBarChartColor: MenuBarChartColor = .colored
    public var openAtLogin: Bool = true
    public var onBattery: OnBattery = .every2s
    public var whenLocked: WhenLocked = .pauseDrawing
    public var units: Units = .base1000

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GeneralConfig()
        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
        chartValues = (try? c.decodeIfPresent(ChartValues.self, forKey: .chartValues)) ?? d.chartValues
        menuBarChartColor = (try? c.decodeIfPresent(MenuBarChartColor.self, forKey: .menuBarChartColor)) ?? d.menuBarChartColor
        openAtLogin = (try? c.decodeIfPresent(Bool.self, forKey: .openAtLogin)) ?? d.openAtLogin
        onBattery = (try? c.decodeIfPresent(OnBattery.self, forKey: .onBattery)) ?? d.onBattery
        whenLocked = (try? c.decodeIfPresent(WhenLocked.self, forKey: .whenLocked)) ?? d.whenLocked
        units = (try? c.decodeIfPresent(Units.self, forKey: .units)) ?? d.units
    }
}

public struct HistoryConfig: Codable, Equatable, Sendable {
    public static let keepDaysOptions = [7, 30, 90]
    public var keepDays: Int = 30
    public var perAppHistory: PerAppHistory = .last15min

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HistoryConfig()
        let days = (try? c.decodeIfPresent(Int.self, forKey: .keepDays)) ?? d.keepDays
        keepDays = HistoryConfig.keepDaysOptions.contains(days) ? days : d.keepDays
        perAppHistory = (try? c.decodeIfPresent(PerAppHistory.self, forKey: .perAppHistory)) ?? d.perAppHistory
    }
}

/// Hidden items that show themselves in the menu bar while busy (docs/kb/configuration.md section 1.6).
public struct AutoShowConfig: Codable, Equatable, Sendable {
    public static let cpuPercentOptions = [50, 60, 75, 90]
    public static let normalFactorOptions = [0, 2, 3, 5]
    public static let keepSecondsOptions = [30, 60, 120, 300]

    public var enabled: Bool = true
    /// CPU and GPU count as busy at this percent or more.
    public var cpuPercent: Int = 60
    /// Also busy at this many times the learned normal value (0 = fixed limits only).
    public var normalFactor: Int = 3
    /// How long a busy item stays after it calms down.
    public var keepSeconds: Int = 60

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AutoShowConfig()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        cpuPercent = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .cpuPercent)) ?? nil,
                                        AutoShowConfig.cpuPercentOptions, d.cpuPercent)
        normalFactor = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .normalFactor)) ?? nil,
                                          AutoShowConfig.normalFactorOptions, d.normalFactor)
        keepSeconds = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .keepSeconds)) ?? nil,
                                         AutoShowConfig.keepSecondsOptions, d.keepSeconds)
    }
}

/// High network activity detection (docs/kb/configuration.md section 6).
public struct NetworkConfig: Codable, Equatable, Sendable {
    public static let highActivityMBOptions = [5, 10, 25, 50, 100]
    public static let highActivitySecondsOptions = [10, 20, 30, 60]
    public static let keepTrackingSecondsOptions = [0, 60, 120, 300]
    public static let normalFactorOptions = [0, 2, 3, 5]

    public var detectHighActivity: Bool = true
    /// Megabytes (base 1000) moved in the window that count as high activity.
    public var highActivityMB: Int = 10
    public var highActivitySeconds: Int = 20
    /// The window's rate must also be this many times the learned normal rate (0 = fixed threshold only).
    public var normalFactor: Int = 3
    /// How long per-app tracking keeps running after the last menu closes.
    public var keepTrackingSeconds: Int = 120
    /// The Public IP panel may ask a web service (Cloudflare, ipify as backup) when it opens.
    public var publicIP: PublicIPMode = .onRequest

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NetworkConfig()
        detectHighActivity = (try? c.decodeIfPresent(Bool.self, forKey: .detectHighActivity)) ?? d.detectHighActivity
        highActivityMB = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .highActivityMB)) ?? nil,
                                            NetworkConfig.highActivityMBOptions, d.highActivityMB)
        highActivitySeconds = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .highActivitySeconds)) ?? nil,
                                                 NetworkConfig.highActivitySecondsOptions, d.highActivitySeconds)
        normalFactor = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .normalFactor)) ?? nil,
                                          NetworkConfig.normalFactorOptions, d.normalFactor)
        keepTrackingSeconds = ItemConfig.allowed((try? c.decodeIfPresent(Int.self, forKey: .keepTrackingSeconds)) ?? nil,
                                                 NetworkConfig.keepTrackingSecondsOptions, d.keepTrackingSeconds)
        publicIP = (try? c.decodeIfPresent(PublicIPMode.self, forKey: .publicIP)) ?? d.publicIP
    }

    public var thresholdBytes: Double { Double(highActivityMB) * 1_000_000 }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int = AppConfig.currentVersion
    /// The Mac Stats icon switch. The icon also shows when no item is in the menu bar.
    public var showStatsIcon: Bool = false
    public var items: [ItemConfig] = AppConfig.defaultItems
    public var menu = MenuConfig()
    public var general = GeneralConfig()
    public var history = HistoryConfig()
    public var network = NetworkConfig()
    public var autoShow = AutoShowConfig()

    public init() {}

    public static let `default` = AppConfig()

    /// Default items, in menu bar order. CPU, Memory and Network are in the menu bar; all six are in the menu.
    public static var defaultItems: [ItemConfig] {
        [
            .make(kind: .cpu, id: "cpu", showInMenuBar: true),
            .make(kind: .memory, id: "mem", showInMenuBar: true),
            .make(kind: .network, id: "net", showInMenuBar: true),
            .make(kind: .gpu, id: "gpu", showInMenuBar: false),
            .make(kind: .diskIO, id: "dio", showInMenuBar: false),
            .make(kind: .diskUsage, id: "du", target: "/", showInMenuBar: false),
        ]
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? AppConfig.currentVersion
        showStatsIcon = (try? c.decodeIfPresent(Bool.self, forKey: .showStatsIcon)) ?? false
        // One bad item is skipped; it does not throw away the whole list.
        if let list = try? c.decodeIfPresent([Lossy<ItemConfig>].self, forKey: .items) {
            items = list.compactMap(\.value)
        } else {
            items = AppConfig.defaultItems
        }
        menu = (try? c.decodeIfPresent(MenuConfig.self, forKey: .menu)) ?? MenuConfig()
        general = (try? c.decodeIfPresent(GeneralConfig.self, forKey: .general)) ?? GeneralConfig()
        history = (try? c.decodeIfPresent(HistoryConfig.self, forKey: .history)) ?? HistoryConfig()
        network = (try? c.decodeIfPresent(NetworkConfig.self, forKey: .network)) ?? NetworkConfig()
        autoShow = (try? c.decodeIfPresent(AutoShowConfig.self, forKey: .autoShow)) ?? AutoShowConfig()
        // Ids must be unique; drop later duplicates.
        var seen = Set<String>()
        items = items.filter { seen.insert($0.id).inserted }
    }

    // MARK: Queries

    /// Items with a menu bar slot, in order.
    public var barItems: [ItemConfig] { items.filter(\.showInMenuBar) }

    /// Items in the menu bar right now: their own slot, or shown by themselves while busy (ids in `busy`).
    public func visibleBarItems(busy: Set<String>) -> [ItemConfig] {
        items.filter { $0.showInMenuBar || (autoShow.enabled && $0.autoShow && busy.contains($0.id)) }
    }

    /// Items in the Other metrics list and the overview, in order.
    public var menuItems: [ItemConfig] { items.filter(\.showInMenu) }

    /// The Mac Stats icon shows when its switch is on, and always when no item is in the menu bar.
    public var statsIconVisible: Bool { showStatsIcon || barItems.isEmpty }

    public func item(id: String) -> ItemConfig? { items.first { $0.id == id } }

    public func index(of id: String) -> Int? { items.firstIndex { $0.id == id } }

    // MARK: Changes

    public mutating func update(_ item: ItemConfig) {
        if let i = index(of: item.id) { items[i] = item }
    }

    /// Moves an item one step up (-1) or down (+1).
    public mutating func move(id: String, by offset: Int) {
        guard let i = index(of: id) else { return }
        let j = i + offset
        guard items.indices.contains(j) else { return }
        items.swapAt(i, j)
    }

    /// Moves an item so it sits before the item `beforeID` (or at the end when nil).
    public mutating func move(id: String, before beforeID: String?) {
        guard id != beforeID, let i = index(of: id) else { return }
        let item = items.remove(at: i)
        if let beforeID, let j = index(of: beforeID) {
            items.insert(item, at: j)
        } else {
            items.append(item)
        }
    }

    public mutating func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    /// Adds an item. A new item starts as menu only (docs/kb/product-spec.md section 1).
    @discardableResult
    public mutating func add(kind: MetricKind, target: String? = nil, name: String? = nil, label: String? = nil) -> ItemConfig {
        // Re-adding a default item (same kind and target) brings back its default id and settings.
        let base = AppConfig.defaultItems.first { $0.kind == kind && $0.target == target }
        let stem = AppConfig.makeID(kind: kind, target: target)
        var id = base?.id ?? stem
        var n = 2
        while index(of: id) != nil { id = "\(stem)-\(n)"; n += 1 }
        var item: ItemConfig
        if let base, base.id == id {
            item = base
        } else {
            item = ItemConfig.make(kind: kind, id: id, target: target, showInMenuBar: false, name: name, label: label)
        }
        item.showInMenuBar = false
        item.showInMenu = true
        items.append(item)
        return item
    }

    /// Restores the default item list, order, switches and menu settings. General and history are kept.
    public mutating func resetItemsAndMenu() {
        items = AppConfig.defaultItems
        showStatsIcon = false
        menu = MenuConfig()
    }

    static func makeID(kind: MetricKind, target: String?) -> String {
        guard let target, !target.isEmpty else { return kind.rawValue }
        let safe = target.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return "\(kind.rawValue)-\(safe)"
    }
}
