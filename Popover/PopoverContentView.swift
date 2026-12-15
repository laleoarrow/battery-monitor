import AppKit

typealias PopoverModule = Settings.Module

/// Hero number and state. No separator — it is the top of the surface.
final class PopoverHeaderView: PopoverSection {
    static let preferredHeight: CGFloat = 48

    private let total = NSTextField(labelWithString: "0.0")
    private let unit = NSTextField(labelWithString: "W")
    private let state = NSTextField(labelWithString: "--")
    private let percent = NSTextField(labelWithString: "")

    init() {
        super.init(height: Self.preferredHeight, showsSeparator: false)

        total.font = PopoverStyle.mono(29, .medium)
        total.textColor = PopoverStyle.primaryText
        addSubview(total)

        unit.font = PopoverStyle.mono(14)
        unit.textColor = PopoverStyle.secondaryText
        addSubview(unit)

        state.font = .systemFont(ofSize: 11, weight: .regular)
        state.textColor = PopoverStyle.secondaryText
        state.alignment = .right
        addSubview(state)

        percent.font = PopoverStyle.mono(13)
        percent.alignment = .right
        addSubview(percent)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        total.frame = NSRect(x: 0, y: 5, width: 150, height: 40)
        unit.frame = NSRect(x: totalWidth() + 5, y: 23, width: 30, height: 20)
        percent.frame = NSRect(x: bounds.width - 160, y: 7, width: 160, height: 20)
        state.frame = NSRect(x: bounds.width - 220, y: 29, width: 220, height: 16)
    }

    private func totalWidth() -> CGFloat {
        total.stringValue.size(withAttributes: [.font: total.font as Any]).width
    }

    func update(snapshot: PowerSnapshot, degraded: Bool) {
        total.stringValue = snapshot.hasPowerReading ? String(format: "%.1f", snapshot.totalInputW) : "—"
        if degraded {
            state.stringValue = "Read Failed · Last Reading"
            state.textColor = PopoverStyle.red
        } else if abs(snapshot.conservationError) > 2 {
            state.stringValue = String(format: "Data Issue · Imbalance %+.1f W", snapshot.conservationError)
            state.textColor = PopoverStyle.red
        } else {
            state.stringValue = PopoverStyle.stateTitle(snapshot)
            state.textColor = PopoverStyle.secondaryText
        }
        percent.stringValue = "\(snapshot.percent)%"
        percent.textColor = snapshot.percent <= 20 ? PopoverStyle.red : PopoverStyle.stateColor(snapshot.state)
        needsLayout = true
    }

#if DEBUG
    func layoutFitsForTest(snapshot: PowerSnapshot, degraded: Bool = false) -> Bool {
        update(snapshot: snapshot, degraded: degraded)
        layoutSubtreeIfNeeded()
        let fields = [total, unit, state, percent]
        return fields.allSatisfy { field in
            let required = field.stringValue.size(withAttributes: [.font: field.font as Any]).width
            return field.frame.minX >= 0
                && field.frame.minY >= 0
                && field.frame.maxX <= bounds.width
                && field.frame.maxY <= bounds.height
                && required <= field.frame.width
        }
    }

    func statePresentationForTest(snapshot: PowerSnapshot, degraded: Bool = false) ->
        (text: String, color: NSColor?) {
        update(snapshot: snapshot, degraded: degraded)
        return (state.stringValue, state.textColor)
    }
#endif
}

final class PopoverRuntimeView: PopoverSection {
    static let preferredHeight: CGFloat = 88
    private struct ClockAppearance: Equatable {
        let ink: NSColor
        let accent: NSColor
        let increasedContrast: Bool
    }
    private let iconWell = CALayer()
    private let clock = NSImageView()
    private let activityMonitorButton = PopoverButton()
    private let hoverFeedback = FooterHoverFeedbackView()
    private let openActivityMonitor: () -> Void
    private let title = NSTextField(labelWithString: "Estimated Battery Runtime")
    private let runtime = NSTextField(labelWithString: "")
    private let sourceIndicator = BatteryTimeIndicatorView()
    private var clockTint = PopoverStyle.neutral
    private var renderedClock: ClockAppearance?

    init(openActivityMonitor: @escaping () -> Void = {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }) {
        self.openActivityMonitor = openActivityMonitor
        super.init(height: Self.preferredHeight)
        iconWell.cornerRadius = 11
        iconWell.cornerCurve = .continuous
        layer?.addSublayer(iconWell)

        clock.imageScaling = .scaleProportionallyDown
        clock.contentTintColor = nil
        clock.setAccessibilityElement(false)
        addSubview(clock)

        title.font = .systemFont(ofSize: 11.5, weight: .regular)
        title.textColor = PopoverStyle.secondaryText
        title.alignment = .right
        title.setAccessibilityElement(false)
        addSubview(title)

        runtime.font = PopoverStyle.mono(24, .semibold)
        runtime.textColor = PopoverStyle.primaryText
        runtime.alignment = .right
        runtime.setAccessibilityLabel("Estimated battery runtime")
        runtime.setAccessibilityHelp("macOS estimates remaining battery time for current usage. It changes with workload.")
        addSubview(runtime)
        addSubview(sourceIndicator)
        activityMonitorButton.title = ""
        activityMonitorButton.isBordered = false
        activityMonitorButton.isTransparent = true
        activityMonitorButton.toolTip = "Open Activity Monitor"
        activityMonitorButton.setAccessibilityElement(true)
        activityMonitorButton.setAccessibilityRole(.button)
        activityMonitorButton.setAccessibilityLabel("Open Activity Monitor")
        activityMonitorButton.target = self
        activityMonitorButton.action = #selector(showActivityMonitor)
        addSubview(activityMonitorButton)
        addSubview(hoverFeedback)
        toolTip = "macOS estimates remaining battery time for current usage. It changes with workload."
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        PopoverStyle.setWithoutAnimation {
            self.iconWell.frame = CGRect(x: 12, y: 22, width: 44, height: 44)
        }
        clock.frame = NSRect(x: 22, y: 32, width: 24, height: 24)
        activityMonitorButton.frame = iconWell.frame
        hoverFeedback.frame = bounds
        hoverFeedback.update(regions: [.init(rect: iconWell.frame, enabled: true,
                                             cornerRadius: iconWell.cornerRadius)])
        title.frame = NSRect(x: 68, y: 20, width: bounds.width - 80, height: 16)
        sourceIndicator.frame = NSRect(x: title.frame.maxX - ceil(title.intrinsicContentSize.width) - 24,
                                       y: title.frame.midY - 10, width: 20, height: 20)
        runtime.frame = NSRect(x: 68, y: 39, width: bounds.width - 80,
                               height: runtime.intrinsicContentSize.height)
    }

    override func refreshAppearance() {
        super.refreshAppearance()
        refreshClock()
        sourceIndicator.refreshAppearance()
    }

