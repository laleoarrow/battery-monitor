import CoreGraphics
import Foundation
import IOKit.pwr_mgt

enum DisplaySleep {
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

    static func estimate(minutes: Int, idle: TimeInterval, prevented: Bool) -> String {
        if minutes == 0 { return "Never" }
        if prevented { return "Paused" }
        guard idle.isFinite, idle >= 0 else { return "—" }
        let remaining = Double(minutes) * 60 - idle
        guard remaining > 0 else { return "Pending" }
        let seconds = Int(ceil(remaining))
        return String(format: "≈ %02ld:%02ld", seconds / 60, seconds % 60)
    }

    static func current(minutes: Int) -> String {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
              let flags = status?.takeRetainedValue() as? [String: NSNumber] else { return "—" }
        // kCGAnyInputEventType is a C macro unavailable in Swift.
        guard let anyInput = CGEventType(rawValue: .max) else { return "—" }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return estimate(minutes: minutes, idle: idle,
                        prevented: flags["PreventUserIdleDisplaySleep"]?.boolValue == true)
    }
}
