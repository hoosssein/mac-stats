import Foundation
import XCTest
@testable import StatsCore

final class ConfigTests: XCTestCase {
    // Defaults must match docs/kb/configuration.md section 1.
    func testDefaultItemsMatchKnowledgeBase() {
        let c = AppConfig.default
        XCTAssertEqual(c.items.map(\.id), ["cpu", "mem", "net", "gpu", "dio", "du"])
        XCTAssertEqual(c.items.map(\.kind), [.cpu, .memory, .network, .gpu, .diskIO, .diskUsage])
        XCTAssertEqual(c.items.map(\.showInMenuBar), [true, true, true, false, false, false])
        XCTAssertTrue(c.items.allSatisfy(\.showInMenu))
        XCTAssertEqual(c.items.map(\.displayMode), [.chartAndNumber, .gauge, .twoValues, .chart, .twoValues, .number])
        XCTAssertEqual(c.items.map(\.menuRange), [.m5, .h1, .m5, .m15, .m5, .d7])
        XCTAssertEqual(c.items.map(\.color), [.blue, .blue, .blue, .violet, .blue, .blue])
        XCTAssertEqual(c.items.map(\.summaryStyle), [.valueAndChart, .valueAndChart, .twoValues, .valueAndChart, .twoValues, .valueAndChart])
        XCTAssertEqual(c.items.map(\.label), ["CPU", "MEM", "NET", "GPU", "I/O", "SSD"])
        XCTAssertEqual(c.items.map(\.name), ["CPU", "Memory", "Network", "GPU", "Disk I/O", "Disk usage"])
        XCTAssertTrue(c.items.allSatisfy { $0.showLabel && $0.menuBarChartSeconds == 60 && $0.sampleSeconds == 1 && $0.breakdownRows == 8 && $0.valueShown == 0 })
        XCTAssertNil(c.items[2].target)
        XCTAssertEqual(c.items[5].target, "/")
        XCTAssertFalse(c.showStatsIcon)
        XCTAssertFalse(c.statsIconVisible)
    }

    func testDefaultMenuGeneralHistory() {
        let c = AppConfig.default
        XCTAssertEqual(c.menu.clickOpens, .itemMenu)
        XCTAssertTrue(c.menu.showOtherMetrics)
        XCTAssertEqual(c.menu.listStyle, .compactRows)
        XCTAssertEqual(c.menu.sideMenuOpens, .onHover)
        XCTAssertEqual(c.menu.cardOpens, .beside)
        XCTAssertEqual(c.menu.overviewColumns, 2)
        XCTAssertEqual(c.menu.overviewCard, .full)
        XCTAssertEqual(c.menu.overviewRange, .m15)
        XCTAssertEqual(c.general.appearance, .system)
        XCTAssertEqual(c.general.chartValues, .off)
        XCTAssertEqual(c.general.menuBarChartColor, .colored)
        XCTAssertTrue(c.general.openAtLogin)
        XCTAssertEqual(c.general.onBattery, .every2s)
        XCTAssertEqual(c.general.whenLocked, .pauseDrawing)
        XCTAssertEqual(c.general.units, .base1000)
        XCTAssertEqual(c.history.keepDays, 30)
        XCTAssertEqual(c.history.perAppHistory, .last15min)
    }

    func testStatsIconShowsWhenMenuBarIsEmpty() {
        var c = AppConfig.default
        for i in c.items.indices { c.items[i].showInMenuBar = false }
        XCTAssertTrue(c.statsIconVisible)
        c.items[0].showInMenuBar = true
        XCTAssertFalse(c.statsIconVisible)
        c.showStatsIcon = true
        XCTAssertTrue(c.statsIconVisible)
    }

    func testRoundTripAndLenientDecoding() throws {
        var c = AppConfig.default
        c.menu.overviewColumns = 3
        c.items[0].displayMode = .gauge
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        XCTAssertEqual(back, c)

        let partial = #"{"items":[{"id":"cpu","kind":"cpu","showInMenuBar":false}],"menu":{"overviewColumns":9}}"#
        let p = try ConfigStore.decode(Data(partial.utf8))
        XCTAssertEqual(p.items.count, 1)
        XCTAssertEqual(p.items[0].displayMode, .chartAndNumber)
        XCTAssertFalse(p.items[0].showInMenuBar)
        XCTAssertEqual(p.menu.overviewColumns, 3)
        XCTAssertEqual(p.general, GeneralConfig())
    }

    func testAddMoveRemoveReset() {
        var c = AppConfig.default
        let added = c.add(kind: .diskUsage, target: "/Volumes/T7 Shield", name: "Disk usage · T7", label: "T7")
        XCTAssertFalse(added.showInMenuBar)
        XCTAssertTrue(added.showInMenu)
        XCTAssertEqual(c.items.last?.id, added.id)
        XCTAssertEqual(added.name, "Disk usage · T7")

        c.move(id: added.id, before: "cpu")
        XCTAssertEqual(c.items.first?.id, added.id)
        c.move(id: added.id, by: 1)
        XCTAssertEqual(c.items[1].id, added.id)

        c.remove(id: "cpu")
        XCTAssertNil(c.item(id: "cpu"))
        let back = c.add(kind: .cpu)
        XCTAssertEqual(back.id, "cpu")
        XCTAssertFalse(back.showInMenuBar)

        c.general.appearance = .dark
        c.resetItemsAndMenu()
        XCTAssertEqual(c.items, AppConfig.defaultItems)
        XCTAssertEqual(c.general.appearance, .dark)
    }
}

final class MathTests: XCTestCase {
    func testCounterWraparound() {
        XCTAssertEqual(Counter.delta(10, 25), 15)
        XCTAssertEqual(Counter.delta(UInt64(UInt32.max) - 4, 5, bits: 32), 10)
        XCTAssertEqual(Counter.delta(UInt64.max - 1, 3), 5)
        XCTAssertEqual(Counter.rate(100, seconds: 2), 50)
        XCTAssertEqual(Counter.rate(100, seconds: 0), 0)
    }

