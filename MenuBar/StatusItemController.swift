import AppKit
import IOKit.ps
import os

#if !WATTSON_APP_STORE
/// Tracks the optimistic two-state right-click gesture. The generation is the
/// request identity: comparing only the target mode is ABA-prone after three
/// fast toggles (Low → Auto → Low).
struct RightClickModeSequence {
    private(set) var pendingMode: EnergyMode?
    private(set) var generation = 0

    mutating func next(current: EnergyMode) -> (mode: EnergyMode, generation: Int) {
        let base = pendingMode ?? current
        let mode: EnergyMode = base == .low ? .auto : .low
        pendingMode = mode
        generation += 1
        return (mode, generation)
    }

    mutating func finish(generation completed: Int) -> Bool {
        guard completed == generation else { return false }
        pendingMode = nil
        return true
    }
}
#endif

struct StatusButtonPresentation: Equatable {
    let title: String
    let showsPercentage: Bool
    let alpha: CGFloat
    let accessibilityLabel: String?

    init(
        snapshot: PowerSnapshot,
        showsPercentage: Bool,
        degraded: Bool,
        style: Settings.MenuBarIconStyle = .wattson
    ) {
        let showsExternalPercentage = showsPercentage && !style.embedsPercentage
        title = showsExternalPercentage ? "\(snapshot.percent)% " : ""
        self.showsPercentage = showsExternalPercentage
        alpha = degraded ? 0.45 : 1.0
        accessibilityLabel = showsPercentage && style.embedsPercentage
            ? "Wattson, battery \(min(max(snapshot.percent, 0), 100))%" : nil
    }
}

/// Reduces battery availability into the small set of effects the controller
/// may apply. Keeping this state separate makes a cold partial read distinct
/// from a machine that truly has no battery, without coupling tests to AppKit.
struct StartupAvailabilityReducer {
    struct Plan {
        let shouldTerminate: Bool
        let shouldRetry: Bool
        let snapshot: PowerSnapshot?
        let shouldRecordHistory: Bool
    }

    private(set) var hasUsableSnapshot = false
    private(set) var isDegraded = false

    mutating func start(_ result: BatterySampler.SampleResult) -> Plan {
        switch result {
        case .absent:
#if !WATTSON_APP_STORE
            hasUsableSnapshot = false
            isDegraded = false
            return Plan(
                shouldTerminate: true, shouldRetry: false,
                snapshot: nil, shouldRecordHistory: false
            )
#else
            // A desktop Mac can still run Keep Awake and open Settings.
            return start(.temporarilyUnavailable)
#endif
        case .temporarilyUnavailable:
            hasUsableSnapshot = false
            isDegraded = true
            return Plan(
                shouldTerminate: false, shouldRetry: true,
                snapshot: nil, shouldRecordHistory: false
            )
        case let .snapshot(snapshot):
#if !WATTSON_APP_STORE
            guard snapshot.hasPowerReading else { return start(.temporarilyUnavailable) }
#endif
            return accept(snapshot, recordHistory: true)
        }
    }

    mutating func finish(
        _ snapshot: PowerSnapshot?,
        recordHistory: Bool
    ) -> Plan {
#if !WATTSON_APP_STORE
        let snapshot = snapshot.flatMap { $0.hasPowerReading ? $0 : nil }
#endif
        guard let snapshot else {
            isDegraded = true
            return Plan(
                shouldTerminate: false, shouldRetry: false,
                snapshot: nil, shouldRecordHistory: false
            )
        }
        return accept(snapshot, recordHistory: recordHistory)
    }

    private mutating func accept(
        _ snapshot: PowerSnapshot,
        recordHistory: Bool
    ) -> Plan {
        hasUsableSnapshot = true
        isDegraded = false
        return Plan(
            shouldTerminate: false, shouldRetry: false,
            snapshot: snapshot, shouldRecordHistory: recordHistory && snapshot.hasPowerReading
        )
    }
}

