import SwiftUI

enum AppearanceMode: String, CaseIterable {
    case system = "System"
    case dark   = "Dark"
    case light  = "Light"

    var colorSchemeOverride: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max.fill"
        case .dark:   return "moon.fill"
        }
    }

    // Cycles system → dark → light → system
    var next: AppearanceMode {
        switch self {
        case .system: return .dark
        case .dark:   return .light
        case .light:  return .system
        }
    }
}

enum PetPuckSize: String, CaseIterable, Identifiable {
    case small = "small"
    case medium = "medium"
    case large = "large"
    case extraLarge = "extraLarge"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small (52 pt)"
        case .medium: return "Medium (72 pt)"
        case .large: return "Large (96 pt)"
        case .extraLarge: return "Extra Large (128 pt)"
        }
    }

    var dimension: CGFloat {
        switch self {
        case .small: return 52
        case .medium: return 72
        case .large: return 96
        case .extraLarge: return 128
        }
    }

    var iconDimension: CGFloat {
        switch self {
        case .small: return 48
        case .medium: return 66
        case .large: return 88
        case .extraLarge: return 118
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .small: return 11
        case .medium: return 15
        case .large: return 20
        case .extraLarge: return 26
        }
    }

    var dotSize: CGFloat {
        switch self {
        case .small: return 10
        case .medium: return 13
        case .large: return 16
        case .extraLarge: return 20
        }
    }

    var dotOffset: (x: CGFloat, y: CGFloat) {
        switch self {
        case .small: return (17, -17)
        case .medium: return (24, -24)
        case .large: return (31, -31)
        case .extraLarge: return (40, -40)
        }
    }

    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .extraLarge: return "Extra Large"
        }
    }

    var cueIconSize: CGFloat {
        switch self {
        case .small: return 11
        case .medium: return 15
        case .large: return 19
        case .extraLarge: return 24
        }
    }

    var cubeSize: CGFloat {
        switch self {
        case .small: return 42
        case .medium: return 48
        case .large: return 54
        case .extraLarge: return 64
        }
    }

    var cubeCornerRadius: CGFloat {
        switch self {
        case .small: return 11
        case .medium: return 13
        case .large: return 15
        case .extraLarge: return 18
        }
    }

    func capsuleWidth(hasPhase: Bool) -> CGFloat {
        // Keep width compact and consistent so it does NOT extend too much horizontally
        switch self {
        case .small: return 246
        case .medium: return 284
        case .large: return 324
        case .extraLarge: return 364
        }
    }

    var capsuleWidth: CGFloat {
        capsuleWidth(hasPhase: false)
    }

    func capsuleHeight(hasPhase: Bool) -> CGFloat {
        if hasPhase {
            // Expands vertically with the phase ticker below
            switch self {
            case .small: return 52
            case .medium: return 60
            case .large: return 70
            case .extraLarge: return 80
            }
        } else {
            // Compact single row when phase is unknown ("smaller floating pill")
            switch self {
            case .small: return 34
            case .medium: return 38
            case .large: return 44
            case .extraLarge: return 50
            }
        }
    }

    var capsuleHeight: CGFloat {
        capsuleHeight(hasPhase: false)
    }

    var singleRowControlHeight: CGFloat {
        switch self {
        case .small: return 30
        case .medium: return 34
        case .large: return 38
        case .extraLarge: return 42
        }
    }

    var capsuleTitleFontSize: CGFloat {
        switch self {
        case .small: return 12
        case .medium: return 13
        case .large: return 14.5
        case .extraLarge: return 16
        }
    }

    var capsuleSubtitleFontSize: CGFloat {
        switch self {
        case .small: return 9.5
        case .medium: return 10
        case .large: return 11
        case .extraLarge: return 12.5
        }
    }

    func totalCollapsedWidth(hasIcon: Bool, hasPhase: Bool = false) -> CGFloat {
        let width = capsuleWidth(hasPhase: hasPhase)
        return hasIcon ? (dimension + width + 8) : width
    }

    func totalCollapsedHeight(hasIcon: Bool, hasPhase: Bool = false) -> CGFloat {
        let h = capsuleHeight(hasPhase: hasPhase)
        return hasIcon ? max(dimension, h) : h
    }
}

enum AutoOffloadAge: String, CaseIterable, Identifiable {
    case oneMonth = "1 month"
    case threeMonths = "3 months"
    case sixMonths = "6 months"
    case oneYear = "1 year"

    var id: String { rawValue }
    var title: String { rawValue }

