import AppKit
import IOKit.ps

@MainActor
final class CoffeeController: NSObject {
    var onChange: (() -> Void)?
    var state: CoffeeState { engine.state }

    private let engine = CoffeeEngine()
    private var started = false
    private var sessionBlockedUntil: TimeInterval = 0
    private var watchedIDs: [String] = []
    private var alwaysOnPower = false
    private var applications: NSKeyValueObservation?
    private var powerSource: CFRunLoopSource?
    private var heartbeat: Timer?
    private var expiry: Timer?
#if !WATTSON_APP_STORE
    private static let didLock = Notification.Name("com.apple.screenIsLocked")
    private static let didUnlock = Notification.Name("com.apple.screenIsUnlocked")
#else
    private static let didLock = Notification.Name.NSApplicationProtectedDataWillBecomeUnavailable
    private static let didUnlock = Notification.Name.NSApplicationProtectedDataDidBecomeAvailable
    private static let loginWindowID = "com.apple.loginwindow"
    private var screensAsleep = false
#endif

    deinit {
        heartbeat?.invalidate()
        expiry?.invalidate()
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
    }

    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.didWakeNotification
        ] {
            workspace.addObserver(self, selector: #selector(handle(_:)), name: name, object: nil)
        }
#if !WATTSON_APP_STORE
        for name in [Self.didLock, Self.didUnlock] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(handle(_:)), name: name, object: nil, suspensionBehavior: .deliverImmediately
            )
        }
#else
        for name in [Self.didLock, Self.didUnlock] {
            NotificationCenter.default.addObserver(self, selector: #selector(handle(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(handle(_:)), name: name, object: nil)
        }
#endif
        NotificationCenter.default.addObserver(
            self, selector: #selector(handle(_:)), name: NSApplication.willTerminateNotification, object: nil
        )
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let controller = Unmanaged<CoffeeController>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { controller.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        observeApplications()
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        sessionBlockedUntil = 0
        NSWorkspace.shared.notificationCenter.removeObserver(self)
#if !WATTSON_APP_STORE
        DistributedNotificationCenter.default().removeObserver(self)
#else
        screensAsleep = false
#endif
        NotificationCenter.default.removeObserver(self)
        applications = nil
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        powerSource = nil
        heartbeat?.invalidate()
        heartbeat = nil
        expiry?.invalidate()
        expiry = nil
        engine.update(.refresh, availability: .unknown, matchedIDs: [], now: CoffeeClock.now)
        onChange?()
    }

    func configure(mode: Settings.CoffeeAutomaticMode, bundleIDs: [String]) {
        alwaysOnPower = mode == .externalPower
        watchedIDs = mode == .off ? [] : bundleIDs
        observeApplications()
        refresh()
    }

    // Accessory apps can change the running list without a workspace launch or quit notification.
    private func observeApplications() {
        guard started, !watchedIDs.isEmpty else {
            applications = nil
            return
        }
        guard applications == nil else { return }
        applications = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func recheck() { refresh() }
    func startManual(_ duration: CoffeeDuration) { refresh(.start(duration)) }
    func extendBattery() { refresh(.extendBattery) }
    func stopManual() { refresh(.stopManual) }

    @objc private func handle(_ notification: Notification) {
        switch notification.name {
        case NSApplication.willTerminateNotification:
            stop()
            return
        // A queued app notification can precede the session dictionary update.
        // Bound this veto so a lost unlock notification cannot disable future checks.
        case Self.didLock, NSWorkspace.sessionDidResignActiveNotification:
            sessionBlockedUntil = ProcessInfo.processInfo.systemUptime + 2
        case Self.didUnlock, NSWorkspace.sessionDidBecomeActiveNotification:
            sessionBlockedUntil = 0
#if WATTSON_APP_STORE
        case NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification:
            // The lock UI can become active several seconds before protected data is unavailable.
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.loginWindowID else { return }
            if notification.name == NSWorkspace.didActivateApplicationNotification {
                sessionBlockedUntil = ProcessInfo.processInfo.systemUptime + 2
            } else {
                sessionBlockedUntil = 0
                DispatchQueue.main.async { [weak self] in self?.refresh() }
                return
            }
        case NSWorkspace.screensDidSleepNotification:
            screensAsleep = true
        case NSWorkspace.screensDidWakeNotification:
            screensAsleep = false
#endif
        case NSWorkspace.didWakeNotification:
            // A relative run-loop timer may have paused while the deadline advanced.
            expiry?.invalidate()
            expiry = nil
        case NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification:
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier,
                  watchedIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else { return }
        default:
            break
        }
        refresh(notification.name == NSWorkspace.didWakeNotification ? .heartbeat : .refresh)
    }

    private func refresh(_ event: CoffeeEngine.Event = .refresh) {
        guard started else { return }
        let previous = state
        let matches = watchedIDs.isEmpty ? [] : Self.matches(watchedIDs)
        let availability: CoffeeAvailability = ProcessInfo.processInfo.systemUptime < sessionBlockedUntil
            ? .locked : availability()
        engine.update(event, availability: availability, matchedIDs: matches,
                      now: CoffeeClock.now, alwaysOnPower: alwaysOnPower)
        // Coalesce periodic recovery and user activity. No clock runs when both sources are off.
        let interval: TimeInterval = state.isActive || state.failed ? 10 : (watchedIDs.isEmpty && !alwaysOnPower ? 0 : 30)
        if interval != (heartbeat?.timeInterval ?? 0) {
            heartbeat?.invalidate()
            heartbeat = nil
            if interval > 0 {
                let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh(.heartbeat) }
                }
                heartbeat = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        if state.deadline != previous.deadline {
            expiry?.invalidate()
            expiry = nil
        }
        if let deadline = state.deadline, expiry == nil {
            let timer = Timer(timeInterval: max(0, deadline - CoffeeClock.now), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.expiry = nil
                    self?.refresh()
                }
            }
            expiry = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        if state != previous { onChange?() }
    }

    private static func matches(_ ids: [String]) -> [String] {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard !app.isTerminated, isApplication(app.bundleURL, policy: app.activationPolicy) else { return nil }
            return app.bundleIdentifier
        }
        return matchingIDs(ids, running: running)
    }

    nonisolated static func isApplication(_ url: URL?, policy: NSApplication.ActivationPolicy) -> Bool {
        policy != .prohibited && url?.pathExtension.caseInsensitiveCompare("app") == .orderedSame
    }

    nonisolated static func matchingIDs(_ ids: [String], running: [String]) -> [String] {
        let running = Set(running.map { $0.lowercased() })
        return ids.filter { running.contains($0.lowercased()) }
    }

    private func availability() -> CoffeeAvailability {
#if !WATTSON_APP_STORE
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session["kCGSSessionOnConsoleKey"] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { return .locked }
#else
        guard !screensAsleep, NSApp.isProtectedDataAvailable,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Self.loginWindowID,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true else { return .locked }
#endif
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return .unknown }
        switch type {
        case kIOPSACPowerValue: return .ready
        case kIOPSBatteryPowerValue: return .battery
        default: return .unknown
        }
    }
}
