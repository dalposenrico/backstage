import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class SpotlightNSPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SpotlightSearchController: ObservableObject {
    private static let lastQueryDefaultsKey = "spotlightLastQuery"
    private static let lastCategoryDefaultsKey = "spotlightLastCategory"

    @Published var query: String {
        didSet {
            if query != oldValue {
                defaults.set(query, forKey: Self.lastQueryDefaultsKey)
                refreshResults(resetSelection: true)
            }
        }
    }
    @Published var selectedCategory: SpotlightCategory {
        didSet {
            if selectedCategory != oldValue {
                defaults.set(selectedCategory.rawValue, forKey: Self.lastCategoryDefaultsKey)
                refreshResults(resetSelection: true)
            }
        }
    }
    @Published var selectedGenres: [String] = [] {
        didSet {
            if selectedGenres != oldValue {
                refreshResults(resetSelection: true)
            }
        }
    }
    @Published var genreFilterMatchMode: GenreFilterMatchMode = .any {
        didSet {
            if genreFilterMatchMode != oldValue {
                refreshResults(resetSelection: true)
            }
        }
    }
    @Published var selectedIndex: Int = 0
    @Published var focusToken: Int = 0
    @Published var selectAllToken: Int = 0
    @Published var pendingActionProject: Project?
    @Published var pendingActions: [SpotlightProjectAction] = []
    @Published var selectedActionIndex: Int = 0
    @Published private(set) var results = SpotlightSearchResults(
        items: [],
        countsByCategory: [:],
        sections: []
    )

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.query = defaults.string(forKey: Self.lastQueryDefaultsKey) ?? ""
        if let rawCat = defaults.string(forKey: Self.lastCategoryDefaultsKey),
           let cat = SpotlightCategory(rawValue: rawCat) {
            self.selectedCategory = cat
        } else {
            self.selectedCategory = .all
        }
    }

    weak var appStore: AppStore?
    weak var listeningStore: ListeningStore?
    weak var metadataStore: ProjectMetadataStore?
    weak var progressStore: ProjectProgressStore?
    weak var notesStore: ProjectNotesStore?
    weak var todoStore: ProjectTodoStore?
    weak var toolLaunchers: ToolLauncherStore?
    weak var referenceStore: ReferenceStore?
    weak var quickLauncher: QuickLauncherStore?
    weak var pluginCloser: PluginCloserManager?
    weak var globalHotkey: GlobalHotkeyManager?
    weak var dailyFocus: DailyFocusStore?
    weak var settingsStore: SettingsStore?

    var openWindowAction: ((String) -> Void)?
    var openSettingsAction: (() -> Void)?
    var showMainWindowAction: (() -> Void) = { WindowPresenter.showMainWindow() }
    lazy var openInAbletonAction: ((Project) -> Void) = { [weak self] project in
        self?.appStore?.openInAbleton(project)
    }
    lazy var openProjectInAppAction: ((Project) -> Void) = { [weak self] project in
        self?.appStore?.openInMainWindow(project)
    }
    lazy var playProjectTrackAction: ((Track, Project) -> Void) = { [weak self] track, project in
        self?.appStore?.selectedProject = project
        self?.appStore?.playTrack(track)
    }
    var onRequestDismiss: ((_ restorePreviousApp: Bool, _ immediate: Bool) -> Void)?
    var onContentSizeHintChanged: (() -> Void)?
    var revealInFinderAction: ((URL) -> Void) = { url in
        NSWorkspace.shared.activateFileViewerSelecting([url])
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            finder.activate()
        }
    }

    func configure(
        appStore: AppStore,
        listeningStore: ListeningStore,
        metadataStore: ProjectMetadataStore,
        progressStore: ProjectProgressStore,
        notesStore: ProjectNotesStore,
        todoStore: ProjectTodoStore,
        toolLaunchers: ToolLauncherStore,
        referenceStore: ReferenceStore,
        quickLauncher: QuickLauncherStore,
        pluginCloser: PluginCloserManager,
        globalHotkey: GlobalHotkeyManager,
        dailyFocus: DailyFocusStore,
        settingsStore: SettingsStore
    ) {
        self.appStore = appStore
        self.listeningStore = listeningStore
        self.metadataStore = metadataStore
        self.progressStore = progressStore
        self.notesStore = notesStore
        self.todoStore = todoStore
        self.toolLaunchers = toolLaunchers
        self.referenceStore = referenceStore
        self.quickLauncher = quickLauncher
        self.pluginCloser = pluginCloser
        self.globalHotkey = globalHotkey
        self.dailyFocus = dailyFocus
        self.settingsStore = settingsStore
    }

    func prepareForPresentation() {
        pendingActionProject = nil
        pendingActions = []
        selectedActionIndex = 0
        focusToken &+= 1
        selectAllToken &+= 1
        refreshResults(resetSelection: false)
    }

    var isActionMenuPresented: Bool {
        pendingActionProject != nil && !pendingActions.isEmpty
    }

    var shouldShowGenrePopupBar: Bool {
        !selectedGenres.isEmpty || !results.matchingGenres.isEmpty
    }

    func selectGenreTag(_ genre: String) {
        selectedGenres = ProjectGenreCatalog.merged(selectedGenres, adding: [genre])
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            query = ""
        }
        focusToken &+= 1
    }

    func removeGenreTag(_ genre: String) {
        let target = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        selectedGenres.removeAll { $0.lowercased() == target }
        focusToken &+= 1
    }

    func clearGenreTags() {
        selectedGenres.removeAll()
        focusToken &+= 1
    }

    func presentActionMenu(for project: Project) {
        let actions = SpotlightProjectAction.actions(for: project)
        pendingActionProject = project
        pendingActions = actions
        selectedActionIndex = actions.firstIndex(where: { $0.isEnabled(for: project) }) ?? 0
        onContentSizeHintChanged?()
    }

    func dismissActionMenu() {
        pendingActionProject = nil
        pendingActions = []
        selectedActionIndex = 0
        focusToken &+= 1
        onContentSizeHintChanged?()
    }

    func moveActionSelection(delta: Int) {
        let count = pendingActions.count
        guard count > 0, delta != 0 else {
            if count == 0 { selectedActionIndex = 0 }
            return
        }
        guard let project = pendingActionProject else {
            selectedActionIndex = ((selectedActionIndex + delta) % count + count) % count
            return
        }
        let step = delta > 0 ? 1 : -1
        for _ in 0..<abs(delta) {
            for offset in 1...count {
                let candidate = ((selectedActionIndex + step * offset) % count + count) % count
                if pendingActions[candidate].isEnabled(for: project) {
                    selectedActionIndex = candidate
                    break
                }
            }
        }
    }

    func executePendingAction() {
        guard let project = pendingActionProject,
              pendingActions.indices.contains(selectedActionIndex) else { return }
        executeProjectAction(pendingActions[selectedActionIndex], for: project)
    }

    @discardableResult
    func triggerAction(atOneBasedIndex number: Int) -> Bool {
        let index = number - 1
        guard let project = pendingActionProject,
              pendingActions.indices.contains(index) else { return false }
        let action = pendingActions[index]
        if action.isEnabled(for: project) {
            selectedActionIndex = index
            executeProjectAction(action, for: project)
        }
        return true
    }

    func executeProjectAction(_ action: SpotlightProjectAction, for project: Project) {
        guard action.isEnabled(for: project) else { return }

        pendingActionProject = nil
        pendingActions = []
        selectedActionIndex = 0

        switch action {
        case .openInAbleton:
            onRequestDismiss?(false, false)
            if project.isOffloaded {
                showMainWindowAction()
            }
            openInAbletonAction(project)

        case .openInApp:
            onRequestDismiss?(false, false)
            openProjectInAppAction(project)

        case .revealInFinder:
            onRequestDismiss?(false, true)
            revealInFinderAction(project.folderURL)

        case .play:
            guard let track = project.primaryTrack else { return }
            onRequestDismiss?(false, false)
            playProjectTrackAction(track, project)
        }
    }

    func refreshResults(resetSelection: Bool) {
        guard let appStore else {
            results = SpotlightSearchResults(items: [], countsByCategory: [:], sections: [])
            return
        }

        var searchableProjects = appStore.visibleProjects
        if let external = appStore.externalOpenProject,
           !searchableProjects.contains(where: { $0.folderURL == external.folderURL }) {
            searchableProjects.append(external)
        }

        let context = SpotlightSearchContext(
            projects: searchableProjects,
            folderTree: appStore.folderTree,
            favourites: appStore.favourites,
            rootFolderURL: appStore.rootFolderURL,
            playlists: listeningStore?.playlists ?? [],
            listeningFolders: listeningStore?.folders ?? [],
            clientNames: ClientWorkManager.shared.discoveredClientNames,
            clientBaseURL: ClientWorkManager.shared.clientWorkBaseURL,
            userTools: toolLaunchers?.tools ?? [],
            quickMacros: quickLauncher?.items ?? [],
            metadataForProject: { [weak metadataStore] project in
                metadataStore?.metadata(for: project) ?? ProjectMetadata()
            },
            progressForProject: { [weak progressStore] project in
                progressStore?.progress(for: project) ?? ProjectProgress()
            },
            noteForProject: { [weak notesStore] project in
                notesStore?.note(for: project) ?? ""
            },
            todosForProject: { [weak todoStore] project in
                todoStore?.todos(for: project) ?? []
            },
            referencesForProject: { [weak referenceStore] project in
                referenceStore?.streamingReferences(for: project) ?? []
            }
        )

        results = SpotlightSearchEngine.search(
            query: query,
            category: selectedCategory,
            context: context,
            selectedGenres: selectedGenres,
            genreMatchMode: genreFilterMatchMode
        )

        if resetSelection {
            selectedIndex = 0
        } else if !results.items.isEmpty {
            selectedIndex = min(selectedIndex, results.items.count - 1)
        } else {
            selectedIndex = 0
        }
        onContentSizeHintChanged?()
    }

    var selectedItem: SpotlightSearchItem? {
        guard results.items.indices.contains(selectedIndex) else { return nil }
        return results.items[selectedIndex]
    }

    func moveSelection(delta: Int) {
        let count = results.items.count
        guard count > 0 else {
            selectedIndex = 0
            return
        }
        let next = (selectedIndex + delta + count) % count
        selectedIndex = next
    }

    func cycleCategory(forward: Bool) {
        let all = SpotlightCategory.allCases
        guard let idx = all.firstIndex(of: selectedCategory) else { return }
        let next = forward
            ? (idx + 1) % all.count
            : (idx - 1 + all.count) % all.count
        selectedCategory = all[next]
    }

    func openParentProject(for item: SpotlightSearchItem) {
        guard let project = item.parentProject else { return }
        onRequestDismiss?(false, false)
        openProjectInAppAction(project)
        showMainWindowAction()
    }

    func executeSelected(revealInFinder: Bool = false, quickPlay: Bool = false, openParentProject: Bool = false) {
        guard let item = selectedItem else { return }
        execute(item, revealInFinder: revealInFinder, quickPlay: quickPlay, openParentProject: openParentProject)
    }

    func execute(_ item: SpotlightSearchItem, revealInFinder: Bool = false, quickPlay: Bool = false, openParentProject: Bool = false) {
        if revealInFinder, let revealURL = item.revealURL {
            onRequestDismiss?(false, true)
            revealInFinderAction(revealURL)
            return
        }

        if openParentProject, item.parentProject != nil {
            self.openParentProject(for: item)
            return
        }

        if quickPlay {
            toggleQuickPlay(for: item)
            return
        }

        switch item.kind {
        case .project(let project):
            presentActionMenu(for: project)

        case .playlist(let playlist):
            onRequestDismiss?(false, false)
            appStore?.openListeningPlaylist(playlist.id)
            showMainWindowAction()

        case .listeningFolder(let folder):
            onRequestDismiss?(false, false)
            appStore?.openListeningFolder(folder.id)
            showMainWindowAction()

        case .audioTrack(let track, let project):
            onRequestDismiss?(false, false)
            appStore?.selectedProject = project
            appStore?.playTrack(track)

        case .abletonVersion(let version, let project):
            onRequestDismiss?(false, false)
            appStore?.openInAbleton(project, version: version)

        case .listeningTrack(let track, let playlist):
            guard track.fileExists else { return }
            onRequestDismiss?(false, false)
            appStore?.playListeningTrack(track.asTrack(), in: playlist)

        case .libraryFolder(let url, _, _, _):
            onRequestDismiss?(false, false)
            appStore?.openLibraryFolder(url)
            showMainWindowAction()

        case .client(let name, _, _, _):
            onRequestDismiss?(false, false)
            appStore?.openClientInStudioHub(name)
            showMainWindowAction()

        case .builtinTool(let destination):
            executeBuiltinTool(destination)

        case .userTool(let tool):
            onRequestDismiss?(false, false)
            toolLaunchers?.launch(tool)

        case .quickLauncherMacro(let macro):
            onRequestDismiss?(false, false)
            quickLauncher?.trigger(macro)

        case .streamingReference(let ref, _):
            onRequestDismiss?(false, false)
            NSWorkspace.shared.open(ref.url)
        }
    }

    func toggleQuickPlay(for item: SpotlightSearchItem) {
        guard let appStore else { return }
        if let track = item.playableTrack {
            if appStore.audioPlayer.currentTrack?.id == track.id {
                appStore.audioPlayer.togglePlayPause()
                return
            }
            if let playlist = item.playablePlaylist {
                appStore.playListeningTrack(track, in: playlist)
            } else {
                if case .project(let project) = item.kind {
                    appStore.selectedProject = project
                } else if case .audioTrack(_, let project) = item.kind {
                    appStore.selectedProject = project
                }
                appStore.playTrack(track)
            }
        } else if let playlist = item.playablePlaylist {
            appStore.playListeningPlaylist(playlist)
        }
    }

    private func executeBuiltinTool(_ destination: SpotlightBuiltinDestination) {
        onRequestDismiss?(false, false)
        switch destination {
        case .library:
            appStore?.activeWorkspaceSection = .library
            showMainWindowAction()
        case .listening:
            appStore?.activeWorkspaceSection = .listening
            showMainWindowAction()
        case .studioHub:
            appStore?.activeWorkspaceSection = .home
            showMainWindowAction()
        case .releases:
            appStore?.activeWorkspaceSection = .releases
            showMainWindowAction()
        case .toolsHub:
            appStore?.activeWorkspaceSection = .tools
            showMainWindowAction()
        case .abCompare:
            openWindowAction?("ab-compare")
            WindowPresenter.showABCompare()
        case .projectNotes:
            openWindowAction?("project-notes")
            WindowPresenter.showProjectNotes()
        case .untitledAutomation:
            openWindowAction?("untitled-automation")
            WindowPresenter.showUntitledAutomation(dismissingMenuBarPanel: false)
        case .channelPluginRunner:
            openWindowAction?("channel-plugin-runner")
            WindowPresenter.showChannelPluginRunner()
        case .closePluginWindows:
            pluginCloser?.closePluginWindows()
        case .abletonAutoExport:
            globalHotkey?.triggerExport()
        case .nameGenerator:
            openWindowAction?("name-generator")
            WindowPresenter.showNameGenerator(dismissingMenuBarPanel: false)
        case .sampleLibraryCleaner:
            openWindowAction?("sample-library-cleaner")
            WindowPresenter.showSampleLibraryCleaner()
        case .focusTimer:
            openWindowAction?("focus-timer")
            WindowPresenter.showFocusTimer(pinned: dailyFocus?.keepsTimerOnTop ?? true)
        case .focusPlanner:
            openWindowAction?("focus-planner")
            WindowPresenter.showFocusPlanner()
        case .workflowEditor:
            openWindowAction?("studio-companion")
            WindowPresenter.showWorkflowEditor()
        case .crashAnalyzer:
            toolLaunchers?.launchAbletonCrashAnalyzer()
        case .toggleFloatingHUD:
            guard let settingsStore else { return }
            settingsStore.isFloatingWidgetActive.toggle()
            if settingsStore.isFloatingWidgetActive {
                openWindowAction?("floating-widget")
                WindowPresenter.showFloatingWidget(
                    pinned: settingsStore.isFloatingWidgetPinned,
                    collapsed: settingsStore.isFloatingWidgetCollapsed
                )
            } else {
                WindowPresenter.hideFloatingWidget()
            }
        case .settings:
            NSApp.activate(ignoringOtherApps: true)
            openSettingsAction?()
        }
    }
}

