import AppKit
import XCTest
@testable import Wattson

final class CoffeeViewTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        defaults = UserDefaults(suiteName: testDefaultsSuite("CoffeeView"))!
        Settings.configureForTest(defaults: defaults)
    }

    override func tearDown() {
        Settings.resetTestConfiguration()
        defaults = nil
        super.tearDown()
    }

    private func state(_ manual: CoffeeDuration? = nil, seconds: Double? = nil, apps: [String] = [],
                       availability: CoffeeAvailability = .ready, failed: Bool = false) -> CoffeeState {
        CoffeeState(availability: availability, manual: manual, deadline: seconds.map { CoffeeClock.now + $0 },
                    matchedIDs: apps, isActive: !failed && availability == .ready && (manual != nil || !apps.isEmpty),
                    failed: failed)
    }

    func testReadoutAndMenuDistinguishRequestedAndActualState() {
        let row = CoffeeView()
        row.setPresentationActive(true)
        let ids = ["com.openai.codex"]
        row.present(state())
        XCTAssertEqual(row.descriptionForTest, "30 min")
        XCTAssertEqual(row.durationMenu().items.map(\.title), ["30 Minutes", "1 Hour", "2 Hours", "Until Stopped"])
        row.present(state(.twoHours, seconds: 3615, apps: ids))
        XCTAssertEqual(row.descriptionForTest, "1:00:15")
        XCTAssertEqual(row.durationMenu().items[2].state, .on)
        XCTAssertEqual(row.durationMenu().items.last?.title, "Stop Manual Session")
        row.present(state(.indefinite))
        XCTAssertEqual(row.descriptionForTest, "Until Stopped")
        row.present(state(apps: ids))
        XCTAssertEqual(row.descriptionForTest, "Automatic")
        XCTAssertEqual(row.displayedIDForTest, ids[0])
        XCTAssertFalse(row.hasScheduledWorkForTest)
        row.present(state(.hour, seconds: 300, failed: true), pour: true)
        XCTAssertEqual(row.descriptionForTest, "Failed · Retrying")
        XCTAssertFalse(row.isPouringForTest)
        for (condition, label) in [(CoffeeAvailability.battery, "—"), (.unknown, "Power unknown"),
                                   (.locked, "Locked")] {
            row.present(state(availability: condition))
            XCTAssertEqual(row.descriptionForTest, label)
            XCTAssertEqual(row.subviews.compactMap { ($0 as? NSButton)?.isEnabled }, [condition == .battery, false, true])
        }
    }

    func testReducingMotionOnExternalPowerDoesNotCreateCountdownLayers() throws {
        let row = CoffeeView()
        row.setPresentationActive(true)
        row.setAnimationsEnabled(true)
        row.present(state())
        row.update(snapshot: .init(percent: 44, plugged: true, adapterW: 30, batteryW: -9.7, systemW: 39.7))
        let track = try XCTUnwrap(row.layer?.sublayers?.first { $0.frame == CoffeePour.trough })
        let layers = track.sublayers
        row.setAnimationsEnabled(false)
        XCTAssertEqual(track.sublayers, layers)
    }

    func testPluggedInMoonYieldsToHoverAndManualSessions() throws {
        let row = CoffeeView()
        let hover = try XCTUnwrap(row.subviews.compactMap { $0 as? FooterHoverFeedbackView }.first)
        let rotor = row.rotorForTest
        let moon = try XCTUnwrap(rotor.sublayers?.first)
        row.setPresentationActive(true)
        row.setAnimationsEnabled(true)
        row.present(state())
        XCTAssertNotNil(moon.contents)
        XCTAssertEqual(row.rotorForTest.transform.m33, -1)
        hover.onRegionChange?(0)
        XCTAssertEqual(row.rotorForTest.transform.m33, 1)
        XCTAssertNotNil(rotor.animation(forKey: "flip"))
        hover.onRegionChange?(nil)
        XCTAssertEqual(row.rotorForTest.transform.m33, -1)
        for session in [state(.hour, seconds: 1664), state(.indefinite)] {
            row.present(session)
            hover.onRegionChange?(nil)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            row.present(state())
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
        }
        row.setPresentationActive(false)
    }

    func testMoonDoesNotRunHiddenWaterAnimation() {
        let row = CoffeeView()
        row.setPresentationActive(true)
        row.setAnimationsEnabled(true)
        for ids in [[], ["com.openai.codex"]] {
            row.present(state(apps: ids))
            XCTAssertFalse(row.hasScheduledWorkForTest)
            row.present(state(.hour, seconds: 900, apps: ids))
            XCTAssertTrue(row.hasScheduledWorkForTest)
            row.present(state(apps: ids))
            XCTAssertFalse(row.hasScheduledWorkForTest)
        }
        row.setPresentationActive(false)
    }

    func testAutomaticShowsReadyMoonUntilManualSessionStarts() throws {
        let row = CoffeeView()
        let hover = try XCTUnwrap(row.subviews.compactMap { $0 as? FooterHoverFeedbackView }.first)
        let moon = try XCTUnwrap(row.rotorForTest.sublayers?.first)
        let labels = row.subviews.compactMap { $0 as? NSTextField }
        row.setPresentationActive(true)
        for ids in [[], ["com.openai.codex"]] {
            let automatic = CoffeeState(availability: .ready, manual: nil, deadline: nil,
                                        matchedIDs: ids, isActive: true, failed: false)
            row.present(automatic)
            XCTAssertTrue(labels.contains { $0.stringValue == "Ready" })
            XCTAssertEqual(row.descriptionForTest, "Automatic")
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            XCTAssertNotNil(moon.contents)
            hover.onRegionChange?(0)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            row.present(state(.hour, seconds: 1664, apps: ids))
            hover.onRegionChange?(nil)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            XCTAssertTrue(labels.contains { $0.stringValue == "Awake" })
            row.present(automatic)
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            XCTAssertTrue(labels.contains { $0.stringValue == "Ready" })
        }
        row.setPresentationActive(false)
    }

    func testMoonFlipsOnCupHoverAndYieldsToManualPour() throws {
        let row = CoffeeView()
        let hover = try XCTUnwrap(row.subviews.compactMap { $0 as? FooterHoverFeedbackView }.first)
        let rotor = row.rotorForTest
        let moon = try XCTUnwrap(rotor.sublayers?.first)
        let cup = try XCTUnwrap(rotor.sublayers?.last)
        let button = try XCTUnwrap(row.subviews.compactMap { $0 as? NSButton }.first)
        let hitArea = button.frame
        row.setPresentationActive(true)
        for style in Settings.CountdownStyle.allCases {
            Settings.countdownStyle = style
            row.setAnimationsEnabled(true)
            row.present(state(availability: .battery))
            row.applyDisplayEstimate(.estimate(minutes: 2, idle: 30, prevented: false))
            XCTAssertNotNil(moon.contents)
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            XCTAssertEqual(moon.opacity, 1)
            XCTAssertEqual(cup.opacity, 1)
            XCTAssertFalse(moon.isDoubleSided)
            XCTAssertFalse(cup.isDoubleSided)
            hover.onRegionChange?(0)
            let turn = try XCTUnwrap(rotor.animation(forKey: "flip") as? CABasicAnimation)
            XCTAssertEqual(turn.duration, 0.72, accuracy: 0.001)
            XCTAssertEqual(turn.fillMode, .backwards)
            XCTAssertGreaterThan(turn.beginTime, 0)
            XCTAssertNil(moon.animation(forKey: "outgoing"))
            XCTAssertEqual(rotor.superlayer?.sublayerTransform.m34, -1.0 / 160)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            XCTAssertTrue(button.isEnabled)
            XCTAssertEqual(button.frame, hitArea)
            hover.onRegionChange?(2)
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            hover.onRegionChange?(0)
            row.present(CoffeeState(availability: .battery, manual: .battery(1800),
                                    deadline: CoffeeClock.now + 1800, matchedIDs: [],
                                    isActive: true, failed: false), pour: true)
            XCTAssertNil(rotor.animation(forKey: "flip"))
            XCTAssertNil(moon.animation(forKey: "outgoing"))
            XCTAssertTrue(row.isPouringForTest)
            hover.onRegionChange?(nil)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            row.present(state(availability: .battery))
            row.setAnimationsEnabled(false)
            hover.onRegionChange?(0)
            XCTAssertEqual(row.rotorForTest.transform.m33, 1)
            XCTAssertNil(rotor.animation(forKey: "flip"))
            hover.onRegionChange?(nil)
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            row.present(state())
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
        }
        row.setPresentationActive(false)
        XCTAssertNil(rotor.animation(forKey: "flip"))
    }

    func testBatteryExtensionReplacesCountdownUntilStopped() {
        let row = CoffeeView()
        row.setPresentationActive(true)
        row.present(state(availability: .battery))
        row.applyDisplayEstimate(.estimate(minutes: 2, idle: 30, prevented: false))
        let buttons = row.subviews.compactMap { $0 as? NSButton }
        XCTAssertTrue(buttons[0].isEnabled)
        XCTAssertFalse(buttons[1].isEnabled)
        row.present(CoffeeState(availability: .battery, manual: .battery(3600), deadline: CoffeeClock.now + 3500,
                                matchedIDs: [], isActive: true, failed: false))
        row.applyDisplayEstimate(.estimate(minutes: 2, idle: 31, prevented: false))
        XCTAssertEqual(row.descriptionForTest, "58:20")
        XCTAssertTrue(buttons[0].isEnabled)
        XCTAssertTrue(buttons[1].isEnabled)
        XCTAssertEqual(buttons[1].toolTip, "Stop Keep Awake")
        row.present(state(availability: .battery))
        row.applyDisplayEstimate(.estimate(minutes: 2, idle: 0, prevented: false))
        XCTAssertEqual(row.descriptionForTest, "≈ 02:00")
    }

    func testDisplaySleepEstimate() {
        XCTAssertEqual(DisplaySleep.minutes(from: " disksleep 10\n displaysleep 2 (sleep prevented by App)"), 2)
        XCTAssertNil(DisplaySleep.minutes(from: "sleep 1"))
        XCTAssertNil(DisplaySleep.minutes(from: "displaysleep -1"))
        XCTAssertEqual(DisplaySleep.estimate(minutes: 2, idle: 31.3, prevented: false).text, "≈ 01:29")
        XCTAssertEqual(DisplaySleep.estimate(minutes: 2, idle: 0, prevented: false).text, "≈ 02:00")
        XCTAssertEqual(DisplaySleep.estimate(minutes: 2, idle: 121, prevented: false).text, "Pending")
        XCTAssertEqual(DisplaySleep.estimate(minutes: 2, idle: 10, prevented: true).text, "Paused")
        XCTAssertEqual(DisplaySleep.estimate(minutes: 0, idle: 10, prevented: false).text, "Never")
    }

    func testCountdownProgressAndMotionPolicy() throws {
        let row = CoffeeView()
        row.setPresentationActive(true)
        row.setAnimationsEnabled(true)
        row.present(state(availability: .battery))
        let track = try XCTUnwrap(row.layer?.sublayers?.first { $0.frame == CoffeePour.trough })
        let well = try XCTUnwrap(row.layer?.sublayers?.first { $0.frame == CGRect(x: 0, y: 13, width: 28, height: 28) })
        let cup = try XCTUnwrap(row.subviews.compactMap { $0 as? NSButton }.first)
        let hitArea = cup.frame
        for showRing in [false, true] {
            Settings.countdownRing = showRing
            for style in Settings.CountdownStyle.allCases {
                Settings.countdownStyle = style
                row.refreshAppearance()
                row.setAnimationsEnabled(true)
                row.applyDisplayEstimate(.estimate(minutes: 2, idle: 60, prevented: false))
                XCTAssertEqual(row.descriptionForTest, "≈ 01:00")
                XCTAssertEqual(cup.frame, hitArea)
                let fill = try XCTUnwrap(track.sublayers?.compactMap { $0 as? CAGradientLayer }.last)
                let ring = try XCTUnwrap(well.sublayers?.last as? CAShapeLayer)
                XCTAssertEqual(ring.isHidden, !showRing)
                XCTAssertEqual(fill.isHidden, style == .digits)
                let length = style == .glass ? track.bounds.width : track.bounds.width - 24
                if showRing { XCTAssertEqual(ring.strokeEnd, 0.5) }
                if style != .digits { XCTAssertEqual(fill.bounds.width, length / 2) }
                let progress = [ring, fill].filter { !$0.isHidden }
                XCTAssertEqual(progress.count, (showRing ? 1 : 0) + (style == .digits ? 0 : 1))
                row.applyDisplayEstimate(.estimate(minutes: 2, idle: 61, prevented: false))
                XCTAssertTrue(progress.allSatisfy { $0.animation(forKey: "displaySleep")?.duration == 1 })
                row.setAnimationsEnabled(false)
                XCTAssertTrue(progress.allSatisfy { $0.animation(forKey: "displaySleep") == nil })
                row.applyDisplayEstimate(.estimate(minutes: 2, idle: 62, prevented: false))
                XCTAssertTrue(progress.allSatisfy { $0.animation(forKey: "displaySleep") == nil })
                row.setAnimationsEnabled(true)
                row.applyDisplayEstimate(.estimate(minutes: 2, idle: 0, prevented: false))
                XCTAssertTrue(progress.allSatisfy { $0.animation(forKey: "displaySleep")?.duration == 0.36 })
                if showRing { XCTAssertEqual(ring.strokeEnd, 1) }
                if style != .digits { XCTAssertEqual(fill.bounds.width, length) }
                row.setPresentationActive(false)
                XCTAssertTrue(progress.allSatisfy { $0.animation(forKey: "displaySleep") == nil })
                XCTAssertTrue(progress.allSatisfy { $0.isHidden })
                row.setPresentationActive(true)
            }
        }
        row.present(state())
        XCTAssertTrue(cup.isEnabled)
        XCTAssertEqual(cup.frame, hitArea)
    }

    func testDisplaySleepRowAcrossPowerStates() throws {
        let row = CoffeeView()
        row.setPresentationActive(true)
        let labels = row.subviews.compactMap { $0 as? NSTextField }
        for snapshot in [
            PowerSnapshot(percent: 72, batteryW: -15),
            PowerSnapshot(percent: 13, batteryW: -32.6),
            PowerSnapshot(percent: 45, batteryW: -8, lowPowerMode: true),
            PowerSnapshot(percent: 60, plugged: true, batteryW: 12),
            PowerSnapshot(percent: 100, plugged: true),
            PowerSnapshot(percent: 60, plugged: true, batteryW: -5)
        ] {
            row.present(state(availability: snapshot.plugged ? .ready : .battery))
            row.update(snapshot: snapshot)
            let title = try XCTUnwrap(labels.first { $0.stringValue == (snapshot.plugged ? "Keep Awake" : "Display off in") })
            XCTAssertLessThanOrEqual(title.intrinsicContentSize.width, title.frame.width)
            let moon = try XCTUnwrap(row.rotorForTest.sublayers?.first)
            XCTAssertEqual(row.rotorForTest.transform.m33, -1)
            XCTAssertNotNil(moon.contents)
            if snapshot.plugged { XCTAssertEqual(row.descriptionForTest, "30 min") }
        }
        row.setPresentationActive(false)
    }

    func testAutomaticTintTracksPowerAndClearsWithoutMaskingManualProgress() throws {
        let row = CoffeeView()
        row.setPresentationActive(true)
        let ids = ["com.openai.codex"]
        let track = try XCTUnwrap(row.layer?.sublayers?.first { $0.frame == CoffeePour.trough } as? CAGradientLayer)
        let level = try XCTUnwrap(track.sublayers?.first?.mask as? CAShapeLayer)
        for appearance in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastDarkAqua] {
            row.appearance = NSAppearance(named: appearance)
            row.present(state(apps: ids))
            let label = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }
                .first { $0.stringValue == "Automatic" })
            for charging in [true, false] {
                row.update(snapshot: .init(plugged: true, batteryW: charging ? 10 : 0))
                let colors = try XCTUnwrap(track.colors as? [CGColor])
                let start = try XCTUnwrap(colors.first)
                let end = try XCTUnwrap(colors.last)
                XCTAssertGreaterThan(end.alpha, start.alpha)
                let text = try XCTUnwrap(label.textColor?.usingColorSpace(.sRGB))
                XCTAssertEqual(text.greenComponent > text.blueComponent, charging)
                XCTAssertEqual(level.path?.boundingBoxOfPath.width, 0)
                XCTAssertFalse(row.hasScheduledWorkForTest)
            }
            row.present(state(.hour, seconds: 1800, apps: ids))
            XCTAssertNil(track.colors)
            XCTAssertEqual(try XCTUnwrap(level.path).boundingBoxOfPath.width, track.bounds.width / 2, accuracy: 0.1)
            row.present(state(apps: ids))
            XCTAssertNotNil(track.colors)
            row.present(state(apps: ids, failed: true))
            XCTAssertNil(track.colors)
            row.present(state())
            XCTAssertNil(track.colors)
        }
    }

    func testMenusOperateOnStableIdentitiesAndRetainAnEmptyList() throws {
        let row = CoffeeView()
        let menu = row.applicationMenu()
        XCTAssertEqual(menu.items[0].state, .off)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(Settings.coffeeAutomaticMode, .apps)
        row.applicationMenu().performActionForItem(at: 1)
        XCTAssertEqual(Settings.coffeeAutomaticMode, .externalPower)
        XCTAssertEqual(row.applicationMenu().items[0].state, .off)
        XCTAssertEqual(row.applicationMenu().items[1].state, .on)
        row.applicationMenu().performActionForItem(at: 1)
        XCTAssertEqual(Settings.coffeeAutomaticMode, .off)
        let removal = try XCTUnwrap(menu.items[3].submenu)
        Settings.coffeeBundleIDs = ["com.apple.Safari", "com.openai.codex"]
        removal.performActionForItem(at: 0)
        XCTAssertEqual(Settings.coffeeBundleIDs, ["com.apple.Safari"])
        try XCTUnwrap(row.applicationMenu().items[3].submenu).performActionForItem(at: 0)
        XCTAssertTrue(Settings.coffeeBundleIDs.isEmpty)
        XCTAssertEqual(row.applicationMenu().items.last?.title, "Add App…")
    }

    func testHidingAndReducedMotionCancelBothTimelines() {
        let content = PopoverContentViewController()
        _ = content.view
        let row = content.coffeeView
        let both = state(.minutes30, seconds: 1200, apps: ["com.openai.codex", "com.apple.finder", "com.apple.Notes"])
        content.setPresentationActive(true)
        content.setAnimationsEnabled(true)
        row.present(both, pour: true)
        XCTAssertTrue(row.isPouringForTest)
        content.update(snapshot: .init(percent: 72, plugged: true), history: [], peak: 0, degraded: true)
        XCTAssertTrue(row.isPouringForTest)
        Settings.setModule(.coffee, visible: false)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        Settings.setModule(.coffee, visible: true)
        XCTAssertFalse(row.isPouringForTest)
        XCTAssertTrue(row.hasScheduledWorkForTest)
        content.setAnimationsEnabled(false)
        row.present(both, pour: true)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        XCTAssertEqual(row.descriptionForTest, "20:00")
        content.setAnimationsEnabled(true)
        content.setPresentationActive(false)
        row.present(both, pour: true)
        XCTAssertFalse(row.hasScheduledWorkForTest)
    }

    func testFailedPourStopsWaterMotionUntilRetrySucceeds() {
        let row = CoffeeView()
        row.setPresentationActive(true)
        row.setAnimationsEnabled(true)
        row.present(state(.hour, seconds: 3600, failed: true), pour: true)
        XCTAssertFalse(row.hasScheduledWorkForTest)
        row.present(state(.hour, seconds: 3590))
        XCTAssertTrue(row.hasScheduledWorkForTest)
        XCTAssertFalse(row.isPouringForTest)
        XCTAssertEqual(row.descriptionForTest, "59:50")
    }

    func testReversingBeforeFirstFrameCancelsQueuedTurn() throws {
        let rotor = CATransformLayer()
        rotor.turnCoffeeFace(back: true, animated: false)
        for _ in 0..<50 {
            rotor.turnCoffeeFace(back: false, animated: true)
            let turn = try XCTUnwrap(rotor.animation(forKey: "flip") as? CABasicAnimation)
            XCTAssertEqual(turn.duration, 0.72, accuracy: 0.001)
            rotor.turnCoffeeFace(back: true, animated: true)
            XCTAssertNil(rotor.animation(forKey: "flip"))
            XCTAssertEqual(rotor.transform.m33, -1)
        }
    }

    func testCoinKeepsOutgoingFaceWhileEachTurnIsQueued() throws {
        let coin = CoffeeCoin()
        let rotor = try XCTUnwrap(coin.layer.sublayers?.first as? CATransformLayer)
        let codex = "com.openai.codex"
        coin.show(codex, animated: false)
        coin.show(codex, animated: true)
        XCTAssertNil(rotor.animation(forKey: "flip"))
        for id in ["com.apple.Music", "com.apple.Notes", "com.apple.finder", codex] {
            coin.show(id, animated: true)
            let turn = try XCTUnwrap(rotor.animation(forKey: "flip") as? CABasicAnimation)
            XCTAssertGreaterThan(turn.beginTime, 0)
            XCTAssertEqual(turn.fillMode, .backwards)
            let start = try XCTUnwrap(turn.fromValue as? NSNumber)
            let end = try XCTUnwrap(turn.toValue as? NSNumber)
            XCTAssertEqual(end.doubleValue - start.doubleValue, .pi, accuracy: 0.001)
            coin.stop()
        }
        XCTAssertNil(rotor.animation(forKey: "flip"))
        XCTAssertEqual(coin.displayedID, codex)
    }

    func testCupWaterMovesIndependentlyAndSettlesBelowItsStartingLevel() {
        func points(_ t: CGFloat) -> [CGPoint] {
            var points: [CGPoint] = []
            CoffeePour.frame(t).inCup.applyWithBlock { element in
                if element.pointee.type == .moveToPoint { points.append(element.pointee.points[0]) }
                if element.pointee.type == .addCurveToPoint { points.append(element.pointee.points[2]) }
            }
            return points
        }
        let start = points(0)
        let mid = points(0.50)
        let end = points(1)
        XCTAssertEqual(start[0].y, start[1].y)
        XCTAssertEqual(mid[1].y, 8.3, accuracy: 0.01)
        XCTAssertGreaterThan(mid[0].y, mid[1].y + 10)
        XCTAssertGreaterThan(end[0].y, start[0].y + 3)
        XCTAssertEqual(end[0].y, end[1].y, accuracy: 0.001)
        XCTAssertGreaterThan(abs(points(0.91)[0].y - end[0].y), 0.4)
    }

    func testStreamFollowsMovingLipAndEndsInsideTrough() {
        XCTAssertEqual(CoffeePour.frame(0).streamWidth, 0)
        XCTAssertEqual(CoffeePour.frame(1).streamWidth, 0)
        XCTAssertTrue(CATransform3DIsIdentity(CoffeePour.frame(1).transform))
        var width: CGFloat = 0
        for sample in 0...100 {
            let t = CGFloat(sample) / 100
            let frame = CoffeePour.frame(t)
            XCTAssertGreaterThanOrEqual(frame.liquid.boundingBoxOfPath.width, width - 0.001)
            width = frame.liquid.boundingBoxOfPath.width
            guard t >= 0.29 && t <= 0.69 else { continue }
            let lip = CGPoint(x: 9.4, y: -3.6).applying(CATransform3DGetAffineTransform(frame.transform))
            let box = frame.stream.boundingBoxOfPath
            XCTAssertEqual(box.minX, CoffeePour.cupCenter.x + lip.x, accuracy: 0.001)
            XCTAssertEqual(box.minY, CoffeePour.cupCenter.y + lip.y, accuracy: 0.001)
            XCTAssertTrue(CoffeePour.trough.contains(frame.stream.currentPoint))
            XCTAssertGreaterThan(frame.streamWidth, 0)
        }
        XCTAssertEqual(width, CoffeePour.trough.width)
    }

    func testReselectingKeepsExistingLiquidThroughImpactAndFillsOnlyTheRemainder() throws {
        let cases: [(CoffeeDuration, TimeInterval?)] = [(.minutes30, 900), (.hour, 30), (.indefinite, nil)]
        for (manual, seconds) in cases {
            let row = CoffeeView()
            row.setPresentationActive(true)
            row.setAnimationsEnabled(true)
            row.present(state(manual, seconds: seconds))
            let track = try XCTUnwrap(row.layer?.sublayers?.first { $0.frame == CoffeePour.trough })
            let mask = try XCTUnwrap(track.sublayers?.first?.mask as? CAShapeLayer)
            let before = try XCTUnwrap(mask.path)
            row.present(state(.twoHours, seconds: 7200), pour: true)
            let animation = try XCTUnwrap(mask.animation(forKey: "path") as? CAKeyframeAnimation)
            let frames = try XCTUnwrap(animation.values as? [CGPath])
            XCTAssertEqual(frames.first, before)
            XCTAssertEqual(frames[frames.count / 4], before)
            let widths = frames.map { $0.boundingBoxOfPath.width }
            XCTAssertTrue(zip(widths, widths.dropFirst()).allSatisfy { $0 <= $1 })
            XCTAssertEqual(widths.last, track.bounds.width)
            row.setPresentationActive(false)
        }
    }
}