/// Coalesces periodic requests into the sample already in flight, while
/// retaining one follow-up for an event that happened after that sample began.
/// Ordinary notifications do not invalidate completed work; wake does, because
/// a pre-sleep acquisition must not repopulate the newly reset history.
/// A slow acquisition never causes a queue of periodic catch-up work.
struct SampleRequestCoalescer {
    struct Completion {
        let recordHistory: Bool
        let requiresFreshFollowUp: Bool
        let publishCurrent: Bool
    }

    private(set) var isInFlight = false
    private var historyRequested = false
    private var freshFollowUpRequested = false
    private var currentSuperseded = false

    mutating func request(
        recordHistory: Bool,
        requiresFreshFollowUp: Bool,
        supersedesCurrent: Bool = false
    ) -> Bool {
        historyRequested = historyRequested || recordHistory
        guard !isInFlight else {
            freshFollowUpRequested = freshFollowUpRequested
                || requiresFreshFollowUp || supersedesCurrent
            currentSuperseded = currentSuperseded || supersedesCurrent
            return false
        }
        isInFlight = true
        return true
    }

    mutating func complete() -> Completion {
        precondition(isInFlight)
        let completion = Completion(
            recordHistory: historyRequested,
            requiresFreshFollowUp: freshFollowUpRequested,
            publishCurrent: !currentSuperseded
        )
        isInFlight = false
        historyRequested = false
        freshFollowUpRequested = false
        currentSuperseded = false
        return completion
    }
}

/// One sampling clock supplies both visible updates and history. Aligning the
/// visible tick to the history deadline avoids a second read at another phase.
struct SamplingCadence {
    static let historyInterval: TimeInterval = 2
    static let displayInterval: TimeInterval = 1
    static let historyTolerance: TimeInterval = 0.2
    static let displayTolerance: TimeInterval = 0.1

    var displayIsActive = false {
        didSet {
            if displayIsActive != oldValue { displayGeneration += 1 }
        }
    }
    private(set) var displayGeneration = 0
    private var nextHistoryTime: TimeInterval

    init(now: TimeInterval) {
        nextHistoryTime = now + Self.historyInterval
    }

    var tolerance: TimeInterval {
        displayIsActive ? Self.displayTolerance : Self.historyTolerance
    }

    func isCurrentOpening(_ generation: Int) -> Bool {
        displayIsActive && displayGeneration == generation
    }

    func nextDelay(at now: TimeInterval) -> TimeInterval {
        let remaining = max(0, nextHistoryTime - now)
        return displayIsActive && remaining > Self.displayInterval
            ? remaining - Self.displayInterval : remaining
    }

    mutating func takeHistoryRequest(at now: TimeInterval) -> Bool {
        guard now >= nextHistoryTime else { return false }
        resetHistory(at: now)
        return true
    }

    mutating func resetHistory(at now: TimeInterval) {
        // A delayed tick requests one current reading, never missed samples.
        nextHistoryTime = now + Self.historyInterval
    }
}

final class StatusItemController: NSObject, NSMenuItemValidation {
    /// The system menu bar font with tabular figures switched on. Deriving from
    /// menuBarFont keeps size and weight identical to every neighbouring item;
    /// the feature setting stops the width jumping as digits change.
    private static let menuBarTabularFont: NSFont = {
        let base = NSFont.menuBarFont(ofSize: 0)
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]],
        ])
        return NSFont(descriptor: descriptor, size: 0) ?? base
    }()

    private let log = OSLog(subsystem: "com.leoarrow.wattson", category: "menubar")

    // Keep AppKit's automatically assigned autosave identity for this single
    // status item. Replacing it with a new name would abandon existing users'
    // saved position/visibility; AppKit owns persistence and display recovery.
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = PopoverController()
    private lazy var settingsWindowController: SettingsWindowController = {
#if !WATTSON_APP_STORE
        var dependencies = SettingsWindowDependencies.live
        dependencies.feedbackSnapshot = { [weak self] in
            guard let self, self.hasUsableSnapshot else { return nil }
            return self.snapshot
        }
        dependencies.feedbackReadingIsStale = { [weak self] in self?.isDegraded ?? true }
#else
        let dependencies = SettingsWindowDependencies.live
#endif
        return SettingsWindowController(dependencies: dependencies)
    }()
    private let history = PowerHistory()
