import AppKit
import IOKit.pwr_mgt

// Only the test-owned fixture is launched and terminated. No window is presented.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments[1] == "--fixture" { app.run() }
app.finishLaunching()

func require(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

func cpu() -> Double {
    var usage = rusage()
    require(getrusage(RUSAGE_SELF, &usage) == 0, "getrusage failed")
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

func animations(_ layer: CALayer) -> Int {
    let children = (layer.sublayers ?? []).map(animations).reduce(0, +)
    return (layer.animationKeys()?.count ?? 0) + children + (layer.mask.map(animations) ?? 0)
}

@MainActor func waitForMatch(_ match: Bool, in controller: CoffeeController) {
    let end = Date(timeIntervalSinceNow: 4)
    while (controller.state.matchedIDs.isEmpty == match) && Date() < end {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    require(controller.state.matchedIDs.isEmpty != match, "Workspace transition timed out")
}

// The supervisor samples pmset while this state is held, then acknowledges via stdin.
func checkpoint(_ label: String, _ active: Bool, _ extra: String = "") {
    print(label, active ? "on" : "off", extra)
    fflush(stdout)
    require(readLine() == "ok", "Supervisor stopped")
}

MainActor.assumeIsolated {
    require(NSHomeDirectory().contains("/Library/Containers/"), "Expected the production app sandbox")
    let fixture = CommandLine.arguments[1]
    let codex = "com.openai.codex"
    let light = CoffeeApp(id: codex, dark: false)
    let dark = CoffeeApp(id: codex, dark: true)
    require(light.name == "Codex" && light.image != nil && dark.image != nil, "Missing Codex artwork")
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: codex)?.lastPathComponent == "ChatGPT.app" {
        require(light.image?.tiffRepresentation != dark.image?.tiffRepresentation,
                "Expected both built-in Codex renditions from the unified app")
    }
    let others = NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && $0.bundleIdentifier != codex && !$0.isTerminated
    }.compactMap(\.bundleIdentifier)
    let ids = [codex] + Array(Set(others).sorted().prefix(2))
    require(ids.count == 3, "Need two other regular applications")
    let controller = CoffeeController()
    let row = CoffeeView()
    row.bind(controller)
    controller.start()
    require(controller.state.availability == .ready, "Requires external power and an unlocked desktop")
    checkpoint("baseline", false)
    controller.configure(mode: .apps, bundleIDs: [codex])
    require(controller.state.matchedIDs == [codex] && controller.state.isActive, "Codex not matched")
    checkpoint("codex", true)
    row.setPresentationActive(true)
    row.setAnimationsEnabled(true)
    require(row.displayedIDForTest == codex, "Expected the Codex coin")
    controller.configure(mode: .apps, bundleIDs: ids)
    require(Set(controller.state.matchedIDs) == Set(ids), "Expected three matches")
    let cup = row.subviews.compactMap { $0 as? NSButton }.first!
    cup.performClick(nil)
    require(row.hasScheduledWorkForTest && row.isPouringForTest, "Expected live pour before hiding")
    require(controller.state.manual == .minutes30 && controller.state.isActive, "Manual start failed")
    checkpoint("both", true)
    row.setPresentationActive(false)
    row.setAnimationsEnabled(false)
    CATransaction.flush()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
    require(!row.hasScheduledWorkForTest && animations(row.layer!) == 0, "Hidden row is animating")
    checkpoint("hidden", true)
    let started = ProcessInfo.processInfo.systemUptime
    let before = cpu()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 22))
    let seconds = ProcessInfo.processInfo.systemUptime - started
    let used = cpu() - before
    require(!row.hasScheduledWorkForTest && animations(row.layer!) == 0, "Hidden work restarted")
    require(controller.state.isActive && controller.state.deadline! > CoffeeClock.now, "Hidden session stopped")
    checkpoint("elapsed", true, String(format: "wall=%.3fs cpu=%.3fms core=%.4f%% rowScheduledWork=0 rowAnimations=0",
                                       seconds, used * 1000, 100 * used / seconds))
    row.setPresentationActive(true)
    require(row.descriptionForTest.hasPrefix("29:"), "Hidden countdown did not advance")
    cup.performClick(nil)
    require(controller.state.manual == nil && controller.state.isActive, "Manual to auto failed")
    require(row.descriptionForTest == "Automatic", "Automatic state invented a deadline")
    checkpoint("automatic", true)
    row.durationMenu().performActionForItem(at: 3)
    controller.configure(mode: .off, bundleIDs: ids)
    require(controller.state.manual == .indefinite && controller.state.isActive, "Auto to manual failed")
    require(row.descriptionForTest == "Until Stopped", "Indefinite state is wrong")
    checkpoint("manual", true)
    row.setPresentationActive(false)
    controller.stopManual()
    checkpoint("disabled", false)
    Settings.coffeeBundleIDs = [fixture]
    controller.configure(mode: .apps, bundleIDs: [fixture])
    row.setPresentationActive(true)
    require(row.displayedIDForTest == fixture && row.usesPlaceholderForTest, "Expected an unregistered fixture")
    checkpoint("unmatched", false)
    waitForMatch(true, in: controller)
    require(row.displayedIDForTest == fixture && !row.usesPlaceholderForTest, "Coin retained an obsolete placeholder")
    row.setPresentationActive(false)
    checkpoint("launched", true)
    controller.startManual(.hour)
    checkpoint("beforeQuit", true)
    waitForMatch(false, in: controller)
    require(controller.state.isActive, "Fixture exit interrupted manual session")
    checkpoint("afterQuit", true)
    controller.stopManual()
    checkpoint("relaunch", false)
    waitForMatch(true, in: controller)
    checkpoint("fixtureOnly", true)
    waitForMatch(false, in: controller)
    checkpoint("lastQuit", false)

    // This workspace NotificationCenter is local to this process. Never broadcast a lock.
    controller.configure(mode: .apps, bundleIDs: [codex])
    controller.startManual(.hour)
    checkpoint("beforeSessionResign", true)
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    controller.recheck()
    require(controller.state.availability == .locked && !controller.state.isActive &&
            controller.state.manual == nil, "A queued refresh overrode session inactivity")
    checkpoint("injected-session-resign", false)
    workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    require(controller.state.isActive && controller.state.manual == nil &&
            controller.state.matchedIDs == [codex], "Expected automatic-only recovery")
    checkpoint("injected-session-resume", true)
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    checkpoint("missed-resume", false)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 2.1))
    controller.recheck()
    require(controller.state.isActive && controller.state.manual == nil, "Missed resume blocked the live session")
    checkpoint("rechecked-session", true)
    controller.configure(mode: .off, bundleIDs: [])
    checkpoint("disabledAfterResume", false)
    controller.configure(mode: .externalPower, bundleIDs: [])
    require(controller.state.matchedIDs.isEmpty && controller.state.manual == nil, "Unexpected source")
    checkpoint("externalPowerOnly", true)
    controller.configure(mode: .apps, bundleIDs: [codex])
    checkpoint("externalPowerToCodex", true)
    controller.configure(mode: .off, bundleIDs: [])
    checkpoint("automaticOff", false)

    // Inject only blocking conditions and clock advancement. Acquisition still requires
    // a fresh, real AC/session check and uses the production IOKit implementation.
    var rejectActivity = false
    var io = CoffeeIO()
    let declare = io.declareActivity
    io.declareActivity = { id in rejectActivity ? kIOReturnError : declare(&id) }
    let engine = CoffeeEngine(io: io)
    for condition in [CoffeeAvailability.battery, .unknown, .locked] {
        controller.configure(mode: .off, bundleIDs: [])
        require(controller.state.availability == .ready, "Lost AC or unlocked session")
        engine.update(.start(.hour), availability: controller.state.availability, matchedIDs: [codex], now: CoffeeClock.now)
        checkpoint("before-\(condition)", true)
        engine.update(.refresh, availability: condition, matchedIDs: [codex], now: CoffeeClock.now)
        require(engine.state.manual == nil && !engine.state.isActive, "Invalid state retained manual request")
        checkpoint("injected-\(condition)", false)
    }
    controller.configure(mode: .off, bundleIDs: [])
    require(controller.state.availability == .ready, "Lost AC or unlocked session")
    let now = CoffeeClock.now
    engine.update(.start(.minutes30), availability: controller.state.availability, matchedIDs: [codex], now: now)
    checkpoint("before-expiry", true)
    engine.update(.refresh, availability: controller.state.availability, matchedIDs: [codex],
                  now: now + 1_800)
    require(engine.state.manual == nil && engine.state.isActive, "Timeout to automatic failed")
    checkpoint("injected-expiry", true)
    rejectActivity = true
    engine.update(.heartbeat, availability: controller.state.availability, matchedIDs: [codex], now: now + 1_810)
    require(engine.state.failed && !engine.state.isActive, "Activity error reported active")
    checkpoint("injected-error", false)
    controller.configure(mode: .off, bundleIDs: [])
    rejectActivity = false
    engine.update(.heartbeat, availability: controller.state.availability, matchedIDs: [codex], now: now + 1_820)
    require(!engine.state.failed && engine.state.isActive, "Retry failed")
    checkpoint("recovered", true)
    engine.update(.refresh, availability: .unknown, matchedIDs: [], now: now + 1_820)
    checkpoint("released", false)
    controller.startManual(.twoHours)
    checkpoint("beforeStop", true)
    controller.stop()
    checkpoint("shutdown", false)
    controller.start()
    controller.startManual(.hour)
    checkpoint("beforeExit", true)
    app.terminate(nil)
}