    private func refreshClock() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let contrast = PopoverStyle.isHighContrast(effectiveAppearance)
            let configuration = ClockAppearance(
                ink: PopoverStyle.neutral.usingColorSpace(.sRGB) ?? PopoverStyle.neutral,
                accent: clockTint.usingColorSpace(.sRGB) ?? clockTint,
                increasedContrast: contrast
            )
            guard renderedClock != configuration else { return }
            PopoverStyle.setWithoutAnimation {
                self.iconWell.backgroundColor = PopoverStyle.well.cgColor
                self.iconWell.borderColor = contrast ? PopoverStyle.wellBorder.cgColor
                    : configuration.accent.withAlphaComponent(0.34).cgColor
                self.iconWell.borderWidth = contrast ? 1 : 0.5
            }
            clock.image = ModuleIconArtwork.powerImage(
                for: .clock, side: 24, ink: configuration.ink, accent: configuration.accent,
                increasedContrast: contrast
            )
            renderedClock = configuration
        }
    }

    func update(snapshot: PowerSnapshot, degraded: Bool) {
        clockTint = snapshot.state == .mixedSupply ? PopoverStyle.blue : PopoverStyle.stateColor(snapshot.state)
        refreshClock()
        sourceIndicator.update(snapshot: snapshot, degraded: degraded)
        title.stringValue = snapshot.plugged ? "Estimated Time to Full" : "Estimated Battery Runtime"
        var help: String
        switch snapshot.batteryTimeEstimateSource {
        case .batteryGauge:
            help = snapshot.plugged
                ? "The battery controller estimates time until full. It changes with charging conditions and workload."
                : "The battery controller estimates remaining battery time. It changes with workload."
        case .observedDischarge:
            help = "Approximate runtime from remaining battery charge and recent average discharge current. It changes with workload."
        default:
            help = snapshot.plugged
                ? "macOS estimates time until the battery is full while charging. It changes with charging conditions and workload."
                : "macOS estimates remaining battery time for current usage. It changes with workload."
        }
        if sourceIndicator.status == .calculating || sourceIndicator.status == .unavailable
            || sourceIndicator.status == .full {
            help = sourceIndicator.accessibilityHelp() ?? help
        }
        runtime.setAccessibilityLabel(snapshot.plugged ? "Estimated time to full charge" : "Estimated battery runtime")
        runtime.setAccessibilityHelp(help)
        toolTip = help

        var minutes: Int?
        var stateText = "Unavailable"
        if !degraded {
            switch snapshot.batteryTimeEstimate {
            case .remaining(let value) where !snapshot.plugged:
                minutes = value
                stateText = "Calculating…"
            case .charging(let value) where snapshot.plugged:
                minutes = value
                stateText = "Calculating…"
            case .full where snapshot.plugged:
                stateText = "Fully Charged"
            case .notCharging where snapshot.plugged:
                stateText = "Not Charging"
            default:
                break
            }
            if snapshot.state == .mixedSupply {
                minutes = nil
                stateText = "Not Charging"
            }
        }
        let runtimeValue: String
        if let minutes, minutes >= 0 {
            if minutes == 0 {
                runtimeValue = "<1m"
            } else if minutes < 60 {
                runtimeValue = "\(minutes)m"
            } else {
                runtimeValue = "\(minutes / 60)h \(minutes % 60)m"
            }
        } else {
            runtimeValue = stateText
        }
        let hasEstimate = (minutes ?? -1) >= 0
        runtime.stringValue = hasEstimate && !snapshot.plugged
            && snapshot.batteryTimeEstimateSource == .observedDischarge
            ? "≈\(runtimeValue)" : runtimeValue
        runtime.font = hasEstimate ? PopoverStyle.mono(24, .semibold) : .systemFont(ofSize: 16, weight: .regular)
        runtime.textColor = hasEstimate ? PopoverStyle.primaryText : PopoverStyle.secondaryText
        needsLayout = true
    }

    @objc private func showActivityMonitor() { openActivityMonitor() }

    func setAnimationsEnabled(_ enabled: Bool) { sourceIndicator.setAnimationsEnabled(enabled) }
    func setPresentationActive(_ active: Bool) {
        sourceIndicator.setPresentationActive(active)
        hoverFeedback.setPresentationActive(active)
    }

#if DEBUG
    func layoutFitsForTest(snapshot: PowerSnapshot, degraded: Bool = false) -> Bool {
        update(snapshot: snapshot, degraded: degraded)
        layoutSubtreeIfNeeded()
        return title.frame.maxY <= runtime.frame.minY
            && bounds.contains(sourceIndicator.frame)
            && sourceIndicator.frame.minX >= iconWell.frame.maxX
            && sourceIndicator.frame.maxX <= title.frame.maxX - ceil(title.intrinsicContentSize.width)
            && bounds.contains(iconWell.frame)
            && iconWell.frame.contains(clock.frame) && iconWell.frame.maxX < runtime.frame.minX
            && [title, runtime].allSatisfy { field in
                let required = field.stringValue.size(withAttributes: [.font: field.font as Any]).width
                return bounds.contains(field.frame) && required <= field.frame.width
            }
    }

    func runtimePresentationForTest(snapshot: PowerSnapshot, degraded: Bool = false) -> String {
        update(snapshot: snapshot, degraded: degraded)
        return presentationForTest
    }

    var presentationForTest: String { "\(title.stringValue) · \(runtime.stringValue)" }

    var sectionLayoutForTest: (titleFrame: NSRect, valueFrame: NSRect, iconFrame: NSRect,
                               valueFontSize: CGFloat, titleFontSize: CGFloat, hasTopSeparator: Bool,
                               iconWellFrame: NSRect) {
        layoutSubtreeIfNeeded()
        let hasTopSeparator = layer?.sublayers?.contains {
            $0.frame == CGRect(x: 0, y: 0, width: bounds.width, height: 0.5)
        } ?? false
        return (title.frame, runtime.frame, clock.frame, runtime.font!.pointSize, title.font!.pointSize,
                hasTopSeparator, iconWell.frame)
    }

    var wellColorsForTest: (fill: CGColor?, border: CGColor?, iconTint: NSColor?, borderWidth: CGFloat) {
        (iconWell.backgroundColor, iconWell.borderColor, clock.contentTintColor, iconWell.borderWidth)
    }
#endif
}

final class PopoverButton: NSButton {
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        scrollToVisible(bounds.insetBy(dx: -2, dy: -2))
        return true
    }
}

#if !WATTSON_APP_STORE
/// Three-position mode control and access to the quick settings menu.
///
/// The tactile 2A slider remains the baseline presentation. Classic Reduce
/// Motion uses native segments; Liquid Glass prefers an interactive capsule,
/// with native glass buttons when accessibility requires a still surface.
final class PopoverFooterView: PopoverSection {
    static let preferredHeight: CGFloat = 52

    private struct ModeControlPresentation {
        let selected: EnergyMode
        let enabledModes: [EnergyMode]
        let tint: NSColor
        let busy: Bool

        func matches(selected: EnergyMode, enabledModes: [EnergyMode], tint: NSColor, busy: Bool) -> Bool {
            self.selected == selected
                && self.enabledModes == enabledModes
                && self.tint.isEqual(tint)
                && self.busy == busy
        }
    }