#if !WATTSON_APP_STORE
    private lazy var topProcessesMonitor: TopProcessesMonitor = {
        let monitor = TopProcessesMonitor()
        monitor.onUpdate = { [weak self] state in self?.popover.updateTopProcesses(state) }
        return monitor
    }()
#endif
    private let samplingQueue = DispatchQueue(
        label: "com.leoarrow.wattson.sampler",
        qos: .userInitiated
    )
    private let powerObservationRuntime =
        PowerObservationRuntimeController()

    private var snapshot = PowerSnapshot()
    private var samplingTimer: Timer?
    private var samplingCadence = SamplingCadence(now: ProcessInfo.processInfo.systemUptime)
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var energyModeObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
#if !WATTSON_APP_STORE
    private var systemBatteryIconObserver: NSObjectProtocol?
#endif
    private var wakeObserver: NSObjectProtocol?
    private var started = false
    private var startupAvailability = StartupAvailabilityReducer()
    private var hasUsableSnapshot: Bool { startupAvailability.hasUsableSnapshot }
    private var isDegraded: Bool { startupAvailability.isDegraded }
    private var sampleRequests = SampleRequestCoalescer()
    private var pendingPowerObservationEvent:
        PowerObservationRuntimeEvent = .normal
    private var pressed = false
    private var clickRouter = ClickRouter()
#if !WATTSON_APP_STORE
    private var rightClickModes = RightClickModeSequence()
#endif
    private var renderedStatusIconKey: BatteryIcon.RenderKey?
    private var renderedStatusButtonPresentation: StatusButtonPresentation?
#if DEBUG
    private var sampleRequestInterceptorForTest: ((Bool, Bool, Bool) -> Void)?
#endif

    func start() -> Bool {
        guard !started else { return true }
        guard let button = statusItem.button else { return false }
        let startupPlan = startupAvailability.start(BatterySampler.sampleResult())
        if startupPlan.shouldTerminate {
            os_log("no AppleSmartBattery — this Mac has no battery", log: log, type: .fault)
            noBattery()
            return false
        }

        started = true
        MainActor.assumeIsolated { popover.startCoffee() }
        if let initial = startupPlan.snapshot {
            snapshot = initial
            if startupPlan.shouldRecordHistory {
                history.append(initial.totalInputW)
            }
        }
        button.target = self
        button.action = #selector(handleClick)
        button.sendAction(on: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp])

        popover.onVisibilityChange { [weak self] shown in
            shown ? self?.startDisplayClock() : self?.stopDisplayClock()
        }
#if !WATTSON_APP_STORE
        popover.onProcessTerminationIntent { [weak self] in
            self?.topProcessesMonitor.setActive(false)
            self?.topProcessesMonitor.invalidate()
        }
        popover.setModeSelectHandler { [weak self] mode, completion in
            guard let self else {
                completion(nil)
                return
            }
            self.applyEnergyMode(mode, completion: completion)
        }
        popover.setSystemBatteryIconToggleHandler { [weak self] hidden, completion in
            guard let self else {
                completion(false)
                return
            }
            self.applySystemBatteryIconHidden(hidden, completion: completion)
        }
#endif
        wireSettingsPresentation()
        installMainMenuIfNeeded()

#if !WATTSON_APP_STORE
        energyModeObserver = EnergyModeController.observe {
            [weak self] _ in self?.refreshPresentation()
        }
#else
        energyModeObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshStatusItem() }
