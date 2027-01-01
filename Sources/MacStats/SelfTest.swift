import AppKit
import StatsCore

/// UI layer: a smoke test for CI. Run the app with `MACSTATS_SELFTEST=<report file>`.
/// It opens real panels the same way a click does, checks that each one is visible, big enough and on
/// a screen, writes a report and quits (exit code 0 = pass, 1 = fail).
/// Timeline (seconds after launch): 3 open CPU menu · 4 open Network side menu · 5 open Top apps ·
/// 6 and 7.5 check that Top apps keeps one size and nettop works, then open Interfaces (CI takes a screenshot
/// at about 9 s) · 9.5 check Interfaces · 10.5 open the overview (⌥-click Memory) · 12.5 open Settings by URL ·
/// 13.5 open Network Activity by URL · 14.5 check it and pick a period on its chart (CI takes a screenshot at
/// about 15.5 s) · 16.5 mark Disk I/O busy · 17 check it shows, narrow, and click it · 18 check its menu
/// (CI screenshot at about 19 s) · 21 quit.
@MainActor
final class SelfTest {
    static var reportPath: String? { ProcessInfo.processInfo.environment["MACSTATS_SELFTEST"] }

    private let panels: PanelController
    private let statusBar: StatusBarController
    private let model: AppModel
    private let reportPath: String
    private var lines: [String] = []
    private var failures = 0
    private var topAppsFrame: NSRect = .zero

    init(panels: PanelController, statusBar: StatusBarController, model: AppModel, reportPath: String) {
        self.panels = panels
        self.statusBar = statusBar
        self.model = model
        self.reportPath = reportPath
    }