    private static var systemReducesMotion: Bool {
#if DEBUG
        switch ProcessInfo.processInfo.environment["WATTSON_FORCE_REDUCE_MOTION"] {
        case "1": return true
        case "0": return false
        default: break
        }
#endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private static var systemReducesTransparency: Bool {
#if DEBUG
        switch ProcessInfo.processInfo.environment["WATTSON_FORCE_REDUCE_TRANSPARENCY"] {
        case "1": return true
        case "0": return false
        default: break
        }
#endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private let modes: [EnergyMode] = [.auto, .low, .high]
    private lazy var modeControl = ModeSliderView(modes: modes)
    private lazy var nativeModeControl = NativeModeSegmentedControl(modes: modes)
    private let settingsButton = PopoverButton()
    private var glassControls: NSView?
    private var glassModeControl: NativeGlassModeControl?
    private var interactiveGlassControl: NSView?
    private var usesInteractiveGlass = false
    private let glassControlsContent = NSView()
    private let hoverFeedback = FooterHoverFeedbackView()

    private var selected: EnergyMode = .auto
    private var pendingMode: EnergyMode?
    private var enabledModes: [EnergyMode] = []
    private var currentTint = PopoverStyle.blue
    private var selectionGeneration = 0
    private var synchronizedModePresentation: ModeControlPresentation?
    private var usesNativeModeControl = false
    private var displayOptionsObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    var onSelect: ((EnergyMode, @escaping (EnergyMode?) -> Void) -> Void)?
    var onShowMenu: ((NSView) -> Void)?

    init() {
        super.init(height: Self.preferredHeight)

        modeControl.onSelect = { [weak self] mode, completion in
            guard let self else {
                completion(nil)
                return
            }
            self.requestModeSelection(mode, sourceCompletion: completion)
        }
        addSubview(modeControl)

        nativeModeControl.onSelect = { [weak self] mode in
            self?.requestModeSelection(mode)
        }
        addSubview(nativeModeControl)

        settingsButton.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Choose Modules")
        settingsButton.isBordered = false
        settingsButton.contentTintColor = PopoverStyle.secondaryText
        settingsButton.target = self
        settingsButton.action = #selector(showMenu)
        addSubview(settingsButton)

        refreshDisplayOptions()
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self] _ in
            self?.refreshDisplayOptions()
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let change = notification.userInfo?[Settings.changeUserInfoKey]
                    as? Settings.Change,
                  case .liquidGlassAppearance = change else { return }
            self?.refreshDisplayOptions()
        }
        addSubview(hoverFeedback)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    override func layout() {
        super.layout()
        let modeFrame = NSRect(x: 0, y: 10, width: bounds.width - 46,
                               height: ModeSliderView.preferredHeight)
        modeControl.frame = modeFrame
        nativeModeControl.frame = modeFrame
        if Settings.usesLiquidGlass {
            // Each button owns its glass. A single container batches the row
            // without adding an opaque segmented well or another glass layer.
            glassControls?.frame = NSRect(x: 0, y: 10, width: bounds.width, height: 38)
            glassControlsContent.frame = glassControls?.bounds ?? .zero
            glassModeControl?.frame = NSRect(x: 0, y: 0, width: modeFrame.width, height: 38)
            settingsButton.frame = NSRect(x: bounds.width - 38, y: 0, width: 38, height: 38)
            // Optical room stays transparent around the unchanged control row.
            interactiveGlassControl?.frame = NSRect(x: -12, y: -2, width: bounds.width + 24, height: 62)
        } else {
            settingsButton.frame = NSRect(x: bounds.width - 22, y: 16, width: 22, height: 20)
        }
        hoverFeedback.frame = bounds
        if subviews.last !== hoverFeedback {
            addSubview(hoverFeedback, positioned: .above, relativeTo: nil)
        }
        updateHoverRegions()
    }

    private func updateHoverRegions() {
        var regions: [FooterHoverFeedbackView.Region] = []
        let available = pendingMode == nil ? enabledModes : []
        if usesInteractiveGlass, let control = interactiveGlassControl {
            let row = control.bounds.insetBy(dx: 12, dy: 12)
            let width = (row.width - 46) / CGFloat(modes.count)
            regions = modes.enumerated().map { index, mode in
                .init(rect: control.convert(NSRect(x: row.minX + CGFloat(index) * width,
                                                  y: row.minY, width: width, height: row.height),
                                            to: hoverFeedback), enabled: available.contains(mode))
            }
            regions.append(.init(rect: control.convert(NSRect(x: row.maxX - 38, y: row.minY,
                                                               width: 38, height: 38),
                                                         to: hoverFeedback), enabled: true))
        } else {
            if let control = glassModeControl, glassControls?.isHidden == false {
                control.layoutSubtreeIfNeeded()
                regions = control.subviews.compactMap { $0 as? NSButton }.map { button in
                    .init(rect: button.convert(button.bounds, to: hoverFeedback),
                          enabled: button.isEnabled)
                }
            } else {
                let control: NSView = usesNativeModeControl ? nativeModeControl : modeControl
                let width = control.bounds.width / CGFloat(modes.count)
                regions = modes.enumerated().map { index, mode in
                    .init(rect: control.convert(NSRect(x: CGFloat(index) * width, y: 0,
                                                       width: width, height: control.bounds.height),
                                                 to: hoverFeedback), enabled: enabledModes.contains(mode))
                }
            }
            regions.append(.init(rect: settingsButton.convert(settingsButton.bounds, to: hoverFeedback),
                                 enabled: settingsButton.isEnabled))
        }
        hoverFeedback.update(regions: regions)
    }

    func update(mode: EnergyMode, helperInstalled: Bool, tint: NSColor) {
        // High power is only a real detent on hardware that has it, and none
        // of them are reachable without the helper.
        enabledModes = helperInstalled ? [.auto, .low] : []
        if helperInstalled && EnergyModeController.supportsHighPower { enabledModes.append(.high) }
        currentTint = tint
        // Always retain the newest authoritative observation as the rollback
        // baseline. `pendingMode` only controls the optimistic presentation.
        selected = mode
        synchronizeModeControls()
    }

    private func requestModeSelection(
        _ mode: EnergyMode,
        sourceCompletion: ((EnergyMode?) -> Void)? = nil
    ) {
        guard enabledModes.contains(mode) else {
            sourceCompletion?(nil)
            synchronizeModeControls()
            return
        }

        guard mode != (pendingMode ?? selected) else {
            sourceCompletion?(mode)
            synchronizeModeControls()
            return
        }

        selectionGeneration += 1
        let generation = selectionGeneration
        pendingMode = mode
        synchronizeModeControls()
        guard let onSelect else {
            finishModeSelection(
                generation: generation,
                landedMode: nil,
                sourceCompletion: sourceCompletion
            )
            return
        }
        onSelect(mode) { [weak self] landedMode in
            guard let self else { return }
            let finish: () -> Void = { [weak self] in
                guard let self else { return }
                self.finishModeSelection(
                    generation: generation,
                    landedMode: landedMode,
                    sourceCompletion: sourceCompletion
                )
            }
            if Thread.isMainThread {
                finish()
            } else {
                DispatchQueue.main.async { finish() }
            }
        }
    }

    private func finishModeSelection(
        generation: Int,
        landedMode: EnergyMode?,
        sourceCompletion: ((EnergyMode?) -> Void)?
    ) {
        guard generation == selectionGeneration else {
            sourceCompletion?(pendingMode ?? selected)
            synchronizeModeControls()
            return
        }
        pendingMode = nil
        if let landedMode { selected = landedMode }
        sourceCompletion?(landedMode)
        synchronizeModeControls()
    }

