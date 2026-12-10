import AppKit
import Darwin

// Swift only allows top-level statements in a file named main.swift.

#if !WATTSON_APP_STORE
#if DEBUG
if CommandLine.arguments.contains(
    "--power-observation-capture"
) {
    let exitCode = PowerObservationCaptureCommand.run(
        arguments: Array(
            CommandLine.arguments.dropFirst()
        )
    )
    exit(exitCode)
}
#endif

if CommandLine.arguments.contains("--helper-v5-observation-probe") {
    switch HelperClient.powerObservation(clientSequence: 0) {
    case .v5:
        // A typed v5 failure or partial response still proves that both ends
        // negotiated v5. Keep probe output fixed so it cannot expose payloads.
        print("helperV5=v5")
        exit(0)
    case .legacyV4:
        fputs("helperV5=legacy\n", stderr)
        exit(1)
    case .failed:
        fputs("helperV5=failed\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.contains("--helper-health-probe") {
    exit(HelperClient.isHealthy() ? 0 : 1)
}
if CommandLine.arguments.contains("--helper-power-probe") {
    guard let power = HelperClient.livePower() else { exit(1) }
    let adapter = power.adapterW.map { String(format: "%.3f", $0) } ?? "unavailable"
    let system = power.systemW.map { String(format: "%.3f", $0) } ?? "unavailable"
    print("adapterW=\(adapter) systemW=\(system)")
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

#if DEBUG
if CommandLine.arguments.contains("--popover-preview") {
    let stateArgument = CommandLine.arguments.first { $0.hasPrefix("--preview-state=") }
    let state = stateArgument?.split(separator: "=", maxSplits: 1).last.map(String.init) ?? "idle"
    let appearanceArgument = CommandLine.arguments.first { $0.hasPrefix("--preview-appearance=") }
    let appearance = appearanceArgument?.split(separator: "=", maxSplits: 1).last.map(String.init)
    let previewController = PopoverPreviewWindowController(state: state, appearance: appearance)
    app.setActivationPolicy(.regular)
    previewController.showWindow(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
}
#endif

let statusItemController = StatusItemController()
delegate.onDockReopen = { [weak statusItemController] in statusItemController?.showSettings() }
_ = statusItemController.start()
app.run()
