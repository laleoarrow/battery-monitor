import AppKit
import UniformTypeIdentifiers

final class CoffeeView: PopoverSection {
    static let preferredHeight: CGFloat = 54
    private let well = CALayer()
    private let cup = CoffeeCup()
    private let rotor = CATransformLayer()
    private let moon = CALayer()
    private var moonColor: NSColor?
    private var moonFacing = false
    private let track = CAGradientLayer()
    private let liquid = CAGradientLayer()
    private let level = CAShapeLayer()
    private let stream = CAShapeLayer()
    private let coin = CoffeeCoin()
    private let title = NSTextField(labelWithString: "Keep Awake")
    private let value = NSTextField(labelWithString: "")
    private let disclosure = NSImageView()
    private let cupButton = PopoverButton()
    private let timeButton = PopoverButton()
    private let appsButton = PopoverButton()
    private let hover = FooterHoverFeedbackView()
    private var controller: CoffeeController?
    private(set) var state = CoffeeState.idle
    private var tint = PopoverStyle.blue
    private var active = false
    private var motion = false
    private var rotation: Timer?
    private lazy var countdown = DisplaySleepProgress(track: track, well: well)
    private var displayMinutes: Int?
    private var displayRequest: UUID?
    private var displayEstimate = DisplaySleep.unavailable

