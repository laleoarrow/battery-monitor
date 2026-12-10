import AppKit
import XCTest
@testable import Wattson

final class CoffeeStartupTests: XCTestCase {
    func testAutomaticModesCanBeStoppedBeforeTheFirstBatteryReading() throws {
        _ = NSApplication.shared
        let suite = testDefaultsSuite("CoffeeStartup")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        Settings.configureForTest(defaults: defaults)
        defer {
            Settings.resetTestConfiguration()
            defaults.removePersistentTestDomain(forName: suite)
        }

        Settings.setModule(.coffee, visible: false)
        let popover = PopoverController()
        let content = try XCTUnwrap(popover.classicPopoverForTest.contentViewController as? PopoverContentViewController)
        XCTAssertNil(popover.startupCoffeeMenu())
        for mode in [Settings.CoffeeAutomaticMode.apps, .externalPower] {
            Settings.coffeeAutomaticMode = mode
            content.coffeeView.present(CoffeeState(
                availability: .ready, manual: nil, deadline: nil, matchedIDs: ["com.openai.codex"],
                isActive: true, failed: false
            ))
            let menu = try XCTUnwrap(popover.startupCoffeeMenu())
            XCTAssertEqual(menu.items.first?.title, "Keep Awake · Active")
            let selected = try XCTUnwrap(menu.items.firstIndex {
                $0.representedObject as? Settings.CoffeeAutomaticMode == mode
            })
            XCTAssertEqual(menu.items[selected].state, .on)
            menu.performActionForItem(at: selected)
            XCTAssertEqual(Settings.coffeeAutomaticMode, .off)
            XCTAssertNil(popover.startupCoffeeMenu())
        }
        XCTAssertNil(popover.cachedPercentForTest)
        XCTAssertFalse(popover.isOpen)
        XCTAssertFalse(content.coffeeView.hasScheduledWorkForTest)

        Settings.coffeeAutomaticMode = .externalPower
        content.coffeeView.present(CoffeeState(
            availability: .ready, manual: nil, deadline: nil, matchedIDs: [], isActive: false, failed: true
        ))
        XCTAssertEqual(popover.startupCoffeeMenu()?.items.first?.title, "Keep Awake · Failed · Retrying")
        popover.update(snapshot: PowerSnapshot(percent: 68, plugged: true, adapterW: 60, batteryW: 15, systemW: 45),
                       history: [], peak: 0, degraded: false)
        XCTAssertEqual(popover.cachedPercentForTest, 68)
        XCTAssertNil(popover.startupCoffeeMenu())
    }
}