#endif
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] notification in
            switch notification.userInfo?[Settings.changeUserInfoKey] as? Settings.Change {
            case .menuBarPercentage, .menuBarIconStyle:
                self?.refreshStatusItem()
            case .countdownStyle:
                break
            case .coffeeConfiguration:
                if self?.hasUsableSnapshot == false { self?.refreshStatusItem() }
#if !WATTSON_APP_STORE
            case .module(.topProcesses):
                self?.refreshTopProcessesMonitoring()
#endif
            case .module, .moduleOrder, .ringMetrics, .topProcessCount, .topProcessesCompact, .processWhitelist, .checkForUpdatesOnLaunch, .liquidGlassAppearance, .liquidGlassTransparency, .popoverArrow, .colorScheme, .inAppLogoStyle, .dockIconStyle, .scrollbarStyle:
                break
            case nil:
                self?.refreshPresentation()
            }
        }
#if !WATTSON_APP_STORE
        installSystemBatteryIconObservationIfNeeded()
#endif
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // Timers may be coalesced across sleep. Refresh immediately so a
            // stale pre-sleep power route is never left visible after wake.
            self.history.reset()
            self.samplingCadence.resetHistory(at: ProcessInfo.processInfo.systemUptime)
            self.scheduleSamplingClock()
#if !WATTSON_APP_STORE
            self.topProcessesMonitor.setActive(false)
            self.topProcessesMonitor.invalidate()
            self.refreshTopProcessesMonitoring()
#endif
            _ = self.startupAvailability.finish(nil, recordHistory: false)
            self.refreshPresentation()
            self.sampleNow(
                recordHistory: true,
                requiresFreshFollowUp: true,
                supersedesCurrent: true,
                event: .sleepWake
            )
        }
        startEventDrivenUpdates()
        samplingCadence.resetHistory(at: ProcessInfo.processInfo.systemUptime)
        scheduleSamplingClock()
#if !WATTSON_APP_STORE
        LoginItemController.refresh()
