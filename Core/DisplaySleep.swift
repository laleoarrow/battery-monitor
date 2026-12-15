import CoreGraphics
import Foundation
import IOKit.pwr_mgt

struct DisplaySleep: Equatable, Sendable {
    let text: String
    let fraction: Double
    var remaining: TimeInterval = 0

    static let unavailable = DisplaySleep(text: "—", fraction: 0)

    static func estimate(minutes: Int, idle: TimeInterval, prevented: Bool) -> Self {
        if minutes == 0 { return Self(text: "Never", fraction: 0) }
        if prevented { return Self(text: "Paused", fraction: 0) }
        guard idle.isFinite, idle >= 0 else { return .unavailable }
        let duration = Double(minutes) * 60
        let remaining = duration - idle
        guard remaining > 0 else { return Self(text: "Pending", fraction: 0) }
        let seconds = Int(ceil(remaining))
        return Self(text: String(format: "≈ %02ld:%02ld", seconds / 60, seconds % 60),
                    fraction: remaining / duration, remaining: remaining)
    }

    static func timeoutMinutes() -> Int? {
        let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        if connection != 0 {
            defer { IOServiceClose(connection) }
            var minutes: UInt = 0
            if IOPMGetAggressiveness(connection, UInt(kPMMinutesToDim), &minutes) == kIOReturnSuccess,
               minutes <= Int32.max { return Int(minutes) }
        }
#if WATTSON_APP_STORE
        return nil
#else
        // Some sandbox configurations deny the power management connection.
        return EnergyModeController.liveOutput().flatMap(Self.minutes(from:))
#endif
    }

    static func minutes(from output: String) -> Int? {
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0.isWhitespace })
            if fields.first == "displaysleep", fields.count >= 2,
               let minutes = Int32(fields[1]), minutes >= 0 {
                return Int(minutes)
            }
        }
        return nil
    }

    static func current(minutes: Int) -> Self {
        if minutes == 0 { return Self(text: "Never", fraction: 0) }
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
              let flags = status?.takeRetainedValue() as? [String: NSNumber] else { return .unavailable }
        // kCGAnyInputEventType is a C macro unavailable in Swift.
        guard let anyInput = CGEventType(rawValue: .max) else { return .unavailable }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return estimate(minutes: minutes, idle: idle,
                        prevented: flags["PreventUserIdleDisplaySleep"]?.boolValue == true)
    }
}
