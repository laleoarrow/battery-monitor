import AppKit
import XCTest
@testable import Wattson

private func moduleOrderTestRunID() -> String {
    if let raw = ProcessInfo.processInfo.environment["WATTSON_MODULE_ORDER_TEST_RUN_ID"],
       let id = UUID(uuidString: raw) {
        return id.uuidString
    }
    return UUID().uuidString
}

final class ModuleOrderSettingsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let key = "popover.moduleOrder"

    override func setUp() {
        super.setUp()
        suite = registerTestDefaultsSuite("Wattson.SwiftTests.ModuleOrder.\(moduleOrderTestRunID())")
        defaults = UserDefaults(suiteName: suite)!
        Settings.configureForTest(defaults: defaults)
    }

    override func tearDown() {
        Settings.resetTestConfiguration()
        defaults.removePersistentTestDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    func testDefaultOrderDoesNotPersistAValue() {
        XCTAssertEqual(Settings.moduleOrder, [.flow, .ring, .lanes, .history, .runtime, .topProcesses, .coffee])
        XCTAssertNil(defaults.object(forKey: key))
    }

    func testCoffeeAppendsToExistingOrderAndPreservesHiddenModulesWithoutWriting() {
        let saved = ["history", "topProcesses", "ring", "flow", "runtime", "lanes"]
        defaults.set(saved, forKey: key)
        defaults.set(false, forKey: Settings.Module.ring.defaultsKey)
        XCTAssertEqual(Settings.moduleOrder.map(\.rawValue), saved + ["coffee"])
        XCTAssertEqual(defaults.stringArray(forKey: key), saved)
        XCTAssertFalse(Settings.isModuleVisible(.ring))
        XCTAssertTrue(Settings.isModuleVisible(.coffee))
        XCTAssertNil(defaults.object(forKey: Settings.Module.coffee.defaultsKey))
    }

    func testCoffeeLegacyOptInCanBeOverridden() {
        defaults.set(true, forKey: "coffee.automaticEnabled")
        XCTAssertEqual(Settings.coffeeAutomaticMode, .apps)
        Settings.coffeeAutomaticMode = .externalPower
        XCTAssertEqual(Settings.coffeeAutomaticMode, .externalPower)
        Settings.coffeeAutomaticMode = .off
        XCTAssertEqual(Settings.coffeeAutomaticMode, .off)
    }

    func testAutomaticCoffeeIsOptInAndEmptyListSurvivesReopening() {
        XCTAssertEqual(Settings.coffeeAutomaticMode, .off)
        XCTAssertEqual(Settings.coffeeBundleIDs, ["com.openai.codex"])
        XCTAssertNil(defaults.object(forKey: "coffee.automaticMode"))
        XCTAssertNil(defaults.object(forKey: "coffee.bundleIDs"))
        var changes: [Settings.Change] = []
        let observer = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: nil
        ) { note in
            changes.append(note.userInfo?[Settings.changeUserInfoKey] as! Settings.Change)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        Settings.coffeeAutomaticMode = .apps
        Settings.coffeeAutomaticMode = .apps
        Settings.coffeeBundleIDs = [" com.openai.codex ", "", "COM.OPENAI.CODEX", "com.apple.Safari"]
        XCTAssertEqual(Settings.coffeeBundleIDs, ["com.openai.codex", "com.apple.Safari"])
        Settings.coffeeBundleIDs = ["com.openai.codex", "com.apple.Safari"]
        Settings.coffeeBundleIDs = []
        XCTAssertEqual(changes, [.coffeeConfiguration, .coffeeConfiguration, .coffeeConfiguration])
        Settings.setModule(.coffee, visible: false)
        Settings.configureForTest(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(Settings.coffeeAutomaticMode, .apps)
        XCTAssertEqual(Settings.coffeeBundleIDs, [])
        XCTAssertFalse(Settings.isModuleVisible(.coffee))
    }

    func testUnknownDuplicateAndMissingModulesNormalizeWithoutRewriting() {
        let saved = ["runtime", "future", "history", "runtime"]
        defaults.set(saved, forKey: key)
        XCTAssertEqual(Settings.moduleOrder, [.runtime, .history, .flow, .ring, .lanes, .topProcesses, .coffee])
        XCTAssertEqual(defaults.stringArray(forKey: key), saved)
    }

    func testMalformedElementsRetainKnownModulesAndWrongContainersUseDefault() {
        defaults.set(["history", 3, false, ["flow"], "ring"] as [Any], forKey: key)
        XCTAssertEqual(Settings.moduleOrder, [.history, .ring, .flow, .lanes, .runtime, .topProcesses, .coffee])
        XCTAssertEqual(defaults.array(forKey: key)?.count, 5)
        for invalid: Any in ["history", 4, ["history": 1], [] as [String], ["unknown"]] {
            defaults.set(invalid, forKey: key)
            XCTAssertEqual(Settings.moduleOrder, Settings.Module.allCases)
        }
    }

    func testSetterPersistsNormalizedOrderAndSurvivesReopeningStore() {
        Settings.moduleOrder = [.runtime, .history, .runtime]
        XCTAssertEqual(defaults.stringArray(forKey: key), ["runtime", "history", "flow", "ring", "lanes", "topProcesses", "coffee"])
        Settings.configureForTest(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(Settings.moduleOrder, [.runtime, .history, .flow, .ring, .lanes, .topProcesses, .coffee])
    }

    func testOnlyChangedOrderNotifiesAfterPersistence() {
        var changes: [Settings.Change] = []
        var observed: [[Settings.Module]] = []
        let observer = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: nil
        ) { notification in
            changes.append(notification.userInfo?[Settings.changeUserInfoKey] as! Settings.Change)
            observed.append(Settings.moduleOrder)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        Settings.moduleOrder = []
        XCTAssertNil(defaults.object(forKey: key))
        Settings.moduleOrder = [.runtime]
        Settings.moduleOrder = [.runtime, .runtime, .flow, .ring, .lanes, .history]
        Settings.moduleOrder = Settings.Module.allCases

        XCTAssertEqual(changes, [.moduleOrder, .moduleOrder])
        XCTAssertEqual(observed, [[.runtime, .flow, .ring, .lanes, .history, .topProcesses, .coffee], Settings.Module.allCases])
    }

    func testNoOpSetterDoesNotRewriteMalformedButEquivalentStoredOrder() {
        let saved = ["runtime", "future", "runtime"]
        defaults.set(saved, forKey: key)
        Settings.moduleOrder = [.runtime]
        XCTAssertEqual(defaults.stringArray(forKey: key), saved)
    }

    func testHiddenModulesKeepTheirPositionAndVisibilityIsIndependent() {
        Settings.setModule(.history, visible: false)
        Settings.setModule(.runtime, visible: false)
        let order: [Settings.Module] = [.runtime, .history, .lanes, .ring, .flow, .topProcesses, .coffee]
        Settings.moduleOrder = order
        XCTAssertFalse(Settings.isModuleVisible(.history))
        XCTAssertFalse(Settings.isModuleVisible(.runtime))
        XCTAssertEqual(Settings.moduleOrder, order)
        Settings.setModule(.history, visible: true)
        XCTAssertEqual(Settings.moduleOrder, order)
        XCTAssertFalse(Settings.isModuleVisible(.runtime))
        Settings.moduleOrder = Settings.Module.allCases
        XCTAssertEqual(Settings.moduleOrder, Settings.Module.allCases)
        XCTAssertTrue(Settings.isModuleVisible(.history))
        XCTAssertFalse(Settings.isModuleVisible(.runtime))
    }

    func testExternalWritesAndRemovalAreReadDirectly() {
        let external = UserDefaults(suiteName: suite)!
        external.set(["lanes", "ring"], forKey: key)
        XCTAssertEqual(Settings.moduleOrder, [.lanes, .ring, .flow, .history, .runtime, .topProcesses, .coffee])
        external.removeObject(forKey: key)
        XCTAssertEqual(Settings.moduleOrder, Settings.Module.allCases)
    }
}

/// Native view tests: execute in the disposable macOS test environment.
final class ModuleOrderViewTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        suite = registerTestDefaultsSuite("Wattson.SwiftTests.ModuleOrderView.\(moduleOrderTestRunID())")
        defaults = UserDefaults(suiteName: suite)!
        Settings.configureForTest(defaults: defaults)
    }

    override func tearDown() {
        Settings.resetTestConfiguration()
        defaults.removePersistentTestDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private func assertVerticallyAdjacent(_ upper: NSView, _ lower: NSView,
                                         file: StaticString = #filePath, line: UInt = #line) {
        guard let parent = upper.superview, lower.superview === parent else {
            XCTFail("Module frames must share the same coordinate system", file: file, line: line)
            return
        }
        // The document is flipped, but arranged frames use their stack's coordinates.
        let upperBottom = parent.isFlipped ? upper.frame.maxY : upper.frame.minY
        let lowerTop = parent.isFlipped ? lower.frame.minY : lower.frame.maxY
        XCTAssertEqual(upperBottom, lowerTop, accuracy: 0.5, file: file, line: line)
    }

    func testSavedOrderControlsActualFramesAndQuickMenu() {
        let order: [Settings.Module] = [.runtime, .coffee, .history, .lanes, .ring, .flow, .topProcesses]
        Settings.moduleOrder = order
        let content = PopoverContentViewController()
        content.setViewportHeight(content.preferredHeight)

        XCTAssertEqual(content.moduleOrderForTest, order)
        XCTAssertEqual(content.moduleMenuItemsForTest.compactMap { $0.representedObject as? String },
                       order.map(\.rawValue))
        XCTAssertEqual(content.moduleMenuItemsForTest.map(\.title), order.map(\.title))
        let sections = order.map { content.moduleViewForTest($0) }
        for (first, second) in zip(sections, sections.dropFirst()) {
            assertVerticallyAdjacent(first, second)
        }
        // Moving battery visibility to the quick menu reclaims its 26-point row.
        XCTAssertEqual(content.preferredHeight, 773 + TopProcessesView.preferredHeight(count: 3)
                       + CoffeeView.preferredHeight)
    }

    func testLiveOrderRetainsObjectsDataHeightScrollFocusAndHistoryAttachment() throws {
        let content = PopoverContentViewController()
        content.setViewportHeight(240)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content.view
        defer {
            content.setPresentationActive(false)
            content.setAnimationsEnabled(false)
            window.contentView = nil
            window.close()
        }
        content.setPresentationActive(true)
        content.update(snapshot: PowerSnapshot(percent: 70, batteryW: -20, systemW: 20),
                       history: [10, 20], peak: 20, degraded: false,
                       historyTiming: .init(sampledAt: [0, 2], referenceTime: 2))
        let views = Settings.Module.allCases.map { content.moduleViewForTest($0) }
        let history = try XCTUnwrap(content.moduleViewForTest(.history) as? HistoryView)
        let clip = try XCTUnwrap(history.layer?.sublayers?.first { $0.masksToBounds })
        let line = try XCTUnwrap(clip.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.strokeColor != nil })
        // A detach invokes HistoryView.stopMotion(). This sentinel detects that
        // lifecycle side effect without requiring a visible animated window.
        let motion = CABasicAnimation(keyPath: "position.x")
        motion.duration = 60
        line.add(motion, forKey: "history.stroke")
        XCTAssertTrue(history.hasChartAnimationForTest)
        let renders = history.renderCountForTest
        let ceiling = history.chartCeilingForTest
        let counts = content.moduleUpdateCountsForTest
        let footerUpdates = content.footerUpdateCountForTest
        let naturalHeight = content.preferredHeight
        let scroll = try XCTUnwrap(descendants(content.view).compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let offset = scroll.contentView.bounds.origin
        XCTAssertTrue(window.makeFirstResponder(scroll))
        let focus = window.firstResponder
        var heightNotifications = 0
        content.heightDidChange = { _ in heightNotifications += 1 }

        for order in [Array(Settings.Module.allCases.reversed()), Settings.Module.allCases] {
            Settings.moduleOrder = order

            XCTAssertEqual(content.moduleOrderForTest, order)
            XCTAssertEqual(content.moduleMenuItemsForTest.compactMap { $0.representedObject as? String },
                           order.map(\.rawValue))
            for (module, original) in zip(Settings.Module.allCases, views) {
                XCTAssertTrue(content.moduleViewForTest(module) === original)
                XCTAssertTrue(original.window === window)
            }
            XCTAssertTrue(window.firstResponder === focus)
            XCTAssertEqual(scroll.contentView.bounds.origin, offset)
            XCTAssertEqual(content.preferredHeight, naturalHeight)
            XCTAssertEqual(heightNotifications, 0)
            XCTAssertEqual(content.latestHistoryForTest, [10, 20])
            XCTAssertEqual(content.moduleUpdateCountsForTest, counts)
            XCTAssertEqual(content.footerUpdateCountForTest, footerUpdates)
            XCTAssertEqual(history.renderCountForTest, renders)
            XCTAssertEqual(history.chartCeilingForTest, ceiling)
            XCTAssertTrue(history.hasChartAnimationForTest)
        }
    }

    func testHiddenModuleRestoresItsReorderedPositionAndExactHeight() {
        let content = PopoverContentViewController()
        content.setViewportHeight(content.preferredHeight)
        let fullHeight = content.preferredHeight
        Settings.setModule(.history, visible: false)
        Settings.setModule(.runtime, visible: false)
        let order: [Settings.Module] = [.runtime, .history, .flow, .lanes, .ring, .topProcesses, .coffee]

        Settings.moduleOrder = order

        XCTAssertEqual(content.moduleOrderForTest, order)
        XCTAssertTrue(content.moduleIsHiddenForTest(.history))
        XCTAssertTrue(content.moduleIsHiddenForTest(.runtime))
        XCTAssertEqual(content.preferredHeight,
                       fullHeight - HistoryView.preferredHeight - PopoverRuntimeView.preferredHeight)
        XCTAssertEqual(content.moduleMenuItemsForTest.map(\.state), [.off, .off, .on, .on, .on, .on, .on])
        content.toggleModuleFromMenuForTest(.runtime)
        Settings.setModule(.history, visible: true)
        content.setViewportHeight(content.preferredHeight)
        XCTAssertEqual(content.moduleOrderForTest, order)
        XCTAssertEqual(content.preferredHeight, fullHeight)
        assertVerticallyAdjacent(content.moduleViewForTest(.runtime), content.moduleViewForTest(.history))
    }

    func testAllHiddenModulesCanReorderWithoutAddingHeight() {
        let content = PopoverContentViewController()
        _ = content.view
        for module in Settings.Module.allCases { Settings.setModule(module, visible: false) }
        let height = content.preferredHeight
        let order: [Settings.Module] = [.history, .runtime, .lanes, .flow, .ring, .topProcesses, .coffee]
        Settings.moduleOrder = order
        content.setViewportHeight(height)
        XCTAssertEqual(height, PopoverHeaderView.preferredHeight + PopoverFooterView.preferredHeight + 24)
        XCTAssertEqual(content.preferredHeight, height)
        XCTAssertEqual(content.moduleOrderForTest, order)
        XCTAssertTrue(Settings.Module.allCases.allSatisfy { content.moduleIsHiddenForTest($0) })
        XCTAssertTrue(content.moduleMenuItemsForTest.allSatisfy { $0.state == .off })
    }

    func testProcessCountChangesOnlyItsModuleHeightAndHidingRemovesItEntirely() {
        let content = PopoverContentViewController()
        content.setViewportHeight(content.preferredHeight)
        let processView = content.moduleViewForTest(.topProcesses)
        let defaultHeight = content.preferredHeight
        var notifications: [CGFloat] = []
        content.heightDidChange = { height in
            notifications.append(height)
            content.setViewportHeight(height)
        }

        Settings.topProcessCount = 10
        XCTAssertTrue(processView === content.moduleViewForTest(.topProcesses))
        XCTAssertEqual(processView.frame.height, TopProcessesView.preferredHeight(count: 10))
        XCTAssertEqual(content.preferredHeight, defaultHeight
                       + TopProcessesView.preferredHeight(count: 10)
                       - TopProcessesView.preferredHeight(count: 3))
        XCTAssertEqual(notifications.count, 1)
        let expandedHeight = content.preferredHeight
        Settings.setModule(.topProcesses, visible: false)
        XCTAssertEqual(content.preferredHeight, expandedHeight - TopProcessesView.preferredHeight(count: 10))
        XCTAssertTrue(processView.isHidden)
        Settings.topProcessCount = 1
        XCTAssertEqual(content.preferredHeight, expandedHeight - TopProcessesView.preferredHeight(count: 10))
        Settings.setModule(.topProcesses, visible: true)
        XCTAssertEqual(processView.frame.height, TopProcessesView.preferredHeight(count: 1))
    }

    func testCompactProcessSettingResizesTheRetainedModuleWithoutDiscardingReadings() throws {
        let content = PopoverContentViewController()
        content.setViewportHeight(content.preferredHeight)
        let processView = try XCTUnwrap(content.moduleViewForTest(.topProcesses) as? TopProcessesView)
        content.updateTopProcesses(.ready([
            EnergyProcess(pid: 42, name: "Safari", energyImpact: 84,
                          cpuPercent: 72, idleWakeupsPerSecond: 240)
        ]))
        let row = try XCTUnwrap(processView.subviews.first { $0.identifier?.rawValue == "top-processes.row" })
        let reading = row.accessibilityValue() as? String
        let fullHeight = content.preferredHeight
        content.heightDidChange = { [weak content] in content?.setViewportHeight($0) }

        Settings.topProcessesCompact = true
        XCTAssertTrue(processView === content.moduleViewForTest(.topProcesses))
        XCTAssertEqual(processView.frame.height, TopProcessesView.preferredHeight(count: 1, compact: true))
        XCTAssertEqual(content.preferredHeight, fullHeight - 16)
        XCTAssertEqual(row.accessibilityValue() as? String, reading)
        XCTAssertTrue(row.subviews.compactMap { $0 as? NSTextField }.last?.isHidden == true)

        Settings.topProcessesCompact = false
        XCTAssertEqual(content.preferredHeight, fullHeight)
        XCTAssertEqual(row.accessibilityValue() as? String, reading)
        XCTAssertTrue(row.subviews.compactMap { $0 as? NSTextField }.last?.isHidden == false)

        Settings.setModule(.topProcesses, visible: false)
        let hiddenHeight = content.preferredHeight
        Settings.topProcessesCompact = true
        XCTAssertEqual(content.preferredHeight, hiddenHeight)
        Settings.setModule(.topProcesses, visible: true)
        XCTAssertEqual(processView.frame.height, TopProcessesView.preferredHeight(count: 1, compact: true))
        XCTAssertEqual(row.accessibilityValue() as? String, reading)
    }
}