    func testCPUUsage() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 130, system: 60, idle: 900, nice: 10)
        let u = CPUUsage.between(a, b)
        XCTAssertEqual(u.user, 40, accuracy: 0.001)
        XCTAssertEqual(u.system, 10, accuracy: 0.001)
        XCTAssertEqual(u.idle, 50, accuracy: 0.001)
        let avg = CPUUsage.average([(a, b), (a, a)])
        XCTAssertEqual(avg.total, 50, accuracy: 0.001)
        XCTAssertEqual(CPUUsage.between(a, a).idle, 100)
    }

    func testNiceMax() {
        XCTAssertEqual(Scale.niceMax(0), 1)
        XCTAssertEqual(Scale.niceMax(0.9), 1)
        XCTAssertEqual(Scale.niceMax(1260), 2000)
        XCTAssertEqual(Scale.niceMax(4100), 5000)
        XCTAssertEqual(Scale.niceMax(9100), 10000)
    }
}

final class FormatTests: XCTestCase {
    let f = UnitFormatter()

    func testWireframeFormats() {
        XCTAssertEqual(f.percent(23.4), "23%")
        XCTAssertEqual(f.bytes(17.04e9), "17.0 GB")
        XCTAssertEqual(f.bytes(412e9), "412 GB")
        XCTAssertEqual(f.bytes(1.38e12), "1.38 TB")
        XCTAssertEqual(f.rate(320e3), "320 KB/s")
        XCTAssertEqual(f.rate(1.2e6), "1.2 MB/s")
        XCTAssertEqual(f.rate(14e6), "14 MB/s")
        XCTAssertEqual(f.processPercent(48.23), "48.2%")
        XCTAssertEqual(f.axisRate(5e6), "5 MB/s")
        XCTAssertEqual(f.axisBytes(32e9), "32 GB")
        XCTAssertEqual(f.axisBytes(1e12), "1 TB")
        XCTAssertEqual(f.axisPercent(50), "50%")
        XCTAssertEqual(f.axisBytes(0), "0")
        XCTAssertEqual(f.axisRate(0), "0")
        XCTAssertEqual(f.count(2914), "2,914")
    }

    func testOtherUnits() {
        XCTAssertEqual(UnitFormatter(units: .base1024).bytes(Double(1 << 30) * 2), "2.0 GiB")
        XCTAssertEqual(UnitFormatter(units: .bitsForNetwork).rate(1e6, network: true), "8.0 Mb/s")
        XCTAssertEqual(UnitFormatter(units: .bitsForNetwork).rate(1e6, network: false), "1.0 MB/s")
    }

    func testTimeLabels() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let past = now.addingTimeInterval(-124)
        XCTAssertEqual(TimeLabels.ago(124), "2 min 4 s ago")
        XCTAssertEqual(TimeLabels.ago(0.2), "now")
        XCTAssertEqual(TimeLabels.ago(3 * 86_400 + 4 * 3600), "3 d 4 h ago")
        XCTAssertEqual(TimeLabels.when(past, range: .m5, now: now, calendar: cal).count, 8)
        XCTAssertTrue(TimeLabels.when(now.addingTimeInterval(-3 * 86_400), range: .d7, now: now, calendar: cal).contains(" · "))
        XCTAssertEqual(TimeLabels.duration(6 * 86_400 + 3 * 3600), "6 d 3 h")
    }
}

final class HistoryTests: XCTestCase {
    func testRingBuffer() {
        var r = RingBuffer<Int>(capacity: 3)
        for i in 1...5 { r.append(i) }
        XCTAssertEqual(r.elements, [3, 4, 5])
        XCTAssertEqual(r.last, 5)
        XCTAssertEqual(r.suffix(2), [4, 5])
    }

    func testTiersRollUpMinAvgMax() {
        var s = TieredSeries(keepDays: 7)
        for i in 0..<20 { s.append(Double(i), at: 1000 + Double(i)) }
        XCTAssertEqual(s.buckets(tier: 0).count, 20)
        let t1 = s.buckets(tier: 1)
        XCTAssertEqual(t1.count, 2)
        XCTAssertEqual(t1[0].min, 0)
        XCTAssertEqual(t1[0].max, 9)
        XCTAssertEqual(t1[0].avg, 4.5, accuracy: 0.001)
        XCTAssertEqual(s.latest, 19)
        XCTAssertEqual(s.recent(3), [17, 18, 19])
    }

    func testPointsAreLimitedAndKeepSpikes() {
        var s = TieredSeries()
        for i in 0..<3600 { s.append(i == 1800 ? 100 : 1, at: Double(i)) }
        let pts = s.points(range: .h1, now: 3599, maxPoints: 300)
        XCTAssertLessThanOrEqual(pts.count, 301)
        XCTAssertEqual(pts.map(\.max).max(), 100)
        let small = s.points(range: .m1, now: 3599)
        XCTAssertEqual(small.count, 61)
    }

    func testRestoreAndKeepDays() {
        var h = HistoryStore(keepDays: 30)
        h.record(["cpu.usr": 10], at: 0)
        h.restore(key: "cpu.usr", tier: 1, buckets: [Bucket(t: -100, value: 5)])
        XCTAssertEqual(h.series["cpu.usr"]?.buckets(tier: 1).first?.t, -100)
        h.setKeepDays(7)
        XCTAssertEqual(h.keepDays, 7)
        XCTAssertEqual(h.series["cpu.usr"]?.buckets(tier: 1).count, 2)
        XCTAssertEqual(h.latest("cpu.usr"), 10)
    }

    func testAppSparkStoreDropsStaleApps() {
        var s = AppSparkStore(capacity: 3)
        s.record(["a": 1, "b": 2])
        for _ in 0..<4 { s.record(["b": 2]) }
        XCTAssertTrue(s.series("a").isEmpty)
        XCTAssertEqual(s.series("b").count, 3)
    }
}

