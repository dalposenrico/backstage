import AppKit
import Carbon.HIToolbox
import Foundation

/// Manages the customizable Spotlight search shortcut (default: ⌥⌘G).
/// Registers both a Carbon global hotkey (works across macOS without requiring
/// Accessibility permissions) and a Cocoa local keyDown monitor inside the app.
@MainActor
final class SpotlightHotkeyManager: ObservableObject {
    static weak var shared: SpotlightHotkeyManager?

    private static let enabledDefaultsKey = "spotlightSearchEnabled"
    private static let globalDefaultsKey = "spotlightSearchGlobalEnabled"
    private static let keyDefaultsKey = "spotlightSearchKey"
    private static let commandDefaultsKey = "spotlightSearchCommand"
    private static let optionDefaultsKey = "spotlightSearchOption"
    private static let shiftDefaultsKey = "spotlightSearchShift"
    private static let controlDefaultsKey = "spotlightSearchControl"

    private static let hotKeySignature = OSType(0x47565350) // 'GVSP'
    private static let hotKeyIDValue: UInt32 = 1

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledDefaultsKey)
            reinstallHotkeys()
            if !isEnabled && defaults === UserDefaults.standard {
                SpotlightPanelPresenter.shared.deactivate()
            }
        }
    }

    @Published var isGlobal: Bool {
        didSet {
            defaults.set(isGlobal, forKey: Self.globalDefaultsKey)
            reinstallHotkeys()
        }
    }

    @Published var key: String {
        didSet {
            let sanitized = Self.sanitizeKey(key)
            if sanitized != key {
                key = sanitized
                return
            }
            defaults.set(key, forKey: Self.keyDefaultsKey)
            reinstallHotkeys()
        }
    }

    @Published var useCommand: Bool {
        didSet {
            defaults.set(useCommand, forKey: Self.commandDefaultsKey)
            reinstallHotkeys()
        }
    }

    @Published var useOption: Bool {
        didSet {
            defaults.set(useOption, forKey: Self.optionDefaultsKey)
            reinstallHotkeys()
        }
    }

    @Published var useShift: Bool {
        didSet {
            defaults.set(useShift, forKey: Self.shiftDefaultsKey)
            reinstallHotkeys()
        }
    }

    @Published var useControl: Bool {
        didSet {
            defaults.set(useControl, forKey: Self.controlDefaultsKey)
            reinstallHotkeys()
        }
    }

    private let defaults: UserDefaults
    private var carbonHotKeyRef: EventHotKeyRef?
    private var carbonEventHandlerRef: EventHandlerRef?
    private var localMonitor: Any?
    private var isPausedForRecording = false
    var onTrigger: (() -> Void)?

    init(defaults: UserDefaults = .standard, installMonitors: Bool = true) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Self.enabledDefaultsKey) as? Bool ?? true
        self.isGlobal = defaults.object(forKey: Self.globalDefaultsKey) as? Bool ?? true
        self.key = Self.sanitizeKey(defaults.string(forKey: Self.keyDefaultsKey) ?? "g")
        self.useCommand = defaults.object(forKey: Self.commandDefaultsKey) as? Bool ?? true
        self.useOption = defaults.object(forKey: Self.optionDefaultsKey) as? Bool ?? true
        self.useShift = defaults.object(forKey: Self.shiftDefaultsKey) as? Bool ?? false
        self.useControl = defaults.object(forKey: Self.controlDefaultsKey) as? Bool ?? false

        if defaults === UserDefaults.standard {
            Self.shared = self
        }
        if installMonitors && isEnabled {
            installHotkeys()
        }
    }

    deinit {
        if let carbonHotKeyRef { UnregisterEventHotKey(carbonHotKeyRef) }
        if let carbonEventHandlerRef { RemoveEventHandler(carbonEventHandlerRef) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    var hasActiveHotkeys: Bool {
        carbonHotKeyRef != nil || localMonitor != nil
    }

    var shortcutDisplayString: String {
        var parts = ""
        if useControl { parts += "⌃" }
        if useOption { parts += "⌥" }
        if useShift { parts += "⇧" }
        if useCommand { parts += "⌘" }
        parts += Self.displayName(for: key)
        return parts
    }

    func updateShortcut(
        key: String,
        useCommand: Bool,
        useOption: Bool,
        useShift: Bool,
        useControl: Bool
    ) {
        let sanitized = Self.sanitizeKey(key)
        guard !sanitized.isEmpty else { return }
        self.useCommand = useCommand
        self.useOption = useOption
        self.useShift = useShift
        self.useControl = useControl
        self.key = sanitized
    }

    func resetToDefaults() {
        isEnabled = true
        isGlobal = true
        useCommand = true
        useOption = true
        useShift = false
        useControl = false
        key = "g"
    }

    func setPausedForRecording(_ paused: Bool) {
        isPausedForRecording = paused
        if paused {
            uninstallCarbonHotKey()
        } else if isEnabled {
            reinstallHotkeys()
        }
    }

    func triggerSpotlight() {
        guard isEnabled, !isPausedForRecording else { return }
        if let onTrigger {
            onTrigger()
        } else {
            SpotlightPanelPresenter.shared.toggle()
        }
    }

    // MARK: - Key Parsing & Formatting

    static func sanitizeKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return "g" }
        if ["space", "return", "enter", "tab", "escape", "esc"].contains(trimmed) {
            return trimmed
        }
        if trimmed.hasPrefix("f"), let num = Int(trimmed.dropFirst()), (1...12).contains(num) {
            return trimmed
        }
        return String(trimmed.prefix(1))
    }

    static func displayName(for key: String) -> String {
        switch key.lowercased() {
        case "space": return "Space"
        case "return", "enter": return "↩"
        case "tab": return "⇥"
        case "escape", "esc": return "⎋"
        default: return key.uppercased()
        }
    }

    static func keyString(from event: NSEvent) -> String? {
        switch Int(event.keyCode) {
        case kVK_Space: return "space"
        case kVK_F1: return "f1"
        case kVK_F2: return "f2"
        case kVK_F3: return "f3"
        case kVK_F4: return "f4"
        case kVK_F5: return "f5"
        case kVK_F6: return "f6"
        case kVK_F7: return "f7"
        case kVK_F8: return "f8"
        case kVK_F9: return "f9"
        case kVK_F10: return "f10"
        case kVK_F11: return "f11"
        case kVK_F12: return "f12"
        default:
            if let chars = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               let first = chars.first,
               KeyCodeHelper.keyCode(for: String(first)) != nil {
                return String(first)
            }
            return nil
        }
    }

    static func isFunctionKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        guard lower.hasPrefix("f"), let num = Int(lower.dropFirst()) else { return false }
        return (1...12).contains(num)
    }

    // MARK: - Hotkey Registration

    private func reinstallHotkeys() {
        uninstallHotkeys()
        if isEnabled && !isPausedForRecording {
            installHotkeys()
        }
    }

    private func installHotkeys() {
        if isGlobal {
            installCarbonHotKey()
        }

        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled, !self.isPausedForRecording else { return event }
                guard let targetKeyCode = KeyCodeHelper.keyCode(for: self.key) else { return event }
                if event.keyCode == UInt16(targetKeyCode) {
                    let hasCmd = event.modifierFlags.contains(.command)
                    let hasOpt = event.modifierFlags.contains(.option)
                    let hasShift = event.modifierFlags.contains(.shift)
                    let hasCtrl = event.modifierFlags.contains(.control)
                    if hasCmd == self.useCommand &&
                       hasOpt == self.useOption &&
                       hasShift == self.useShift &&
                       hasCtrl == self.useControl {
                        self.triggerSpotlight()
                        return nil
                    }
                }
                return event
            }
        }
    }

    private func installCarbonHotKey() {
        guard let targetKeyCode = KeyCodeHelper.keyCode(for: key) else { return }

        if carbonEventHandlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )

            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, eventRef, _ -> OSStatus in
                    guard let eventRef else { return OSStatus(eventNotHandledErr) }
                    var hotKeyID = EventHotKeyID()
                    let paramStatus = GetEventParameter(
                        eventRef,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hotKeyID
                    )
                    if paramStatus == noErr && hotKeyID.signature == SpotlightHotkeyManager.hotKeySignature {
                        DispatchQueue.main.async {
                            SpotlightHotkeyManager.shared?.triggerSpotlight()
                        }
                        return noErr
                    }
                    return OSStatus(eventNotHandledErr)
                },
                1,
                &eventType,
                nil,
                &carbonEventHandlerRef
            )

            if status != noErr {
                return
            }
        }

        var modifiers: UInt32 = 0
        if useCommand { modifiers |= UInt32(cmdKey) }
        if useOption { modifiers |= UInt32(optionKey) }
        if useShift { modifiers |= UInt32(shiftKey) }
        if useControl { modifiers |= UInt32(controlKey) }

        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyIDValue)
        let regStatus = RegisterEventHotKey(
            UInt32(targetKeyCode),
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if regStatus == noErr {
            carbonHotKeyRef = ref
        }
    }

    private func uninstallCarbonHotKey() {
        if let carbonHotKeyRef {
            UnregisterEventHotKey(carbonHotKeyRef)
            self.carbonHotKeyRef = nil
        }
        if let carbonEventHandlerRef {
            RemoveEventHandler(carbonEventHandlerRef)
            self.carbonEventHandlerRef = nil
        }
    }

    private func uninstallHotkeys() {
        uninstallCarbonHotKey()
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}