#endif
        refreshPresentation()
        if startupPlan.shouldRetry {
            sampleNow(recordHistory: false, requiresFreshFollowUp: true)
        }
        return true
    }

    deinit {
        samplingTimer?.invalidate()
        if let powerSourceRunLoopSource {
            CFRunLoopSourceInvalidate(powerSourceRunLoopSource)
        }
        if let energyModeObserver {
            NotificationCenter.default.removeObserver(energyModeObserver)
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
#if !WATTSON_APP_STORE
        if let systemBatteryIconObserver {
            NotificationCenter.default.removeObserver(systemBatteryIconObserver)
        }
#endif
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    // MARK: - Clicks

    private func wireSettingsPresentation() {
        popover.setSettingsHandler { [weak self] in
            // PopoverController owns close-before-callback and dispatches this
            // presenter on the next main turn. Calling the raw presenter here
            // avoids a second close while keeping every direct command on the
            // guarded `showSettings` path below.
            self?.presentSettingsWindow()
        }
    }

    private func installMainMenuIfNeeded() {
        guard NSApp.mainMenu == nil else { return }

        let mainMenu = NSMenu(title: "Wattson")
        func addMenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            mainMenu.addItem(item)
            return menu
        }

        let applicationMenu = addMenu("Wattson")
        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(showSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = [.command]
        applicationMenu.addItem(settingsItem)
        applicationMenu.addItem(.separator())

        applicationMenu.addItem(withTitle: "Hide Wattson", action: #selector(hideWattson(_:)),
                                keyEquivalent: "h").target = self
        let hideOthers = applicationMenu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.target = NSApp
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        applicationMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)),
                                keyEquivalent: "").target = NSApp
        applicationMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Wattson",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        quitItem.keyEquivalentModifierMask = [.command]
        applicationMenu.addItem(quitItem)

        // Window and editing actions use the active responder chain.
        let fileMenu = addMenu("File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = addMenu("Edit")
        editMenu.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenu = addMenu("Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(minimizeKeyWindow(_:)),
                           keyEquivalent: "m").target = self

        NSApp.mainMenu = mainMenu
    }

    private var minimizableKeyWindow: NSWindow? {
        guard let window = NSApp.keyWindow, window.isVisible, !window.isMiniaturized,
              window.styleMask.contains(.miniaturizable), window.attachedSheet == nil else { return nil }
        return window
    }

    @objc private func minimizeKeyWindow(_ sender: Any?) {
        minimizableKeyWindow?.miniaturize(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(minimizeKeyWindow(_:)) || minimizableKeyWindow != nil
    }

    @objc private func hideWattson(_ sender: Any?) {
        guard NSApp.activationPolicy() == .accessory else {
            NSApp.hide(sender)
            return
        }
        // macOS does not hide accessory apps. Hide their Settings window instead.
        let window = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow
        if window?.windowController is SettingsWindowController { window?.orderOut(sender) }
    }

    @objc func showSettings() {
        // Command-Comma and the application menu can fire while the popover is
        // open. Establish the closed logical state synchronously, including
        // stopping its 1 Hz display clock, before any Settings refresh runs.
        stopDisplayClock()
        popover.handleOutsideClick()
        DispatchQueue.main.async { [weak self] in
            self?.presentSettingsWindow()
        }
    }

    private func presentSettingsWindow() {
        // The quick-menu relay closes the popover first but its animated
        // `popoverDidClose` arrives later. Stop hidden work at presentation
        // time instead of waiting for that delegate callback.
        stopDisplayClock()
        settingsWindowController.show()
    }

    @objc private func handleClick() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        let wasOpen = popover.isOpen
        let anchorHit = button.window.map {
            event?.window === $0 || $0.frame.contains(NSEvent.mouseLocation)
        } ?? false
        defer {
            PopupEventLog.record(source: "status-action", event: event,
                openBefore: wasOpen, openAfter: popover.isOpen, anchorHit: anchorHit)
        }
        for intent in clickRouter.intents(for: event?.type,
                                          controlHeld: event?.modifierFlags.contains(.control) ?? false) {
            switch intent {
            case .press:
                pressed = true
                refreshStatusItem()
            case .release:
                if pressed {
                    pressed = false
                    refreshStatusItem()
                }
            case .primary:
                pressed = false
                guard hasUsableSnapshot else {
                    refreshStatusItem()
                    if let menu = popover.startupCoffeeMenu() {
                        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
                        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
                    }
                    continue
                }
#if !WATTSON_APP_STORE
                let opening = !popover.isOpen
#endif
                refreshStatusItem()
                popover.toggle(relativeTo: button)
#if !WATTSON_APP_STORE
                // A cold launchd helper can miss the frame budget. Show first,
                // then fetch the setting without holding AppKit's event loop.
                if opening { refreshSystemBatteryIconState() }
#endif
            case .secondary:
                pressed = false
                refreshStatusItem()
#if !WATTSON_APP_STORE
                let request = rightClickModes.next(current: EnergyModeController.current)
                applyEnergyMode(request.mode) { [weak self] landedMode in
                    guard let self,
                          self.rightClickModes.finish(generation: request.generation) else { return }
                    self.confirmToggle(success: landedMode == request.mode)
                }
#else
                showSettings()
#endif
            }
        }
    }

