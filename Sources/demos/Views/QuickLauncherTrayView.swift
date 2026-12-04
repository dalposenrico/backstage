import AppKit
import SwiftUI

struct QuickLauncherTrayView: View {
    @EnvironmentObject private var launcherStore: QuickLauncherStore
    @EnvironmentObject private var pluginCloser: PluginCloserManager
    @Environment(\.openSettings) private var openSettings

    var isStandalone: Bool = false
    var isMinimized: Bool = false
    var onOpenSettings: (() -> Void)? = nil
    var onToggleMinimize: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    var onDragEnded: ((NSWindow) -> Void)? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        Group {
            if isStandalone && isMinimized {
                minimizedPillView
            } else {
                expandedTrayView
            }
        }
        .onChange(of: launcherStore.items.count) {
            if onClose != nil {
                QuickLauncherPanelPresenter.shared.updateSizeIfNeeded(launcherStore: launcherStore)
            }
        }
    }

    private var minimizedPillView: some View {
        ZStack {
            Capsule()
                .fill(Color(hex: "13161A").opacity(0.96))
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )

            HStack(spacing: 6) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.accentColor)

                Text("Shortcuts")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(hex: "F3F4F6"))

                Text("\(launcherStore.items.count)")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(hex: "D1D5DB"))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.white.opacity(0.10), in: Capsule())

                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(hex: "9CA3AF"))
            }
            .padding(.horizontal, 12)
            .allowsHitTesting(false)

            ShortcutsDragArea(
                onDragEnded: onDragEnded,
                onClick: onToggleMinimize
            )
        }
        .frame(width: QuickLauncherPanelPresenter.minimizedSize.width, height: QuickLauncherPanelPresenter.minimizedSize.height)
        .contextMenu {
            Button("Expand Shortcuts") {
                onToggleMinimize?()
            }
            Button("Customize Shortcuts…") {
                openLauncherSettings()
            }
            Divider()
            Button("Hide Floating Shortcuts") {
                onClose?()
            }
        }
        .help("Click to expand shortcuts • Drag to move")
    }

    private var expandedTrayView: some View {
        VStack(spacing: 8) {
            // Header bar (draggable except on the action buttons)
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.accentColor)

                    Text(isStandalone ? "SHORTCUTS" : "QUICK LAUNCHER")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: "9CA3AF"))

                    Spacer(minLength: 4)

                    if let message = launcherStore.lastTriggeredMessage {
                        Text("Sent \(message)")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Color.green)
                            .transition(.opacity)
                    }
                }
                .allowsHitTesting(false)

                if isStandalone, let onToggleMinimize {
                    Button {
                        onToggleMinimize()
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(hex: "9CA3AF"))
                    }
                    .buttonStyle(.plain)
                    .help("Minimize floating shortcuts")
                }

                Button {
                    openLauncherSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "9CA3AF"))
                }
                .buttonStyle(.plain)
                .help("Configure shortcuts in Settings")

                Button {
                    if let onClose {
                        onClose()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            launcherStore.isTrayOpen = false
                        }
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: "6B7280"))
                }
                .buttonStyle(.plain)
                .help(isStandalone ? "Hide floating shortcuts" : "Close launcher tray")
            }
            .padding(.horizontal, 4)

            // Action buttons grid
            if launcherStore.items.isEmpty {
                Button {
                    openLauncherSettings()
                } label: {
                    Text("No shortcuts yet — Add in Settings")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color(hex: "9CA3AF"))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(launcherStore.items) { item in
                        launcherButton(for: item)
                    }
                }
            }

            // Quick Tool: Close All Plugin Windows
            closePluginsButton
        }
        .padding(10)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(hex: "13161A").opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.4), radius: 10, x: 0, y: 5)

                if onClose != nil {
                    ShortcutsDragArea(onDragEnded: onDragEnded)
                }
            }
        }
        .contextMenu {
            if isStandalone, let onToggleMinimize {
                Button("Minimize Shortcuts") {
                    onToggleMinimize()
                }
            }
            Button("Customize Shortcuts…") {
                openLauncherSettings()
            }
            if let onClose {
                Divider()
                Button(isStandalone ? "Hide Floating Shortcuts" : "Close Launcher Tray") {
                    onClose()
                }
            }
        }
    }

    private func openLauncherSettings() {
        if let onOpenSettings {
            onOpenSettings()
        } else {
            SettingsStore.shared?.requestedSettingsTab = "Shortcuts"
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
    }

    private func launcherButton(for item: QuickLauncherItem) -> some View {
        let isTriggered = launcherStore.lastTriggeredId == item.id
        let itemColor: Color = {
            if let hex = item.colorHex {
                return Color(hex: hex)
            }
            return Color.accentColor
        }()

        return Button {
            launcherStore.trigger(item)
        } label: {
            HStack(spacing: 5) {
                // Key Badge
                Text(item.key)
                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(isTriggered ? Color.black : itemColor)
                    .frame(width: 17, height: 17)
                    .background(
                        isTriggered ? Color.white : itemColor.opacity(0.20),
                        in: RoundedRectangle(cornerRadius: 4)
                    )

                // Title
                Text(item.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isTriggered ? Color.white : Color(hex: "E5E7EB"))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isTriggered ? itemColor.opacity(0.85) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isTriggered ? Color.white : itemColor.opacity(0.35),
                        lineWidth: isTriggered ? 1.5 : 0.8
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Press \(item.key) in Ableton Live to trigger \(item.title)")
    }

    private var closePluginsButton: some View {
        Button {
            Task {
                let res = await pluginCloser.closePluginWindows().value
                switch res {
                case .closed(let count):
                    launcherStore.lastTriggeredMessage = "Closed \(count) plugin\(count == 1 ? "" : "s")"
                default:
                    launcherStore.lastTriggeredMessage = res.userMessage
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "xmark.rectangle.stack")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(hex: "C084FC"))
                    .frame(width: 18, height: 18)
                    .background(Color(hex: "C084FC").opacity(0.18), in: RoundedRectangle(cornerRadius: 4))

                VStack(alignment: .leading, spacing: 1) {
                    Text("Close Plugin Windows")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "F3F4F6"))
                    Text(pluginCloser.lastStatus ?? "Close open VST/AU windows in Live")
                        .font(.system(size: 9))
                        .foregroundStyle(Color(hex: "9CA3AF"))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(pluginCloser.shortcutDisplayString)
                    .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(Color(hex: "D1D5DB"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(hex: "C084FC").opacity(0.35), lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Close all open plugin windows in Ableton Live (\(pluginCloser.shortcutDisplayString))")
    }
}

private struct ShortcutsDragArea: NSViewRepresentable {
    var onDragEnded: ((NSWindow) -> Void)? = nil
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> ShortcutsDragNSView {
        let view = ShortcutsDragNSView()
        view.onDragEnded = onDragEnded
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: ShortcutsDragNSView, context: Context) {
        nsView.onDragEnded = onDragEnded
        nsView.onClick = onClick
    }
}

private final class ShortcutsDragNSView: NSView {
    var onDragEnded: ((NSWindow) -> Void)?
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let window = self.window else { return }

        let initialMouseScreenLocation = NSEvent.mouseLocation
        let initialWindowOrigin = window.frame.origin
        var hasMoved = false
        let dragThreshold: CGFloat = 3.0

        while true {
            guard let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else {
                break
            }

            if nextEvent.type == .leftMouseDragged {
                let currentMouseScreenLocation = NSEvent.mouseLocation
                let dx = currentMouseScreenLocation.x - initialMouseScreenLocation.x
                let dy = currentMouseScreenLocation.y - initialMouseScreenLocation.y

                if !hasMoved && hypot(dx, dy) >= dragThreshold {
                    hasMoved = true
                }

                if hasMoved {
                    window.setFrameOrigin(NSPoint(
                        x: initialWindowOrigin.x + dx,
                        y: initialWindowOrigin.y + dy
                    ))
                }
            } else if nextEvent.type == .leftMouseUp {
                if hasMoved {
                    onDragEnded?(window)
                } else {
                    onClick?()
                }
                break
            }
        }
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }
}