    var days: Int {
        switch self {
        case .oneMonth: return 30
        case .threeMonths: return 90
        case .sixMonths: return 180
        case .oneYear: return 365
        }
    }

    var timeInterval: TimeInterval {
        Double(days) * 86_400
    }
}

class SettingsStore: ObservableObject {
    static weak var shared: SettingsStore?
    private let defaults: UserDefaults

    @Published var appearanceMode: AppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode") }
    }
    @Published var isAutoOffloadEnabled: Bool {
        didSet { UserDefaults.standard.set(isAutoOffloadEnabled, forKey: "isAutoOffloadEnabled") }
    }
    @Published var autoOffloadThreshold: AutoOffloadAge {
        didSet { UserDefaults.standard.set(autoOffloadThreshold.rawValue, forKey: "autoOffloadThreshold") }
    }
    @Published var sidebarWidth: CGFloat {
        didSet { UserDefaults.standard.set(Double(sidebarWidth), forKey: "sidebarWidth") }
    }
    @Published var showInlineWaveforms: Bool {
        didSet { UserDefaults.standard.set(showInlineWaveforms, forKey: "showInlineWaveforms") }
    }
    @Published var isFloatingWidgetActive: Bool {
        didSet { defaults.set(isFloatingWidgetActive, forKey: "isFloatingWidgetActive") }
    }
    @Published var isStandaloneQuickLauncherActive: Bool {
        didSet { defaults.set(isStandaloneQuickLauncherActive, forKey: "isStandaloneQuickLauncherActive") }
    }
    @Published var isStandaloneQuickLauncherMinimized: Bool {
        didSet { defaults.set(isStandaloneQuickLauncherMinimized, forKey: "isStandaloneQuickLauncherMinimized") }
    }
    @Published var requestedSettingsTab: String? = nil
    private var storedIsMenuBarExtraEnabled: Bool

    /// Guarded manually against redundant writes because macOS `MenuBarExtra(isInserted:)`
    /// re-writes the current value via KVO on graph updates; firing `@Published` on no-op
    /// writes causes an infinite `appGraphDidChange` re-render loop.
    var isMenuBarExtraEnabled: Bool {
        get { storedIsMenuBarExtraEnabled }
        set {
            guard newValue != storedIsMenuBarExtraEnabled else { return }
            objectWillChange.send()
            storedIsMenuBarExtraEnabled = newValue
            defaults.set(newValue, forKey: "isMenuBarExtraEnabled")
        }
    }
    @Published var isFloatingWidgetPinned: Bool {
        didSet { UserDefaults.standard.set(isFloatingWidgetPinned, forKey: "isFloatingWidgetPinned") }
    }
    @Published var isFloatingWidgetCollapsed: Bool {
        didSet { UserDefaults.standard.set(isFloatingWidgetCollapsed, forKey: "isFloatingWidgetCollapsed") }
    }
    @Published var isFloatingWidgetDockedAsCube: Bool {
        didSet { UserDefaults.standard.set(isFloatingWidgetDockedAsCube, forKey: "isFloatingWidgetDockedAsCube") }
    }
    @Published var floatingWidgetDockSide: String {
        didSet { UserDefaults.standard.set(floatingWidgetDockSide, forKey: "floatingWidgetDockSide") }
    }
    @Published var showAppIconOnPuck: Bool {
        didSet { UserDefaults.standard.set(showAppIconOnPuck, forKey: "showAppIconOnPuck") }
    }
    @Published var showPetPuckProjectCapsule: Bool {
        didSet { UserDefaults.standard.set(showPetPuckProjectCapsule, forKey: "showPetPuckProjectCapsule") }
    }
    @Published var notifyOnAbletonReady: Bool {
        didSet { UserDefaults.standard.set(notifyOnAbletonReady, forKey: "notifyOnAbletonReady") }
    }
    @Published var petPuckSize: PetPuckSize {
        didSet {
            UserDefaults.standard.set(petPuckSize.rawValue, forKey: "petPuckSize")
            DispatchQueue.main.async {
                WindowPresenter.updateFloatingWidgetPuckSize(self.petPuckSize.dimension)
            }
        }
    }
    @Published var selectedAbletonAppPath: String {
        didSet {
            AbletonAppDetector.setSelectedAppPath(selectedAbletonAppPath)
        }
    }
    @Published var availableAbletonApps: [AbletonAppInfo] = []

    var currentSelectedAbletonApp: AbletonAppInfo? {
        guard !selectedAbletonAppPath.isEmpty else { return nil }
        if let match = availableAbletonApps.first(where: { $0.path == selectedAbletonAppPath }) {
            return match
        }
        return AbletonAppDetector.appInfo(for: URL(fileURLWithPath: selectedAbletonAppPath))
    }

    func refreshAvailableAbletonApps() {
        Task.detached(priority: .userInitiated) {
            let apps = AbletonAppDetector.discoverInstalledApps()
            await MainActor.run {
                self.availableAbletonApps = apps
            }
        }
    }

    func browseForAbletonApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose Ableton Live Application"
        panel.prompt = "Choose Application"
        panel.message = "Select an Ableton Live app (.app bundle) to use with goodvibrations HQ."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK, let url = panel.url {
            self.selectedAbletonAppPath = url.path
            refreshAvailableAbletonApps()
        }
    }

    init(defaults: UserDefaults = .standard, refreshApps: Bool = true) {
        self.defaults = defaults
        let rawMode  = defaults.string(forKey: "appearanceMode") ?? "system"
        let rawWidth = defaults.double(forKey: "sidebarWidth")
        let storedWaveforms = defaults.object(forKey: "showInlineWaveforms") as? Bool

        appearanceMode = AppearanceMode(rawValue: rawMode) ?? .system
        sidebarWidth   = rawWidth > 0 ? CGFloat(rawWidth) : 260
        showInlineWaveforms = storedWaveforms ?? true

        isAutoOffloadEnabled = defaults.bool(forKey: "isAutoOffloadEnabled")
        let rawAutoAge = defaults.string(forKey: "autoOffloadThreshold") ?? "3 months"
        autoOffloadThreshold = AutoOffloadAge(rawValue: rawAutoAge) ?? .threeMonths

        if let storedActive = defaults.object(forKey: "isFloatingWidgetActive") as? Bool {
            isFloatingWidgetActive = storedActive
        } else {
            isFloatingWidgetActive = true
        }

        if let storedStandaloneLauncher = defaults.object(forKey: "isStandaloneQuickLauncherActive") as? Bool {
            isStandaloneQuickLauncherActive = storedStandaloneLauncher
        } else {
            isStandaloneQuickLauncherActive = false
        }

        if let storedStandaloneMinimized = defaults.object(forKey: "isStandaloneQuickLauncherMinimized") as? Bool {
            isStandaloneQuickLauncherMinimized = storedStandaloneMinimized
        } else {
            isStandaloneQuickLauncherMinimized = false
        }

        if let storedMenuBar = defaults.object(forKey: "isMenuBarExtraEnabled") as? Bool {
            storedIsMenuBarExtraEnabled = storedMenuBar
        } else {
            storedIsMenuBarExtraEnabled = true
        }

        if let storedPinned = defaults.object(forKey: "isFloatingWidgetPinned") as? Bool {
            isFloatingWidgetPinned = storedPinned
        } else {
            isFloatingWidgetPinned = true
        }

        if let storedCollapsed = defaults.object(forKey: "isFloatingWidgetCollapsed") as? Bool {
            isFloatingWidgetCollapsed = storedCollapsed
        } else {
            isFloatingWidgetCollapsed = true
        }

        if let storedDocked = defaults.object(forKey: "isFloatingWidgetDockedAsCube") as? Bool {
            isFloatingWidgetDockedAsCube = storedDocked
        } else {
            isFloatingWidgetDockedAsCube = false
        }

        floatingWidgetDockSide = defaults.string(forKey: "floatingWidgetDockSide") ?? "none"

        if let storedAppIcon = defaults.object(forKey: "showAppIconOnPuck") as? Bool {
            showAppIconOnPuck = storedAppIcon
        } else {
            showAppIconOnPuck = false
        }

        if let storedCapsule = defaults.object(forKey: "showPetPuckProjectCapsule") as? Bool {
            showPetPuckProjectCapsule = storedCapsule
        } else {
            showPetPuckProjectCapsule = true
        }

        if let storedNotify = defaults.object(forKey: "notifyOnAbletonReady") as? Bool {
            notifyOnAbletonReady = storedNotify
        } else {
            notifyOnAbletonReady = true
        }

        let rawPuckSize = defaults.string(forKey: "petPuckSize") ?? "medium"
        petPuckSize = PetPuckSize(rawValue: rawPuckSize) ?? .medium

        selectedAbletonAppPath = defaults.string(forKey: AbletonAppDetector.defaultsKey) ?? ""
        if defaults === UserDefaults.standard {
            Self.shared = self
        }
        if refreshApps {
            refreshAvailableAbletonApps()
        }
    }
}