#if !WATTSON_APP_STORE
    /// The popover's selector settles immediately; helper wake-up, `pmset`, and
    /// authoritative readback happen off the AppKit thread. Right-click uses
    /// this same path so it cannot overtake an in-flight popover write.
    private func applyEnergyMode(_ mode: EnergyMode, completion: @escaping (EnergyMode?) -> Void) {
        guard HelperClient.isInstalled else {
            os_log("helper not installed — mode change is a no-op", log: log, type: .error)
            refreshPresentation()
            completion(nil)
            return
        }
        EnergyModeController.set(mode) { [weak self] landedMode in
            guard let self else {
                completion(nil)
                return
            }
            completion(landedMode)
            if landedMode == mode {
                self.sampleNow(recordHistory: false, requiresFreshFollowUp: true)
            } else {
                self.refreshPresentation()
            }
        }
    }

    private func refreshSystemBatteryIconState() {
        SystemBatteryIconController.refreshHidden { [weak self] _ in
            self?.updateSystemBatteryIconPresentation()
        }
    }

    private func installSystemBatteryIconObservationIfNeeded() {
        guard systemBatteryIconObserver == nil else { return }
        systemBatteryIconObserver = NotificationCenter.default.addObserver(
            forName: SystemBatteryIconController.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateSystemBatteryIconPresentation()
        }
        updateSystemBatteryIconPresentation()
    }

    private func updateSystemBatteryIconPresentation() {
        popover.updateSystemBatteryIconState(
            SystemBatteryIconController.cachedHidden,
            readStatus: SystemBatteryIconController.readStatus
        )
    }

    private func applySystemBatteryIconHidden(
        _ hidden: Bool,
        completion: @escaping (Bool) -> Void
    ) {
        guard HelperClient.isInstalled else {
            os_log("helper not installed — system battery setting is a no-op", log: log, type: .error)
            updateSystemBatteryIconPresentation()
            completion(false)
            return
        }
        SystemBatteryIconController.setHidden(hidden) { [weak self] succeeded in
            guard let self else {
                completion(false)
                return
            }
            self.updateSystemBatteryIconPresentation()
            if !succeeded {
                os_log("failed to update the system battery icon", log: self.log, type: .error)
            }
            completion(succeeded)
        }
    }
#endif

    private func noBattery() {
        NSStatusBar.system.removeStatusItem(statusItem)
        NSApp.terminate(nil)
    }

#if !WATTSON_APP_STORE
    private func confirmToggle(success: Bool) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            refreshPresentation()
            return
        }
        guard let button = statusItem.button else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        let squeeze = CABasicAnimation(keyPath: "transform.scale")
        squeeze.fromValue = 1.0
        squeeze.toValue = success ? 0.82 : 0.95
        squeeze.duration = 0.11
        squeeze.autoreverses = true
        squeeze.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(squeeze, forKey: "confirmToggle")
        refreshPresentation()
    }
