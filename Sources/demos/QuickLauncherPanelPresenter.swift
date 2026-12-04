import AppKit
import SwiftUI

@MainActor
final class QuickLauncherPanelPresenter: NSObject, NSWindowDelegate {
    enum PresentationMode: Equatable {
        case hudAnchored
        case standalone
    }

    static let shared = QuickLauncherPanelPresenter()
    nonisolated static let panelWidth: CGFloat = 330
    nonisolated static let minimizedSize = NSSize(width: 148, height: 34)

    private static let originXKey = "standaloneQuickLauncherOriginX"
    private static let originYKey = "standaloneQuickLauncherOriginY"

    private let defaults: UserDefaults
    private var panel: NSPanel?
    private(set) var mode: PresentationMode?
    private var hostedIsStandalone: Bool = false
    private var hostedIsMinimized: Bool = false
    private var openSettingsAction: (() -> Void)?

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    func registerOpenSettingsAction(_ action: @escaping () -> Void) {
        self.openSettingsAction = action
    }

    func show(launcherStore: QuickLauncherStore) {
        // When the standalone Floating Shortcuts panel is active, keep it independent
        // of the main Floating HUD instead of snapping or hiding it with the HUD.
        if mode == .standalone && panel != nil {
            panel?.orderFrontRegardless()
            return
        }
        if let settings = SettingsStore.shared, !settings.isFloatingWidgetCollapsed {
            hideHUDAnchored()
            return
        }
        guard let hudWindow = NSApp.windows.first(where: { $0.title == "goodvibrations HUD" }) else { return }
        guard hudWindow.frame.height <= 200 else {
            hideHUDAnchored()
            return
        }

        let panelWidth = Self.panelWidth
        let panelHeight = launcherStore.trayHeight
        let pillFrame = hudWindow.frame

        let screen = hudWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = pillFrame.minX + (pillFrame.width - panelWidth) / 2
        x = max(visible.minX + 8, min(x, visible.maxX - panelWidth - 8))

        var y = pillFrame.minY - panelHeight - 8
        if y < visible.minY + 8 {
            // If near bottom of screen, pop open above the pill
            y = pillFrame.maxY + 8
        }

        let frame = NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
        mode = .hudAnchored
        presentPanel(
            frame: frame,
            launcherStore: launcherStore,
            isStandalone: false,
            isMinimized: false,
            onToggleMinimize: nil,
            onClose: {
                launcherStore.isTrayOpen = false
            }
        )
    }

    func showStandalone(launcherStore: QuickLauncherStore, settings: SettingsStore) {
        let isMinimized = settings.isStandaloneQuickLauncherMinimized
        let targetSize = isMinimized
            ? Self.minimizedSize
            : NSSize(width: Self.panelWidth, height: launcherStore.trayHeight)

        let savedOrigin = restoredStandaloneOrigin()
        let targetScreen = screenContaining(origin: savedOrigin) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = Self.standaloneFrame(
            panelWidth: targetSize.width,
            panelHeight: targetSize.height,
            savedOrigin: savedOrigin,
            visibleFrame: visible
        )

        mode = .standalone
        presentPanel(
            frame: frame,
            launcherStore: launcherStore,
            isStandalone: true,
            isMinimized: isMinimized,
            onToggleMinimize: { [weak self, weak launcherStore, weak settings] in
                guard let self, let launcherStore, let settings else { return }
                self.setStandaloneMinimized(
                    !settings.isStandaloneQuickLauncherMinimized,
                    launcherStore: launcherStore,
                    settings: settings
                )
            },
            onClose: { [weak self, weak settings] in
                settings?.isStandaloneQuickLauncherActive = false
                self?.hideStandalone()
            }
        )
    }

