import AppKit
import SwiftUI

private enum FloatingWidgetFilter: String, CaseIterable {
    case recents = "Recents"
    case favourites = "Favourites"
    case all = "All"
}

struct FloatingWidgetView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var audioPlayer: AudioPlayer
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var globalHotkey: GlobalHotkeyManager
    @EnvironmentObject private var launcherStore: QuickLauncherStore
    @EnvironmentObject private var pluginCloser: PluginCloserManager
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @EnvironmentObject private var todoStore: ProjectTodoStore
    @Environment(\.openWindow) private var openWindow

    @State private var filter: FloatingWidgetFilter = .recents
    @State private var searchText = ""
    @State private var isHoveringPuck = false
    @State private var isHoveringCube = false
    @State private var isContentReady = false
    @State private var hudNewTodo = ""

    private var activeProject: Project? {
        store.currentOpenProject ?? store.selectedProject ?? store.recentProjects.first
    }

    private var activeProjectPhase: ProductionPhase? {
        guard let project = activeProject else { return nil }
        return metadataStore.metadata(for: project).productionPhase
    }

    private var displayedProjects: [Project] {
        var baseList: [Project]
        switch filter {
        case .recents:
            baseList = store.recentProjects
            if let external = store.externalOpenProject, !baseList.contains(where: { $0.id == external.id }) {
                baseList.insert(external, at: 0)
            }
        case .favourites:
            baseList = store.favouriteProjects
        case .all:
            baseList = store.visibleProjects
            if let external = store.externalOpenProject, !baseList.contains(where: { $0.id == external.id }) {
                baseList.insert(external, at: 0)
            }
        }

        if searchText.isEmpty {
            return baseList
        } else {
            return baseList.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }

    private var currentPuckWidth: CGFloat {
        if settings.isFloatingWidgetDockedAsCube {
            return settings.petPuckSize.cubeSize
        }
        let hasPhase = activeProjectPhase != nil
        return settings.petPuckSize.totalCollapsedWidth(hasIcon: settings.showAppIconOnPuck, hasPhase: hasPhase)
    }

    private var currentPuckHeight: CGFloat {
        if settings.isFloatingWidgetDockedAsCube {
            return settings.petPuckSize.cubeSize
        }
        let hasPhase = activeProjectPhase != nil
        return settings.petPuckSize.totalCollapsedHeight(hasIcon: settings.showAppIconOnPuck, hasPhase: hasPhase)
    }

    var body: some View {
        Group {
            if settings.isFloatingWidgetActive {
                Group {
                    if settings.isFloatingWidgetCollapsed {
                        collapsedPetPuck
                    } else {
                        expandedHudView
                    }
                }
                .preferredColorScheme(.dark)
                .background(Color.clear)
                .ignoresSafeArea()
                .onAppear {
                    WindowPresenter.configureFloatingWidget(
                        pinned: true,
                        collapsed: settings.isFloatingWidgetCollapsed,
                        puckSize: settings.petPuckSize.dimension,
                        targetWidth: currentPuckWidth,
                        targetHeight: currentPuckHeight
                    )
                    if settings.isFloatingWidgetCollapsed {
                        updateCollapsedWindowSize(animated: false)
                    } else {
                        isContentReady = true
                        QuickLauncherPanelPresenter.shared.hideHUDAnchored()
                    }
                }
                .onChange(of: settings.showAppIconOnPuck) {
                    updateCollapsedWindowSize(animated: true)
                }
                .onChange(of: settings.isFloatingWidgetDockedAsCube) {
                    updateCollapsedWindowSize(animated: true)
                }
                .onChange(of: settings.petPuckSize) {
                    updateCollapsedWindowSize(animated: true)
                }
                .onChange(of: store.currentOpenProject) {
                    updateCollapsedWindowSize(animated: true)
                }
                .onChange(of: store.openingAbletonProject) {
                    updateCollapsedWindowSize(animated: true)
                }
                .onChange(of: activeProjectPhase) {
                    updateCollapsedWindowSize(animated: true)
                }
            } else {
                Color.clear
                    .frame(width: 1, height: 1)
            }
        }
    }

    private func updateCollapsedWindowSize(animated: Bool) {
        guard settings.isFloatingWidgetCollapsed else { return }
        WindowPresenter.updateFloatingWidgetCollapsedWidth(
            currentPuckWidth,
            height: currentPuckHeight,
            animated: animated
        )
    }

    private var appIconImage: NSImage? {
        if let icon = NSImage(named: NSImage.applicationIconName) {
            return icon
        }
        if let icon = NSApp.applicationIconImage {
            return icon
        }
        if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let icon = NSImage(contentsOfFile: path) {
            return icon
        }
        return nil
    }

    // MARK: - Collapsed Pet Icon & Dynamic Island Capsule

    private var collapsedPetPuck: some View {
        let size = settings.petPuckSize
        return Group {
            if settings.isFloatingWidgetDockedAsCube {
                puckCubeView(size: size)
            } else {
                HStack(spacing: 8) {
                    if settings.showAppIconOnPuck {
                        puckIconView(size: size)
                    }
                    puckCapsuleView(size: size)
                }
                .contentShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .frame(width: currentPuckWidth, height: currentPuckHeight)
        .background(Color.clear)
        .ignoresSafeArea()
        .onHover { isHoveringPuck = $0 }
        .contextMenu {
            Button("Open goodvibrations HQ") {
                WindowPresenter.expandPillToMainWindow()
            }
            Button("Expand quick HUD panel") {
                expandWidget()
            }
            if settings.isFloatingWidgetDockedAsCube {
                Button("Expand to Floating Bar") {
                    undockFromCube()
                }
            } else {
                Button("Dock as Cube on Side") {
                    dockToCube(side: "right")
                }
            }
            Button(launcherStore.isTrayOpen ? "Close Quick Launcher" : "Open Quick Launcher") {
                launcherStore.isTrayOpen.toggle()
            }

            Divider()

            Toggle("Show App Icon", isOn: $settings.showAppIconOnPuck)

            Menu("Pill Size (\(settings.petPuckSize.displayName))") {
                ForEach(PetPuckSize.allCases) { puckSize in
                    Button {
                        settings.petPuckSize = puckSize
                    } label: {
                        HStack {
                            Text(puckSize.title)
                            if settings.petPuckSize == puckSize {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            if let project = activeProject {
                Divider()
                Text(project.name).font(.caption).disabled(true)

                let meta = metadataStore.metadata(for: project)
                let isClient = meta.projectKind == .client
                let currentPhase = meta.productionPhase

                Menu("Phase: \(currentPhase?.rawValue ?? "Not Set (Smaller)")") {
                    ForEach(metadataStore.effectivePhases(for: project)) { phase in
                        Button {
                            metadataStore.setProductionPhase(phase, for: project)
                        } label: {
                            HStack {
                                Text(phase.rawValue)
                                if currentPhase == phase {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if currentPhase != nil {
                        Divider()
                        Button("Clear Phase (Smaller Floating Pill)") {
                            metadataStore.setProductionPhase(nil, for: project)
                        }
                    }
                }

                Menu("Mode: \(isClient ? "Client (Orange)" : "Personal (Green)")") {
                    Button {
                        metadataStore.setProjectKind(.personal, for: project)
                    } label: {
                        HStack {
                            Text("Personal Project (Green)")
                            if !isClient { Image(systemName: "checkmark") }
                        }
                    }
                    Button {
                        metadataStore.setProjectKind(.client, for: project)
                    } label: {
                        HStack {
                            Text("Client Project (Orange)")
                            if isClient { Image(systemName: "checkmark") }
                        }
                    }
                }

                if isClient {
                    Menu("Client Workflow: \(metadataStore.effectiveClientScope(for: project).title)") {
                        ForEach(ClientWorkflowScope.allCases) { scope in
                            Button {
                                metadataStore.setClientWorkflowScope(scope, for: project)
                            } label: {
                                HStack {
                                    Text(scope.title)
                                    if metadataStore.effectiveClientScope(for: project) == scope {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }

                let openTasks = todoStore.openTodos(for: project)
                if !openTasks.isEmpty {
                    Menu("Tasks (\(openTasks.count) open)") {
                        ForEach(openTasks.prefix(6)) { todo in
                            Button("✓ Complete \"\(todo.title)\"") {
                                todoStore.toggle(todo, for: project)
                            }
                        }
                    }
                }

                Divider()

                Button("Open Project Folder in Finder") {
                    NSWorkspace.shared.open(project.folderURL)
                }
                if project.newestAbletonVersion != nil {
                    Button("Fast Export New Version (Open & Export)") {
                        store.openAndExport(project)
                    }
                    Button("Open in Ableton Live") {
                        store.openInAbleton(project)
                    }
                }
                Button("Export Active Project (F1 / ⇧⌘E)") {
                    globalHotkey.triggerExport()
                }
                if project.sortedTracks.first != nil {
                    Button(audioPlayer.isPlaying ? "Pause Demo" : "Play Demo") {
                        audioPlayer.togglePlayPause()
                    }
                }
            }
            Divider()
            Button("Hide Floating Pill (⇧⌘W)") {
                closeFloatingWidget()
            }
        }
        .help(puckHelpText)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: settings.showAppIconOnPuck)
    }

    private func puckIconView(size: PetPuckSize) -> some View {
        ZStack {
            // App Icon
            if let icon = appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size.iconDimension, height: size.iconDimension)
                    .shadow(color: Color.black.opacity(0.35), radius: 5, x: 0, y: 3)
                    .allowsHitTesting(false)
            } else {
                Circle()
                    .fill(Color(hex: "16191D"))
                    .overlay(
                        Circle()
                            .stroke(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 6, x: 0, y: 3)
                    .allowsHitTesting(false)

                Image(systemName: "waveform")
                    .font(.system(size: size.iconDimension * 0.42, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .allowsHitTesting(false)
            }

            // Notification Indicator Dot (top right)
            if store.openingAbletonProject?.phase == .opening {
                Circle()
                    .fill(Color.orange)
                    .frame(width: size.dotSize, height: size.dotSize)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .shadow(color: Color.orange.opacity(0.5), radius: 3)
                    .offset(x: size.dotOffset.x, y: size.dotOffset.y)
                    .allowsHitTesting(false)
            } else if store.currentOpenProject != nil {
                Circle()
                    .fill(Color.green)
                    .frame(width: size.dotSize, height: size.dotSize)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .shadow(color: Color.green.opacity(0.4), radius: 3)
                    .offset(x: size.dotOffset.x, y: size.dotOffset.y)
                    .allowsHitTesting(false)
            }

            // Hover Cue
            if isHoveringPuck {
                RoundedRectangle(cornerRadius: size.cornerRadius)
                    .fill(Color.black.opacity(0.25))
                    .frame(width: size.iconDimension, height: size.iconDimension)
                    .allowsHitTesting(false)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: size.cueIconSize, weight: .bold))
                    .foregroundStyle(.white)
                    .allowsHitTesting(false)
            }

            // Drag & Click Handler Area
            PetPuckDragArea(
                onDrag: { win in
                    QuickLauncherPanelPresenter.shared.updatePosition(hudWindow: win, launcherStore: launcherStore)
                },
                onDragEnded: { win in
                    handlePuckDragEnded(win)
                },
                onClick: {
                    expandWidget()
                }
            )
        }
        .frame(width: size.dimension, height: size.dimension)
    }

    private func puckCapsuleView(size: PetPuckSize) -> some View {
        let isOpening = store.openingAbletonProject?.phase == .opening
        let isLiveActive = store.currentOpenProject != nil

        let projectName: String = {
            if isOpening {
                return store.openingAbletonProject?.projectName ?? "Ableton Live"
            }
            if let active = store.currentOpenProject {
                return active.name
            }
            return activeProject?.name ?? "goodvibrations HQ"
        }()

        let subtitle: String = {
            if isOpening {
                return "Opening in Live…"
            }
            if let active = store.currentOpenProject ?? activeProject, store.isExternalProject(active) {
                let loc = store.displayLocation(for: active)
                if let ver = store.activeAbletonVersion(for: active)?.displayName {
                    return "\(ver) • \(loc)"
                }
                return isLiveActive ? "Live • \(loc)" : loc
            }
            if let active = store.currentOpenProject,
               let ver = store.activeAbletonVersion(for: active)?.displayName {
                return "\(ver) • Ableton Live"
            }
            if isLiveActive {
                return "Active in Live"
            }
            return "goodvibrations HQ"
        }()

        let hasPhase = activeProjectPhase != nil
        let capsuleW = size.capsuleWidth(hasPhase: hasPhase)
        let capsuleH = size.capsuleHeight(hasPhase: hasPhase)
        let cornerRad: CGFloat = hasPhase ? 14 : size.capsuleHeight / 2

        return VStack(spacing: 3) {
            // Main Controls Row
            HStack(spacing: 8) {
                // Indicator and text labels — allow dragging through them
                HStack(spacing: 8) {
                    // Mini status indicator
                    if isOpening {
                        ProgressView()
                            .controlSize(.mini)
                    } else if isLiveActive {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
                            .shadow(color: Color.green.opacity(0.6), radius: 3)
                    } else {
                        Circle()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(projectName)
                            .font(.system(size: size.capsuleTitleFontSize, weight: .semibold))
                            .foregroundStyle(Color(hex: "F3F4F6"))
                            .lineLimit(1)

                        Text(subtitle)
                            .font(.system(size: size.capsuleSubtitleFontSize))
                            .foregroundStyle(Color(hex: "9CA3AF"))
                            .lineLimit(1)
                    }
                }
                .allowsHitTesting(false)

                Spacer(minLength: 0)
                    .allowsHitTesting(false)

                // Open Project Folder in Finder Button
                if let project = store.currentOpenProject ?? activeProject {
                    Button {
                        NSWorkspace.shared.open(project.folderURL)
                    } label: {
                        Image(systemName: "folder.fill")
                            .font(.system(size: size.capsuleSubtitleFontSize, weight: .bold))
                            .foregroundStyle(store.isExternalProject(project) ? Color.orange : Color(hex: "E5E7EB"))
                            .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                            .background(store.isExternalProject(project) ? Color.orange.opacity(0.18) : Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Open project folder in Finder: \(project.folderURL.path)")
                }

                // Open in Ableton Live Button
                Button {
                    if let project = store.currentOpenProject ?? activeProject {
                        store.openInAbleton(project)
                    } else {
                        _ = AbletonSessionDetector.activateAbleton()
                    }
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: size.capsuleSubtitleFontSize, weight: .bold))
                        .foregroundStyle(Color(hex: "E5E7EB"))
                        .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Open in Ableton Live")

                // Auto-Export Button ("E")
                Button {
                    if globalHotkey.isRunningExport {
                        globalHotkey.cancelExport()
                    } else if let project = activeProject {
                        store.openAndExport(project)
                    } else {
                        globalHotkey.triggerExport()
                    }
                } label: {
                    if globalHotkey.isRunningExport {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                    } else {
                        Text("E")
                            .font(.system(size: size.capsuleSubtitleFontSize + 1.5, weight: .black, design: .rounded))
                            .foregroundStyle(isLiveActive ? Color.accentColor : Color(hex: "E5E7EB"))
                            .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                            .background(isLiveActive ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.10), in: Circle())
                    }
                }
                .buttonStyle(.plain)
                .help(globalHotkey.isRunningExport ? "Export running — click to cancel / reset" : "Export active project (F1 / ⇧⌘E)")

                // Quick Launcher Tray Toggle Button ("⚡️")
                Button {
                    launcherStore.isTrayOpen.toggle()
                } label: {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: size.capsuleSubtitleFontSize, weight: .bold))
                        .foregroundStyle(launcherStore.isTrayOpen ? Color.white : Color(hex: "E5E7EB"))
                        .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                        .background(launcherStore.isTrayOpen ? Color.accentColor : Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .help(launcherStore.isTrayOpen ? "Hide quick plugin launcher panel" : "Show quick plugin launcher panel")

                // Close / Hide Floating Minibar Button ("✕")
                Button {
                    closeFloatingWidget()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: size.capsuleSubtitleFontSize * 0.85, weight: .bold))
                        .foregroundStyle(Color(hex: "9CA3AF"))
                        .frame(width: size.singleRowControlHeight * 0.65, height: size.singleRowControlHeight * 0.65)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close floating minibar (⇧⌘W)")
            }
            .frame(height: size.singleRowControlHeight)

            // Bottom Row: Phase Dropdown Badge (placed below, expanding vertically)
            if let phase = activeProjectPhase, let project = activeProject {
                let isClient = metadataStore.metadata(for: project).projectKind == .client
                let phases = metadataStore.effectivePhases(for: project)
                FloatingPhaseTickerView(
                    phase: phase,
                    isClient: isClient,
                    availablePhases: phases,
                    size: size,
                    customWidth: capsuleW - 16,
                    onSelectPhase: { selected in
                        metadataStore.setProductionPhase(selected, for: project)
                    },
                    onToggleMode: {
                        let nextKind: ProjectKind = isClient ? .personal : .client
                        metadataStore.setProjectKind(nextKind, for: project)
                    }
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, hasPhase ? 5 : 0)
        .frame(width: capsuleW, height: capsuleH)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: cornerRad)
                    .fill(Color(hex: "16191E"))
                PetPuckDragArea(
                    onDrag: { win in
                        QuickLauncherPanelPresenter.shared.updatePosition(hudWindow: win, launcherStore: launcherStore)
                    },
                    onDragEnded: { win in
                        handlePuckDragEnded(win)
                    },
                    onClick: {
                        expandWidget()
                    }
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRad))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRad)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private var puckHelpText: String {
        if let project = store.currentOpenProject {
            if store.isExternalProject(project) {
                return "Active in Ableton Live: \(project.name) [\(store.displayLocation(for: project))] (click to expand HUD, drag to move)"
            }
            return "Active in Ableton Live: \(project.name) (click to expand HUD, drag to move)"
        }
        if let opening = store.openingAbletonProject {
            return "Opening \(opening.projectName) in Live (click to expand HUD, drag to move)"
        }
        return "Click to expand goodvibrations HUD (drag to move)"
    }

    private func expandWidget() {
        guard settings.isFloatingWidgetCollapsed else { return }
        launcherStore.isTrayOpen = false
        WindowPresenter.recordCollapsedPillTopAnchor(nil)
        isContentReady = false
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            settings.isFloatingWidgetCollapsed = false
        }
        WindowPresenter.setFloatingWidgetCollapsed(false, pinned: true, puckSize: settings.petPuckSize.dimension)

        // Show the skeleton shimmer placeholder instantly on frame 1,
        // then reveal the live content as the window frame animation completes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.easeInOut(duration: 0.20)) {
                isContentReady = true
            }
        }
    }

    private func collapseWidget() {
        guard !settings.isFloatingWidgetCollapsed else { return }
        launcherStore.isTrayOpen = false
        isContentReady = false
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            settings.isFloatingWidgetCollapsed = true
        }
        WindowPresenter.setFloatingWidgetCollapsed(
            true,
            pinned: true,
            puckSize: settings.petPuckSize.dimension,
            targetWidth: currentPuckWidth,
            targetHeight: currentPuckHeight
        )
    }

    private func closeFloatingWidget() {
        launcherStore.isTrayOpen = false
        settings.isFloatingWidgetActive = false
        WindowPresenter.hideFloatingWidget()
    }

    private func dockToCube(side: String = "right") {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            settings.isFloatingWidgetDockedAsCube = true
            settings.floatingWidgetDockSide = side
        }
        WindowPresenter.dockFloatingWidgetToEdge(
            targetWidth: settings.petPuckSize.cubeSize,
            targetHeight: settings.petPuckSize.cubeSize,
            side: side,
            animated: true
        )
    }

    private func undockFromCube() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            settings.isFloatingWidgetDockedAsCube = false
            settings.floatingWidgetDockSide = "none"
        }
        WindowPresenter.dockFloatingWidgetToEdge(
            targetWidth: settings.petPuckSize.totalCollapsedWidth(hasIcon: settings.showAppIconOnPuck),
            targetHeight: settings.petPuckSize.totalCollapsedHeight(hasIcon: settings.showAppIconOnPuck),
            side: nil,
            animated: true
        )
    }

    private func handlePuckDragEnded(_ window: NSWindow) {
        let screen = window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        let dockThreshold: CGFloat = 50
        let undockThreshold: CGFloat = 85

        let distToLeft = window.frame.minX - visible.minX
        let distToRight = visible.maxX - window.frame.maxX

        if settings.isFloatingWidgetDockedAsCube {
            if distToLeft > undockThreshold && distToRight > undockThreshold {
                undockFromCube()
            } else {
                let side = distToLeft < distToRight ? "left" : "right"
                dockToCube(side: side)
            }
        } else {
            if distToLeft <= dockThreshold {
                dockToCube(side: "left")
            } else if distToRight <= dockThreshold {
                dockToCube(side: "right")
            }
        }
    }

    // MARK: - Collapsed Side Cube View

    private func puckCubeView(size: PetPuckSize) -> some View {
        let isOpening = store.openingAbletonProject?.phase == .opening
        let isLiveActive = store.currentOpenProject != nil
        let isDockedLeft = settings.floatingWidgetDockSide == "left"
        let cubeDim = size.cubeSize
        let cornerRad = size.cubeCornerRadius

        let projectName = store.currentOpenProject?.name ?? activeProject?.name ?? "goodvibrations HQ"

        return ZStack {
            // Dark glass background
            RoundedRectangle(cornerRadius: cornerRad)
                .fill(Color(hex: "16191E"))
                .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)

            // Side dock accent bezel indicator (facing screen border)
            HStack {
                if !isDockedLeft {
                    Spacer()
                }
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isLiveActive ? Color.green : Color.accentColor.opacity(0.7))
                    .frame(width: 2.5, height: cubeDim * 0.42)
                if isDockedLeft {
                    Spacer()
                }
            }
            .padding(.horizontal, 2)
            .allowsHitTesting(false)

            // Center Icon: App Icon or Waveform
            if let icon = appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: cubeDim * 0.56, height: cubeDim * 0.56)
                    .shadow(color: Color.black.opacity(0.3), radius: 3)
                    .allowsHitTesting(false)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: cubeDim * 0.40, weight: .bold))
                    .foregroundStyle(isLiveActive ? Color.green : Color.accentColor)
                    .allowsHitTesting(false)
            }

            // Live / Status Notification Dot
            VStack {
                HStack {
                    if isDockedLeft {
                        Spacer()
                    }
                    if isOpening {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.6)
                            .padding(4)
                    } else if isLiveActive {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 1))
                            .shadow(color: Color.green.opacity(0.6), radius: 3)
                            .padding(5)
                    } else {
                        Circle()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                            .padding(5)
                    }
                    if !isDockedLeft {
                        Spacer()
                    }
                }
                Spacer()
            }
            .allowsHitTesting(false)

            // Hover overlay: quick close button
            if isHoveringCube {
                RoundedRectangle(cornerRadius: cornerRad)
                    .fill(Color.black.opacity(0.18))
                    .allowsHitTesting(false)

                VStack {
                    Spacer()
                    HStack {
                        if !isDockedLeft {
                            Spacer()
                        }
                        Button {
                            closeFloatingWidget()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.9))
                                .frame(width: 15, height: 15)
                                .background(Color.black.opacity(0.65), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Close floating minibar (⇧⌘W)")
                        .padding(4)
                        if isDockedLeft {
                            Spacer()
                        }
                    }
                }
            }

            // Drag and click gesture handler
            PetPuckDragArea(
                onDrag: { win in
                    QuickLauncherPanelPresenter.shared.updatePosition(hudWindow: win, launcherStore: launcherStore)
                },
                onDragEnded: { win in
                    handlePuckDragEnded(win)
                },
                onClick: {
                    expandWidget()
                }
            )
        }
        .frame(width: cubeDim, height: cubeDim)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRad)
                .stroke(isLiveActive ? Color.green.opacity(0.4) : Color.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRad))
        .onHover { isHoveringCube = $0 }
        .help("goodvibrations HQ • \(projectName) (Click to expand HUD, drag away from side to restore bar)")
    }

    // MARK: - Expanded HUD View

    private var expandedHudView: some View {
        VStack(spacing: 0) {
            headerBar
            if let opening = store.openingAbletonProject {
                openingBanner(opening)
            }
            Divider()

            ScrollView {
                if !isContentReady || (store.projects.isEmpty && store.isScanning) {
                    skeletonLoadingContent
                        .transition(.opacity)
                } else {
                    VStack(spacing: 10) {
                        if launcherStore.isTrayOpen {
                            QuickLauncherTrayView()
                                .transition(.opacity)
                        }

                        if let hero = activeProject {
                            heroCard(project: hero)
                        }

                        controlsBar

                        projectList
                    }
                    .padding(10)
                    .transition(.opacity)
                }
            }

            if audioPlayer.currentTrack != nil {
                Divider()
                nowPlayingBar
            }
        }
        .frame(minWidth: 280, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .background(
            ZStack {
                Color(hex: "13161A")
                WindowDragArea()
            }
        )
        .animation(.easeInOut(duration: 0.2), value: store.openingAbletonProject)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func openingBanner(_ opening: AbletonOpeningState) -> some View {
        HStack(spacing: 8) {
            if opening.phase == .opening {
                ProgressView().controlSize(.mini)
                Text("Opening \(opening.projectName) in Live…")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.green)
                Text("\(opening.projectName) is ready in Live")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                store.dismissAbletonOpeningAlert()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(2)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.accentColor.opacity(opening.phase == .opening ? 0.12 : 0.08),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    opening.phase == .opening ? Color.accentColor.opacity(0.3) : Color.green.opacity(0.3),
                    lineWidth: 1
                )
        )
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Live Pill stays as the top bar of the expanded HUD!
            expandedTopBarPill

            Spacer(minLength: 4)

            // Open in goodvibrations HQ Main Window
            Button {
                openWindow(id: "main-window")
                WindowPresenter.showMainWindow()
                if let p = activeProject {
                    store.openInMainWindow(p)
                }
            } label: {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Open in goodvibrations HQ")

            // Pin Button
            Button {
                settings.isFloatingWidgetPinned.toggle()
                WindowPresenter.configureFloatingWidget(
                    pinned: settings.isFloatingWidgetPinned,
                    collapsed: settings.isFloatingWidgetCollapsed
                )
            } label: {
                Image(systemName: settings.isFloatingWidgetPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(settings.isFloatingWidgetPinned ? Color.accentColor : .secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(settings.isFloatingWidgetPinned ? "Unpin from top" : "Keep on top")

            // Collapse to Mini Pill Button
            Button {
                collapseWidget()
            } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Collapse to floating mini pill")

            // Close / Hide Floating Widget Button ("✕")
            Button {
                closeFloatingWidget()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Close floating minibar (⇧⌘W)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var expandedTopBarPill: some View {
        let isOpening = store.openingAbletonProject?.phase == .opening
        let isLiveActive = store.currentOpenProject != nil

        let projectName: String = {
            if isOpening {
                return store.openingAbletonProject?.projectName ?? "Ableton Live"
            }
            if let active = store.currentOpenProject {
                return active.name
            }
            return activeProject?.name ?? "goodvibrations HQ"
        }()

        let subtitle: String = {
            if isOpening {
                return "Opening in Live…"
            }
            if let active = store.currentOpenProject ?? activeProject, store.isExternalProject(active) {
                let loc = store.displayLocation(for: active)
                if let ver = store.activeAbletonVersion(for: active)?.displayName {
                    return "\(ver) • \(loc)"
                }
                return isLiveActive ? "Live • \(loc)" : loc
            }
            if let active = store.currentOpenProject,
               let ver = store.activeAbletonVersion(for: active)?.displayName {
                return "\(ver) • Ableton Live"
            }
            if isLiveActive {
                return "Active in Live"
            }
            return "goodvibrations HUD"
        }()

        return HStack(spacing: 7) {
            // Clickable info area to collapse back to mini floating pill
            Button {
                collapseWidget()
            } label: {
                HStack(spacing: 7) {
                    // Mini status indicator
                    if isOpening {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                    } else if isLiveActive {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
                            .shadow(color: Color.green.opacity(0.6), radius: 3)
                    } else {
                        Circle()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(projectName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(hex: "F3F4F6"))
                            .lineLimit(1)

                        Text(subtitle)
                            .font(.system(size: 9))
                            .foregroundStyle(Color(hex: "9CA3AF"))
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to collapse back to mini floating pill")

            Spacer(minLength: 0)

            // Open Project Folder in Finder Button
            if let project = store.currentOpenProject ?? activeProject {
                Button {
                    FinderPresenter.openFolder(project.folderURL)
                } label: {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(store.isExternalProject(project) ? Color.orange : Color(hex: "E5E7EB"))
                        .frame(width: 19, height: 19)
                        .background(store.isExternalProject(project) ? Color.orange.opacity(0.18) : Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Open project folder in Finder: \(project.folderURL.path)")
            }

            // Open in Ableton Live Button
            Button {
                if let project = store.currentOpenProject ?? activeProject {
                    store.openInAbleton(project)
                } else {
                    _ = AbletonSessionDetector.activateAbleton()
                }
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(hex: "E5E7EB"))
                    .frame(width: 19, height: 19)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Open in Ableton Live")

            // Auto-Export Button ("E")
            Button {
                if globalHotkey.isRunningExport {
                    globalHotkey.cancelExport()
                } else if let project = activeProject {
                    store.openAndExport(project)
                } else {
                    globalHotkey.triggerExport()
                }
            } label: {
                if globalHotkey.isRunningExport {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                        .frame(width: 19, height: 19)
                } else {
                    Text("E")
                        .font(.system(size: 10.5, weight: .black, design: .rounded))
                        .foregroundStyle(isLiveActive ? Color.accentColor : Color(hex: "E5E7EB"))
                        .frame(width: 19, height: 19)
                        .background(isLiveActive ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.10), in: Circle())
                }
            }
            .buttonStyle(.plain)
            .help(globalHotkey.isRunningExport ? "Export running — click to cancel / reset" : "Export active project (F1 / ⇧⌘E)")

            // Quick Launcher Tray Toggle Button ("⚡️")
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    launcherStore.isTrayOpen.toggle()
                }
            } label: {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(launcherStore.isTrayOpen ? Color.white : Color(hex: "E5E7EB"))
                    .frame(width: 19, height: 19)
                    .background(launcherStore.isTrayOpen ? Color.accentColor : Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .help(launcherStore.isTrayOpen ? "Hide quick plugin launcher" : "Show quick plugin launcher")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color(hex: "16191E"))
        )
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    // MARK: - Hero Card (High Contrast)

    private func heroCard(project: Project) -> some View {
        let isLiveSession = store.isCurrentOpenProject(project)

        return VStack(alignment: .leading, spacing: 7) {
            // Header Pill Badge + Relative Date
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(isLiveSession ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(isLiveSession ? "LIVE SESSION" : "LAST ACTIVE")
                        .font(.system(size: 8.5, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(isLiveSession ? Color.green : Color.orange)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background((isLiveSession ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke((isLiveSession ? Color.green : Color.orange).opacity(0.35), lineWidth: 0.8))

                Spacer()

                if let saved = project.latestSavedItem?.date {
                    Text(formatRelative(saved))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            // Project Title & Musical Info
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.system(size: 13.5, weight: .bold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                if store.isExternalProject(project) {
                    Button {
                        FinderPresenter.openFolder(project.folderURL)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 8.5))
                            Text(store.displayLocation(for: project))
                                .font(.system(size: 9))
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 7.5))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Open project folder in Finder: \(project.folderURL.path)")
                }

                HStack(spacing: 5) {
                    if let bpm = project.bpmLabel {
                        Text("\(bpm) BPM")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 3.5))
                            .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                    }
                    if let key = project.key {
                        Text(key)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 3.5))
                            .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
                    }
                    if let track = project.sortedTracks.first?.displayName {
                        Text(track)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            // Workflow Phase Bar (Green for Personal, Orange for Client)
            heroPhaseBar(project: project)

            // To-Do Worklist Card with Phase-aware suggestions
            heroTodoSection(project: project)

            // 1-Click Action Buttons Bar
            HStack(spacing: 6) {
                if project.newestAbletonVersion != nil {
                    Button {
                        store.openInAbleton(project)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 9.5))
                            Text("Open Live")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundColor(.white)
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .help("Launch or switch to this set in Ableton Live")
                }

                if let track = project.sortedTracks.first {
                    Button {
                        if audioPlayer.currentTrack?.id == track.id {
                            audioPlayer.togglePlayPause()
                        } else {
                            store.playTrack(track)
                        }
                    } label: {
                        Image(systemName: audioPlayer.currentTrack?.id == track.id && audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Audition demo audio")
                }

                Button {
                    FinderPresenter.openFolder(project.folderURL)
                } label: {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Open in Finder")

                // Export Button ("E")
                Button {
                    globalHotkey.triggerExport()
                } label: {
                    if globalHotkey.isRunningExport {
                        ProgressView()
                            .controlSize(.mini)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                    } else {
                        HStack(spacing: 3) {
                            Text("E")
                                .font(.system(size: 9.5, weight: .black, design: .rounded))
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .foregroundStyle(isLiveSession ? Color.accentColor : .primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke((isLiveSession ? Color.accentColor : Color.primary).opacity(0.2), lineWidth: 0.8))
                    }
                }
                .buttonStyle(.plain)
                .help("Export active project (F1 / ⇧⌘E)")
                .disabled(globalHotkey.isRunningExport)

                Button {
                    store.openInMainWindow(project)
                } label: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Open in goodvibrations HQ")
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isLiveSession ? Color.green.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func heroPhaseBar(project: Project) -> some View {
        let meta = metadataStore.metadata(for: project)
        let isClient = meta.projectKind == .client
        let currentPhase = meta.productionPhase
        let phases = metadataStore.effectivePhases(for: project)
        let themeColor = isClient ? Color(hex: "FB923C") : Color(hex: "4ADE80")

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 8))
                    Text("WORKFLOW PHASE")
                        .font(.system(size: 8.5, weight: .heavy))
                        .tracking(0.6)
                }
                .foregroundStyle(themeColor)

                Spacer()

                // Mode toggle (Personal vs Client)
                Button {
                    let nextKind: ProjectKind = isClient ? .personal : .client
                    metadataStore.setProjectKind(nextKind, for: project)
                } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(themeColor)
                            .frame(width: 5, height: 5)
                        Text(isClient ? "CLIENT" : "PERSONAL")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(themeColor)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(themeColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Toggle between Personal (Green) and Client (Orange)")
            }

            // Phase buttons
            HStack(spacing: 4) {
                ForEach(phases) { phase in
                    let isSelected = currentPhase == phase
                    Button {
                        if isSelected {
                            metadataStore.setProductionPhase(nil, for: project)
                        } else {
                            metadataStore.setProductionPhase(phase, for: project)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(phase.shortTitle.uppercased())
                                .font(.system(size: 8.5, weight: isSelected ? .black : .semibold, design: .monospaced))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? themeColor.opacity(0.25) : Color.white.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 4.5)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5)
                                .stroke(isSelected ? themeColor : Color.white.opacity(0.10), lineWidth: isSelected ? 1 : 0.5)
                        )
                        .foregroundStyle(isSelected ? themeColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isSelected ? "Active phase (click to clear / make floating pill smaller)" : "Set phase to \(phase.rawValue)")
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.06), lineWidth: 0.8))
    }

    private func heroTodoSection(project: Project) -> some View {
        let openTodos = todoStore.openTodos(for: project)
        let currentPhase = metadataStore.metadata(for: project).productionPhase
        let suggestions = currentPhase?.suggestedTasks ?? ["Melody idea", "Vocal balance", "Mastering check"]

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color.accentColor)
                    Text("TO-DO WORKLIST")
                        .font(.system(size: 8.5, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                Text("\(openTodos.count) open")
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            // Open tasks
            if openTodos.isEmpty {
                Text("No open tasks — add your next step below")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                VStack(spacing: 3) {
                    ForEach(openTodos.prefix(4)) { todo in
                        HStack(spacing: 6) {
                            Button {
                                todoStore.toggle(todo, for: project)
                            } label: {
                                Image(systemName: "circle")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Color.secondary)
                            }
                            .buttonStyle(.plain)

                            Text(todo.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer(minLength: 0)

                            Button {
                                todoStore.remove(todo, from: project)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8))
                                    .foregroundStyle(Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            // Quick add input
            HStack(spacing: 6) {
                TextField("Add next task…", text: $hudNewTodo)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10))
                    .onSubmit {
                        let trimmed = hudNewTodo.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            todoStore.add(trimmed, to: project)
                            hudNewTodo = ""
                        }
                    }

                Button {
                    let trimmed = hudNewTodo.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        todoStore.add(trimmed, to: project)
                        hudNewTodo = ""
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(hudNewTodo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.5) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(hudNewTodo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))

            // Quick phase suggested pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            todoStore.add(suggestion, to: project)
                        } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "plus")
                                    .font(.system(size: 7, weight: .bold))
                                Text(suggestion)
                                    .font(.system(size: 8.5))
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background(Color.white.opacity(0.05), in: Capsule())
                            .foregroundStyle(Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.06), lineWidth: 0.8))
    }

    // MARK: - Filter & Search Controls

    private var controlsBar: some View {
        VStack(spacing: 6) {
            Picker("Filter", selection: $filter) {
                ForEach(FloatingWidgetFilter.allCases, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search songs…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.12), lineWidth: 0.8))
        }
    }

    // MARK: - Projects List

    private var projectList: some View {
        LazyVStack(spacing: 3) {
            if displayedProjects.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: filter == .favourites ? "star.slash" : "music.note")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                    Text(filter == .favourites ? "No favourite songs yet" : "No songs found")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                ForEach(displayedProjects) { project in
                    projectRow(project: project)
                }
            }
        }
    }

    private func projectRow(project: Project) -> some View {
        let isCurrentSession = store.isCurrentOpenProject(project)
        let isFav = store.favourites.contains(project.folderURL)
        let isPlayingThis = project.tracks.contains { $0.id == audioPlayer.currentTrack?.id } && audioPlayer.isPlaying

        return HStack(spacing: 7) {
            // Star Button (High Contrast)
            Button {
                store.toggleFavourite(project)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 11, weight: isFav ? .bold : .medium))
                    .foregroundStyle(isFav ? Color(red: 1.0, green: 0.78, blue: 0.1) : Color.primary.opacity(0.35))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(isFav ? "Remove from favourites" : "Add to favourites")

            // Project Info
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    if isCurrentSession {
                        Circle().fill(Color.green).frame(width: 5, height: 5)
                    }
                    Text(project.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    if let saved = project.latestSavedItem?.date {
                        Text(formatRelative(saved))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if store.isExternalProject(project) {
                        Text("•")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                        Button {
                            FinderPresenter.openFolder(project.folderURL)
                        } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 7.5))
                                Text(store.displayLocation(for: project))
                                    .font(.system(size: 9))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Open in Finder: \(project.folderURL.path)")
                    }
                }
            }

            Spacer(minLength: 4)

            // 1-Click Play / Audition Button
            if let track = project.sortedTracks.first {
                Button {
                    if audioPlayer.currentTrack?.id == track.id {
                        audioPlayer.togglePlayPause()
                    } else {
                        store.playTrack(track)
                    }
                } label: {
                    Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isPlayingThis ? Color.accentColor : Color.primary.opacity(0.75))
                        .frame(width: 20, height: 20)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3.5))
                }
                .buttonStyle(.plain)
                .help("Play demo audio")
            }

            // 1-Click Open in Live DAW Button (Super High Contrast)
            if project.newestAbletonVersion != nil {
                Button {
                    store.openInAbleton(project)
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 7.5))
                        Text("DAW")
                            .font(.system(size: 8.5, weight: .heavy))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .help("Open in Ableton Live")
            }

            // 1-Click Open in Finder Button
            Button {
                FinderPresenter.openFolder(project.folderURL)
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Open in Finder")

            // 1-Click Open in goodvibrations HQ Button
            Button {
                WindowPresenter.expandPillToMainWindow()
                store.openInMainWindow(project)
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Open in goodvibrations HQ")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isCurrentSession ? Color.green.opacity(0.09) : Color(nsColor: .controlBackgroundColor).opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(isCurrentSession ? Color.green.opacity(0.3) : Color.primary.opacity(0.06), lineWidth: 0.8)
        )
    }

    // MARK: - Now Playing Mini-Bar

    private var nowPlayingBar: some View {
        HStack(spacing: 8) {
            Button {
                audioPlayer.togglePlayPause()
            } label: {
                Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)

            if let track = audioPlayer.currentTrack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.displayName)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(formatDuration(audioPlayer.currentTime)) / \(formatDuration(audioPlayer.duration))")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                store.playPrevious()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            Button {
                store.playNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Skeleton Shimmer Loading Placeholder

    private var skeletonLoadingContent: some View {
        VStack(spacing: 10) {
            skeletonHeroCard

            controlsBar
                .disabled(true)
                .opacity(0.55)

            VStack(spacing: 3) {
                ForEach(0..<6, id: \.self) { _ in
                    skeletonRow
                }
            }
        }
        .padding(10)
    }

    private var skeletonHeroCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SkeletonBox(width: 85, height: 16, cornerRadius: 8)
                Spacer()
                SkeletonBox(width: 50, height: 12, cornerRadius: 3)
            }

            SkeletonBox(width: 170, height: 18, cornerRadius: 4)

            HStack(spacing: 5) {
                SkeletonBox(width: 55, height: 15, cornerRadius: 3)
                SkeletonBox(width: 45, height: 15, cornerRadius: 3)
                SkeletonBox(width: 75, height: 15, cornerRadius: 3)
            }

            HStack(spacing: 6) {
                SkeletonBox(height: 26, cornerRadius: 5)
                SkeletonBox(width: 28, height: 26, cornerRadius: 5)
                SkeletonBox(width: 28, height: 26, cornerRadius: 5)
                SkeletonBox(width: 28, height: 26, cornerRadius: 5)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(hex: "171A20"))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var skeletonRow: some View {
        HStack(spacing: 7) {
            SkeletonBox(width: 18, height: 18, cornerRadius: 3)
            VStack(alignment: .leading, spacing: 3) {
                SkeletonBox(width: 130, height: 13, cornerRadius: 3)
                SkeletonBox(width: 65, height: 10, cornerRadius: 2.5)
            }
            Spacer()
            SkeletonBox(width: 22, height: 20, cornerRadius: 3.5)
            SkeletonBox(width: 42, height: 20, cornerRadius: 4)
            SkeletonBox(width: 20, height: 20, cornerRadius: 3.5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(hex: "171A20"))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.white.opacity(0.05), lineWidth: 0.8)
        )
    }

    // MARK: - Formatting Helpers

    private func formatRelative(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 60 {
            return "Just now"
        } else if interval < 3600 {
            let mins = max(1, Int(interval / 60))
            return "\(mins)m ago"
        } else if interval < 86400 {
            let hours = max(1, Int(interval / 3600))
            return "\(hours)h ago"
        } else {
            let days = max(1, Int(interval / 86400))
            if days == 1 { return "Yesterday" }
            return "\(days)d ago"
        }
    }

    private func formatDuration(_ time: TimeInterval) -> String {
        guard time.isFinite && !time.isNaN else { return "0:00" }
        let mins = Int(time) / 60
        let secs = Int(time) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

// MARK: - Window Drag Components

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

class DragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override var mouseDownCanMoveWindow: Bool {
        return true
    }
}

struct PetPuckDragArea: NSViewRepresentable {
    var onDrag: ((NSWindow) -> Void)? = nil
    var onDragEnded: ((NSWindow) -> Void)? = nil
    var onClick: () -> Void

    func makeNSView(context: Context) -> PetPuckDragNSView {
        let view = PetPuckDragNSView()
        view.onDrag = onDrag
        view.onDragEnded = onDragEnded
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: PetPuckDragNSView, context: Context) {
        nsView.onDrag = onDrag
        nsView.onDragEnded = onDragEnded
        nsView.onClick = onClick
    }
}

class PetPuckDragNSView: NSView {
    var onDrag: ((NSWindow) -> Void)?
    var onDragEnded: ((NSWindow) -> Void)?
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let window = self.window else { return }

        let initialMouseScreenLocation = NSEvent.mouseLocation
        let initialWindowOrigin = window.frame.origin
        var hasMoved = false
        let dragThreshold: CGFloat = 3.0

        // Continuous modal event tracking loop:
        // Catches every drag event directly without losing tracking during
        // window movement, hit testing changes, or SwiftUI re-renders.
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
                    onDrag?(window)
                }
            } else if nextEvent.type == .leftMouseUp {
                if hasMoved {
                    WindowPresenter.recordCollapsedPillTopAnchor(window.frame.maxY)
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

// MARK: - Skeleton Shimmer Box

struct SkeletonBox: View {
    var width: CGFloat? = nil
    var height: CGFloat = 14
    var cornerRadius: CGFloat = 4

    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(hex: "23272F"))
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            Color.clear,
                            Color.white.opacity(0.12),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .offset(x: phase * geo.size.width)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .frame(width: width, height: height)
            .onAppear {
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                    phase = 1.6
                }
            }
    }
}