final class PresenterTests: XCTestCase {
    func sampleState() -> LiveState {
        var s = LiveState()
        s.cpu = CPUSnapshot(user: 14, system: 9, idle: 77,
                            cores: [CoreLoad(name: "E1", isPerformance: false, usage: 20), CoreLoad(name: "P1", isPerformance: true, usage: 61)],
                            performanceCores: 1, efficiencyCores: 1, load1: 3.42, load5: 2.98, load15: 2.51,
                            processCount: 612, threadCount: 2914, uptime: 6 * 86_400)
        s.memory = MemorySnapshot(total: 32e9, app: 11.2e9, wired: 3.6e9, compressed: 2.1e9, cached: 8.4e9, free: 1e9,
                                  pressure: .normal, pressurePercent: 38, swapUsed: 1.2e9, swapTotal: 2e9, pageIns: 1.9e6,
                                  pageOuts: 42e3, swapIns: 18204, swapOuts: 9771, compressions: 2.4e6, decompressions: 1.8e6)
        s.network = NetworkSnapshot(interfaces: [
            InterfaceStat(bsdName: "en0", displayName: "Wi-Fi", ipv4: "192.168.1.24", downBps: 1.2e6, upBps: 320e3,
                          linkBitsPerSecond: 1.2e9, totalIn: 41e9, totalOut: 7.9e9)])
        s.diskUsage = DiskUsageSnapshot(volumes: [VolumeStat(path: "/", name: "Macintosh HD", total: 994e9, available: 412e9,
                                                             purgeable: 23e9, isRoot: true, isInternal: true)])
        s.processes = ProcessesSnapshot(processes: [ProcessStat(pid: 1, name: "Xcode", cpu: 48.2, memory: 1.9e9, readBps: 0, writeBps: 1.4e6)],
                                        otherCPU: 12)
        return s
    }

    func item(_ id: String) -> ItemConfig { AppConfig.default.item(id: id)! }

    func testMenuBarTextsMatchWireframe() {
        let s = sampleState()
        let cpu = ItemPresenter(item: item("cpu"), state: s, units: .base1000)
        XCTAssertEqual(cpu.menuBarText, "23%")
        XCTAssertEqual(cpu.bigValue, "23%")
        XCTAssertEqual(cpu.subLine, "2 cores · 1 performance, 1 efficiency")
        let mem = ItemPresenter(item: item("mem"), state: s, units: .base1000)
        XCTAssertEqual(mem.menuBarText, "53%")
        XCTAssertEqual(mem.bigValue, "16.9 GB")
        XCTAssertEqual(mem.rows.first { $0.id == "pressure" }?.pillLevel, .ok)
        let net = ItemPresenter(item: item("net"), state: s, units: .base1000)
        XCTAssertEqual(net.menuBarTwo.0, "↑ 320 KB/s")
        XCTAssertEqual(net.menuBarTwo.1, "↓ 1.2 MB/s")
        XCTAssertEqual(net.summaryText, "↑ 320 KB/s · ↓ 1.2 MB/s")
        let du = ItemPresenter(item: item("du"), state: s, units: .base1000)
        XCTAssertEqual(du.bigValue, "412 GB free")
        XCTAssertEqual(du.menuBarText, "412 GB")
        XCTAssertEqual(du.chartMax, 1000e9)
        let gpu = ItemPresenter(item: item("gpu"), state: s, units: .base1000)
        XCTAssertFalse(gpu.available)
        XCTAssertEqual(gpu.bigValue, "–")
    }

    func testRowsFollowSpec() {
        let s = sampleState()
        let rows = ItemPresenter(item: item("cpu"), state: s, units: .base1000).rows
        XCTAssertEqual(rows.map(\.label), ["User", "System", "Idle", "Per core", "Top processes", "Load average", "Temperature and clock"])
        XCTAssertEqual(rows.compactMap(\.breakdown), [.perCore, .cpuProcesses, .loadAverage, .cpuSensors])
        XCTAssertEqual(rows[3].value, "busiest P1 · 61%")
        let du = ItemPresenter(item: item("du"), state: s, units: .base1000).rows
        XCTAssertEqual(du.map(\.label), ["Used", "Available", "Purgeable (counted as free)", "Volumes", "Largest folders", "Trend"])
    }

    func testHistoryValues() {
        let s = sampleState()
        let v = ItemPresenter(item: item("cpu"), state: s, units: .base1000).historyValues
        XCTAssertEqual(v["usr"], 14)
        XCTAssertEqual(v["main"], 23)
        XCTAssertEqual(ItemPresenter(item: item("net"), state: s, units: .base1000).historyValues["down"], 1.2e6)
    }

    func testBreakdowns() {
        let s = sampleState()
        var cpuItem = item("cpu")
        cpuItem.breakdownRows = 5
        let b = BreakdownPresenter(item: cpuItem, state: s, units: .base1000, history: HistoryStore(), now: 0)
        guard case .list(let rows) = b.model(.cpuProcesses).content else { return XCTFail("expected list") }
        XCTAssertEqual(rows.map(\.name), ["Xcode", "System and other users"])
        guard case .bars(let groups) = b.model(.perCore).content else { return XCTFail("expected bars") }
        XCTAssertEqual(groups.map(\.name), ["Performance cores", "Efficiency cores"])
        XCTAssertEqual(b.model(.loadAverage).chartKey, "cpu.load")
        XCTAssertNotNil(b.model(.cpuSensors).note)
        let net = BreakdownPresenter(item: item("net"), state: s, units: .base1000, history: HistoryStore(), now: 0)
        XCTAssertEqual(net.model(.netApps).emptyText, "Collecting…")
        let du = BreakdownPresenter(item: item("du"), state: s, units: .base1000, history: HistoryStore(), now: 0)
        XCTAssertEqual(du.model(.largestFolders).action, .scanFolders)
    }
}

