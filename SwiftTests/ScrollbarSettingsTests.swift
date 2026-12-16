import AppKit
import XCTest
@testable import Wattson

final class ScrollbarSettingsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let key = "appearance.scrollbarStyle"

    override func setUp() {
        super.setUp()
        suite = testDefaultsSuite("ScrollbarSettings")
        defaults = UserDefaults(suiteName: suite)!
        Settings.configureForTest(defaults: defaults)
    }

    override func tearDown() {
        Settings.resetTestConfiguration()
        defaults.removePersistentTestDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    func testMissingAndInvalidPreferenceDefaultsToFlowWithoutWriting() {
        XCTAssertEqual(Settings.scrollbarStyle, .flow)
        XCTAssertNil(defaults.object(forKey: key))
        for invalid: Any in ["future-style", 42, ["flow"], ["style": "hidden"]] {
            defaults.set(invalid, forKey: key)
            XCTAssertEqual(Settings.scrollbarStyle, .flow)
        }
        defaults.removeObject(forKey: key)
        XCTAssertEqual(Settings.scrollbarStyle, .flow)
    }

    func testEveryChoicePersistsBeforeSingleNotificationAndKeepsOtherPreferences() {
        Settings.colorScheme = .dark
        Settings.liquidGlassEnabled = true
        let before = defaults.persistentDomain(forName: suite) ?? [:]
        var changes: [Settings.Change] = []
        var saved: [String] = []
        let observer = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: nil
        ) { [defaults, key] notification in
            changes.append(notification.userInfo?[Settings.changeUserInfoKey] as! Settings.Change)
            saved.append(defaults!.string(forKey: key) ?? "missing")
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        Settings.scrollbarStyle = .flow
        for style in Settings.ScrollbarStyle.allCases {
            Settings.scrollbarStyle = style
            Settings.scrollbarStyle = style
            Settings.configureForTest(defaults: UserDefaults(suiteName: suite)!)
            XCTAssertEqual(Settings.scrollbarStyle, style)
        }
        XCTAssertEqual(changes, [.scrollbarStyle, .scrollbarStyle, .scrollbarStyle])
        XCTAssertEqual(saved, ["hidden", "simple", "flow"])
        var after = defaults.persistentDomain(forName: suite) ?? [:]
        after.removeValue(forKey: key)
        XCTAssertEqual(after as NSDictionary, before as NSDictionary)
    }

    func testLegacyRingKeepsItsAppearanceAcrossIndependentChanges() {
        defaults.set("ring", forKey: "appearance.countdownStyle")
        XCTAssertEqual(Settings.countdownStyle, .digits)
        XCTAssertTrue(Settings.countdownRing)
        Settings.countdownStyle = .glass
        XCTAssertTrue(Settings.countdownRing)
        Settings.countdownRing = false
        XCTAssertEqual(Settings.countdownStyle, .glass)
        defaults.set("ring", forKey: "appearance.countdownStyle")
        XCTAssertFalse(Settings.countdownRing)
        Settings.countdownStyle = .line
        XCTAssertFalse(Settings.countdownRing)
    }

    func testAppearancePopupOffersAllChoicesAndUpdatesInBothDirections() throws {
        _ = NSApplication.shared
        let dependencies = SettingsWindowDependencies(
            loginItemState: { .notRegistered },
            refreshLoginItem: { $0(.notRegistered) },
            setLoginItemEnabled: { _, _ in XCTFail("Scrollbar must not change login items") },
            systemBatteryIconHidden: { false },
            helperAvailable: { true },
            refreshSystemBatteryIcon: { $0(false) },
            setSystemBatteryIconHidden: { _, _ in XCTFail("Scrollbar must not change the system battery icon") },
            systemBatteryIconDidChange: Notification.Name(UUID().uuidString),
            currentVersion: { "5.0.2" },
            checkForUpdates: { _ in XCTFail("Scrollbar must not check updates") },
            openUpdateURL: { _ in XCTFail("Scrollbar must not open a browser"); return false },
            increaseContrast: { false },
            announceAccessibility: { _ in }
        )
        let sections = SettingsWindowController.defaultSections(dependencies: dependencies)
        let section = try XCTUnwrap(sections
            .first { $0.identifier == "general" })
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let appearance = try XCTUnwrap(descendants(section.view).first {
            $0.identifier?.rawValue == "settings.general.appearance"
        })
        let popup = try XCTUnwrap(descendants(appearance).first {
            $0.identifier?.rawValue == "settings.appearance.scrollbar-style"
        } as? NSPopUpButton)
        XCTAssertFalse(descendants(section.view).contains { $0.identifier?.rawValue.contains("countdown") == true })
        let modules = try XCTUnwrap(sections.first { $0.identifier == "modules" })
        let button = try XCTUnwrap(descendants(modules.view).first {
            $0.identifier?.rawValue == "settings.modules.countdown"
        } as? CountdownSettingsButton)
        let panel = try XCTUnwrap(button.panel.contentViewController?.view)
        let countdown = try XCTUnwrap(descendants(panel).first {
            $0.identifier?.rawValue == "settings.appearance.countdown-style"
        } as? NSPopUpButton)
        let ring = try XCTUnwrap(descendants(panel).first {
            $0.identifier?.rawValue == "settings.appearance.countdown-ring"
        } as? NSSwitch)
        panel.layoutSubtreeIfNeeded()
        for control in [countdown as NSView, ring] {
            let frame = control.convert(control.bounds, to: panel)
            XCTAssertTrue(panel.bounds.contains(frame))
            XCTAssertGreaterThan(frame.width, 20)
        }
        XCTAssertEqual(ring.state, .off)
        ring.state = .on
        XCTAssertTrue(ring.sendAction(ring.action, to: ring.target))
        XCTAssertTrue(Settings.countdownRing)
        XCTAssertEqual(countdown.itemTitles, ["Glass", "Line", "Digits Only"])
        XCTAssertEqual(countdown.titleOfSelectedItem, "Line")
        for style in Settings.CountdownStyle.allCases {
            countdown.selectItem(withTitle: style.title)
            XCTAssertTrue(countdown.sendAction(countdown.action, to: countdown.target))
            XCTAssertEqual(Settings.countdownStyle, style)
            XCTAssertEqual(defaults.string(forKey: "appearance.countdownStyle"), style.rawValue)
        }
        XCTAssertEqual(ring.state, .on)
        Settings.countdownRing = false
        XCTAssertEqual(ring.state, .off)
        Settings.countdownStyle = .glass
        XCTAssertEqual(countdown.titleOfSelectedItem, "Glass")
        XCTAssertEqual(popup.itemTitles, ["Hidden", "Simple", "Flow"])
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, "flow")
        XCTAssertEqual(popup.accessibilityLabel(), "Scrollbar")
        for style in Settings.ScrollbarStyle.allCases {
            popup.selectItem(withTitle: style.title)
            XCTAssertTrue(popup.sendAction(popup.action, to: popup.target))
            XCTAssertEqual(Settings.scrollbarStyle, style)
        }
        Settings.scrollbarStyle = .simple
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, "simple")
        XCTAssertFalse(Settings.liquidGlassEnabled)
        XCTAssertEqual(Settings.colorScheme, .system)
    }
}
