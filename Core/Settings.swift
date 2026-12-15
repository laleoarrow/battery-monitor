import Foundation
import CoreFoundation

/// Preferences that more than one surface reads. The popover writes them; the
/// status item listens and redraws.
enum Settings {
    /// Stable persisted values for Wattson's own menu-bar glyph. A typed enum
    /// keeps unknown future values from leaking into rendering code.
    enum MenuBarIconStyle: String, CaseIterable {
        case wattson
        case native
        case native27

        var title: String {
            switch self {
            case .wattson: return "Wattson"
            case .native: return "macOS 26"
            case .native27: return "macOS 27"
            }
        }

        var identifierSuffix: String {
            switch self {
            case .wattson: return "wattson"
            case .native: return "macos"
            case .native27: return "macos27"
            }
        }

        var embedsPercentage: Bool { self == .native27 }
    }

    enum LiquidGlassStyle: String, CaseIterable {
        case regular
        case clear
    }

    enum ColorScheme: String, CaseIterable {
        case system, light, dark

        var title: String {
            switch self {
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
            }
        }
    }

    enum CountdownStyle: String, CaseIterable {
        case glass, line, digits

        var title: String {
            switch self {
            case .glass: return "Glass"
            case .line: return "Line"
            case .digits: return "Digits Only"
            }
        }
    }

    enum ScrollbarStyle: String, CaseIterable {
        case hidden, simple, flow

        var title: String {
            switch self {
            case .hidden: return "Hidden"
            case .simple: return "Simple"
            case .flow: return "Flow"
            }
        }
    }

    /// Branding inside Wattson only, independent of the system and menu-bar icons.
    enum InAppLogoStyle: String, CaseIterable {
        case color
        case clear
    }

    /// Applied at launch only. Hidden preserves the menu-bar-only default;
    /// visible choices use static Dock artwork, never the Finder bundle icon.
    enum DockIconStyle: String, CaseIterable {
        case hidden
        case color
        case clear

        var title: String {
            switch self {
            case .hidden: return "Hidden"
            case .color: return "Color"
            case .clear: return "Clear"
            }
        }

        func imageResourceName(isDark: Bool) -> String? {
            switch self {
            case .hidden: return nil
            case .color: return "AppDockLogoColor"
            case .clear: return isDark ? "AppDockLogoClearDark" : "AppDockLogoClearLight"
            }
        }
    }

    enum Module: String, CaseIterable {
        case flow, ring, lanes, history, runtime, topProcesses, coffee
#if WATTSON_APP_STORE
        static let allCases: [Module] = [.flow, .ring, .lanes, .history, .runtime, .coffee]
#endif

        var title: String {
            switch self {
            case .flow: return "Energy Flow"
            case .ring: return "Ring Gauge"
            case .lanes: return "Power Lanes"
            case .history: return "Power History"
            case .runtime: return "Battery Time Estimate"
            case .topProcesses: return "Process Activity"
            case .coffee: return "Keep Awake"
            }
        }

        var defaultsKey: String { "popover.module.\(rawValue)" }
    }

    enum RingMetric: String, CaseIterable {
        case systemLoad, batteryPower, temperature, cycleCount
        case timeEstimate, batteryHealth, batteryVoltage, batteryCurrent
        case adapterVoltage, adapterCurrent, adapterPower, deviceOutput
        case maxCapacity, designCapacity
#if WATTSON_APP_STORE
        static let allCases: [RingMetric] = [
            .systemLoad, .batteryPower, .temperature, .cycleCount, .timeEstimate,
            .batteryVoltage, .batteryCurrent, .adapterVoltage, .adapterCurrent,
            .adapterPower, .deviceOutput, .maxCapacity, .designCapacity,
        ]
#endif