/// Regression tests for the independent review findings.
final class ReviewFixTests: XCTestCase {
    func testBadItemValuesFallBackToDefaults() throws {
        let json = #"{"items":[{"id":"cpu","kind":"cpu","menuBarChartSeconds":-5,"sampleSeconds":0,"breakdownRows":-1}]}"#
        let c = try ConfigStore.decode(Data(json.utf8))
        XCTAssertEqual(c.items[0].menuBarChartSeconds, 60)
        XCTAssertEqual(c.items[0].sampleSeconds, 1)
        XCTAssertEqual(c.items[0].breakdownRows, 8)
        XCTAssertEqual(HistoryStore().recent("x", count: -3), [])
        XCTAssertEqual(RingBuffer<Int>(capacity: 2).suffix(-1), [])
    }

    func testOneBadItemDoesNotDropTheList() throws {
        let json = #"{"items":[{"id":"cpu","kind":"cpu"},{"id":"bad","kind":"cpu","showInMenuBar":"yes"},{"id":"mem","kind":"memory"}]}"#
        let c = try ConfigStore.decode(Data(json.utf8))
        XCTAssertEqual(c.items.map(\.id), ["cpu", "mem"])
    }

    func testSlowSeriesAreSaved() {
        // CPU every second, disk usage every 10 minutes, for 3 hours.
        var h = HistoryStore()
        var marks: [String: [Int: Double]] = [:]
        var saved: [String: Int] = [:]
        for t in stride(from: 0.0, through: 3 * 3600, by: 1) {
            var v = ["cpu.main": 10.0]
            if Int(t) % 600 == 0 { v["du.used"] = 500 }
            h.record(v, at: t)
            if Int(t) % 30 == 0 {
                for row in h.unsaved(after: marks) {
                    saved[row.key, default: 0] += 1
                    marks[row.key, default: [:]][row.tier] = max(marks[row.key]?[row.tier] ?? -.infinity, row.bucket.t)
                }
            }
        }
        XCTAssertGreaterThan(saved["cpu.main"] ?? 0, 1000)
        XCTAssertGreaterThan(saved["du.used"] ?? 0, 30)
        // Nothing is saved twice.
        XCTAssertTrue(h.unsaved(after: marks).isEmpty)
    }

    func testRecentBySeconds() {
        var s = TieredSeries()
        for t in stride(from: 0.0, through: 120, by: 2) { s.append(t, at: t) }
        let last = s.recent(seconds: 60, now: 120)
        XCTAssertEqual(last.count, 30)
        XCTAssertEqual(last.last, 120)
    }

    func testResizeKeepsOpenBucketWithoutDuplicates() {
        var h = HistoryStore(keepDays: 30)
        for t in 0..<25 { h.record(["k": Double(t)], at: Double(t)) }
        let before = h.series["k"]!.buckets(tier: 1).map(\.t)
        h.setKeepDays(7)
        h.record(["k": 99], at: 25)
        let after = h.series["k"]!.buckets(tier: 1).map(\.t)
        XCTAssertEqual(before, [0, 10, 20])
        XCTAssertEqual(after, [0, 10, 20])
        XCTAssertEqual(Set(after).count, after.count)
    }
}

final class ConfigFileTests: XCTestCase {
    func testHandEditsAreReadStrictly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConfigStore(url: dir.appendingPathComponent("config.json"))
        XCTAssertNil(try store.loadIfValid())
        XCTAssertNil(store.modificationDate)
        var c = AppConfig.default
        c.menu.overviewColumns = 3
        try store.save(c)
        XCTAssertEqual(try store.loadIfValid(), c)
        XCTAssertNotNil(store.modificationDate)
        try Data("{ not json".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.loadIfValid())
        // The lenient loader still gives defaults for a broken file (used only at launch).
        XCTAssertEqual(store.load(), .default)
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Stable top lists, heat colors, high activity detection and per-app network history (0.2.0).
final class StableListTests: XCTestCase {
    private func c(_ key: String, _ v: Double) -> RankCandidate {
        RankCandidate(key: key, value: v, row: ListRow(id: key, name: key, value: "\(v)"))
    }

    func testFirstFillIsSortedThenOrderStays() {
        var r = StableRanking(capacity: 3)
        r.update([c("a", 1), c("b", 5), c("c", 3), c("d", 2)], now: 0)
        XCTAssertEqual(r.slots, ["b", "c", "d"])
        XCTAssertEqual(r.moreCount, 1)
        // Values swap places: the order does not move.
        r.update([c("a", 1), c("b", 2), c("c", 4), c("d", 5)], now: 1)
        XCTAssertEqual(r.slots, ["b", "c", "d"])
    }

    func testFreeSlotsFillAtTheEnd() {
        var r = StableRanking(capacity: 4)
        r.update([c("a", 2)], now: 0)
        r.update([c("a", 2), c("b", 9)], now: 1)
        XCTAssertEqual(r.slots, ["a", "b"])
    }

    func testQuietMemberIsReplacedInPlaceAfterHold() {
        var r = StableRanking(capacity: 2, holdSeconds: 30)
        r.update([c("a", 10), c("b", 8)], now: 0)
        // b goes quiet; e is small but active. b keeps its slot while its peak is fresh.
        r.update([c("a", 10), c("e", 1)], now: 10)
        XCTAssertEqual(r.slots, ["a", "b"])
        let rows = r.rows(live: [c("a", 10), c("e", 1)])
        XCTAssertTrue(rows[1].row.idle)
        XCTAssertEqual(rows[1].row.value, "–")
        // After the hold time, e takes b's slot (position 2), and a does not move.
        r.update([c("a", 10), c("e", 1)], now: 31)
        XCTAssertEqual(r.slots, ["a", "e"])
    }