    func setStandaloneMinimized(_ minimized: Bool, launcherStore: QuickLauncherStore, settings: SettingsStore) {
        settings.isStandaloneQuickLauncherMinimized = minimized
        guard mode == .standalone, let existing = panel else { return }

        let targetSize = minimized
            ? Self.minimizedSize
            : NSSize(width: Self.panelWidth, height: launcherStore.trayHeight)
        let visible = (existing.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newFrame = Self.resizedStandaloneFrame(
            from: existing.frame,
            to: targetSize,
            visibleFrame: visible
        )
        saveStandaloneOrigin(newFrame.origin)

        presentPanel(
            frame: newFrame,
            launcherStore: launcherStore,
            isStandalone: true,
            isMinimized: minimized,
            onToggleMinimize: { [weak self, weak launcherStore, weak settings] in
                guard let self, let launcherStore, let settings else { return }
                self.setStandaloneMinimized(
                    !settings.isStandaloneQuickLauncherMinimized,
                    launcherStore: launcherStore,
                    settings: settings
                )
            },
            onClose: { [weak self, weak settings] in
                settings?.isStandaloneQuickLauncherActive = false
                self?.hideStandalone()
            }
        )
    }

    static func standaloneFrame(
        panelWidth: CGFloat = panelWidth,
        panelHeight: CGFloat,
        savedOrigin: CGPoint?,
        visibleFrame: NSRect
    ) -> NSRect {
        let margin: CGFloat = 8
        var x: CGFloat
        var y: CGFloat
        if let savedOrigin {
            x = savedOrigin.x
            y = savedOrigin.y
        } else {
            x = visibleFrame.maxX - panelWidth - 24
            y = visibleFrame.maxY - panelHeight - 64
        }

        let maxX = max(visibleFrame.minX + margin, visibleFrame.maxX - panelWidth - margin)
        let maxY = max(visibleFrame.minY + margin, visibleFrame.maxY - panelHeight - margin)
        x = max(visibleFrame.minX + margin, min(x, maxX))
        y = max(visibleFrame.minY + margin, min(y, maxY))
        return NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
    }

    static func resizedStandaloneFrame(
        from currentFrame: NSRect,
        to newSize: NSSize,
        visibleFrame: NSRect
    ) -> NSRect {
        let margin: CGFloat = 8
        let anchorRight = currentFrame.midX >= visibleFrame.midX
        var x = anchorRight ? (currentFrame.maxX - newSize.width) : currentFrame.minX
        var y = currentFrame.maxY - newSize.height

        let maxX = max(visibleFrame.minX + margin, visibleFrame.maxX - newSize.width - margin)
        let maxY = max(visibleFrame.minY + margin, visibleFrame.maxY - newSize.height - margin)
        x = max(visibleFrame.minX + margin, min(x, maxX))
        y = max(visibleFrame.minY + margin, min(y, maxY))
        return NSRect(x: x, y: y, width: newSize.width, height: newSize.height)
    }

    func hideHUDAnchored() {
        guard mode == .hudAnchored else { return }
        hidePanel()
    }

    func hideStandalone() {
        guard mode == .standalone else { return }
        hidePanel()
    }

    func hide() {
        hidePanel()
    }

    private func presentPanel(
        frame: NSRect,
        launcherStore: QuickLauncherStore,
        isStandalone: Bool,
        isMinimized: Bool,
        onToggleMinimize: (() -> Void)?,
        onClose: @escaping () -> Void
    ) {
        if let existing = panel {
            if hostedIsStandalone != isStandalone || hostedIsMinimized != isMinimized {
                existing.contentView = makeHostingView(
                    frame: NSRect(origin: .zero, size: frame.size),
                    launcherStore: launcherStore,
                    isStandalone: isStandalone,
                    isMinimized: isMinimized,
                    onToggleMinimize: onToggleMinimize,
                    onClose: onClose
                )
                hostedIsStandalone = isStandalone
                hostedIsMinimized = isMinimized
            }
            existing.title = isStandalone ? "Floating Shortcuts" : "Quick Launcher Panel"
            existing.setFrame(frame, display: true)
            existing.contentView?.frame = NSRect(origin: .zero, size: frame.size)
            if existing.alphaValue < 0.99 || !existing.isVisible {
                existing.alphaValue = 0
                existing.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    existing.animator().alphaValue = 1.0
                }
            } else {
                existing.orderFrontRegardless()
            }
            return
        }

        let newPanel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.title = isStandalone ? "Floating Shortcuts" : "Quick Launcher Panel"
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.isMovable = true
        newPanel.isMovableByWindowBackground = true
        newPanel.delegate = self

        newPanel.contentView = makeHostingView(
            frame: NSRect(origin: .zero, size: frame.size),
            launcherStore: launcherStore,
            isStandalone: isStandalone,
            isMinimized: isMinimized,
            onToggleMinimize: onToggleMinimize,
            onClose: onClose
        )
        hostedIsStandalone = isStandalone
        hostedIsMinimized = isMinimized
        newPanel.alphaValue = 0
        newPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            newPanel.animator().alphaValue = 1.0
        }