#endif

    // MARK: - Clocks

    private func startEventDrivenUpdates() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ raw in
            guard let raw else { return }
            let controller = Unmanaged<StatusItemController>.fromOpaque(raw).takeUnretainedValue()
            controller.sampleNow(
                recordHistory: false,
                requiresFreshFollowUp: true,
                event: .powerSourceTransition
            )
        }, context)?.takeRetainedValue() else { return }
        powerSourceRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func scheduleSamplingClock() {
        samplingTimer?.invalidate()
        let delay = samplingCadence.nextDelay(at: ProcessInfo.processInfo.systemUptime)
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: delay), interval: 0, repeats: false
        ) { [weak self] _ in
            guard let self else { return }
            let recordHistory = self.samplingCadence.takeHistoryRequest(
                at: ProcessInfo.processInfo.systemUptime
            )
            self.sampleNow(recordHistory: recordHistory)
#if !WATTSON_APP_STORE
            self.topProcessesMonitor.refreshIfNeeded()
#endif
            self.scheduleSamplingClock()
        }
        timer.tolerance = samplingCadence.tolerance
        samplingTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func startDisplayClock() {
        guard !samplingCadence.displayIsActive else { return }
        samplingCadence.displayIsActive = true
        refreshTopProcessesMonitoring()
        scheduleSamplingClock()
        let openingGeneration = samplingCadence.displayGeneration
        // Let NSPopover hand its first frame to the window server before doing
        // a fresh IOKit read and rebuilding the animated modules.
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.samplingCadence.isCurrentOpening(openingGeneration) else { return }
            let recordHistory = self.samplingCadence.takeHistoryRequest(
                at: ProcessInfo.processInfo.systemUptime
            )
            self.sampleNow(recordHistory: recordHistory, requiresFreshFollowUp: true)
            self.scheduleSamplingClock()
        }
    }

    private func stopDisplayClock() {
        guard samplingCadence.displayIsActive else { return }
        samplingCadence.displayIsActive = false
        refreshTopProcessesMonitoring()
        scheduleSamplingClock()
    }

    private func refreshTopProcessesMonitoring() {
#if !WATTSON_APP_STORE
        topProcessesMonitor.setActive(
            samplingCadence.displayIsActive && Settings.isModuleVisible(.topProcesses)
        )
#endif
    }

    fileprivate func sampleNow(
        recordHistory: Bool,
        requiresFreshFollowUp: Bool = false,
        supersedesCurrent: Bool = false,
        event: PowerObservationRuntimeEvent = .normal
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
#if DEBUG
        if let sampleRequestInterceptorForTest {
            sampleRequestInterceptorForTest(recordHistory, requiresFreshFollowUp, supersedesCurrent)
            return
        }
#endif
        pendingPowerObservationEvent =
            pendingPowerObservationEvent.merging(event)
        guard sampleRequests.request(
            recordHistory: recordHistory,
            requiresFreshFollowUp: requiresFreshFollowUp,
            supersedesCurrent: supersedesCurrent
        ) else { return }
        let runtimeEvent = pendingPowerObservationEvent
        pendingPowerObservationEvent = .normal
        samplingQueue.async { [weak self] in
            guard let self else { return }
            let result = self.powerObservationRuntime.sample(
                event: runtimeEvent
            )
            DispatchQueue.main.async { [weak self] in
                self?.finishSample(result)
            }
        }
    }

    private func finishSample(
        _ result: PowerObservationRuntimeSample
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        let completedRequest = sampleRequests.complete()

        // IOPS notifications can continue throughout successive acquisitions.
        // Publish completed work before following them up so updates cannot
        // starve. Only wake invalidates the in-flight result and its history.
        if completedRequest.publishCurrent {
            let availabilityPlan = startupAvailability.finish(
                result.visibleSnapshot,
                recordHistory: completedRequest.recordHistory
            )
            if let fresh = availabilityPlan.snapshot {
                snapshot = fresh
                if availabilityPlan.shouldRecordHistory {
                    history.append(fresh.totalInputW)
                }
            }
            refreshPresentation()
        }

        if completedRequest.requiresFreshFollowUp {
            sampleNow(
                recordHistory: completedRequest.recordHistory && !completedRequest.publishCurrent
            )
        }
    }

    private func refreshPresentation() {
        refreshStatusItem()
        guard hasUsableSnapshot else { return }
        let historyPresentation = history.chartPresentation
        popover.update(
            snapshot: snapshot,
            history: historyPresentation.samples,
            peak: historyPresentation.peak,
            degraded: isDegraded,
            historyTiming: historyPresentation.timing
        )
    }

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        guard hasUsableSnapshot else {
#if !WATTSON_APP_STORE
            button.image = nil
            button.imagePosition = .noImage
            button.title = "—"
            button.alphaValue = 0.45
            button.toolTip = Settings.coffeeAutomaticMode == .off
                ? "Wattson — waiting for battery readings"
                : "Wattson — waiting for battery readings. Click to manage Keep Awake."
#else
            if button.image == nil {
                button.image = NSImage(systemSymbolName: "bolt.circle", accessibilityDescription: "Wattson")
                button.imagePosition = .imageOnly
                button.title = button.image == nil ? "Wattson" : ""
            }
            button.toolTip = "Wattson — no internal battery reading. Click for Keep Awake and Settings."
#endif
            if renderedStatusButtonPresentation?.accessibilityLabel != nil {
                button.setAccessibilityLabel(nil)
            }
            renderedStatusIconKey = nil
            renderedStatusButtonPresentation = nil
            return
        }
        if renderedStatusButtonPresentation == nil {
#if !WATTSON_APP_STORE
            button.toolTip = "Wattson — click for power flow; right-click to toggle Low Power Mode"
#else
            button.toolTip = "Wattson — click for power details, right-click for Settings"
#endif
        }