    func testClearlyBiggerNewcomerTakesWeakestSlot() {
        var r = StableRanking(capacity: 3, holdSeconds: 30, minTenure: 5, replaceFactor: 1.5)
        r.update([c("a", 10), c("b", 5), c("c", 4)], now: 0)
        // Not clearly bigger than c (4 × 1.5 = 6): no change.
        r.update([c("a", 10), c("b", 5), c("c", 4), c("x", 5.5)], now: 6)
        XCTAssertEqual(r.slots, ["a", "b", "c"])
        // Much bigger: x replaces c in place.
        r.update([c("a", 10), c("b", 5), c("c", 4), c("x", 50)], now: 7)
        XCTAssertEqual(r.slots, ["a", "b", "x"])
        // x is new, so it keeps its slot even when it drops (min tenure). The much bigger c takes the
        // weakest older slot (b) instead, in place.
        r.update([c("a", 10), c("b", 5), c("c", 900), c("x", 1)], now: 8)
        XCTAssertEqual(r.slots, ["a", "c", "x"])
    }

    func testHeatLevels() {
        XCTAssertEqual(Heat.levels([10, 5, 0]), [1, 0.5, 0])
        XCTAssertEqual(Heat.levels([3, 3]), [1, 1])
        XCTAssertEqual(Heat.levels([0, 0]), [0, 0])
        XCTAssertEqual(Heat.levels([]), [])
    }

    func testPresenterUsesRankingHeatAndFixedSlots() {
        var s = LiveState()
        s.processes = ProcessesSnapshot(processes: [
            ProcessStat(pid: 1, name: "Safari", cpu: 10, memory: 1e9, readBps: 0, writeBps: 0),
            ProcessStat(pid: 2, name: "Safari", cpu: 5, memory: 1e9, readBps: 0, writeBps: 0),
            ProcessStat(pid: 3, name: "Mail", cpu: 40, memory: 1e8, readBps: 0, writeBps: 0),
            ProcessStat(pid: 4, name: "Notes", cpu: 1, memory: 1e8, readBps: 0, writeBps: 0),
        ], otherCPU: 0)
        let item = AppConfig.default.item(id: "cpu")!
        let p = BreakdownPresenter(item: item, state: s, units: .base1000, history: HistoryStore(), now: 0)
        // Without a ranking: biggest first, same-name processes merged.
        let first = p.model(.cpuProcesses)
        guard case .list(let rows) = first.content else { return XCTFail("expected list") }
        XCTAssertEqual(rows.map(\.name), ["Mail", "Safari", "Notes"])
        XCTAssertEqual(rows[1].count, 2)
        XCTAssertEqual(rows[1].value, "15.0%")
        XCTAssertEqual(rows.map(\.heat), [1, Optional((15.0 - 1) / 39), 0])
        XCTAssertEqual(first.fixedRows, 8)

        // With a ranking, the order stays when the values change.
        var ranking = StableRanking(capacity: 8)
        ranking.update(p.candidates(.cpuProcesses)!, now: 0)
        s.processes!.processes[2].cpu = 0.5   // Mail calms down
        s.processes!.processes[3].cpu = 70    // Notes gets busy
        let q = BreakdownPresenter(item: item, state: s, units: .base1000, history: HistoryStore(), now: 1,
                                   rankings: [.cpuProcesses: ranking])
        guard case .list(let later) = q.model(.cpuProcesses).content else { return XCTFail("expected list") }
        XCTAssertEqual(later.map(\.name), ["Mail", "Safari", "Notes"])
        XCTAssertEqual(later.last?.heat, 1)
        XCTAssertEqual(later.first?.heat, 0)
    }

    func testTinyValuesGetNoHeat() {
        var s = LiveState()
        s.netApps = [NetAppStat(name: "A", downBps: 300, upBps: 0), NetAppStat(name: "B", downBps: 2e6, upBps: 0),
                     NetAppStat(name: "C", downBps: 1e6, upBps: 0)]
        let p = BreakdownPresenter(item: AppConfig.default.item(id: "net")!, state: s, units: .base1000,
                                   history: HistoryStore(), now: 0)
        guard case .list(let rows) = p.model(.netApps).content else { return XCTFail("expected list") }
        XCTAssertEqual(rows.map(\.name), ["B", "C", "A"])
        XCTAssertEqual(rows.map(\.heat), [1, 0.5, nil])
    }

    func testNetworkConfigDefaultsAndSnapping() throws {
        let d = AppConfig.default.network
        XCTAssertTrue(d.detectHighActivity)
        XCTAssertEqual(d.highActivityMB, 10)
        XCTAssertEqual(d.highActivitySeconds, 20)
        XCTAssertEqual(d.keepTrackingSeconds, 120)
        XCTAssertEqual(d.normalFactor, 3)
        let json = #"{"network": {"highActivityMB": 7, "highActivitySeconds": 60, "detectHighActivity": false}}"#
        let c = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        XCTAssertEqual(c.network.highActivityMB, 10)
        XCTAssertEqual(c.network.highActivitySeconds, 60)
        XCTAssertFalse(c.network.detectHighActivity)
    }
}

final class NetActivityTests: XCTestCase {
    func testDetectorStartsAboveThresholdAndEndsBelowHalf() {
        var d = HighActivityDetector(thresholdBytes: 10_000_000, windowSeconds: 20, normalFactor: 3)
        var changes: [(Double, HighActivityDetector.Change)] = []
        // 100 KB/s background, then 1 MB/s from t = 10.
        for t in 0..<40 {
            if let c = d.add(rate: t < 10 ? 100_000 : 1_000_000, at: Double(t)) { changes.append((Double(t), c)) }
        }
        // The window 0...19 holds 1 MB + 10 MB: more than 10 MB at t = 19.
        guard let (at, first) = changes.first, case .started(let since) = first else { return XCTFail("expected a start") }
        XCTAssertEqual(at, 19)
        XCTAssertEqual(since, 10, "the rise starts with the first sample above the background")
        XCTAssertTrue(d.isHigh)
        // Traffic stops: the event ends once the window rate is below half the start level.
        for t in 40..<70 {
            if let c = d.add(rate: 0, at: Double(t)) { changes.append((Double(t), c)) }
        }
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.last?.1, .ended)
        XCTAssertFalse(d.isHigh)
    }

