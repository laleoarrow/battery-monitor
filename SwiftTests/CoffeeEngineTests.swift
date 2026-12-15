import AppKit
import IOKit.pwr_mgt
import XCTest
@testable import Wattson

final class CoffeeEngineTests: XCTestCase {
    private let now: TimeInterval = 12_345.125
    private let codex = ["com.openai.codex"]

    func testBatteryExtensionsAreExplicitAndNeverEnableAutomaticMode() {
        for end in [CoffeeAvailability.locked, .unknown, .ready, .battery] {
            let probe = Probe()
            let engine = CoffeeEngine(io: probe.io)
            engine.update(.refresh, availability: .battery, matchedIDs: codex, now: now, alwaysOnPower: true)
            XCTAssertFalse(engine.state.isActive)
            engine.update(.extendBattery, availability: .battery, matchedIDs: [], now: now)
            XCTAssertEqual(engine.state.deadline, now + 1800)
            engine.update(.extendBattery, availability: .battery, matchedIDs: [], now: now + 100)
            XCTAssertEqual(engine.state.deadline, now + 3600)
            XCTAssertEqual(engine.state.manual?.seconds, 3600)
            engine.update(.heartbeat, availability: .battery, matchedIDs: [], now: now + 2000)
            XCTAssertTrue(engine.state.isActive)
            engine.update(.refresh, availability: end, matchedIDs: [], now: now + (end == .battery ? 3600 : 2100))
            XCTAssertFalse(engine.state.isActive)
            XCTAssertNil(engine.state.deadline)
            engine.update(.extendBattery, availability: .battery, matchedIDs: [], now: now + 3700)
            engine.update(.stopManual, availability: .battery, matchedIDs: codex, now: now + 3710)
            XCTAssertFalse(engine.state.isActive)
            XCTAssertNil(engine.state.manual)
        }
    }

    func testDeadlineUsesContinuousSecondsIndependentOfCalendarTime() throws {
        let lower = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        let start = CoffeeClock.now
        let upper = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        XCTAssertTrue((lower...upper).contains(start))

        let engine = CoffeeEngine(io: Probe().io)
        engine.update(.start(.minutes30), availability: .ready, matchedIDs: [], now: start)
        let deadline = try XCTUnwrap(engine.state.deadline)
        XCTAssertEqual(deadline - start, 1_800, accuracy: 0.000_001)
        engine.update(.refresh, availability: .ready, matchedIDs: [], now: deadline - 0.1)
        XCTAssertTrue(engine.state.isActive)
        engine.update(.refresh, availability: .ready, matchedIDs: [], now: deadline)
        XCTAssertFalse(engine.state.isActive)
    }

    func testApplicationExtensionIgnoresCaseButExcludesBackgroundProcesses() {
        for suffix in ["app", "APP", "App"] {
            let url = URL(fileURLWithPath: "/Applications/Example.\(suffix)")
            XCTAssertTrue(CoffeeController.isApplication(url, policy: .regular))
            XCTAssertTrue(CoffeeController.isApplication(url, policy: .accessory))
            XCTAssertFalse(CoffeeController.isApplication(url, policy: .prohibited))
        }
        XCTAssertFalse(CoffeeController.isApplication(nil, policy: .regular))
        XCTAssertFalse(CoffeeController.isApplication(URL(fileURLWithPath: "/tmp/Example.xpc"), policy: .regular))
    }

    func testMatchingUsesExactBundleIDsAndConfiguredOrderAcrossInstances() {
        let ids = ["com.openai.codex", "com.apple.Safari", "org.example.app", "org.example.editor"]
        let running = ["org.example.editor", "com.openai.codex.helper", "org.example.app", "com.apple.safari",
                       "org.example.app", "com.openai.codex-preview"]
        XCTAssertEqual(CoffeeController.matchingIDs(ids, running: running), Array(ids.dropFirst()))
        XCTAssertEqual(CoffeeController.matchingIDs([], running: running), [])
    }