    func run() {
        log("screens: " + NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: ", "))
        step(3) { self.open("cpu", alt: false) }
        step(4) {
            self.check(level: 0, "CPU item menu")
            self.panels.select(level: 0, rowID: "sum:net", target: .itemMenu(itemID: "net", withOthers: false, back: false),
                               rowFrame: CGRect(x: 0, y: 420, width: 310, height: 26))
        }
        step(5) {
            self.check(level: 1, "Network side menu")
            self.panels.select(level: 1, rowID: "row:apps", target: .breakdown(itemID: "net", kind: .netApps),
                               rowFrame: CGRect(x: 0, y: 284, width: 310, height: 23))
        }
        step(6) {
            self.check(level: 2, "Top apps breakdown")
            self.topAppsFrame = self.panels.frame(level: 2)
        }
        step(7.5) {
            // Fixed row slots: the panel must not change size while apps come and go.
            let now = self.panels.frame(level: 2)
            let same = abs(now.width - self.topAppsFrame.width) < 1 && abs(now.height - self.topAppsFrame.height) < 1
            self.log("\(same ? "PASS" : "FAIL") Top apps keeps one size: \(NSStringFromRect(self.topAppsFrame)) then \(NSStringFromRect(now))")
            if !same { self.failures += 1 }
            let available = self.model.live.netAppsAvailable
            let apps = self.model.live.netApps.map { "\($0.count) apps" } ?? "no sample yet"
            self.log("\(available ? "PASS" : "FAIL") nettop runs while a menu is open (\(apps), tracking: \(self.model.netTrackingReason ?? "off"))")
            if !available || self.model.netTrackingReason == nil { self.failures += 1 }
            self.panels.select(level: 1, rowID: "row:ifs", target: .breakdown(itemID: "net", kind: .interfaces),
                               rowFrame: CGRect(x: 0, y: 260, width: 310, height: 23))
        }
        step(9.5) { self.check(level: 2, "Interfaces breakdown") }
        step(10.5) {
            self.panels.close()
            self.open("mem", alt: true)
        }
        step(11.5) { self.check(level: 0, "Overview (⌥-click)") }
        step(12.5) {
            // A duplicate launch (started by CI) may already have opened Settings; close it to test the URL path.
            for w in NSApp.windows where w.title == "Mac Stats Settings" { w.orderOut(nil) }
            (NSApp.delegate as? AppDelegate)?.application(NSApp, open: [URL(string: "macstats://settings")!])
        }
        step(13) {
            let shown = NSApp.windows.contains { $0.title == "Mac Stats Settings" && $0.isVisible }
            self.log("\(shown ? "PASS" : "FAIL") Settings opened by macstats://settings")
            if !shown { self.failures += 1 }
        }
        step(13.5) {
            for w in NSApp.windows where w.title == "Mac Stats Settings" { w.orderOut(nil) }
            (NSApp.delegate as? AppDelegate)?.application(NSApp, open: [URL(string: "macstats://network")!])
        }
        step(14.5) {
            let w = NSApp.windows.first { $0.title == NetworkWindowController.title && $0.isVisible }
            let ok = w != nil && (w?.frame.width ?? 0) >= 600 && (w?.frame.height ?? 0) >= 400
            self.log("\(ok ? "PASS" : "FAIL") Network Activity opened by macstats://network: \(w.map { NSStringFromRect($0.frame) } ?? "no window")")
            if !ok { self.failures += 1 }
            let tracking = self.model.netTrackingReason != nil
            self.log("\(tracking ? "PASS" : "FAIL") app tracking runs while the window is open (\(self.model.netTracker.apps.count) apps seen, \(self.model.netTracker.events.count) events)")
            if !tracking { self.failures += 1 }
            // The same state a drag on the chart sets: the table switches to the period's data.
            let now = self.model.now
            self.model.networkPeriod = (now - 9)...(now - 1)
            let apps = self.model.netTracker.periodStats(from: now - 9, to: now - 1).count
            self.log("INFO picked a period on the Network Activity chart: \(apps) apps moved data in it")
        }
        step(16.5) {
            // Disk I/O is hidden by default: when busy it must show itself (docs/kb/product-spec.md section 2.4).
            for w in NSApp.windows where w.title == NetworkWindowController.title { w.close() }
            self.panels.close()
            self.model.markBusyForSelfTest("dio")
        }
        step(17) {
            let button = self.statusBar.button(for: "dio")
            let length = self.statusBar.length(for: "dio") ?? 0
            let window = button?.window?.frame.width ?? 0
            let ok = button != nil && length > 0 && length <= 14
            self.log("\(ok ? "PASS" : "FAIL") busy Disk I/O shows in the menu bar, narrow: \(length) pt (\(window) pt with the spacing macOS adds)")
            if !ok { self.failures += 1 }
            self.open("dio", alt: false)
        }
        step(18) {
            self.check(level: 0, "Busy Disk I/O menu")
            let listed = self.model.openBreakdowns.contains(.diskProcesses)
            self.log("\(listed ? "PASS" : "FAIL") the busy menu samples the processes using the disk")
            if !listed { self.failures += 1 }
        }
        step(21) {
            self.panels.close()
            self.finish()
        }
    }

    private func step(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            MainActor.assumeIsolated { action() }
        }
    }

    private func open(_ id: String, alt: Bool) {
        guard let button = statusBar.button(for: id) else {
            fail("no menu bar button for \(id)")
            return
        }
        let windowFrame = button.window.map { NSStringFromRect($0.frame) } ?? "none"
        log("click \(id)\(alt ? " with ⌥" : ""): button window \(windowFrame)")
        panels.toggle(itemID: id, button: button, alt: alt)
    }

    private func check(level: Int, _ name: String) {
        let frame = panels.frame(level: level)
        let visible = panels.isVisible(level: level)
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(frame) }
        // 100 pt wide and 50 pt tall: a breakdown with one row is legitimately short.
        let ok = visible && frame.width >= 100 && frame.height >= 50 && onScreen
        log("\(ok ? "PASS" : "FAIL") \(name): visible=\(visible) onScreen=\(onScreen) frame=\(NSStringFromRect(frame))")
        if !ok { failures += 1 }
    }

    private func fail(_ message: String) {
        failures += 1
        log("FAIL " + message)
    }

    private func log(_ line: String) {
        lines.append(line)
        print("SELFTEST " + line)
    }

    private func finish() {
        log(failures == 0 ? "RESULT pass" : "RESULT fail (\(failures))")
        try? lines.joined(separator: "\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
}