    init() {
        super.init(height: Self.preferredHeight)
        well.frame = CGRect(x: 0, y: 13, width: 28, height: 28)
        track.frame = CoffeePour.trough
        for surface in [well, track] {
            surface.cornerCurve = .continuous
            surface.cornerRadius = 8
            surface.masksToBounds = true
            layer?.addSublayer(surface)
        }
        liquid.frame = track.bounds
        liquid.startPoint = CGPoint(x: 0, y: 0.6)
        liquid.endPoint = CGPoint(x: 1, y: 0.4)
        liquid.locations = [0, 0.18, 0.52, 0.84, 1]
        track.startPoint = liquid.startPoint
        track.endPoint = liquid.endPoint
        track.locations = liquid.locations
        level.frame = track.bounds
        liquid.mask = level
        track.addSublayer(liquid)
        stream.fillColor = nil
        stream.lineCap = .round
        stream.lineWidth = 0
        layer?.addSublayer(stream)
        rotor.frame = well.frame
        cup.layer.position = CGPoint(x: 14, y: 14)
        cup.layer.isDoubleSided = false
        moon.frame = rotor.bounds.insetBy(dx: 4, dy: 4)
        moon.contentsGravity = .resizeAspect
        moon.contentsScale = 2
        moon.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
        moon.isDoubleSided = false
        rotor.addSublayer(moon)
        rotor.addSublayer(cup.layer)
        layer?.addSublayer(rotor)
        layer?.addSublayer(coin.layer)

        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.frame = NSRect(x: track.frame.minX + 16, y: 19, width: 105, height: 16)
        value.font = PopoverStyle.mono(12)
        value.alignment = .right
        value.frame = NSRect(x: track.frame.maxX - 139, y: 19, width: 115, height: 16)
        disclosure.contentTintColor = PopoverStyle.secondaryText
        disclosure.frame = NSRect(x: track.frame.maxX - 18, y: 22, width: 10, height: 10)
        for view in [title, value, disclosure] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        for (button, frame, action) in [
            (cupButton, well.frame, #selector(toggleManual)),
            (timeButton, track.frame, #selector(showTimes)),
            (appsButton, coin.layer.frame, #selector(showApps))
        ] {
            button.frame = frame.insetBy(dx: 0, dy: -3)
            button.title = ""
            button.isBordered = false
            button.isTransparent = true
            button.target = self
            button.action = action
            button.setAccessibilityElement(true)
            addSubview(button)
        }
        hover.onRegionChange = { [weak self] index in
            guard let self, self.active, self.canShowMoon else { return }
            self.updateCupFace(hovering: index == 0, animated: true)
        }
        hover.frame = bounds
        addSubview(hover)
        hover.setPresentationActive(false)
        refreshAppearance()
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { rotation?.invalidate() }

    func bind(_ controller: CoffeeController) {
        self.controller = controller
        controller.onChange = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.present(controller.state)
        }
        reloadConfiguration()
        present(controller.state)
    }

    func reloadConfiguration() {
        let previous = state
        controller?.configure(mode: Settings.coffeeAutomaticMode, bundleIDs: Settings.coffeeBundleIDs)
        if active && previous == state { render() }
    }

    func present(_ newState: CoffeeState, pour: Bool = false) {
        let initialWidth = pour ? filledWidth : 0
        let changedApps = state.matchedIDs != newState.matchedIDs
        state = newState
        guard active else { return }
        CATransaction.begin()
        defer { CATransaction.commit() }
        if changedApps { stopRotation() }
        if state.manual == nil || !state.isActive { stopPour() }
        render()
        if pour { playPour(from: initialWidth) }
    }

    private var filledWidth: CGFloat {
        level.path?.boundingBoxOfPath.width ?? 0
    }

    private func playPour(from initialWidth: CGFloat) {
        if active && motion && state.isActive && state.manual != nil && cup.layer.animation(forKey: "transform") == nil {
            CoffeePour.play(cup: cup, stream: stream, liquid: level, initialWidth: initialWidth)
        }
    }

    func update(snapshot: PowerSnapshot) {
        let color = snapshot.state == .mixedSupply ? PopoverStyle.blue : PopoverStyle.stateColor(snapshot.state)
        if !tint.isEqual(color) {
            tint = color
            refreshAppearance()
        }
        if active && state.deadline != nil { updateTime() }
        refreshDisplayEstimate()
    }

    override func refreshAppearance() {
        super.refreshAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let contrast = PopoverStyle.isHighContrast(effectiveAppearance)
            PopoverStyle.setWithoutAnimation {
                self.well.backgroundColor = PopoverStyle.well.cgColor
                self.track.backgroundColor = PopoverStyle.well.cgColor
                self.refreshTrack()
                self.refreshCountdown(animated: false)
                self.liquid.colors = [0.32, 0.23, 0.17, 0.24, 0.39].map {
                    self.tint.withAlphaComponent($0 * (contrast ? 0.6 : 1)).cgColor
                }
                self.stream.strokeColor = self.tint.cgColor
                self.cup.refresh(tint: self.tint, contrast: contrast)
                self.coin.refresh(tint: self.tint, matched: !self.state.matchedIDs.isEmpty,
                                  dark: PopoverStyle.isDark(self.effectiveAppearance))
            }
            hover.setTintColor(tint)
        }
    }

    private func refreshTrack() {
        // Automatic has no remaining time. Let the app side carry the accent
        // and leave the liquid mask exclusively for manual sessions.
        if state.isActive && state.manual == nil {
            let contrast = PopoverStyle.isHighContrast(effectiveAppearance)
            track.colors = [0.14, 0.09, 0.07, 0.16, 0.27].map {
                tint.withAlphaComponent($0 * (contrast ? 0.6 : 1)).cgColor
            }
            value.textColor = tint.blended(withFraction: contrast ? 0.65 : 0.36, of: PopoverStyle.primaryText)
        } else {
            track.colors = nil
            value.textColor = state.failed ? PopoverStyle.red :
                (state.isActive ? PopoverStyle.primaryText : PopoverStyle.secondaryText)
        }
    }

    private var showsCountdown: Bool { state.availability == .battery && state.manual == nil }

    private var canShowMoon: Bool {
        showsCountdown || (state.availability == .ready && state.manual == nil && !state.failed)
    }

    private func render() {
        let battery = state.availability == .battery
        let ready = state.availability == .ready || (battery && state.manual != nil)
        cupButton.isEnabled = ready || battery
        timeButton.isEnabled = ready
        cupButton.toolTip = state.manual == nil ? "Keep awake for 30 minutes" : "Stop manual session"
        if battery { cupButton.toolTip = "Add 30 minutes of Keep Awake" }
        cupButton.setAccessibilityLabel(cupButton.toolTip)
        timeButton.toolTip = "Choose how long to keep this Mac awake"
        appsButton.toolTip = "Manage automatic keep awake"
        appsButton.setAccessibilityLabel(appsButton.toolTip)
        appsButton.setAccessibilityValue(Settings.coffeeAutomaticMode == .off ? "Off" : "On")
        title.stringValue = "Keep Awake"
        if state.isActive {
            title.stringValue = state.manual == nil ? "Ready" : "Awake"
        }
        if showsCountdown {
            title.stringValue = "Display off in"
            timeButton.toolTip = "Estimated from inactivity. Lock timing may differ. Click the moon to keep awake for 30 minutes."
            refreshDisplayEstimate()
        } else {
            resetDisplayEstimate()
        }
        if battery && ready { timeButton.toolTip = "Stop Keep Awake" }
        title.textColor = ready || battery ? PopoverStyle.primaryText : PopoverStyle.secondaryText
        disclosure.isHidden = !ready
        disclosure.image = NSImage(systemSymbolName: battery ? "stop.fill" : "chevron.down",
                                   accessibilityDescription: nil)
        hover.update(regions: [.init(rect: well.frame, enabled: cupButton.isEnabled, cornerRadius: 8),
                               .init(rect: track.frame, enabled: ready, cornerRadius: 8),
                               .init(rect: coin.layer.frame, enabled: true)])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            PopoverStyle.setWithoutAnimation {
                self.refreshTrack()
                self.refreshCup()
                let matches = self.state.matchedIDs
                self.coin.refresh(tint: self.tint, matched: !matches.isEmpty,
                                  dark: PopoverStyle.isDark(self.effectiveAppearance))
                if self.active {
                    let current = self.coin.displayedID.flatMap { matches.contains($0) ? $0 : nil }
                    self.coin.show(current ?? matches.first ?? Settings.coffeeBundleIDs.first, animated: false)
                }
            }
        }
        updateCupFace(hovering: hover.hoveredIndex == 0, animated: false)
        updateTime()
        scheduleRotation()
    }

    private func stopFlip() {
        rotor.removeAnimation(forKey: "flip")
        moon.removeAnimation(forKey: "outgoing")
        cup.layer.removeAnimation(forKey: "outgoing")
    }

    private func updateCupFace(hovering: Bool, animated: Bool) {
        let showMoon = active && canShowMoon && !hovering
        let flip = animated && motion
        if animated && showMoon == moonFacing { return }
        moonFacing = showMoon
        let target: CGFloat = showMoon ? .pi : 0
        // Read the current turn before reversing if the pointer crosses back mid-flip.
        let start = acos(min(1, max(-1, (rotor.presentation() ?? rotor).transform.m11)))
        stopFlip()
        PopoverStyle.setWithoutAnimation {
            self.moon.opacity = showMoon ? 1 : 0
            self.cup.layer.opacity = showMoon ? 0 : (self.cupButton.isEnabled ? 1 : 0.56)
            self.rotor.transform = CATransform3DMakeRotation(target, 0, 1, 0)
        }
        guard flip, abs(target - start) > 0.001 else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.y")
        turn.fromValue = start
        turn.toValue = target
        turn.duration = 0.30 * abs(target - start) / .pi
        turn.timingFunction = CAMediaTimingFunction(controlPoints: 0.38, 0.02, 0.28, 1)
        rotor.add(turn, forKey: "flip")
        // Let backface culling switch faces during the turn only.
        let outgoing = CABasicAnimation(keyPath: "opacity")
        outgoing.fromValue = 1
        outgoing.toValue = 1
        outgoing.duration = turn.duration
        (showMoon ? cup.layer : moon).add(outgoing, forKey: "outgoing")
    }

    private func refreshMoon(color: NSColor, compact: Bool) {
        let size: CGFloat = compact ? 14 : 20
        guard moonColor != color || moon.bounds.width != size else { return }
        moonColor = color
        moon.bounds.size = CGSize(width: size, height: size)
        let symbol = NSImage(systemSymbolName: compact ? "moon.fill" : "moon.zzz.fill",
                             accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [color])))
        var rect = CGRect(x: 0, y: 0, width: size * 2, height: size * 2)
        moon.contents = symbol?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func refreshCup() {
        cup.setLevel(poured: state.isActive && state.manual != nil,
                     animated: active && motion && state.availability == .ready && !state.failed)
    }