    func testReselectionAndExactExpiryLeaveAutoAssertionsIntact() {
        let probe = Probe()
        let engine = CoffeeEngine(io: probe.io)
        engine.update(.start(.minutes30), availability: .ready, matchedIDs: [], now: now)
        XCTAssertEqual(engine.state.deadline, now + 1_800)
        engine.update(.start(.hour), availability: .ready, matchedIDs: codex, now: now + 10)
        XCTAssertEqual(engine.state.deadline, now + 3_610)
        engine.update(.start(.twoHours), availability: .ready, matchedIDs: codex, now: now + 20)
        XCTAssertEqual(engine.state.deadline, now + 7_220)
        engine.update(.refresh, availability: .ready, matchedIDs: codex, now: now + 7_219)
        XCTAssertEqual(engine.state.manual, .twoHours)
        engine.update(.refresh, availability: .ready, matchedIDs: codex, now: now + 7_220)
        XCTAssertTrue(engine.state.isActive)
        XCTAssertNil(engine.state.manual)
        XCTAssertNil(engine.state.deadline)
        XCTAssertEqual(probe.created, [kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypePreventUserIdleSystemSleep])
        XCTAssertEqual(probe.activityInputs, [0])
        XCTAssertTrue(probe.released.isEmpty)
        engine.update(.refresh, availability: .ready, matchedIDs: [], now: now + 7_221)
        XCTAssertFalse(engine.state.isActive)
        XCTAssertEqual(probe.released, [1, 2, 3])
    }

    func testExternalPowerModeResumesWithoutAnAppOrManualTimer() {
        for condition in [CoffeeAvailability.battery, .unknown, .locked] {
            let probe = Probe()
            let engine = CoffeeEngine(io: probe.io)
            engine.update(.start(.hour), availability: .ready, matchedIDs: codex, now: now)
            engine.update(.stopManual, availability: .ready, matchedIDs: [], now: now, alwaysOnPower: true)
            XCTAssertTrue(engine.state.isActive)
            XCTAssertTrue(probe.released.isEmpty)
            engine.update(.refresh, availability: condition, matchedIDs: [], now: now, alwaysOnPower: true)
            XCTAssertFalse(engine.state.isActive)
            XCTAssertEqual(probe.released, [1, 2, 3])
            engine.update(.refresh, availability: .ready, matchedIDs: [], now: now, alwaysOnPower: true)
            XCTAssertTrue(engine.state.isActive)
            XCTAssertNil(engine.state.manual)
            XCTAssertNil(engine.state.deadline)
            XCTAssertTrue(engine.state.matchedIDs.isEmpty)
            engine.update(.refresh, availability: .ready, matchedIDs: [], now: now)
            XCTAssertFalse(engine.state.isActive)
        }
    }

    func testLastAppExitAndManualStopOnlyReleaseAfterBothSourcesEnd() {
        let probe = Probe()
        let engine = CoffeeEngine(io: probe.io)
        engine.update(.refresh, availability: .ready, matchedIDs: codex, now: now)
        XCTAssertNil(engine.state.deadline)
        engine.update(.start(.hour), availability: .ready, matchedIDs: codex, now: now)
        engine.update(.stopManual, availability: .ready, matchedIDs: codex, now: now + 1)
        XCTAssertTrue(engine.state.isActive)
        XCTAssertNil(engine.state.manual)
        engine.update(.start(.indefinite), availability: .ready, matchedIDs: codex, now: now + 2)
        engine.update(.refresh, availability: .ready, matchedIDs: [], now: now + 86_400)
        XCTAssertEqual(engine.state.manual, .indefinite)
        XCTAssertNil(engine.state.deadline)
        XCTAssertTrue(engine.state.isActive)
        XCTAssertTrue(probe.released.isEmpty)
        engine.update(.stopManual, availability: .ready, matchedIDs: [], now: now + 86_401)
        XCTAssertFalse(engine.state.isActive)
        XCTAssertEqual(probe.released, [1, 2, 3])
    }