    private func synchronizeModeControls() {
        let displayedMode = pendingMode ?? selected
        if synchronizedModePresentation?.matches(
            selected: displayedMode,
            enabledModes: enabledModes,
            tint: currentTint,
            busy: pendingMode != nil
        ) == true {
            return
        }
        modeControl.updateFromOwner(
            selected: displayedMode,
            enabledModes: enabledModes,
            tint: currentTint
        )
        nativeModeControl.update(selected: displayedMode, enabledModes: enabledModes)
        glassModeControl?.update(selected: displayedMode,
                                 enabledModes: pendingMode == nil ? enabledModes : [])
        if #available(macOS 26.0, *) {
            (interactiveGlassControl as? InteractiveGlassModeControl)?.update(
                selected: displayedMode, enabledModes: pendingMode == nil ? enabledModes : [])
        }
        synchronizedModePresentation = ModeControlPresentation(
            selected: displayedMode,
            enabledModes: enabledModes,
            tint: currentTint,
            busy: pendingMode != nil
        )
        updateHoverRegions()
    }

    private func refreshDisplayOptions() {
        refreshDisplayOptions(reduceMotion: Self.systemReducesMotion)
    }

    private func refreshDisplayOptions(reduceMotion: Bool) {
        let previousControl: NSView = usesInteractiveGlass ? (interactiveGlassControl ?? modeControl)
            : glassControls?.isHidden == false
            ? (glassModeControl ?? modeControl)
            : (usesNativeModeControl ? nativeModeControl : modeControl)
        let transferFocus = window?.firstResponder === previousControl
            || (window?.firstResponder as? NSView)?.isDescendant(of: previousControl) == true
        var restoreMenuFocus = window?.firstResponder === settingsButton
        if #available(macOS 26.0, *) {
            restoreMenuFocus = restoreMenuFocus
                || (interactiveGlassControl as? InteractiveGlassModeControl)?.hasMenuFocus == true
        }
        cancelInteraction()
        let useInteractive = Settings.usesLiquidGlass && !reduceMotion
            && !Self.systemReducesTransparency && !PopoverStyle.isHighContrast(effectiveAppearance)
        if #available(macOS 26.0, *), Settings.usesLiquidGlass {
            if glassControls == nil {
                let container = NSGlassEffectContainerView(frame: .zero)
                container.spacing = 0
                container.contentView = glassControlsContent
                addSubview(container)
                glassControls = container

                let control = NativeGlassModeControl(modes: modes)
                control.onSelect = { [weak self] mode in self?.requestModeSelection(mode) }
                control.update(selected: pendingMode ?? selected,
                               enabledModes: pendingMode == nil ? enabledModes : [])
                glassControlsContent.addSubview(control)
                glassModeControl = control
            }
            if settingsButton.superview !== glassControlsContent {
                glassControlsContent.addSubview(settingsButton)
            }
            if useInteractive, interactiveGlassControl == nil {
                let control = InteractiveGlassModeControl(modes: modes)
                control.onSelect = { [weak self] mode in self?.requestModeSelection(mode) }
                control.onShowMenu = { [weak self] anchor in self?.onShowMenu?(anchor) }
                control.update(selected: pendingMode ?? selected,
                               enabledModes: pendingMode == nil ? enabledModes : [])
                addSubview(control)
                interactiveGlassControl = control
            }
            glassControls?.isHidden = useInteractive
            settingsButton.bezelStyle = .glass
            settingsButton.borderShape = .circle
            settingsButton.isBordered = true
            settingsButton.contentTintColor = nil
        } else {
            if settingsButton.superview !== self {
                addSubview(settingsButton)
            }
            glassControls?.isHidden = true
            if #available(macOS 26.0, *) {
                settingsButton.borderShape = .automatic
            }
            settingsButton.bezelStyle = .rounded
            settingsButton.isBordered = false
            settingsButton.contentTintColor = PopoverStyle.secondaryText
        }
        interactiveGlassControl?.isHidden = !useInteractive
        usesInteractiveGlass = useInteractive
        needsLayout = true

        let useGlassControl = Settings.usesLiquidGlass
        let useNativeControl = reduceMotion && !useGlassControl
        let nextControl: NSView = useInteractive ? (interactiveGlassControl ?? modeControl)
            : useGlassControl
            ? (glassModeControl ?? modeControl)
            : (useNativeControl ? nativeModeControl : modeControl)
        usesNativeModeControl = useNativeControl
        modeControl.isHidden = useNativeControl || useGlassControl
        nativeModeControl.isHidden = !useNativeControl
        if transferFocus, previousControl !== nextControl {
            let focusView = useInteractive ? nextControl
                : useGlassControl ? (glassModeControl?.keyboardFocusView ?? nextControl) : nextControl
            window?.makeFirstResponder(focusView)
        }
        if restoreMenuFocus {
            if #available(macOS 26.0, *), useInteractive {
                (interactiveGlassControl as? InteractiveGlassModeControl)?.requestMenuFocus()
            } else {
                window?.makeFirstResponder(settingsButton)
            }
        }
    }

    func setHoverPresentationActive(_ active: Bool) {
        hoverFeedback.setPresentationActive(active)
    }

    func cancelInteraction() {
        hoverFeedback.cancelHover()
        if #available(macOS 26.0, *) {
            (interactiveGlassControl as? InteractiveGlassModeControl)?.cancelInteraction()
        }
    }

    func cancelActiveModeDrag() -> Bool {
        if #available(macOS 26.0, *) {
            return (interactiveGlassControl as? InteractiveGlassModeControl)?.cancelDragIfActive() ?? false
        }
        return false
    }

    @objc private func showMenu() { onShowMenu?(settingsButton) }

#if DEBUG
    func applyReduceMotionChangeForTest(_ reduceMotion: Bool) {
        refreshDisplayOptions(reduceMotion: reduceMotion)
    }
#endif
}
#else
final class PopoverFooterView: PopoverSection {
    static let preferredHeight: CGFloat = 52
    var onShowMenu: ((NSView) -> Void)?
    private let settingsButton = PopoverButton()