    private func refreshDisplayEstimate() {
        guard active, showsCountdown, displayRequest == nil, displayMinutes != 0 else { return }
        let request = UUID()
        displayRequest = request
        let cached = displayMinutes
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let minutes = cached ?? DisplaySleep.timeoutMinutes()
            let estimate = minutes.map(DisplaySleep.current(minutes:)) ?? .unavailable
            DispatchQueue.main.async {
                guard let self, self.displayRequest == request else { return }
                // A failed timeout lookup retries only on the next presentation.
                if minutes != nil { self.displayRequest = nil }
                self.displayMinutes = minutes
                self.applyDisplayEstimate(estimate)
            }
        }
    }

    func applyDisplayEstimate(_ estimate: DisplaySleep) {
        guard active, showsCountdown, displayEstimate != estimate else { return }
        displayEstimate = estimate
        updateTime()
    }

    private func refreshCountdown(animated: Bool) {
        guard showsCountdown else {
            if active && canShowMoon {
                refreshMoon(color: NSColor(cgColor: PopoverStyle.neutral.cgColor) ?? .secondaryLabelColor, compact: false)
            }
            return
        }
        let style = Settings.countdownStyle
        let ring = Settings.countdownRing
        let visible = displayEstimate.fraction > 0
        cup.layer.setAffineTransform(visible && ring
            ? CGAffineTransform(scaleX: 0.75, y: 0.75) : .identity)
        guard visible else {
            refreshMoon(color: NSColor(cgColor: PopoverStyle.neutral.cgColor) ?? .secondaryLabelColor, compact: false)
            countdown.hide()
            value.textColor = PopoverStyle.secondaryText
            return
        }
        let tone = countdown.update(displayEstimate, style: style, showRing: ring,
                                    dark: PopoverStyle.isDark(effectiveAppearance), animated: animated)
        refreshMoon(color: tone, compact: ring)
        value.textColor = style == .glass ? PopoverStyle.primaryText : tone
    }

    private func resetDisplayEstimate() {
        guard displayRequest != nil || displayMinutes != nil || displayEstimate != .unavailable else { return }
        PopoverStyle.setWithoutAnimation {
            self.countdown.hide()
            self.cup.layer.setAffineTransform(.identity)
        }
        displayEstimate = .unavailable
        displayRequest = nil
        displayMinutes = nil
    }

    private func updateTime() {
        var fraction: CGFloat = 0
        let description: String
        switch state.availability {
        case .locked: description = "Locked"
        case .battery where showsCountdown:
            description = displayEstimate.text
        case .unknown: description = "Power unknown"
        case .ready, .battery:
            if state.failed {
                description = "Failed · Retrying"
            } else if let deadline = state.deadline, let duration = state.manual?.seconds {
                let remaining = min(duration, max(0, deadline - CoffeeClock.now))
                fraction = remaining / duration
                let seconds = Int(ceil(remaining))
                description = seconds >= 3600
                    ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                    : String(format: "%02d:%02d", seconds / 60, seconds % 60)
            } else if state.isActive {
                description = state.manual == .indefinite ? "Until Stopped" : "Automatic"
                fraction = state.manual == nil ? 0 : 1
            } else {
                description = "30 min"
            }
        }
        value.stringValue = description
        let action = timeButton.isEnabled ? ". " + (timeButton.toolTip ?? "") : ""
        timeButton.setAccessibilityLabel("\(title.stringValue), \(description)\(action)")
        PopoverStyle.setWithoutAnimation {
            if !self.showsCountdown || self.filledWidth > 0 {
                self.level.path = CoffeePour.fill(width: self.track.bounds.width * fraction)
            }
            self.refreshCountdown(animated: self.motion)
        }
    }

    func setPresentationActive(_ active: Bool) {
        guard self.active != active else { return }
        if active { controller?.recheck() }
        self.active = active
        hover.setPresentationActive(active)
        if active {
            render()
        } else {
            updateCupFace(hovering: false, animated: false)
            resetDisplayEstimate()
            stopPour()
            stopRotation()
        }
    }

    func setAnimationsEnabled(_ enabled: Bool) {
        motion = enabled
        if enabled {
            PopoverStyle.setWithoutAnimation { self.refreshCup() }
            scheduleRotation()
        } else {
            stopFlip()
            if active && showsCountdown { countdown.stop() }
            stopPour()
            stopRotation()
        }
    }

    private func stopPour() {
        cup.stop()
        stream.removeAllAnimations()
        level.removeAllAnimations()
    }

    private func stopRotation() {
        rotation?.invalidate()
        rotation = nil
        coin.stop()
    }

    private func scheduleRotation() {
        guard active, motion, state.matchedIDs.count > 1, rotation == nil else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: 4), interval: 4, repeats: true) { [weak self] _ in
            guard let self, let id = self.coin.displayedID,
                  let index = self.state.matchedIDs.firstIndex(of: id) else { return }
            let ids = self.state.matchedIDs
            PopoverStyle.setWithoutAnimation { self.coin.show(ids[(index + 1) % ids.count], animated: true) }
        }
        rotation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func toggleManual() {
        if state.availability == .battery {
            let initialWidth = filledWidth
            controller?.extendBattery()
            playPour(from: initialWidth)
        } else if state.manual == nil {
            start(.minutes30)
        } else {
            controller?.stopManual()
        }
    }

    private func start(_ duration: CoffeeDuration) {
        let initialWidth = filledWidth
        CATransaction.begin()
        controller?.startManual(duration)
        playPour(from: initialWidth)
        CATransaction.commit()
    }

    @objc private func showTimes() {
        if state.availability == .battery {
            controller?.stopManual()
            return
        }
        durationMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: timeButton)
    }

    func durationMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, duration) in CoffeeDuration.menuChoices.enumerated() {
            let item = menu.addItem(withTitle: duration.title, action: #selector(chooseDuration(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            if state.manual == duration { item.state = .on }
        }
        if state.manual != nil {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Stop Manual Session", action: #selector(stopManual), keyEquivalent: "").target = self
        }
        return menu
    }

    @objc private func stopManual() { controller?.stopManual() }

    @objc private func chooseDuration(_ sender: NSMenuItem) { start(CoffeeDuration.menuChoices[sender.tag]) }

    @objc private func showApps() {
        applicationMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: appsButton)
    }

    func applicationMenu() -> NSMenu {
        let menu = NSMenu()
        let modes: [(Settings.CoffeeAutomaticMode, String)] = [
            (.apps, "Keep Awake While Apps Run"),
            (.externalPower, "Keep Awake Whenever Plugged In")
        ]
        for (mode, title) in modes {
            let item = menu.addItem(withTitle: title, action: #selector(toggleAuto(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            item.state = Settings.coffeeAutomaticMode == mode ? .on : .off
        }
        menu.addItem(.separator())
        for id in Settings.coffeeBundleIDs {
            let app = CoffeeApp(id: id, dark: PopoverStyle.isDark(effectiveAppearance))
            let item = menu.addItem(withTitle: app.name, action: nil, keyEquivalent: "")
            item.toolTip = id
            item.image = app.image
            item.image?.size = NSSize(width: 18, height: 18)
            item.state = state.matchedIDs.contains(id) ? .on : .off
            let actions = NSMenu()
            let remove = actions.addItem(withTitle: "Remove \(app.name)", action: #selector(removeApp(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = id
            item.submenu = actions
        }
        menu.addItem(withTitle: "Add App…", action: #selector(addApp), keyEquivalent: "").target = self
        return menu
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? Settings.CoffeeAutomaticMode else { return }
        Settings.coffeeAutomaticMode = Settings.coffeeAutomaticMode == mode ? .off : mode
    }

    @objc private func removeApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Settings.coffeeBundleIDs.removeAll { $0 == id }
    }

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { result in
            guard result == .OK else { return }
            Settings.coffeeBundleIDs += panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        }
    }

#if DEBUG
    var rotorForTest: CATransformLayer { rotor }
    var hasScheduledWorkForTest: Bool { rotation != nil || isPouringForTest || cup.water.animationKeys()?.isEmpty == false }
    var isPouringForTest: Bool { cup.layer.animation(forKey: "transform") != nil }
    var displayedIDForTest: String? { coin.displayedID }
    var usesPlaceholderForTest: Bool { coin.isPlaceholder }
    var descriptionForTest: String { value.stringValue }
#endif
}

private extension CoffeeDuration {
    var title: String {
        switch self {
        case .battery: return "On Battery"
        case .minutes30: return "30 Minutes"
        case .hour: return "1 Hour"
        case .twoHours: return "2 Hours"
        case .indefinite: return "Until Stopped"
        }
    }
}
