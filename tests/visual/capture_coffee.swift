import AppKit
import ImageIO

// WindowServer captures only this process's Glass panel and backdrop. All
// power readings and recognition states are inputs to the production views.
@main
private enum CoffeeProbe {
    @MainActor static func main() {
        guard #available(macOS 26.0, *), CommandLine.arguments.count == 3 else { exit(64) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let probe = Probe()
        app.delegate = probe
        withExtendedLifetime(probe) { app.run() }
    }
}

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@available(macOS 26.0, *)
@MainActor private final class Probe: NSObject, NSApplicationDelegate {
    private let output = URL(fileURLWithPath: CommandLine.arguments[1])
    private let frames = URL(fileURLWithPath: CommandLine.arguments[2])
    private let defaults = MemoryDefaults()
    private let ids = ["com.openai.codex", "com.apple.Music", "com.apple.Notes", "com.apple.finder"]
    private let samples: [(String, PowerSnapshot)] = [
        ("charging", .init(percent: 72, plugged: true, adapterW: 68, batteryW: 22.2, systemW: 45.8)),
        ("full", .init(percent: 100, plugged: true, adapterW: 21, systemW: 21, systemChargingState: .full)),
        ("on-battery", .init(percent: 67, batteryW: -39.7, systemW: 39.7)),
        ("mixed-supply", .init(percent: 42, plugged: true, adapterW: 28, batteryW: -31.7, systemW: 59.7)),
        ("low-battery", .init(percent: 14, batteryW: -12, systemW: 12)),
        ("low-power", .init(percent: 67, batteryW: -9.2, systemW: 9.2, lowPowerMode: true)),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try await run()
                Settings.resetTestConfiguration()
                NSApp.terminate(nil)
            } catch {
                fputs("CoffeeProbe: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
    }

    private func run() async throws {
        Settings.configureForTest(defaults: defaults)
        Settings.liquidGlassEnabled = true
        Settings.liquidGlassStyle = .regular
        Settings.coffeeAutomaticMode = .apps
        Settings.coffeeBundleIDs = ids
        for dark in [false, true] {
            try require(CoffeeApp(id: ids[0], dark: dark).image != nil, "Missing Codex artwork, dark=\(dark)")
        }
        for id in ids.dropFirst() {
            try require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil, "Missing app \(id)")
        }
        for module in Settings.Module.allCases {
            Settings.setModule(module, visible: [.flow, .lanes, .coffee].contains(module))
        }
        guard let screen = NSScreen.main else { throw Self.failure("No GUI screen") }
        let background = NSWindow(contentRect: screen.visibleFrame, styleMask: .borderless, backing: .buffered, defer: false)
        background.isReleasedWhenClosed = false
        background.isRestorable = false
        background.hasShadow = false
        background.orderFrontRegardless()
        defer { background.close() }
        let content = PopoverContentViewController()
        _ = content.view
        content.setViewportHeight(content.preferredHeight)
        let margin = GlassPopoverPanel.contentInset
        let size = NSSize(width: PopoverStyle.width + margin * 2,
                          height: content.preferredHeight + margin * 2 + PopoverPlacement.glassArrowHeight)
        let frame = NSRect(x: floor(screen.frame.midX - size.width / 2), y: floor(screen.frame.midY - size.height / 2),
                           width: size.width, height: size.height)
        let panel = GlassPopoverPanel(content: content.view, frame: frame, style: .regular)
        defer {
            content.setPresentationActive(false)
            content.setAnimationsEnabled(false)
            panel.close()
        }
        panel.makeKeyAndOrderFront(nil)
        content.setPresentationActive(true)
        let row = content.coffeeView
        let region = NSRect(x: frame.minX, y: screen.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        func capture(_ bounds: CGRect? = nil) throws -> CGImage {
            guard panel.isVisible, let image = WattsonCaptureOwnedWindows(bounds ?? region, CGWindowID(panel.windowNumber),
                                                                          CGWindowID(background.windowNumber))
            else { throw Self.failure("Cannot capture owned windows") }
            return image
        }
        func state(_ availability: CoffeeAvailability = .ready, manual: CoffeeDuration? = nil,
                   seconds: TimeInterval? = nil, matches: [String] = [], failed: Bool = false) -> CoffeeState {
            CoffeeState(availability: availability, manual: manual,
                        deadline: seconds.map { CoffeeClock.now + $0 }, matchedIDs: matches,
                        isActive: !failed && availability == .ready && (manual != nil || !matches.isEmpty), failed: failed)
        }
        func show(_ snapshot: PowerSnapshot, _ coffee: CoffeeState) {
            content.update(snapshot: snapshot, history: [], peak: 0, degraded: false)
            row.present(coffee)
            panel.contentView?.layoutSubtreeIfNeeded()
        }
        let matrix = samples + [("automatic-charging", samples[0].1)]
        for scheme in [Settings.ColorScheme.light, .dark] {
            Settings.colorScheme = scheme
            NSApp.appearance = scheme.appearance
            panel.appearance = scheme.appearance
            background.backgroundColor = scheme == .light ? NSColor(rgb: 0xD9E2ED) : NSColor(rgb: 0x202B38)
            content.setAnimationsEnabled(false)
            for (name, snapshot) in matrix {
                let coffee: CoffeeState
                switch name {
                case "charging": coffee = state(manual: .minutes30, seconds: 1115, matches: [ids[0]])
                case "full", "automatic-charging": coffee = state(matches: [ids[0]])
                case "mixed-supply": coffee = state(manual: .indefinite, matches: [ids[0]])
                default: coffee = state(.battery)
                }
                show(snapshot, coffee)
                try await pause(0.35)
                let rect = row.convert(row.bounds, to: content.view)
                try require(!row.isHidden && rect.width == PopoverStyle.contentWidth && content.view.bounds.contains(rect),
                            "Coffee row clipped in \(name): \(rect)")
                try Self.save(capture(), to: output.appendingPathComponent("\(scheme.rawValue)-\(name).png"))
            }
        }
        let variations: [(String, CoffeeState)] = [
            ("idle", state()), ("failed", state(matches: [ids[0]], failed: true)),
            ("locked", state(.locked)), ("unknown", state(.unknown)),
            ("reduce-motion", state(manual: .hour, seconds: 3599, matches: ids)),
        ]
        for (name, coffee) in variations {
            show(samples[0].1, coffee)
            row.present(coffee, pour: name == "reduce-motion")
            try await pause(0.2)
            try require(!row.isPouringForTest && animationCount(row.layer) == 0, "Unexpected motion: \(name)")
            try Self.save(capture(), to: output.appendingPathComponent("\(name).png"))
        }
        show(samples[0].1, state())
        content.setAnimationsEnabled(true)
        try await pause(0.55)
        let rowFrame = row.convert(row.bounds, to: nil)
        let scale = panel.backingScaleFactor
        let crop = CGRect(x: (rowFrame.minX - 10) * scale, y: (frame.height - rowFrame.maxY - 4) * scale,
                          width: (rowFrame.width + 20) * scale, height: (rowFrame.height + 8) * scale).integral
        // Pause only the row's local CA clock for the detail movie. Every
        // sample is a fresh WindowServer image, never an interpolated frame.
        func recordDetail(_ bounds: CGRect, refill: Bool) async throws -> [String: Any] {
            guard let layer = row.layer else { throw Self.failure("Missing coffee layer") }
            let directory = frames.appendingPathComponent(refill ? "refill" : "detail")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let matches = [ids[0]]
            let duration: CoffeeDuration = refill ? .hour : .minutes30
            let total = duration.seconds!
            // Start with the cup at rest for this fixture, independent of the previous movie.
            row.setAnimationsEnabled(false)
            row.present(refill ? state(manual: .minutes30, seconds: 900, matches: matches) : state(matches: matches))
            row.setAnimationsEnabled(true)
            let initial = row.descriptionForTest
            try require(!refill || initial == "15:00", "Expected a half-full 30-minute session")
            try await pause(0.1)
            let start = CACurrentMediaTime()
            var origin = layer.convertTime(start, from: nil)
            var timestamps = [Double]()
            PopoverStyle.setAnimationSpeed(layer, multiplier: 0)
            defer { PopoverStyle.setAnimationSpeed(layer, multiplier: 1) }
            for index in 0..<240 {
                let time = Double(index) / 60
                PopoverStyle.setWithoutAnimation { layer.timeOffset = origin + time }
                if index == 30 {
                    // The production renderer converts a delayed wave's start
                    // into local time. Install it at normal speed before seeking.
                    PopoverStyle.setAnimationSpeed(layer, multiplier: 1)
                    row.present(state(manual: duration, seconds: total, matches: matches), pour: true)
                    try require(row.isPouringForTest && row.descriptionForTest == (refill ? "1:00:00" : "30:00"),
                                "Duration change did not start the expected pour")
                    PopoverStyle.setAnimationSpeed(layer, multiplier: 0)
                    origin = layer.timeOffset - time
                } else if index > 30 && index.isMultiple(of: 60) {
                    row.present(state(manual: duration, seconds: total - (time - 0.5), matches: matches))
                }
                CATransaction.flush()
                try await pause(0.055)
                timestamps.append(CACurrentMediaTime() - start)
                try autoreleasepool {
                    let image = try capture(bounds)
                    let filename = String(format: "%04d.png", index)
                    try Self.save(image, to: directory.appendingPathComponent(filename))
                    if index.isMultiple(of: 6) || (refill && (29...31).contains(index)) {
                        let prefix = refill ? "refill-" : "pour-"
                        try Self.save(image, to: output.appendingPathComponent(prefix + filename))
                    }
                }
            }
            return ["method": "WindowServer samples at 1/60 s steps of the paused production row layer, with a matching fixture countdown. Not real-time FPS.",
                    "initialReadout": initial, "requestedSeconds": total, "selectionFrame": 30,
                    "movieFPS": 60, "sourceFrameCount": timestamps.count, "wallClockSeconds": timestamps]
        }
        func recordPanel() async throws -> [String: Any] {
            let fps = 30, seconds = 17
            let matches = ids
            var times = [Double](), turns = [[String: Any]](), previousID: String?
            var pourFrames = 0
            let automatic = state(matches: matches)
            // Capture live frames first. Compressing or writing files while
            // recording can stall the guest's compositor and main run loop.
            var captures = [CGImage]()
            row.present(automatic)
            try await pause(0.1)
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.latencyCritical, .userInitiatedAllowingIdleSystemSleep], reason: "Sample WindowServer timestamps"
            )
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let start = CACurrentMediaTime()
            var nextFrame = 0, manualStarted = false, manualStopped = false, lastSecond = -1
            while nextFrame < seconds * fps {
                let wait = start + Double(nextFrame) / Double(fps) - CACurrentMediaTime()
                try await pause(max(0.001, wait))
                let elapsed = CACurrentMediaTime() - start
                if elapsed >= Double(seconds) { break }
                if !manualStarted && elapsed >= 0.5 {
                    manualStarted = true
                    row.present(state(manual: .minutes30, seconds: 1800, matches: matches), pour: true)
                }
                if !manualStopped && elapsed >= 6 {
                    manualStopped = true
                    row.present(automatic)
                }
                if Int(elapsed) != lastSecond {
                    lastSecond = Int(elapsed)
                    row.update(snapshot: samples[0].1)
                }
                if row.isPouringForTest { pourFrames += 1 }
                if let id = row.displayedIDForTest, id != previousID {
                    turns.append(["id": id, "elapsed": elapsed])
                    previousID = id
                }
                times.append(elapsed)
                captures.append(try capture())
                nextFrame = max(nextFrame + 1, Int(elapsed * Double(fps)) + 1)
            }
            // Use the closest real frame for every movie timestamp. A late
            // capture may repeat a frame, but cannot speed up the animation.
            var sourceIndex = 0, used = Set<Int>()
            for index in 0..<(seconds * fps) {
                let target = Double(index) / Double(fps)
                while sourceIndex + 1 < times.count &&
                        abs(times[sourceIndex + 1] - target) < abs(times[sourceIndex] - target) {
                    sourceIndex += 1
                }
                used.insert(sourceIndex)
                try autoreleasepool {
                    let image = captures[sourceIndex]
                    let filename = String(format: "%04d.png", index)
                    try Self.save(image, to: frames.appendingPathComponent(filename))
                    if (12...98).contains(index) || (110...150).contains(index) || [175, 190, 260, 380, 509].contains(index) {
                        guard let rowImage = image.cropping(to: crop) else { throw Self.failure("Cannot crop coffee row") }
                        try Self.save(rowImage, to: output.appendingPathComponent("row-" + filename))
                    }
                    if [0, 30, 42, 95, 200, 260, 380, 509].contains(index) {
                        try Self.save(image, to: output.appendingPathComponent("panel-" + filename))
                    }
                }
            }
            print("Coffee frames: \(times.count), seconds: \(times.last ?? 0), pour: \(pourFrames), turns: \(turns)")
            fflush(stdout)
            try require(pourFrames > 0 && !row.isPouringForTest, "Pour never started or finished")
            try require(turns.compactMap { $0["id"] as? String }.prefix(5).elementsEqual(ids + [ids[0]]),
                        "Missing four-app rotation")
            try require(times.count >= seconds * 20 && times.last! > Double(seconds) - 0.2, "Insufficient live frames")
            return ["movieFPS": fps, "sourceFrameCount": times.count, "timestamps": times, "turns": turns,
                    "repeatedFrames": seconds * fps - used.count, "pourFrames": pourFrames]
        }
        let detailBounds = CGRect(x: region.minX + crop.minX / scale, y: region.minY + crop.minY / scale,
                                  width: crop.width / scale, height: crop.height / scale)
        let detail = try await recordDetail(detailBounds, refill: false)
        let full = try await recordPanel()
        let refill = try await recordDetail(detailBounds, refill: true)
        row.present(state(manual: .twoHours, seconds: 7200, matches: ids), pour: true)
        try await pause(0.15)
        Settings.setModule(.coffee, visible: false)
        try require(row.isHidden && !row.hasScheduledWorkForTest && animationCount(row.layer) == 0, "Hidden row still active")
        Settings.setModule(.coffee, visible: true)
        try await pause(0.1)
        try require(!row.isHidden && row.hasScheduledWorkForTest, "Visible timer did not resume")
        content.setPresentationActive(false)
        content.setAnimationsEnabled(false)
        panel.orderOut(nil)
        background.orderOut(nil)
        try await pause(1)
        let before = try usage()
        try await pause(11)
        let after = try usage()
        try require(!panel.isVisible && !row.hasScheduledWorkForTest && animationCount(row.layer) == 0,
                    "Hidden panel retained work")
        let elapsed = after.time - before.time
        let evidence: [String: Any] = [
            "method": "WindowServer composite of production GlassPopoverPanel and PopoverContentViewController. Fixture power and app matches, verified Codex artwork and guest system app icons. Real-time panel, stepped close-up.",
            "panel": full, "detail": detail, "refill": refill, "scale": scale,
            "rowCrop": NSStringFromRect(crop), "matrix": matrix.map { $0.0 }, "additional": variations.map { $0.0 },
            "hidden": ["seconds": elapsed, "processCPUPercent": (after.cpu - before.cpu) / elapsed * 100,
                       "rssBytesBefore": before.rss, "rssBytesAfter": after.rss,
                       "rowWorkScheduled": row.hasScheduledWorkForTest, "rowAnimations": animationCount(row.layer),
                       "scope": "UI probe process after orderOut. No hardware sampler or keep-awake service."],
        ]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("evidence.json"))
    }

    private func usage() throws -> (time: Double, cpu: Double, rss: UInt64) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        var usage = rusage()
        try require(result == KERN_SUCCESS && getrusage(RUSAGE_SELF, &usage) == 0, "Cannot sample process usage")
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        return (CACurrentMediaTime(), cpu, info.resident_size)
    }

    nonisolated private static func save(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw Self.failure("Cannot open \(url.lastPathComponent)") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Self.failure("Cannot write \(url.lastPathComponent)") }
    }

    private func animationCount(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        return (layer.animationKeys()?.count ?? 0) + animationCount(layer.mask)
            + (layer.sublayers ?? []).reduce(0) { $0 + animationCount($1) }
    }

    private func pause(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private func require(_ ok: Bool, _ message: String) throws { if !ok { throw Self.failure(message) } }
    nonisolated private static func failure(_ message: String) -> NSError {
        NSError(domain: "CoffeeProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