    init() {
        super.init(height: Self.preferredHeight)
        settingsButton.title = "Modules & Settings"
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsButton.imagePosition = .imageLeading
        settingsButton.bezelStyle = .rounded
        settingsButton.target = self
        settingsButton.action = #selector(showMenu)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(settingsButton)
        NSLayoutConstraint.activate([
            settingsButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            settingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func showMenu() { onShowMenu?(settingsButton) }
}
#endif

private final class PopoverSurfaceView: NSView {
    var appearanceDidChange: (() -> Void)?
    weak var initialFocusView: NSView?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Mouse opening must not focus a footer button and scroll away from
        // the heading. Tab can then enter the controls through AppKit's loop.
        window?.initialFirstResponder = initialFocusView
        appearanceDidChange?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceDidChange?()
    }
}

private final class PopoverDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class PopoverNativeScroller: NSScroller {
    var drawsNativeScrollbar = false {
        didSet {
            alphaValue = drawsNativeScrollbar ? 1 : 0
            needsDisplay = true
        }
    }
    // AppKit caches overlay parts separately from drawKnob(). Keep those
    // cached parts invisible too, without removing or resizing the slot.
    override var alphaValue: CGFloat {
        get { drawsNativeScrollbar ? super.alphaValue : 0 }
        set { super.alphaValue = drawsNativeScrollbar ? newValue : 0 }
    }
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnob() { if drawsNativeScrollbar { super.drawKnob() } }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        if drawsNativeScrollbar { super.drawKnobSlot(in: slotRect, highlight: flag) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        drawsNativeScrollbar ? super.hitTest(point) : nil
    }
    override func isAccessibilityElement() -> Bool {
        drawsNativeScrollbar && super.isAccessibilityElement()
    }
}

private final class PopoverScrollView: NSScrollView {
    let flowScroller = FlowScroller(frame: .zero)
    var onViewportChange: (() -> Void)?
    private let nativeScroller = PopoverNativeScroller(frame: .zero)
    private var scrollbarStyle: Settings.ScrollbarStyle = .flow

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Keep both scrollbars clear of the rounded host without shrinking the viewport.
        scrollerInsets = NSEdgeInsets(top: GlassPopoverShape.cornerRadius, left: 0,
                                      bottom: GlassPopoverShape.cornerRadius, right: 0)
        // The visible Flow control is independent of AppKit's overlay fade.
        // The native slot still owns the original gutter and document geometry.
        flowScroller.scrollerStyle = .legacy
        flowScroller.target = self
        flowScroller.action = #selector(scrollFromFlow(_:))
        flowScroller.onScrollWheel = { [weak self] event in self?.scrollWheel(with: event) }
        addSubview(flowScroller)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setScrollbarStyle(_ style: Settings.ScrollbarStyle) {
        let offset = contentView.bounds.origin
        scrollbarStyle = style
        // Keep one native instance: replacing it lets AppKit asynchronously
        // reapply the system mode, which can change the existing gutter width.
        if verticalScroller !== nativeScroller { verticalScroller = nativeScroller }
        nativeScroller.drawsNativeScrollbar = style == .simple
        tile()
        contentView.scroll(to: offset)
        reflectScrolledClipView(contentView)
    }

    override func tile() {
        super.tile()
        // AppKit may select a legacy scroller when the window attaches or the
        // system preference changes. Give its gutter space without clipping
        // or scaling the fixed-width instruments.
        if let documentView, contentSize.width > 0,
           documentView.frame.width != contentSize.width {
            documentView.setFrameSize(NSSize(width: contentSize.width,
                                             height: documentView.frame.height))
        }
        synchronizeFlowScroller()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        synchronizeFlowScroller()
        onViewportChange?()
    }

    override func accessibilityVerticalScrollBar() -> Any? {
        switch scrollbarStyle {
        case .hidden: return nil
        case .simple: return super.accessibilityVerticalScrollBar()
        case .flow: return flowScroller.isHidden ? nil : flowScroller
        }
    }

    private func synchronizeFlowScroller() {
        guard let native = verticalScroller else {
            flowScroller.isHidden = true
            return
        }
        flowScroller.isHidden = scrollbarStyle != .flow || !hasVerticalScroller
            || native.knobProportion >= 1 || contentView.bounds.height >= (documentView?.frame.height ?? 0)
        flowScroller.frame = convert(native.bounds, from: native)
        flowScroller.knobProportion = native.knobProportion
        flowScroller.doubleValue = native.doubleValue
        flowScroller.isEnabled = native.isEnabled
        flowScroller.synchronizeKnob()
    }

    @objc private func scrollFromFlow(_ sender: NSScroller) {
        let maximum = max(0, (documentView?.frame.height ?? 0) - contentView.bounds.height)
        let current = contentView.bounds.minY
        let offset: CGFloat
        switch sender.hitPart {
        case .incrementPage: offset = current + contentView.bounds.height * 0.9
        case .decrementPage: offset = current - contentView.bounds.height * 0.9
        case .incrementLine: offset = current + 16
        case .decrementLine: offset = current - 16
        default: offset = CGFloat(sender.doubleValue) * maximum
        }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: min(maximum, max(0, offset))))
        reflectScrolledClipView(contentView)
    }
}

final class PopoverContentViewController: NSViewController {
    private let stack = NSStackView()
    private let scrollView = PopoverScrollView()
    private let documentView = PopoverDocumentView()
    private let header = PopoverHeaderView()
    private let runtimeView = PopoverRuntimeView()
    private let flowView = PowerFlowView()
    private let ringView = RingGaugeView()
    private let laneView = LaneView()
    private let historyView = HistoryView()
    let coffeeView = CoffeeView()
#if !WATTSON_APP_STORE
    private let topProcessesView = TopProcessesView()
    private var topProcessesHeight: NSLayoutConstraint?
    private var latestTopProcesses: TopProcessesState = .loading
#endif
    private let footer = PopoverFooterView()

    private var moduleVisibility: [PopoverModule: Bool] = [:]
    private var presentationActive = false
    private var animationsEnabled = false
    private var latestSnapshot = PowerSnapshot()
    private var latestDegraded = false
    private var latestHistory: [Double] = []
    private var latestPeak: Double = 0
    private var latestHistoryTiming: HistoryChartTiming?
#if !WATTSON_APP_STORE
    private var systemBatteryIconHidden: Bool?
    private var systemBatteryIconReadStatus: SystemBatteryIconReadStatus = .notRequested
    private var systemBatteryIconUpdateInFlight = false
    private weak var systemBatteryIconMenuItem: NSMenuItem?
#if DEBUG
    private var systemBatteryIconHelperInstalledForTest: Bool?
#endif
    private var modeSelectHandler: ((EnergyMode, @escaping (EnergyMode?) -> Void) -> Void)?
    private var systemBatteryIconToggleHandler:
        ((Bool, @escaping (Bool) -> Void) -> Void)?
#endif
    private var settingsHandler: (() -> Void)?
    private var settingsObserver: NSObjectProtocol?
    private var displayOptionsObserver: NSObjectProtocol?
#if DEBUG
    private(set) var moduleUpdateCountsForTest: [PopoverModule: Int] = [:]
    private(set) var footerUpdateCountForTest = 0
#endif
    var heightDidChange: ((CGFloat) -> Void)?
#if !WATTSON_APP_STORE
    var forceQuitProcessHandler: ((EnergyProcess) -> Void)? {
        didSet { topProcessesView.forceQuitHandler = forceQuitProcessHandler }
    }
#endif

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
    }

    override func loadView() {
        let root = PopoverSurfaceView(frame: NSRect(x: 0, y: 0, width: PopoverStyle.width, height: 1))
        root.initialFocusView = scrollView
        root.wantsLayer = true
        // NSPopover supplies the native adaptive material. An extra effect
        // view here would cover its system glass on newer macOS versions.
        view = root
        buildContent()
        root.appearanceDidChange = { [weak self] in self?.refreshAppearance() }
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared, queue: .main
        ) { [weak self] _ in self?.refreshAppearance() }
        refreshAppearance()
    }

    func setViewportHeight(_ height: CGFloat) {
        _ = view
        view.setFrameSize(NSSize(width: PopoverStyle.width, height: height))
        documentView.setFrameSize(NSSize(width: PopoverStyle.width, height: preferredHeight))
        scrollView.hasVerticalScroller = height < preferredHeight
        view.layoutSubtreeIfNeeded()
        scrollView.tile()
        // Clamp the old scroll offset when hiding modules or moving to a taller
        // display; do not reset it on the 1 Hz telemetry update.
        let offset = min(scrollView.contentView.bounds.minY, max(preferredHeight - height, 0))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(offset, 0)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func refreshAppearance() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
#if DEBUG
            if let value = ProcessInfo.processInfo.environment["WATTSON_FORCE_REDUCE_TRANSPARENCY"] {
                reduceTransparency = value == "1"
            }
#endif
            // Glass hosts supply a rounded opaque backing for accessibility.
            // Keep their foreground clear; Classic retains its own fallback.
            let needsOpaqueForeground = reduceTransparency && !(view.window is GlassPopoverPanel)
            view.layer?.backgroundColor = needsOpaqueForeground ? PopoverStyle.surface.cgColor : nil
#if !WATTSON_APP_STORE
            for section in [header, runtimeView, flowView, ringView, laneView, historyView, topProcessesView, coffeeView, footer] {
                section.refreshAppearance()
            }
#else
            for section in [header, runtimeView, flowView, ringView, laneView, historyView, coffeeView, footer] {
                section.refreshAppearance()
            }
#endif
            update(snapshot: latestSnapshot, history: latestHistory,
                   peak: latestPeak, degraded: latestDegraded, historyTiming: latestHistoryTiming)
        }
    }

    var preferredHeight: CGFloat {
        var total = PopoverHeaderView.preferredHeight + PopoverFooterView.preferredHeight
        if isVisible(.runtime) { total += PopoverRuntimeView.preferredHeight }
        if isVisible(.flow) { total += PowerFlowView.preferredHeight }
        if isVisible(.ring) { total += RingGaugeView.preferredHeight }
        if isVisible(.lanes) { total += LaneView.preferredHeight }
        if isVisible(.history) { total += HistoryView.preferredHeight }
#if !WATTSON_APP_STORE
        if isVisible(.topProcesses) {
            total += topProcessesView.contentHeight
        }
#endif
        if isVisible(.coffee) { total += CoffeeView.preferredHeight }
        return total + 24
    }