        var title: String {
            switch self {
            case .systemLoad: return "System Load"
            case .batteryPower: return "Battery Power"
            case .temperature: return "Battery Temp"
            case .cycleCount: return "Cycle Count"
            case .timeEstimate: return "Battery Time Estimate"
            case .batteryHealth: return "Battery Health"
            case .batteryVoltage: return "Battery Voltage"
            case .batteryCurrent: return "Battery Current"
            case .adapterVoltage: return "Adapter Voltage"
            case .adapterCurrent: return "Adapter Current"
            case .adapterPower: return "Adapter Power"
            case .deviceOutput: return "Device Output"
            case .maxCapacity: return "Max Capacity"
            case .designCapacity: return "Design Capacity"
            }
        }
    }

    enum Change: Equatable {
        case menuBarPercentage
        case menuBarIconStyle
        case checkForUpdatesOnLaunch
        case liquidGlassAppearance
        case liquidGlassTransparency
        case popoverArrow
        case colorScheme
        case countdownStyle
        case scrollbarStyle
        case inAppLogoStyle
        case dockIconStyle
        case module(Module)
        case moduleOrder
        case ringMetrics
        case topProcessCount
        case topProcessesCompact
        case processWhitelist
        case coffeeConfiguration
    }

    static let didChange = Notification.Name("WattsonSettingsDidChange")
    static let changeUserInfoKey = "WattsonSettingsChange"

    private static let percentageKey = "menubar.showsPercentage"
    private static let iconStyleKey = "menubar.iconStyle"
    private static let checkForUpdatesOnLaunchKey = "updates.checkOnLaunch"
    private static let liquidGlassKey = "appearance.liquidGlassEnabled"
    private static let liquidGlassStyleKey = "appearance.liquidGlassStyle"
    private static let liquidGlassTransparencyKey = "appearance.liquidGlassTransparency"
    private static let popoverArrowKey = "appearance.showPopoverArrow"
    private static let colorSchemeKey = "appearance.colorScheme"
    private static let countdownRingKey = "appearance.countdownRing"
    private static let countdownStyleKey = "appearance.countdownStyle"
    private static let scrollbarStyleKey = "appearance.scrollbarStyle"
    private static let inAppLogoStyleKey = "appearance.inAppLogoStyle"
    private static let dockIconStyleKey = "appearance.dockIconStyle"
    private static let moduleOrderKey = "popover.moduleOrder"
    private static let ringMetricsKey = "popover.ringMetrics"
    private static let topProcessCountKey = "popover.topProcessCount"
    private static let topProcessesCompactKey = "popover.topProcessesCompact"
    private static let processWhitelistKey = "popover.processWhitelist"
    private static let coffeeAutomaticKey = "coffee.automaticMode"
    private static let coffeeBundleIDsKey = "coffee.bundleIDs"
#if DEBUG
    private static var testDefaults: UserDefaults?
#endif

    // Each typed getter owns its fallback; no second default table is needed.
    private static var defaults: UserDefaults {
#if DEBUG
        return testDefaults ?? .standard
#else
        return .standard
#endif
    }

    /// Matches the system battery's "Show Percentage". On by default.
    static var showsMenuBarPercentage: Bool {
        get { defaults.object(forKey: percentageKey) as? Bool ?? true }
        set {
            guard showsMenuBarPercentage != newValue else { return }
            defaults.set(newValue, forKey: percentageKey)
            postChange(.menuBarPercentage)
        }
    }

    /// Defaults to Wattson's existing artwork so an upgrade never changes the
    /// menu-bar appearance without the user's choice.
    static var menuBarIconStyle: MenuBarIconStyle {
        get {
            guard let rawValue = defaults.string(forKey: iconStyleKey) else {
                return .wattson
            }
            return MenuBarIconStyle(rawValue: rawValue) ?? .wattson
        }
        set {
            guard menuBarIconStyle != newValue else { return }
            defaults.set(newValue.rawValue, forKey: iconStyleKey)
            postChange(.menuBarIconStyle)
        }
    }

    /// Checks the stable GitHub release once per process launch. This is on by
    /// default, matching the conventional behavior of native Mac apps, and it
    /// never downloads or installs an update without a separate user action.
    static var checksForUpdatesOnLaunch: Bool {
        get { defaults.object(forKey: checkForUpdatesOnLaunchKey) as? Bool ?? true }
        set {
            guard checksForUpdatesOnLaunch != newValue else { return }
            defaults.set(newValue, forKey: checkForUpdatesOnLaunchKey)
            postChange(.checkForUpdatesOnLaunch)
        }
    }

