import Darwin
import Foundation
import IOKit.pwr_mgt

enum CoffeeClock {
    /// Elapsed seconds include sleep and are independent of calendar adjustments.
    static var now: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    }
}

enum CoffeeDuration: Equatable {
    case minutes30, hour, twoHours, indefinite
    case battery(TimeInterval)

    static let menuChoices: [Self] = [.minutes30, .hour, .twoHours, .indefinite]

    var seconds: TimeInterval? {
        switch self {
        case .battery(let seconds): return seconds
        case .minutes30: return 1_800
        case .hour: return 3_600
        case .twoHours: return 7_200
        case .indefinite: return nil
        }
    }
}

enum CoffeeAvailability {
    case ready, battery, unknown, locked
}

struct CoffeeState: Equatable {
    let availability: CoffeeAvailability
    let manual: CoffeeDuration?
    let deadline: TimeInterval?
    let matchedIDs: [String]
    let isActive: Bool
    let failed: Bool

    static let idle = CoffeeState(
        availability: .unknown, manual: nil, deadline: nil, matchedIDs: [], isActive: false, failed: false
    )
}

struct CoffeeIO {
    var create: (String, String, inout IOPMAssertionID) -> IOReturn = { type, name, id in
        IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), name as CFString, &id)
    }
    var declareActivity: (inout IOPMAssertionID) -> IOReturn = { id in
        IOPMAssertionDeclareUserActivity("Wattson Coffee: keep session active" as CFString, kIOPMUserActiveLocal, &id)
    }
    var release: (IOPMAssertionID) -> Void = { _ = IOPMAssertionRelease($0) }
}

/// The two sources share one assertion set, even when they overlap or exchange ownership.
final class CoffeeEngine {
    enum Event {
        case refresh, heartbeat, start(CoffeeDuration), extendBattery, stopManual
    }

    private(set) var state = CoffeeState.idle
    private let io: CoffeeIO
    private var display: IOPMAssertionID = 0
    private var system: IOPMAssertionID = 0
    private var activity: IOPMAssertionID = 0
    private var napActivity: NSObjectProtocol?

    init(io: CoffeeIO = CoffeeIO()) {
        self.io = io
    }

    deinit { release() }

    func update(_ event: Event, availability: CoffeeAvailability, matchedIDs: [String],
                now: TimeInterval, alwaysOnPower: Bool = false) {
        let continuing = availability == state.availability && (state.deadline.map { $0 > now } ?? true)
        var manual = continuing ? state.manual : nil
        var deadline = continuing ? state.deadline : nil
        var heartbeat = false
        switch event {
        case .start(let duration):
            if availability == .ready {
                manual = duration
                deadline = duration.seconds.map { now + $0 }
            }
        case .extendBattery:
            if availability == .battery {
                let increment: TimeInterval = 1_800
                manual = .battery((manual?.seconds ?? 0) + increment)
                deadline = (deadline ?? now) + increment
            }
        case .stopManual:
            manual = nil
            deadline = nil
        case .heartbeat:
            heartbeat = true
        case .refresh:
            break
        }
        let requested = manual != nil || (availability == .ready && (alwaysOnPower || !matchedIDs.isEmpty))
        let active = requested && hold(heartbeat: heartbeat)
        if !active { release() }
        state = CoffeeState(
            availability: availability, manual: manual, deadline: deadline, matchedIDs: matchedIDs,
            isActive: active, failed: requested && !active
        )
    }

    private func hold(heartbeat: Bool) -> Bool {
        if !state.isActive {
            guard io.create(kIOPMAssertionTypePreventUserIdleDisplaySleep, "Wattson Coffee: keep display awake", &display) == kIOReturnSuccess,
                  io.create(kIOPMAssertionTypePreventUserIdleSystemSleep, "Wattson Coffee: keep system awake", &system) == kIOReturnSuccess
            else { return false }
        } else if !heartbeat {
            return true
        }

        // IOKit can replace a previously returned activity ID when extending it.
        var renewed = activity
        guard io.declareActivity(&renewed) == kIOReturnSuccess else { return false }
        activity = renewed
        if napActivity == nil {
            napActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Refresh Wattson Coffee while the popover is closed"
            )
        }
        return true
    }

    private func release() {
        if display != 0 { io.release(display); display = 0 }
        if system != 0 { io.release(system); system = 0 }
        if activity != 0 { io.release(activity); activity = 0 }
        if let napActivity {
            ProcessInfo.processInfo.endActivity(napActivity)
            self.napActivity = nil
        }
    }
}