    func testDetectorLearnsNormalTraffic() {
        var d = HighActivityDetector(thresholdBytes: 10_000_000, windowSeconds: 20, normalFactor: 3)
        var starts = 0, ends = 0
        var t = 0.0
        func run(_ rate: Double, seconds: Int) {
            for _ in 0..<seconds {
                switch d.add(rate: rate, at: t) {
                case .started?: starts += 1
                case .ended?: ends += 1
                case nil: break
                }
                t += 1
            }
        }
        // A steady 1 MB/s stream from launch is high at first, then becomes normal after about half an hour.
        run(1_000_000, seconds: 3600)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(ends, 1)
        XCTAssertGreaterThan(d.normalRate, 900_000)
        // Twice the normal rate is not unusual enough (needs 3×).
        run(2_000_000, seconds: 60)
        XCTAssertEqual(starts, 1)
        // Four times the normal rate is.
        run(4_000_000, seconds: 30)
        XCTAssertEqual(starts, 2)
        XCTAssertTrue(d.isHigh)

        // With the normal check off, the fixed threshold alone decides.
        var fixed = HighActivityDetector(thresholdBytes: 10_000_000, windowSeconds: 20, normalFactor: 0)
        var high = false
        for i in 0..<4000 { _ = fixed.add(rate: 1_000_000, at: Double(i)); high = fixed.isHigh }
        XCTAssertTrue(high)
    }

    func testTrackerRecordsEventAndHeavyApp() {
        var tr = NetActivityTracker(detector: HighActivityDetector(thresholdBytes: 10_000_000, windowSeconds: 20, normalFactor: 3))
        var t = 0.0
        for _ in 0..<5 { tr.recordTotal(rate: 10_000, at: t); t += 1 }
        XCTAssertNil(tr.currentEvent)
        // A download at 2 MB/s starts; high activity after about 5 s.
        for _ in 0..<10 {
            tr.recordTotal(rate: 2_000_000, at: t)
            if tr.currentEvent != nil {
                tr.recordApps([NetAppStat(name: "Dropbox", downBps: 1_900_000, upBps: 0),
                               NetAppStat(name: "Mail", downBps: 50_000, upBps: 10_000)], at: t)
            }
            t += 1
        }
        guard let e = tr.currentEvent else { return XCTFail("expected an ongoing event") }
        XCTAssertEqual(e.startedAt, 5)
        XCTAssertEqual(e.topApps.first?.name, "Dropbox")
        XCTAssertEqual(e.firstHeavyApp?.name, "Dropbox")
        XCTAssertNil(e.apps.first { $0.name == "Mail" }?.heavyFrom)
        XCTAssertEqual(tr.records.map(\.name), ["Dropbox", "Mail"])
        XCTAssertNotNil(tr.apps["Dropbox"]?.firstHeavyAt)
        // Quiet again: the event ends.
        for _ in 0..<30 { tr.recordTotal(rate: 0, at: t); t += 1 }
        XCTAssertNil(tr.currentEvent)
        XCTAssertNotNil(tr.events.last?.endedAt)
        XCTAssertEqual(tr.events.count, 1)
    }

    func testTrackerKeepsFirstSeenOrderAndIdlesMissingApps() {
        var tr = NetActivityTracker()
        tr.recordApps([NetAppStat(name: "B", downBps: 5, upBps: 0)], at: 0)
        tr.recordApps([NetAppStat(name: "A", downBps: 9, upBps: 0), NetAppStat(name: "B", downBps: 1, upBps: 0)], at: 1)
        tr.recordApps([NetAppStat(name: "A", downBps: 9, upBps: 0)], at: 2)
        XCTAssertEqual(tr.records.map(\.name), ["B", "A"])
        XCTAssertEqual(tr.apps["B"]?.rate, 0)
        XCTAssertEqual(tr.apps["B"]?.total, 6)
        XCTAssertEqual(tr.apps["B"]?.samples.count, 3)
        // Quiet for more than an hour: forgotten.
        tr.recordApps([NetAppStat(name: "A", downBps: 1, upBps: 0)], at: 3700)
        XCTAssertEqual(tr.records.map(\.name), ["A"])
    }

    func testDownsampleKeepsSpikes() {
        let pts = (0..<1000).map { NetPoint(t: Double($0), down: $0 == 500 ? 9e6 : 1, up: 0) }
        let small = NetPoint.downsample(pts, maxPoints: 300)
        XCTAssertLessThanOrEqual(small.count, 300)
        XCTAssertEqual(small.map(\.down).max(), 9e6)
        XCTAssertEqual(small.last?.t, 999)
    }

    func testRestoredOngoingEventIsClosed() throws {
        var e = NetActivityEvent(startedAt: 1, detectedAt: 5, bytes: 1e7)
        e.peakAt = 9
        e.lastSeenAt = 12
        let data = try JSONEncoder().encode([e])
        var tr = NetActivityTracker()
        tr.restore(events: try JSONDecoder().decode([NetActivityEvent].self, from: data))
        XCTAssertEqual(tr.events.first?.endedAt, 12)
        XCTAssertNil(tr.currentEvent)
    }
}