    /// Opt-in presentation only. Upgrades retain the 4.0.0 appearance, including
    /// the materials supplied by the operating system in that version.
    static var liquidGlassEnabled: Bool {
        get { defaults.object(forKey: liquidGlassKey) as? Bool ?? false }
        set {
            guard liquidGlassEnabled != newValue else { return }
            defaults.set(newValue, forKey: liquidGlassKey)
            postChange(.liquidGlassAppearance)
        }
    }

    /// The popup background choice survives turning glass off or using an
    /// older macOS version. Unknown values retain the more legible default.
    static var liquidGlassStyle: LiquidGlassStyle {
        get {
            guard let value = defaults.string(forKey: liquidGlassStyleKey) else {
                return .regular
            }
            return LiquidGlassStyle(rawValue: value) ?? .regular
        }
        set {
            guard liquidGlassStyle != newValue else { return }
            defaults.set(newValue.rawValue, forKey: liquidGlassStyleKey)
            postChange(.liquidGlassAppearance)
        }
    }

    /// Relative background transparency: 0 is solid, 1 retains native glass.
    /// The default adds no fill, preserving the existing material on upgrade.
    static var liquidGlassTransparency: Double {
        get {
            guard let value = defaults.object(forKey: liquidGlassTransparencyKey) as? Double,
                  value.isFinite else { return 1 }
            return min(max(value, 0), 1)
        }
        set {
            guard newValue.isFinite else { return }
            let value = min(max(newValue, 0), 1)
            guard liquidGlassTransparency != value else { return }
            defaults.set(value, forKey: liquidGlassTransparencyKey)
            postChange(.liquidGlassTransparency)
        }
    }

    /// The Liquid Glass popup keeps its menu-bar arrow unless explicitly hidden.
    /// Retain the choice when switching to Classic or an older macOS version.
    static var showPopoverArrow: Bool {
        get { defaults.object(forKey: popoverArrowKey) as? Bool ?? true }
        set {
            guard showPopoverArrow != newValue else { return }
            defaults.set(newValue, forKey: popoverArrowKey)
            postChange(.popoverArrow)
        }
    }

    /// Independent of glass materials; System follows macOS without an override.
    static var colorScheme: ColorScheme {
        get {
            guard let value = defaults.string(forKey: colorSchemeKey) else { return .system }
            return ColorScheme(rawValue: value) ?? .system
        }
        set {
            guard colorScheme != newValue else { return }
            defaults.set(newValue.rawValue, forKey: colorSchemeKey)
            postChange(.colorScheme)
        }
    }

    /// Only the popup's scrollbar changes; scrolling and body layout stay intact.
    static var countdownStyle: CountdownStyle {
        get {
            guard let value = defaults.string(forKey: countdownStyleKey) else { return .line }
            if value == "ring" { return .digits }
            return CountdownStyle(rawValue: value) ?? .line
        }
        set {
            guard countdownStyle != newValue else { return }
            // Preserve the former Ring preset when changing only its center.
            if defaults.string(forKey: countdownStyleKey) == "ring" {
                defaults.set(countdownRing, forKey: countdownRingKey)
            }
            defaults.set(newValue.rawValue, forKey: countdownStyleKey)
            postChange(.countdownStyle)
        }
    }

    static var countdownRing: Bool {
        get {
            (defaults.object(forKey: countdownRingKey) as? Bool)
                ?? (defaults.string(forKey: countdownStyleKey) == "ring")
        }
        set {
            guard countdownRing != newValue else { return }
            defaults.set(newValue, forKey: countdownRingKey)
            postChange(.countdownStyle)
        }
    }