        self.panel = newPanel
    }

    private func makeHostingView(
        frame: NSRect,
        launcherStore: QuickLauncherStore,
        isStandalone: Bool,
        isMinimized: Bool,
        onToggleMinimize: (() -> Void)?,
        onClose: @escaping () -> Void
    ) -> NSHostingView<AnyView> {
        let closer = PluginCloserManager.shared ?? PluginCloserManager()
        let rootView = QuickLauncherTrayView(
            isStandalone: isStandalone,
            isMinimized: isMinimized,
            onOpenSettings: { [weak self] in
                SettingsStore.shared?.requestedSettingsTab = "Shortcuts"
                NSApp.activate(ignoringOtherApps: true)
                self?.openSettingsAction?()
            },
            onToggleMinimize: onToggleMinimize,
            onClose: onClose,
            onDragEnded: { [weak self] window in
                self?.handlePanelDragEnded(window)
            }
        )
        .environmentObject(launcherStore)
        .environmentObject(closer)

        let hostingView = NSHostingView(rootView: AnyView(rootView))
        hostingView.frame = frame
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        return hostingView
    }

    private func hidePanel() {
        mode = nil
        guard let panelToHide = panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panelToHide.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                // Only tear down if no new show() call reused/replaced this panel while fading out.
                guard self?.mode == nil else { return }
                panelToHide.orderOut(nil)
                if self?.panel === panelToHide {
                    self?.panel = nil
                }
            }
        })
    }

    func updatePosition(hudWindow: NSWindow, launcherStore: QuickLauncherStore) {
        guard mode == .hudAnchored, let panel = panel, panel.isVisible else { return }
        let panelWidth = Self.panelWidth
        let panelHeight = launcherStore.trayHeight
        let pillFrame = hudWindow.frame

        let screen = hudWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = pillFrame.minX + (pillFrame.width - panelWidth) / 2
        x = max(visible.minX + 8, min(x, visible.maxX - panelWidth - 8))

        var y = pillFrame.minY - panelHeight - 8
        if y < visible.minY + 8 {
            y = pillFrame.maxY + 8
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func updateSizeIfNeeded(launcherStore: QuickLauncherStore) {
        guard let panel = panel, mode != nil else { return }
        if mode == .standalone && hostedIsMinimized { return }
        let newHeight = launcherStore.trayHeight
        let oldFrame = panel.frame
        guard abs(oldFrame.height - newHeight) > 0.5 else { return }

        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newY = max(visible.minY + 8, min(oldFrame.maxY - newHeight, visible.maxY - newHeight - 8))
        let newFrame = NSRect(x: oldFrame.origin.x, y: newY, width: Self.panelWidth, height: newHeight)
        panel.setFrame(newFrame, display: true, animate: false)
        panel.contentView?.frame = NSRect(origin: .zero, size: newFrame.size)
        if mode == .standalone {
            saveStandaloneOrigin(newFrame.origin)
        }
    }

    private func handlePanelDragEnded(_ window: NSWindow) {
        guard mode == .standalone, window === panel else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = window.frame
        let margin: CGFloat = 8
        let maxX = max(visible.minX + margin, visible.maxX - frame.width - margin)
        let maxY = max(visible.minY + margin, visible.maxY - frame.height - margin)
        frame.origin.x = max(visible.minX + margin, min(frame.origin.x, maxX))
        frame.origin.y = max(visible.minY + margin, min(frame.origin.y, maxY))
        if frame.origin != window.frame.origin {
            window.setFrameOrigin(frame.origin)
        }
        saveStandaloneOrigin(frame.origin)
    }

    func windowDidMove(_ notification: Notification) {
        guard mode == .standalone,
              let movedWindow = notification.object as? NSWindow,
              movedWindow === panel else { return }
        saveStandaloneOrigin(movedWindow.frame.origin)
    }

    private func restoredStandaloneOrigin() -> CGPoint? {
        guard defaults.object(forKey: Self.originXKey) != nil,
              defaults.object(forKey: Self.originYKey) != nil else {
            return nil
        }
        return CGPoint(
            x: defaults.double(forKey: Self.originXKey),
            y: defaults.double(forKey: Self.originYKey)
        )
    }

    private func saveStandaloneOrigin(_ origin: CGPoint) {
        defaults.set(Double(origin.x), forKey: Self.originXKey)
        defaults.set(Double(origin.y), forKey: Self.originYKey)
    }

    private func screenContaining(origin: CGPoint?) -> NSScreen? {
        guard let origin else { return nil }
        return NSScreen.screens.first { $0.visibleFrame.contains(origin) }
    }
}