#if !WATTSON_APP_STORE
    func updateTopProcesses(_ state: TopProcessesState) {
        guard latestTopProcesses != state else { return }
        latestTopProcesses = state
        guard isVisible(.topProcesses) else { return }
        updateModule(.topProcesses)
    }
#endif

    func update(snapshot: PowerSnapshot, history: [Double], peak: Double, degraded: Bool,
                historyTiming: HistoryChartTiming? = nil) {
#if WATTSON_APP_STORE
        let powerAvailabilityChanged = latestSnapshot.hasPowerReading != snapshot.hasPowerReading
#endif
        latestSnapshot = snapshot
        latestHistory = history
        latestHistoryTiming = historyTiming
        latestPeak = peak
        let degradationChanged = latestDegraded != degraded
        latestDegraded = degraded
#if WATTSON_APP_STORE
        if powerAvailabilityChanged { applyModuleVisibility() }
#endif
        if degradationChanged { setAnimationsEnabled(animationsEnabled) }

        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            header.update(snapshot: snapshot, degraded: degraded)
            scrollView.flowScroller.update(snapshot: snapshot)
            for module in PopoverModule.allCases where isVisible(module) {
                updateModule(module)
            }
#if !WATTSON_APP_STORE
            updateFooter()
#endif
        }
    }

    private func updateModule(_ module: PopoverModule) {
#if DEBUG
        moduleUpdateCountsForTest[module, default: 0] += 1
#endif
        switch module {
        case .runtime:
            runtimeView.update(snapshot: latestSnapshot, degraded: latestDegraded)
        case .flow:
            flowView.update(snapshot: latestSnapshot, animated: animationsEnabled && !latestDegraded)
        case .ring:
            ringView.update(snapshot: latestSnapshot, degraded: latestDegraded)
        case .lanes:
            laneView.update(snapshot: latestSnapshot)
        case .history:
            updateHistory()
        case .coffee:
            coffeeView.update(snapshot: latestSnapshot)
#if !WATTSON_APP_STORE
        case .topProcesses:
            let color = latestSnapshot.state == .mixedSupply
                ? PopoverStyle.blue : PopoverStyle.stateColor(latestSnapshot.state)
            topProcessesView.update(state: latestTopProcesses, count: Settings.topProcessCount,
                                    compact: Settings.topProcessesCompact, color: color)
#else
        case .topProcesses: break
#endif
        }
    }

    private func updateHistory() {
        let snapshot = latestSnapshot
        let historyColor = snapshot.state == .mixedSupply
            ? PopoverStyle.blue
            : PopoverStyle.stateColor(snapshot.state)
        historyView.update(samples: latestHistory, peak: latestPeak,
                           color: historyColor, timing: latestHistoryTiming)
    }

#if !WATTSON_APP_STORE
    func setModeSelectHandler(
        _ handler: @escaping (EnergyMode, @escaping (EnergyMode?) -> Void) -> Void
    ) {
        modeSelectHandler = handler
    }

    func setSystemBatteryIconToggleHandler(
        _ handler: @escaping (Bool, @escaping (Bool) -> Void) -> Void
    ) {
        systemBatteryIconToggleHandler = handler
    }
#endif

    func setSettingsHandler(_ handler: @escaping () -> Void) {
        settingsHandler = handler
    }

#if !WATTSON_APP_STORE
    func updateSystemBatteryIconState(
        _ hidden: Bool?, readStatus: SystemBatteryIconReadStatus = .ready
    ) {
        systemBatteryIconHidden = hidden
        systemBatteryIconReadStatus = readStatus
        refreshSystemBatteryIconMenuItem()
    }

    func refreshEnergyModeState() {
        updateFooter()
    }
#endif

    func setAnimationsEnabled(_ enabled: Bool) {
        animationsEnabled = enabled
        // Keep the requested policy so a fresh reading can resume motion, but
        // never animate stale telemetry as if it were a live power flow.
        let allowsMotion = enabled && !latestDegraded
        flowView.setAnimationsEnabled(allowsMotion && !flowView.isHidden)
        ringView.setAnimationsEnabled(allowsMotion && !ringView.isHidden)
        laneView.setAnimationsEnabled(allowsMotion && !laneView.isHidden)
        historyView.setAnimationsEnabled(allowsMotion && !historyView.isHidden)
        scrollView.flowScroller.setAnimationsEnabled(allowsMotion)
        if !allowsMotion, let root = view.layer {
            removeAnimationsRecursively(from: root)
        }
        // A red source indicator reports failure; it is not stale power-flow
        // telemetry. Keep it breathing while the other degraded modules stop.
        coffeeView.setAnimationsEnabled(enabled && !coffeeView.isHidden)
        runtimeView.setAnimationsEnabled(enabled && !runtimeView.isHidden)
    }

    func setPresentationActive(_ active: Bool) {
        presentationActive = active
        scrollView.flowScroller.setPresentationActive(active)
        syncCoffeePresentation()
        runtimeView.setPresentationActive(active && isVisible(.runtime))
#if !WATTSON_APP_STORE
        footer.setHoverPresentationActive(active)
#endif
        historyView.setPresentationActive(active)
#if !WATTSON_APP_STORE
        topProcessesView.setPresentationActive(active && isVisible(.topProcesses))
        if !active { footer.cancelInteraction() }
#endif
    }

    private func syncCoffeePresentation() {
        guard presentationActive, isVisible(.coffee) else {
            coffeeView.setPresentationActive(false)
            return
        }
        // Use clip geometry even before window attachment. An unsized document has no viewport yet.
        let clip = scrollView.contentView
        let frame = coffeeView.convert(coffeeView.bounds, to: clip)
        coffeeView.setPresentationActive(documentView.bounds.isEmpty || !clip.bounds.intersection(frame).isEmpty)
    }

#if !WATTSON_APP_STORE
    func cancelActiveModeDrag() -> Bool { footer.cancelActiveModeDrag() }

    var processActivityHelpWindow: NSWindow? { topProcessesView.helpWindow }
#else
    func cancelActiveModeDrag() -> Bool { false }
    var processActivityHelpWindow: NSWindow? { nil }