    static var scrollbarStyle: ScrollbarStyle {
        get {
            guard let value = defaults.string(forKey: scrollbarStyleKey) else { return .flow }
            return ScrollbarStyle(rawValue: value) ?? .flow
        }
        set {
            guard scrollbarStyle != newValue else { return }
            defaults.set(newValue.rawValue, forKey: scrollbarStyleKey)
            postChange(.scrollbarStyle)
        }
    }

    static var inAppLogoStyle: InAppLogoStyle {
        get {
            guard let value = defaults.string(forKey: inAppLogoStyleKey) else { return .color }
            return InAppLogoStyle(rawValue: value) ?? .color
        }
        set {
            guard inAppLogoStyle != newValue else { return }
            defaults.set(newValue.rawValue, forKey: inAppLogoStyleKey)
            postChange(.inAppLogoStyle)
        }
    }

    static var dockIconStyle: DockIconStyle {
        get {
            guard let value = defaults.string(forKey: dockIconStyleKey) else { return .hidden }
            return DockIconStyle(rawValue: value) ?? .hidden
        }
        set {
            guard dockIconStyle != newValue else { return }
            defaults.set(newValue.rawValue, forKey: dockIconStyleKey)
            postChange(.dockIconStyle)
        }
    }

    /// Keep the saved choice when moving between OS versions; never simulate
    /// native Liquid Glass on systems that do not provide it.
    static var usesLiquidGlass: Bool {
        if #available(macOS 26.0, *) { return liquidGlassEnabled }
        return false
    }

    /// Lands both dimensions of a complete menu-bar appearance before either
    /// existing notification is posted. Settings surfaces can therefore move
    /// between style/percentage combinations without observers briefly selecting an
    /// intermediate icon/percentage combination.
    static func setMenuBarAppearance(
        iconStyle: MenuBarIconStyle,
        showsPercentage: Bool
    ) {
        let iconStyleChanged = menuBarIconStyle != iconStyle
        let percentageChanged = showsMenuBarPercentage != showsPercentage
        guard iconStyleChanged || percentageChanged else { return }

        defaults.set(iconStyle.rawValue, forKey: iconStyleKey)
        defaults.set(showsPercentage, forKey: percentageKey)
        if iconStyleChanged { postChange(.menuBarIconStyle) }
        if percentageChanged { postChange(.menuBarPercentage) }
    }

    /// Keep hidden modules in the saved order so showing one restores its position.
    /// Reading older or malformed preferences never rewrites them.
    static var moduleOrder: [Module] {
        get {
            let saved = (defaults.array(forKey: moduleOrderKey) ?? []).compactMap { value -> Module? in
                guard let rawValue = value as? String else { return nil }
                return Module(rawValue: rawValue)
            }
            return normalizedModuleOrder(saved)
        }
        set {
            let order = normalizedModuleOrder(newValue)
            guard order != moduleOrder else { return }
            defaults.set(order.map(\.rawValue), forKey: moduleOrderKey)
            postChange(.moduleOrder)
        }
    }

    private static func normalizedModuleOrder(_ order: [Module]) -> [Module] {
        var seen = Set<Module>()
        return (order + Module.allCases).filter { Module.allCases.contains($0) && seen.insert($0).inserted }
    }

    static let defaultRingMetrics: [RingMetric] = [
        .systemLoad, .batteryPower, .temperature, .cycleCount,
    ]

    /// Keep selection order so a fifth choice replaces the oldest selected
    /// metric. Unknown names are ignored without rewriting preferences.
    static var ringMetrics: [RingMetric] {
        get {
            guard let values = defaults.object(forKey: ringMetricsKey) as? [String] else {
                return defaultRingMetrics
            }
            var seen = Set<RingMetric>()
            let selected = values.compactMap(RingMetric.init(rawValue:))
                .filter { RingMetric.allCases.contains($0) && seen.insert($0).inserted }
            return Array(selected.suffix(4))
        }
        set {
            var seen = Set<RingMetric>()
            let values = Array(newValue.filter { RingMetric.allCases.contains($0) && seen.insert($0).inserted }.suffix(4))
            guard ringMetrics != values else { return }
            defaults.set(values.map(\.rawValue), forKey: ringMetricsKey)
            postChange(.ringMetrics)
        }
    }