@MainActor
final class SpotlightPanelPresenter: NSObject {
    static let shared = SpotlightPanelPresenter()

    let controller = SpotlightSearchController()

    private var panel: SpotlightNSPanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var previousFrontmostApp: NSRunningApplication?
    private let panelWidth: CGFloat = 650

    private override init() {
        super.init()
        controller.onRequestDismiss = { [weak self] restorePrevious, immediate in
            self?.hide(restorePreviousApp: restorePrevious, immediate: immediate)
        }
        controller.onContentSizeHintChanged = { [weak self] in
            self?.updatePanelHeight()
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var hasLoadedPanel: Bool {
        panel != nil
    }

    func deactivate() {
        removeMonitors()
        previousFrontmostApp = nil
        controller.dismissActionMenu()
        if let panel {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
            self.panel = nil
        }
    }

    func registerSceneActions(
        openWindow: @escaping (String) -> Void,
        openSettings: @escaping () -> Void
    ) {
        controller.openWindowAction = openWindow
        controller.openSettingsAction = openSettings
        if SpotlightHotkeyManager.shared?.isEnabled == true {
            prewarmIfNeeded()
        }
    }

    func prewarmIfNeeded() {
        guard panel == nil else { return }
        let frame = targetPanelFrame()
        createPanel(frame: frame)
    }

    func toggle() {
        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    func show() {
        let currentBundle = Bundle.main.bundleIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != currentBundle {
            previousFrontmostApp = front
        } else {
            previousFrontmostApp = nil
        }

        controller.prepareForPresentation()

        let frame = targetPanelFrame()
        if panel == nil {
            createPanel(frame: frame)
        }

        guard let panel else { return }
        panel.setFrame(frame, display: false)
        panel.alphaValue = 1.0

        // Present as a non-activating floating panel so Ableton Live / other apps
        // keep frontmost focus and opening doesn't wait on a cross-display app activation.
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()

        installKeyMonitor()
        installResignObserver()

        Task { @MainActor [weak self] in
            await ClientWorkManager.shared.refreshDiscoveredClientsAsync()
            guard let self, self.isVisible else { return }
            self.controller.refreshResults(resetSelection: false)
        }
    }

    private func targetPanelFrame() -> NSRect {
        let targetScreen = activeScreen()
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetHeight = desiredPanelHeight()
        let x = visible.midX - panelWidth / 2
        let topY = visible.maxY - max(96, visible.height * 0.16)
        return NSRect(x: x, y: topY - targetHeight, width: panelWidth, height: targetHeight)
    }

    func hide(restorePreviousApp: Bool = false, immediate: Bool = false) {
        removeMonitors()
        guard let panel else { return }
        let appToRestore = restorePreviousApp ? previousFrontmostApp : nil
        previousFrontmostApp = nil

        if panel.isVisible {
            panel.orderOut(nil)
        }
        panel.alphaValue = 1.0

        if let appToRestore, !appToRestore.isTerminated, NSApp.isActive {
            appToRestore.activate()
        }
    }

    private func createPanel(frame: NSRect) {
        let newPanel = SpotlightNSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Spotlight Search"
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = false
        newPanel.level = .popUpMenu
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.isMovableByWindowBackground = false
        newPanel.hidesOnDeactivate = false

        var rootView: AnyView = AnyView(
            SpotlightSearchView(controller: controller)
        )
        if let appStore = controller.appStore {
            rootView = AnyView(
                rootView
                    .environmentObject(appStore)
                    .environmentObject(appStore.audioPlayer)
            )
        }
        if let settings = controller.settingsStore {
            rootView = AnyView(rootView.environmentObject(settings))
        }
        if let hotkey = SpotlightHotkeyManager.shared {
            rootView = AnyView(rootView.environmentObject(hotkey))
        }

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        newPanel.contentView = hostingView
        self.panel = newPanel
    }

    private func desiredPanelHeight() -> CGFloat {
        let count = controller.results.items.count
        let sectionCount = controller.results.sections.count
        let genreStripHeight: CGFloat = controller.shouldShowGenrePopupBar ? 34 : 0
        let minRequired: CGFloat = (controller.isActionMenuPresented ? 372 : 220) + genreStripHeight
        if count == 0 {
            return max(192 + genreStripHeight, minRequired)
        }
        let headerAndSearch: CGFloat = 104 + genreStripHeight
        let footer: CGFloat = 34
        let rowsHeight = CGFloat(count) * 48
        let sectionHeadersHeight = controller.selectedCategory == .all ? CGFloat(sectionCount) * 24 : 0
        let raw = headerAndSearch + rowsHeight + sectionHeadersHeight + footer + 14
        return min(max(raw, minRequired), 560)
    }

    private func updatePanelHeight() {
        guard let panel, panel.isVisible else { return }
        let targetHeight = desiredPanelHeight()
        var frame = panel.frame
        let topY = frame.maxY
        guard abs(frame.height - targetHeight) > 1 else { return }
        frame.size.height = targetHeight
        frame.origin.y = topY - targetHeight
        panel.setFrame(frame, display: true)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return mouseScreen
        }
        return NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, panel.isKeyWindow else {
                return event
            }

            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])

            switch Int(event.keyCode) {
            case kVK_Escape:
                if self.controller.isActionMenuPresented {
                    self.controller.dismissActionMenu()
                } else {
                    self.hide(restorePreviousApp: true)
                }
                return nil

            case kVK_DownArrow:
                if self.controller.isActionMenuPresented {
                    self.controller.moveActionSelection(delta: 1)
                } else {
                    self.controller.moveSelection(delta: 1)
                }
                return nil

            case kVK_UpArrow:
                if self.controller.isActionMenuPresented {
                    self.controller.moveActionSelection(delta: -1)
                } else {
                    self.controller.moveSelection(delta: -1)
                }
                return nil

            case kVK_Tab:
                if !self.controller.isActionMenuPresented {
                    self.controller.cycleCategory(forward: !flags.contains(.shift))
                }
                return nil

            case kVK_Return, kVK_ANSI_KeypadEnter:
                let reveal = flags.contains(.command)
                let quickPlay = flags.contains(.option)
                let openParent = flags.contains(.shift)
                if self.controller.isActionMenuPresented {
                    if reveal, let project = self.controller.pendingActionProject {
                        self.controller.executeProjectAction(.revealInFinder, for: project)
                    } else if quickPlay, let item = self.controller.selectedItem {
                        self.controller.toggleQuickPlay(for: item)
                    } else {
                        self.controller.executePendingAction()
                    }
                } else {
                    self.controller.executeSelected(
                        revealInFinder: reveal,
                        quickPlay: quickPlay,
                        openParentProject: openParent
                    )
                }
                return nil

            default:
                if self.controller.isActionMenuPresented && flags.isEmpty {
                    if let chars = event.charactersIgnoringModifiers,
                       chars.count == 1,
                       let digit = Int(chars),
                       self.controller.triggerAction(atOneBasedIndex: digit) {
                        return nil
                    }
                    self.controller.dismissActionMenu()
                }
                break
            }

            if flags == .command, let chars = event.charactersIgnoringModifiers, let num = Int(chars) {
                let all = SpotlightCategory.allCases
                if (1...all.count).contains(num) {
                    if self.controller.isActionMenuPresented {
                        self.controller.dismissActionMenu()
                    }
                    self.controller.selectedCategory = all[num - 1]
                    return nil
                }
            }

            return event
        }
    }

    private func installResignObserver() {
        guard resignObserver == nil, let panel else { return }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hide(restorePreviousApp: false)
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}