#endif

    private func removeAnimationsRecursively(from layer: CALayer) {
        // Coffee has its own power source and stays live during telemetry outages.
        if animationsEnabled && layer === coffeeView.layer { return }
        layer.removeAllAnimations()
        layer.sublayers?.forEach(removeAnimationsRecursively)
    }

    private func isVisible(_ module: PopoverModule) -> Bool {
#if WATTSON_APP_STORE
        if module == .topProcesses { return false }
        if !latestSnapshot.hasPowerReading && module != .runtime && module != .coffee { return false }
#endif
        return moduleVisibility[module] ?? true
    }

    private func buildContent() {
        reloadModuleVisibility()
        observeSettingsChanges()

        stack.orientation = .vertical
        stack.alignment = .width
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = documentView
        scrollView.onViewportChange = { [weak self] in self?.syncCoffeePresentation() }
        scrollView.setScrollbarStyle(Settings.scrollbarStyle)
        // tile() tracks the actual clip width. Autoresizing from the initial
        // zero-sized clip would instead add the viewport width twice.
        documentView.addSubview(stack)
        view.addSubview(scrollView)

        stack.addArrangedSubview(header)
        for module in Settings.moduleOrder {
            stack.addArrangedSubview(moduleView(for: module))
        }
        stack.addArrangedSubview(footer)

#if !WATTSON_APP_STORE
        let processesHeight = topProcessesView.heightAnchor.constraint(
            equalToConstant: topProcessesView.contentHeight
        )
        topProcessesHeight = processesHeight
        processesHeight.isActive = true
        topProcessesView.heightDidChange = { [weak self] height in
            guard let self else { return }
            self.topProcessesHeight?.constant = height
            if !self.topProcessesView.isHidden && self.isVisible(.topProcesses) {
                self.heightDidChange?(self.preferredHeight)
            }
        }
#endif

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: PopoverStyle.contentWidth),
            stack.centerXAnchor.constraint(equalTo: documentView.centerXAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 12),
            header.heightAnchor.constraint(equalToConstant: PopoverHeaderView.preferredHeight),
            runtimeView.heightAnchor.constraint(equalToConstant: PopoverRuntimeView.preferredHeight),
            flowView.heightAnchor.constraint(equalToConstant: PowerFlowView.preferredHeight),
            ringView.heightAnchor.constraint(equalToConstant: RingGaugeView.preferredHeight),
            laneView.heightAnchor.constraint(equalToConstant: LaneView.preferredHeight),
            historyView.heightAnchor.constraint(equalToConstant: HistoryView.preferredHeight),
            coffeeView.heightAnchor.constraint(equalToConstant: CoffeeView.preferredHeight),
            footer.heightAnchor.constraint(equalToConstant: PopoverFooterView.preferredHeight),
        ])

#if !WATTSON_APP_STORE
        footer.onSelect = { [weak self] mode, completion in
            guard let self, let handler = self.modeSelectHandler else {
                completion(nil)
                return
            }
            handler(mode, completion)
        }
#endif
        footer.onShowMenu = { [weak self] button in self?.showModuleMenu(button) }
        applyModuleVisibility()
    }

#if !WATTSON_APP_STORE
    private func updateFooter() {
#if DEBUG
        footerUpdateCountForTest += 1
#endif
        footer.update(
            mode: EnergyModeController.current,
            helperInstalled: HelperClient.isInstalled,
            tint: PopoverStyle.stateColor(latestSnapshot.state)
        )
        refreshSystemBatteryIconMenuItem()
    }
#endif

    private func observeSettingsChanges() {
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let change = notification.userInfo?[Settings.changeUserInfoKey]
                    as? Settings.Change else { return }
            switch change {
            case .countdownStyle:
                self?.coffeeView.refreshAppearance()
            case .coffeeConfiguration:
                self?.coffeeView.reloadConfiguration()
            case .scrollbarStyle:
                self?.scrollView.setScrollbarStyle(Settings.scrollbarStyle)
            case .module:
                self?.reloadModuleVisibility()
                self?.applyModuleVisibility()
            case .moduleOrder:
                self?.applyModuleOrder()
            case .ringMetrics:
                guard let self else { return }
                self.ringView.reloadMetrics()
                self.updateModule(.ring)
#if !WATTSON_APP_STORE
            case .processWhitelist, .topProcessCount, .topProcessesCompact:
                self?.updateModule(.topProcesses)
#endif
            default:
                break
            }
        }
    }

    private func moduleView(for module: PopoverModule) -> NSView {
        switch module {
        case .runtime: return runtimeView
        case .flow: return flowView
        case .ring: return ringView
        case .lanes: return laneView
        case .history: return historyView
#if !WATTSON_APP_STORE
        case .topProcesses: return topProcessesView
#else
        case .topProcesses: preconditionFailure("Process Activity is unavailable in the App Store build")
#endif
        case .coffee: return coffeeView
        }
    }

    private func applyModuleOrder() {
        let offset = scrollView.contentView.bounds.origin
        for (index, module) in Settings.moduleOrder.enumerated() {
            let section = moduleView(for: module)
            if stack.arrangedSubviews[index + 1] !== section {
                // AppKit moves an existing arranged view without removing it
                // from the hierarchy. History retains its window and motion.
                stack.insertArrangedSubview(section, at: index + 1)
            }
        }
        view.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: offset)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func reloadModuleVisibility() {
        for module in PopoverModule.allCases {
            moduleVisibility[module] = Settings.isModuleVisible(module)
        }
    }

    private func applyModuleVisibility() {
#if !WATTSON_APP_STORE
        let views: [(PopoverModule, NSView)] = [
            (.runtime, runtimeView),
            (.flow, flowView), (.ring, ringView),
            (.lanes, laneView), (.history, historyView),
            (.topProcesses, topProcessesView), (.coffee, coffeeView),
        ]
#else
        let views = PopoverModule.allCases.map { ($0, moduleView(for: $0)) }
#endif
        for (module, moduleView) in views {
            let wasHidden = moduleView.isHidden
            // Refresh a retained sample before showing the process module, so
            // its height is current even while the popover is closed.
            if module == .topProcesses && wasHidden && isVisible(module) {
                updateModule(module)
            }
            moduleView.isHidden = !isVisible(module)
            if presentationActive && wasHidden && !moduleView.isHidden && module != .topProcesses {
                updateModule(module)
            }
        }
#if !WATTSON_APP_STORE
        topProcessesView.setPresentationActive(presentationActive && isVisible(.topProcesses))
#endif
        syncCoffeePresentation()
        runtimeView.setPresentationActive(presentationActive && isVisible(.runtime))
        if animationsEnabled { setAnimationsEnabled(true) }
        heightDidChange?(preferredHeight)
    }

    private func makeModuleMenuItems() -> [NSMenuItem] {
        Settings.moduleOrder.map { module in
            let item = NSMenuItem(title: module.title, action: #selector(toggleModule(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.rawValue
            item.state = isVisible(module) ? .on : .off
#if WATTSON_APP_STORE
            item.isEnabled = latestSnapshot.hasPowerReading || module == .runtime || module == .coffee
#endif
            return item
        }
    }

#if !WATTSON_APP_STORE
    private var systemBatteryIconHelperInstalled: Bool {
#if DEBUG
        if let override = systemBatteryIconHelperInstalledForTest { return override }
#endif
        return HelperClient.isInstalled
    }

    private func makeSystemBatteryIconMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Hide System Battery Icon",
                              action: #selector(toggleSystemBatteryIcon), keyEquivalent: "")
        item.target = self
        systemBatteryIconMenuItem = item
        refreshSystemBatteryIconMenuItem()
        return item
    }

    private func refreshSystemBatteryIconMenuItem() {
        guard let item = systemBatteryIconMenuItem else { return }
        let suffix: String
        if !systemBatteryIconHelperInstalled { suffix = "Full Installer Required" }
        else if systemBatteryIconUpdateInFlight { suffix = "Updating…" }
        else {
            switch systemBatteryIconReadStatus {
            case .notRequested: suffix = ""
            case .checking: suffix = "Reading…"
            case .ready: suffix = systemBatteryIconHidden == nil ? "Status Unavailable" : ""
            case .failed: suffix = "Status Unavailable"
            }
        }
        item.title = "Hide System Battery Icon" + (suffix.isEmpty ? "" : " (\(suffix))")
        item.toolTip = "Hide the built-in macOS battery icon in the menu bar"
        item.state = systemBatteryIconHidden.map { $0 ? .on : .off } ?? .mixed
        item.isEnabled = systemBatteryIconHelperInstalled && systemBatteryIconHidden != nil
            && systemBatteryIconReadStatus == .ready && !systemBatteryIconUpdateInFlight
    }

    @objc private func toggleSystemBatteryIcon(_ sender: NSMenuItem) {
        guard systemBatteryIconHelperInstalled, systemBatteryIconReadStatus == .ready,
              !systemBatteryIconUpdateInFlight, let hidden = systemBatteryIconHidden else {
            refreshSystemBatteryIconMenuItem()
            return
        }
        guard let handler = systemBatteryIconToggleHandler else {
            NSSound.beep()
            return
        }
        systemBatteryIconUpdateInFlight = true
        refreshSystemBatteryIconMenuItem()
        handler(!hidden) { [weak self] succeeded in
            guard let self else { return }
            let finish = { [weak self] in
                guard let self else { return }
                self.systemBatteryIconUpdateInFlight = false
                // Use the newest shared read; a closed menu or an old callback
                // must not restore an obsolete value or finish a newer read.
                self.refreshSystemBatteryIconMenuItem()
                if !succeeded { NSSound.beep() }
            }
            if Thread.isMainThread { finish() }
            else { DispatchQueue.main.async(execute: finish) }
        }
    }