final class PublicIPTests: XCTestCase {
    func testParsesServiceAnswers() {
        let trace = "fl=123\nh=1.1.1.1\nip=203.0.113.7\nts=1700000000.1\nvisit_scheme=https\n"
        XCTAssertEqual(PublicIP.parseTrace(trace), "203.0.113.7")
        XCTAssertEqual(PublicIP.parseTrace("ip=2001:db8::1\n"), "2001:db8::1")
        XCTAssertNil(PublicIP.parseTrace("ip=<html>\n"))
        XCTAssertEqual(PublicIP.parsePlain(" 198.51.100.4\n"), "198.51.100.4")
        XCTAssertNil(PublicIP.parsePlain("<html>Too many requests</html>"))
        XCTAssertNil(PublicIP.parsePlain("256.1.1.1"))
        XCTAssertNil(PublicIP.parsePlain("1.2.3"))
        XCTAssertNil(PublicIP.parsePlain(""))
    }

    func testPanelTextFollowsSetting() throws {
        var s = LiveState()
        let item = AppConfig.default.item(id: "net")!
        XCTAssertEqual(AppConfig.default.network.publicIP, .onRequest)
        s.publicIP.address = "203.0.113.7"
        s.publicIP.source = "Cloudflare (1.1.1.1)"
        let on = BreakdownPresenter(item: item, state: s, units: .base1000, history: HistoryStore(), now: 0).model(.publicIP)
        guard case .keyValue(let kv) = on.content else { return XCTFail("expected key-value") }
        XCTAssertEqual(kv.first { $0.key == "Public" }?.value, "203.0.113.7")
        XCTAssertEqual(on.action, .refreshPublicIP)
        s.publicIP.enabled = false
        let off = BreakdownPresenter(item: item, state: s, units: .base1000, history: HistoryStore(), now: 0).model(.publicIP)
        guard case .keyValue(let kv2) = off.content else { return XCTFail("expected key-value") }
        XCTAssertEqual(kv2.first { $0.key == "Public" }?.value, "off")
        XCTAssertNil(off.action)
        let json = #"{"network": {"publicIP": "off"}}"#
        XCTAssertEqual(try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8)).network.publicIP, .off)
    }
}

final class PublicIPPathTests: XCTestCase {
    func testHTTPBody() {
        let plain = Data("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 13\r\n\r\n198.51.100.4\n".utf8)
        XCTAssertEqual(PublicIP.httpBody(plain).flatMap(PublicIP.parsePlain), "198.51.100.4")
        let chunked = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n6\r\nip=203\r\n9\r\n.0.113.7\n\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(PublicIP.httpBody(chunked), "ip=203.0.113.7\n")
        XCTAssertEqual(PublicIP.httpBody(chunked).flatMap(PublicIP.parseTrace), "203.0.113.7")
        XCTAssertNil(PublicIP.httpBody(Data("HTTP/1.1 403 Forbidden\r\n\r\nno".utf8)))
        XCTAssertNil(PublicIP.httpBody(Data("garbage".utf8)))
    }

    func testPathLabelsAndPanel() {
        var s = LiveState()
        s.network = NetworkSnapshot(interfaces: [
            InterfaceStat(bsdName: "en0", displayName: "Wi-Fi", ipv4: "192.168.1.2", downBps: 0, upBps: 0,
                          linkBitsPerSecond: 0, totalIn: 0, totalOut: 0),
            InterfaceStat(bsdName: "utun4", displayName: "utun4", ipv4: "10.8.0.2", downBps: 0, upBps: 0,
                          linkBitsPerSecond: 0, totalIn: 0, totalOut: 0, isTunnel: true)])
        XCTAssertEqual(PublicIP.label(for: "en0", network: s.network), "Wi-Fi (en0)")
        XCTAssertEqual(PublicIP.label(for: "utun4", network: s.network), "VPN (utun4)")
        s.publicIP.address = "198.51.100.9"
        s.publicIP.paths = [PublicIPPath(interface: "en0", address: "203.0.113.7", failed: false),
                            PublicIPPath(interface: "utun4", address: "198.51.100.9", failed: false)]
        let m = BreakdownPresenter(item: AppConfig.default.item(id: "net")!, state: s, units: .base1000,
                                   history: HistoryStore(), now: 0).model(.publicIP)
        guard case .keyValue(let kv) = m.content else { return XCTFail("expected key-value") }
        XCTAssertEqual(kv.map(\.key), ["Local", "Public (default)", "Via Wi-Fi (en0)", "Via VPN (utun4)"])
        XCTAssertEqual(kv[2].value, "203.0.113.7")
    }
}

/// Period statistics for a range picked on the Network Activity chart.
final class NetPeriodTests: XCTestCase {
    func testPeriodStatsAndCoverage() {
        var tr = NetActivityTracker(detector: HighActivityDetector(thresholdBytes: 10_000_000, windowSeconds: 20, normalFactor: 3))
        // Rounds every 2 s from t = 0 to 20. Dropbox downloads 1 MB/s from t = 10; Mail uploads 1 KB/s all the time.
        var t = 0.0
        while t <= 20 {
            var stats = [NetAppStat(name: "Mail", downBps: 0, upBps: 1000)]
            if t >= 10 { stats.append(NetAppStat(name: "Dropbox", downBps: 1_000_000, upBps: 0)) }
            tr.recordApps(stats, at: t, interval: t == 0 ? 1 : 2)
            t += 2
        }
        // Tracking is off from 20 to 40, then one more round at 40.
        tr.recordApps([NetAppStat(name: "Mail", downBps: 0, upBps: 1000)], at: 40, interval: 1)

        let p = tr.periodStats(from: 11, to: 16)   // rounds at 12, 14, 16
        XCTAssertEqual(p.map(\.name), ["Dropbox", "Mail"])
        XCTAssertEqual(p[0].down, 6_000_000)
        XCTAssertEqual(p[0].peakBps, 1_000_000)
        XCTAssertEqual(p[0].heavyFrom, 12, "2 MB/s heavy rate is 500 KB/s; the first round in the period counts")
        XCTAssertEqual(p[1].up, 6000)
        XCTAssertNil(p[1].heavyFrom)
        XCTAssertEqual(tr.coverage(from: 11, to: 16), 5, "capped at the period length")
        // Only Mail before the download started.
        XCTAssertEqual(tr.periodStats(from: 0, to: 8).map(\.name), ["Mail"])
        // The gap: 20 s asked, about 1 s measured (the round at 40), plus the round at 20.
        XCTAssertEqual(tr.coverage(from: 19, to: 40), 3)
        XCTAssertTrue(tr.periodStats(from: 25, to: 35).isEmpty)
    }
}