    func testMissedDeadlineDropsManualBeforeRenewingActivity() {
        let probe = Probe()
        let engine = CoffeeEngine(io: probe.io)
        engine.update(.start(.minutes30), availability: .ready, matchedIDs: [], now: now)
        engine.update(.heartbeat, availability: .ready, matchedIDs: [], now: now + 1_801)
        XCTAssertNil(engine.state.manual)
        XCTAssertNil(engine.state.deadline)
        XCTAssertFalse(engine.state.isActive)
        XCTAssertEqual(probe.activityInputs, [0])
        XCTAssertEqual(probe.released, [1, 2, 3])
    }

    func testIneligibleSessionCancelsManualAndOnlyAutoMayResume() {
        for condition in [CoffeeAvailability.battery, .unknown, .locked] {
            let probe = Probe()
            let engine = CoffeeEngine(io: probe.io)
            engine.update(.start(.indefinite), availability: .ready, matchedIDs: codex, now: now)
            engine.update(.refresh, availability: condition, matchedIDs: codex, now: now)
            XCTAssertFalse(engine.state.isActive)
            XCTAssertFalse(engine.state.failed)
            XCTAssertNil(engine.state.manual)
            XCTAssertEqual(probe.released, [1, 2, 3])
            engine.update(.start(.minutes30), availability: condition, matchedIDs: [], now: now)
            engine.update(.refresh, availability: .ready, matchedIDs: [], now: now)
            XCTAssertFalse(engine.state.isActive)
            XCTAssertNil(engine.state.deadline)
            engine.update(.refresh, availability: .ready, matchedIDs: codex, now: now)
            XCTAssertTrue(engine.state.isActive)
            XCTAssertNil(engine.state.manual)
        }
    }

    func testPartialAcquisitionRollsBackAndRetryPreservesDeadline() {
        for failure in 1...3 {
            let probe = Probe()
            probe.failure = failure
            let engine = CoffeeEngine(io: probe.io)
            engine.update(.start(.hour), availability: .ready, matchedIDs: [], now: now)
            XCTAssertTrue(engine.state.failed)
            XCTAssertFalse(engine.state.isActive)
            XCTAssertEqual(probe.released, (1..<failure).map { UInt32($0) })
            probe.failure = nil
            engine.update(.heartbeat, availability: .ready, matchedIDs: [], now: now + 10)
            XCTAssertTrue(engine.state.isActive)
            XCTAssertFalse(engine.state.failed)
            XCTAssertEqual(engine.state.deadline, now + 3_600)
        }
    }

    func testHeartbeatTracksReplacementIDAndReleasesLastGoodIDOnError() {
        let probe = Probe()
        let engine = CoffeeEngine(io: probe.io)
        engine.update(.refresh, availability: .ready, matchedIDs: codex, now: now)
        engine.update(.heartbeat, availability: .ready, matchedIDs: codex, now: now + 10)
        probe.failure = 5
        engine.update(.heartbeat, availability: .ready, matchedIDs: codex, now: now + 20)
        XCTAssertEqual(probe.activityInputs, [0, 3, 4])
        XCTAssertEqual(probe.released, [1, 2, 4])
        XCTAssertTrue(engine.state.failed)
        XCTAssertFalse(engine.state.isActive)
        engine.update(.refresh, availability: .ready, matchedIDs: [], now: now + 21)
        XCTAssertFalse(engine.state.failed)
        XCTAssertEqual(probe.released, [1, 2, 4])
    }

    private final class Probe {
        var failure: Int?
        var created: [String] = []
        var activityInputs: [IOPMAssertionID] = []
        var released: [IOPMAssertionID] = []
        var io: CoffeeIO {
            CoffeeIO(
                create: { type, _, id in
                    self.created.append(type)
                    return self.issue(&id)
                },
                declareActivity: { id in
                    self.activityInputs.append(id)
                    return self.issue(&id)
                },
                release: { self.released.append($0) }
            )
        }

        private func issue(_ id: inout IOPMAssertionID) -> IOReturn {
            let index = created.count + activityInputs.count
            if index == failure { return kIOReturnError }
            id = IOPMAssertionID(index)
            return kIOReturnSuccess
        }
    }
}