#if !WATTSON_APP_STORE
        let mode = EnergyModeController.current
#else
        let mode: EnergyMode = ProcessInfo.processInfo.isLowPowerModeEnabled ? .low : .auto
#endif
        let iconStyle = Settings.menuBarIconStyle
        let showsPercentage = Settings.showsMenuBarPercentage
        let key = BatteryIcon.renderKey(
            for: snapshot, mode: mode, pressed: pressed,
            style: iconStyle,
            showsPercentage: showsPercentage,
            appearance: button.effectiveAppearance,
            increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        if key != renderedStatusIconKey {
            button.image = BatteryIcon.image(
                for: snapshot,
                mode: mode,
                pressed: pressed,
                style: iconStyle,
                showsPercentage: showsPercentage
            )
            renderedStatusIconKey = key
        }

        let presentation = StatusButtonPresentation(
            snapshot: snapshot,
            showsPercentage: showsPercentage,
            degraded: isDegraded,
            style: iconStyle
        )
        let rendered = renderedStatusButtonPresentation

        // Percentage left of the glyph, matching the system battery. Setting a
        // plain title rather than an attributed one lets AppKit keep the text
        // colour correct across light, dark and the pressed highlight. These
        // setters invalidate status-item layout, so write only changed fields.
        if presentation.showsPercentage != rendered?.showsPercentage {
            if presentation.showsPercentage { button.font = Self.menuBarTabularFont }
            button.imagePosition = presentation.showsPercentage ? .imageRight : .imageOnly
        }
        if presentation.title != rendered?.title {
            button.title = presentation.title
        }
        if presentation.alpha != rendered?.alpha {
            button.alphaValue = presentation.alpha
        }
        if presentation.accessibilityLabel != rendered?.accessibilityLabel {
            button.setAccessibilityLabel(presentation.accessibilityLabel)
        }
        renderedStatusButtonPresentation = presentation
    }
}

#if DEBUG
extension StatusItemController {
    func configureSamplingRequestsForTest(_ handler: @escaping (Bool, Bool, Bool) -> Void) {
        sampleRequestInterceptorForTest = handler
    }

    func setSamplingDisplayActiveForTest(_ active: Bool) {
        active ? startDisplayClock() : stopDisplayClock()
    }

    var samplingTimerForTest: Timer? { samplingTimer }

    func configureSettingsWindowForTest(_ controller: SettingsWindowController) {
        settingsWindowController = controller
    }

    func wireSettingsPresentationForTest() { wireSettingsPresentation() }
    func installMainMenuForTest() { installMainMenuIfNeeded() }
#if !WATTSON_APP_STORE
    func beginSystemBatteryIconObservationForTest() {
        installSystemBatteryIconObservationIfNeeded()
    }
#endif

    var settingsWindowForTest: NSWindow? { settingsWindowController.window }
#if !WATTSON_APP_STORE
    var presentedSystemBatteryIconHiddenForTest: Bool? {
        popover.cachedSystemBatteryIconStateForTest
    }
#endif
    var popoverIsOpenForTest: Bool { popover.isOpen }
    var popoverIsWatchingOutsideClicksForTest: Bool { popover.isWatchingOutsideClicks }
    var displayClockIsRunningForTest: Bool {
        samplingCadence.displayIsActive && samplingTimer != nil
    }

    func startDisplayClockForSettingsCommandTest() { startDisplayClock() }

    func openPopoverForSettingsCommandTest(relativeTo button: NSStatusBarButton) {
        popover.openForSettingsCommandTest(relativeTo: button)
    }

    func presentSettingsFromQuickMenuForTest() {
        popover.presentSettingsFromQuickMenuForTest()
    }
}
#endif