/// Busy items that show themselves in the menu bar, and process descriptions.
final class BusyTests: XCTestCase {
    private let cpuRule = BusyRules.rule(for: .cpu, AutoShowConfig())

    func testFixedLimitNeedsTenSecondsAndCalmsAfterKeep() {
        var d = BusyDetector(rule: cpuRule)
        var t = 0.0
        for _ in 0..<60 { d.add(10, at: t); t += 1 }          // normal load
        XCTAssertNil(d.add(80, at: t))                         // a spike is not enough
        t += 1
        for _ in 0..<5 { d.add(10, at: t); t += 1 }
        var started: Double?
        for _ in 0..<15 { if d.add(75, at: t) == .started { started = t }; t += 1 }
        XCTAssertNotNil(started)
        XCTAssertEqual(d.state?.reason, .aboveLimit(60))
        // 50% is still above 80% of the 60% limit: stays busy.
        for _ in 0..<120 { d.add(50, at: t); t += 1 }
        XCTAssertTrue(d.isBusy)
        // Calm (under 48%) for the keep time (60 s): hides.
        var ended = false
        for _ in 0..<61 { if d.add(20, at: t) == .ended { ended = true }; t += 1 }
        XCTAssertTrue(ended)
        XCTAssertFalse(d.isBusy)
    }

    func testJumpAboveLearnedNormal() {
        var d = BusyDetector(rule: cpuRule)
        var t = 0.0
        for _ in 0..<1200 { d.add(12, at: t); t += 1 }
        // 40% is under the 60% limit but more than 3× the normal 12%.
        for _ in 0..<11 { d.add(40, at: t); t += 1 }
        XCTAssertEqual(d.state?.reason, .aboveNormal(factor: 3))
        XCTAssertEqual(BusyRules.text(d.state!, item: AppConfig.default.item(id: "cpu")!, units: .base1000),
                       "CPU 40% · 3× its normal 12%")
    }

    func testMemoryJumpAndPressure() {
        let mem = AppConfig.default.item(id: "mem")!
        var s = LiveState()
        s.memory = MemorySnapshot(total: 16e9, app: 6e9, wired: 2e9, compressed: 1e9, cached: 4e9, free: 1e9,
                                  pressure: .normal, pressurePercent: 40, swapUsed: 0, swapTotal: 0, pageIns: 0,
                                  pageOuts: 0, swapIns: 0, swapOuts: 0, compressions: 0, decompressions: 0)
        var d = BusyDetector(rule: BusyRules.rule(for: .memory, AutoShowConfig()))
        var t = 0.0
        for _ in 0..<600 {
            let i = BusyRules.input(for: mem, state: s, highNetworkActivity: false)!
            d.add(i.value, at: t, forced: i.forced); t += 1
        }
        XCTAssertFalse(d.isBusy, "steady high memory use is normal")
        s.memory!.pressurePercent = 60
        for _ in 0..<11 {
            let i = BusyRules.input(for: mem, state: s, highNetworkActivity: false)!
            d.add(i.value, at: t, forced: i.forced); t += 1
        }
        XCTAssertEqual(d.state?.reason, .jump(15))
        // macOS pressure warning counts at once.
        var d2 = BusyDetector(rule: BusyRules.rule(for: .memory, AutoShowConfig()))
        s.memory!.pressure = .warning
        let i = BusyRules.input(for: mem, state: s, highNetworkActivity: false)!
        XCTAssertEqual(d2.add(i.value, at: 0, forced: i.forced), .started)
        XCTAssertEqual(d2.state?.reason, .memoryPressure)
    }

    func testVisibleBarItemsAndConfig() throws {
        var c = AppConfig.default
        XCTAssertEqual(c.visibleBarItems(busy: ["gpu"]).map(\.id), ["cpu", "mem", "net", "gpu"])
        c.items[3].autoShow = false
        XCTAssertEqual(c.visibleBarItems(busy: ["gpu"]).map(\.id), ["cpu", "mem", "net"])
        c.autoShow.enabled = false
        XCTAssertEqual(c.visibleBarItems(busy: ["dio"]).map(\.id), ["cpu", "mem", "net"])
        let d = AppConfig.default.autoShow
        XCTAssertTrue(d.enabled)
        XCTAssertEqual([d.cpuPercent, d.normalFactor, d.keepSeconds], [60, 3, 60])
        let json = #"{"autoShow": {"cpuPercent": 75, "keepSeconds": 7}, "items": [{"id": "cpu", "kind": "cpu", "autoShow": false, "displayMode": "narrow"}]}"#
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.autoShow.cpuPercent, 75)
        XCTAssertEqual(decoded.autoShow.keepSeconds, 60)
        XCTAssertFalse(decoded.items[0].autoShow)
        XCTAssertEqual(decoded.items[0].displayMode, .narrow)
    }

    func testProcessCatalog() {
        XCTAssertNotNil(ProcessCatalog.describe("kernel_task"))
        XCTAssertNotNil(ProcessCatalog.describe("com.apple.WebKi"), "names macOS cut short still match")
        XCTAssertEqual(ProcessCatalog.describe("Google Chrome Helper (Plugin)"), ProcessCatalog.describe("Google Chrome Helper"))
        XCTAssertNil(ProcessCatalog.describe("SomeUnknownTool"))
        XCTAssertEqual(ProcessCatalog.searchURL(for: "Some Tool").absoluteString,
                       "https://duckduckgo.com/?q=macOS%20process%20%22Some%20Tool%22")
    }
}