#endif

    private func showModuleMenu(_ sender: NSView) {
        makeQuickMenu().popUp(positioning: nil,
                             at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    private func makeQuickMenu() -> NSMenu {
        let menu = NSMenu(title: "Modules")
        // The controller owns the pending/unknown guards; AppKit must not
        // automatically re-enable a target/action item with no known state.
        menu.autoenablesItems = false
        makeModuleMenuItems().forEach(menu.addItem)

        menu.addItem(.separator())
        let percentage = NSMenuItem(title: "Show Battery Percentage in Menu Bar",
                                    action: #selector(togglePercentage), keyEquivalent: "")
        percentage.target = self
        percentage.state = Settings.showsMenuBarPercentage ? .on : .off
        menu.addItem(percentage)
#if !WATTSON_APP_STORE
        menu.addItem(makeSystemBatteryIconMenuItem())

        let loginState = LoginItemController.state
        let loginTitle: String
        let loginMenuState: NSControl.StateValue
        switch loginState {
        case .checking:
            loginTitle = "Launch at Login (Checking…)"
            loginMenuState = .off
        case .notRegistered:
            loginTitle = "Launch at Login"
            loginMenuState = .off
        case .enabled:
            loginTitle = "Launch at Login"
            loginMenuState = .on
        case .unavailable:
            loginTitle = "Launch at Login (Full Installer Required)"
            loginMenuState = .off
        case .readFailed:
            loginTitle = "Launch at Login (Status Unavailable)"
            loginMenuState = .off
        }
        let loginItem = NSMenuItem(title: loginTitle,
                                   action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = loginMenuState
        loginItem.isEnabled = loginState == .notRegistered || loginState == .enabled
        menu.addItem(loginItem)
#endif

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(showSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "Development Build"
        let versionItem = NSMenuItem(
            title: "Wattson Version \(version)",
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        menu.addItem(.separator())
        // The desktop panel used to own the only way out of the app. With it
        // gone this is the sole quit affordance, so it cannot be dropped.
        let quit = NSMenuItem(title: "Quit Wattson", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func showSettings() {
        settingsHandler?()
    }

    @objc private func togglePercentage() {
        Settings.showsMenuBarPercentage.toggle()
    }

#if !WATTSON_APP_STORE
    @objc private func toggleLoginItem() {
        let enable = LoginItemController.state != .enabled
        LoginItemController.setEnabled(enable) { result in
            guard case let .failure(error) = result else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Couldn’t Update Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
#endif

    @objc private func toggleModule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let module = PopoverModule(rawValue: raw) else { return }
        let visible = !isVisible(module)
        Settings.setModule(module, visible: visible)
    }

#if DEBUG
    var scrollViewForTest: NSScrollView { scrollView }
    var flowScrollbarForTest: FlowScroller { scrollView.flowScroller }

#if !WATTSON_APP_STORE
    func quickMenuForTest(helperInstalled: Bool) -> NSMenu {
        systemBatteryIconHelperInstalledForTest = helperInstalled
        return makeQuickMenu()
    }
#endif

    func presentSettingsFromQuickMenuForTest() {
        showSettings()
    }

    func setModuleVisibleForTest(_ module: PopoverModule, visible: Bool) {
        Settings.setModule(module, visible: visible)
    }

    func toggleModuleFromMenuForTest(_ module: PopoverModule) {
        let item = NSMenuItem()
        item.representedObject = module.rawValue
        toggleModule(item)
    }

    func moduleIsHiddenForTest(_ module: PopoverModule) -> Bool {
        moduleView(for: module).isHidden
    }

    func moduleViewForTest(_ module: PopoverModule) -> NSView { moduleView(for: module) }

    var moduleOrderForTest: [PopoverModule] {
        stack.arrangedSubviews.compactMap { section in
            PopoverModule.allCases.first { moduleView(for: $0) === section }
        }
    }

    var moduleMenuItemsForTest: [NSMenuItem] { makeModuleMenuItems() }

    var latestHistoryForTest: [Double] { latestHistory }

    var runtimePresentationForTest: String {
        runtimeView.presentationForTest
    }

    var runningAnimationCountForTest: Int {
        func count(_ layer: CALayer) -> Int {
            (layer.animationKeys()?.count ?? 0)
                + (layer.sublayers ?? []).reduce(0) { $0 + count($1) }
        }
        return view.layer.map(count) ?? 0
    }

    var runningModuleAnimationCountForTest: Int {
        func count(_ layer: CALayer) -> Int {
            (layer.animationKeys()?.count ?? 0)
                + (layer.sublayers ?? []).reduce(0) { $0 + count($1) }
        }
        return [flowView, ringView, laneView, historyView, coffeeView]
            .compactMap(\.layer)
            .reduce(0) { $0 + count($1) }
    }

    var runningAnimationDescriptionsForTest: [String] {
        func collect(_ layer: CALayer, path: String) -> [String] {
            let local = (layer.animationKeys() ?? []).map { "\(path):\($0)" }
            let nested = (layer.sublayers ?? []).enumerated().flatMap { index, child in
                collect(child, path: "\(path)/\(index)-\(type(of: child))")
            }
            return local + nested
        }
        guard let root = view.layer else { return [] }
        return collect(root, path: "root")
    }
#endif
}
