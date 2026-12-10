import AppKit
import XCTest
@testable import Wattson

final class CoffeeViewportTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        Settings.configureForTest(defaults: UserDefaults(suiteName: testDefaultsSuite("CoffeeViewport"))!)
    }

    override func tearDown() {
        Settings.resetTestConfiguration()
        super.tearDown()
    }

    private func makeContent() -> PopoverContentViewController {
        let content = PopoverContentViewController()
        content.setViewportHeight(220)
        content.setPresentationActive(true)
        content.setAnimationsEnabled(true)
        return content
    }

    func testScrollingPausesWorkOnlyOnceTheWholeRowLeavesTheViewport() {
        let content = makeContent()
        let row = content.coffeeView
        let scroll = content.scrollViewForTest
        let session = CoffeeState(availability: .ready, manual: .minutes30, deadline: CoffeeClock.now + 1200,
                                  matchedIDs: ["com.apple.finder", "com.apple.Notes"], isActive: true, failed: false)
        let edge = row.convert(row.bounds, to: scroll.documentView).minY - scroll.contentView.bounds.height
        func scrollByOverlap(_ points: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: edge + points))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        XCTAssertNil(row.window)
        XCTAssertGreaterThan(edge, 0)
        row.present(session, pour: true)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        scrollByOverlap(40)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        XCTAssertFalse(row.isPouringForTest)
        row.present(session, pour: true)
        scrollByOverlap(10)
        XCTAssertTrue(row.isPouringForTest)
        scrollByOverlap(0)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        scrollByOverlap(20)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        XCTAssertFalse(row.isPouringForTest)
        content.setPresentationActive(false)
        scrollByOverlap(30)
        XCTAssertFalse(row.hasScheduledWorkForTest)
    }

    func testResizeReorderVisibilityAndMotionPolicyStayInSync() {
        let content = makeContent()
        content.heightDidChange = { [weak content] _ in content?.setViewportHeight(220) }
        let row = content.coffeeView
        row.present(CoffeeState(availability: .ready, manual: nil, deadline: nil,
                                matchedIDs: ["com.apple.finder", "com.apple.Notes"], isActive: true, failed: false))
        XCTAssertFalse(row.hasScheduledWorkForTest)
        content.setViewportHeight(content.preferredHeight)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        content.setViewportHeight(220)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        Settings.moduleOrder = [.coffee]
        XCTAssertTrue(row.hasScheduledWorkForTest)
        Settings.setModule(.coffee, visible: false)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        Settings.setModule(.coffee, visible: true)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        content.setAnimationsEnabled(false)
        Settings.moduleOrder = Settings.Module.allCases
        Settings.moduleOrder = [.coffee]
        XCTAssertFalse(row.hasScheduledWorkForTest)
        XCTAssertEqual(row.descriptionForTest, "Automatic")
        content.setAnimationsEnabled(true)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        Settings.moduleOrder = Settings.Module.allCases
        XCTAssertFalse(row.hasScheduledWorkForTest)
    }
}