    static func isModuleVisible(_ module: Module) -> Bool {
        Module.allCases.contains(module) && (defaults.object(forKey: module.defaultsKey) as? Bool ?? true)
    }

    enum CoffeeAutomaticMode: String {
        case off, apps, externalPower
    }

    static var coffeeAutomaticMode: CoffeeAutomaticMode {
        get {
            if let mode = defaults.string(forKey: coffeeAutomaticKey) {
                return CoffeeAutomaticMode(rawValue: mode) ?? .off
            }
            return defaults.bool(forKey: "coffee.automaticEnabled") ? .apps : .off
        }
        set {
            guard coffeeAutomaticMode != newValue else { return }
            defaults.set(newValue.rawValue, forKey: coffeeAutomaticKey)
            postChange(.coffeeConfiguration)
        }
    }

    /// An empty list means the user removed the last app.
    static var coffeeBundleIDs: [String] {
        get {
            normalizedCoffeeBundleIDs(defaults.stringArray(forKey: coffeeBundleIDsKey) ?? ["com.openai.codex"])
        }
        set {
            let ids = normalizedCoffeeBundleIDs(newValue)
            guard ids != coffeeBundleIDs else { return }
            defaults.set(ids, forKey: coffeeBundleIDsKey)
            postChange(.coffeeConfiguration)
        }
    }

    private static func normalizedCoffeeBundleIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Number of ranked processes shown in the independent energy module.
    static var topProcessCount: Int {
        get {
            guard let stored = defaults.object(forKey: topProcessCountKey) as? NSNumber,
                  CFGetTypeID(stored) != CFBooleanGetTypeID(),
                  let value = stored as? Int else { return 3 }
            return min(max(value, 1), 10)
        }
        set {
            let value = min(max(newValue, 1), 10)
            guard topProcessCount != value else { return }
            defaults.set(value, forKey: topProcessCountKey)
            postChange(.topProcessCount)
        }
    }

    static var topProcessesCompact: Bool {
        get { defaults.object(forKey: topProcessesCompactKey) as? Bool ?? false }
        set {
            guard topProcessesCompact != newValue else { return }
            defaults.set(newValue, forKey: topProcessesCompactKey)
            postChange(.topProcessesCompact)
        }
    }

    /// Rules hide matching names from Process Activity without changing sampling.
    static var processWhitelist: [ProcessWhitelistRule] {
        get {
            guard let data = defaults.data(forKey: processWhitelistKey),
                  let rules = try? JSONDecoder().decode([ProcessWhitelistRule].self, from: data) else {
                return []
            }
            return normalizedProcessWhitelist(rules)
        }
        set {
            let rules = normalizedProcessWhitelist(newValue)
            guard rules != processWhitelist,
                  let data = try? JSONEncoder().encode(rules) else { return }
            defaults.set(data, forKey: processWhitelistKey)
            postChange(.processWhitelist)
        }
    }

    static func addProcessToWhitelist(named name: String) {
        processWhitelist += [ProcessWhitelistRule(pattern: name, mode: .exact)]
    }

    private static func normalizedProcessWhitelist(_ rules: [ProcessWhitelistRule]) -> [ProcessWhitelistRule] {
        var normalized: [ProcessWhitelistRule] = []
        for rule in rules where rule.validationMessage == nil && !normalized.contains(rule) {
            normalized.append(rule)
        }
        return normalized
    }

    static func setModule(_ module: Module, visible: Bool) {
        guard isModuleVisible(module) != visible else { return }
        defaults.set(visible, forKey: module.defaultsKey)
        postChange(.module(module))
    }

    private static func postChange(_ change: Change) {
        NotificationCenter.default.post(
            name: didChange,
            object: nil,
            userInfo: [changeUserInfoKey: change]
        )
    }

#if DEBUG
    static func configureForTest(defaults: UserDefaults) {
        testDefaults = defaults
    }

    static func resetTestConfiguration() {
        testDefaults = nil
    }
#endif
}
