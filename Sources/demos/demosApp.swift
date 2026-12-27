import SwiftUI

private enum LegacyDefaultsMigration {
    private static let legacyDomain = "com.enricodalpos.demos"
    private static let migrationKey = "didMigrateLegacyDemosDefaults"

    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationKey) else { return }
        let currentDomain = Bundle.main.bundleIdentifier ?? "com.enricodalpos.goodvibrationshq"
        let currentValues = defaults.persistentDomain(forName: currentDomain) ?? [:]
        let legacyValues = defaults.persistentDomain(forName: legacyDomain) ?? [:]
        for (key, value) in legacyValues where currentValues[key] == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: migrationKey)
    }
}

@main
struct demosApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDiagnostics.self) private var lifecycleDiagnostics
    @StateObject private var store = {
        LegacyDefaultsMigration.run()
        return AppStore()
    }()
    @StateObject private var settings      = SettingsStore()
    @StateObject private var updateChecker = UpdateChecker()
    @StateObject private var toolLaunchers = ToolLauncherStore()
    @StateObject private var untitledSync = UntitledSyncStore()
    @StateObject private var projectNotes = ProjectNotesStore()
    @StateObject private var references = ReferenceStore()
    @StateObject private var projectProgress = ProjectProgressStore()
    @StateObject private var projectArtwork = ProjectArtworkStore()
    @StateObject private var studioWorkflow = StudioWorkflowStore()
    @StateObject private var collectionColors = CollectionColorStore()
    @StateObject private var projectTodos = ProjectTodoStore()
    @StateObject private var projectMetadata = ProjectMetadataStore()
    @StateObject private var comparisonMarkers = ComparisonMarkerStore()
    @StateObject private var dailyFocus = DailyFocusStore()
    @StateObject private var focusCalendar = FocusCalendarStore()
    @StateObject private var globalHotkey = GlobalHotkeyManager()
    @StateObject private var spotlightHotkey = SpotlightHotkeyManager()
    @StateObject private var dragScroll = AbletonDragScrollManager()
    @StateObject private var launcherStore = QuickLauncherStore()
    @StateObject private var pluginCloser = PluginCloserManager()
    @StateObject private var listeningStore = ListeningStore()
    @StateObject private var listeningSync = ListeningSyncStore()
    @Environment(\.openWindow) private var openWindow
    @AppStorage(ProjectDockSizing.storageKey) private var projectDockHeight = ProjectDockSizing.defaultHeight

    var body: some Scene {

        // MARK: - Main window
        Window("goodvibrations HQ", id: "main-window") {
            ContentView()
                .environmentObject(store)
                .environmentObject(store.audioPlayer)
                .environmentObject(settings)
                .environmentObject(updateChecker)
                .environmentObject(untitledSync)
                .environmentObject(projectNotes)
                .environmentObject(references)
                .environmentObject(projectProgress)
                .environmentObject(projectArtwork)
                .environmentObject(studioWorkflow)
                .environmentObject(collectionColors)
                .environmentObject(projectTodos)
                .environmentObject(projectMetadata)
                .environmentObject(comparisonMarkers)
                .environmentObject(toolLaunchers)
                .environmentObject(dailyFocus)
                .environmentObject(focusCalendar)
                .environmentObject(globalHotkey)
                .environmentObject(spotlightHotkey)
                .environmentObject(dragScroll)
                .environmentObject(launcherStore)
                .environmentObject(pluginCloser)
                .environmentObject(listeningStore)
                .environmentObject(listeningSync)
                .onAppear {
                    let syncRef = listeningSync
                    let listeningRef = listeningStore
                    let storeRef = store
                    let metadataRef = projectMetadata
                    let markersRef = comparisonMarkers
                    listeningRef.onLibraryPersisted = { [weak syncRef, weak listeningRef, weak storeRef, weak metadataRef, weak markersRef] in
                        guard let syncRef, let listeningRef, let storeRef, let metadataRef else { return }
                        syncRef.scheduleAutoSyncIfEnabled(
                            listeningStore: listeningRef,
                            projects: storeRef.projects,
                            metadataStore: metadataRef,
                            comparisonMarkers: markersRef
                        )
                    }
                    storeRef.shouldWatchProjectExports = { [weak listeningRef] folderURL in
                        listeningRef?.hasWatchedPlaylist(forProjectFolder: folderURL) == true
                    }
                    storeRef.onProjectsUpdated = { [weak listeningRef] updatedProjects in
                        listeningRef?.syncDefaultProjectExports(for: updatedProjects)
                    }
                    if !storeRef.projects.isEmpty {
                        listeningRef.syncDefaultProjectExports(for: storeRef.projects)
                    }
                }
        }
        .defaultSize(width: 1100, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("goodvibrations HQ Window") {
                    openWindow(id: "main-window")
                    WindowPresenter.showMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu("Playback") {
                Button("Play / Pause")    { store.audioPlayer.togglePlayPause() }
                Button("Next Track")      { store.playNext() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Previous Track")  { store.playPrevious() }
                    .keyboardShortcut(.leftArrow,  modifiers: .command)
            }

            CommandMenu("Tools") {
                toolsSearchAndExportCommands
                Divider()
                toolsProjectWindowCommands
                toolsStudioWindowCommands
                Divider()
                toolsUtilityCommands
            }

            CommandMenu("Project Panel") {
                Button("Increase Project Panel Size") {
                    projectDockHeight = ProjectDockSizing.adjusted(
                        projectDockHeight,
                        by: ProjectDockSizing.keyboardStep
                    )
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("Decrease Project Panel Size") {
                    projectDockHeight = ProjectDockSizing.adjusted(
                        projectDockHeight,
                        by: -ProjectDockSizing.keyboardStep
                    )
                }
                .keyboardShortcut("-", modifiers: .command)
            }

            CommandGroup(after: .windowArrangement) {
                Button("Open Music Folder…") { store.selectFolder() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Refresh Library")    { Task { await store.scan() } }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Toggle Appearance") { settings.appearanceMode = settings.appearanceMode.next }
            }
        }

        Window("[untitled] Automation", id: "untitled-automation") {
            UntitledAutomationView()
                .environmentObject(untitledSync)
        }
        .defaultSize(width: 520, height: 500)
        .windowResizability(.contentSize)

        Window("Project Notes", id: "project-notes") {
            ProjectNotesWindow()
                .environmentObject(store)
                .environmentObject(projectNotes)
        }
        .defaultSize(width: 390, height: 430)

        Window("Versions", id: "ab-compare") {
            ABComparisonView()
                .environmentObject(store)
                .environmentObject(store.audioPlayer)
                .environmentObject(references)
                .environmentObject(projectProgress)
                .environmentObject(comparisonMarkers)
                .environmentObject(globalHotkey)
                .environmentObject(launcherStore)
                .environmentObject(pluginCloser)
                .environmentObject(listeningStore)
                .environmentObject(listeningSync)
                .environmentObject(projectMetadata)
        }
        .defaultSize(width: 1120, height: 720)

        Window("Project Artwork", id: "project-artwork") {
            if let project = store.selectedProject {
                ArtworkPickerView(project: project)
                    .environmentObject(projectArtwork)
            }
        }
        .defaultSize(width: 760, height: 620)

        Window("Workflow Editor", id: "studio-companion") {
            WorkflowEditorWindow()
                .environmentObject(studioWorkflow)
        }
        .defaultSize(width: 720, height: 720)

        Window("Channel Plugin Runner", id: "channel-plugin-runner") {
            AbletonChannelPluginRunnerView()
                .environmentObject(store)
        }
        .defaultSize(width: 490, height: 590)

        Window("Name Generator", id: "name-generator") {
            ProjectNameGeneratorView()
        }
        .defaultSize(width: 680, height: 650)

        Window("Focus Timer", id: "focus-timer") {
            FloatingFocusTimerView()
                .environmentObject(store)
                .environmentObject(dailyFocus)
        }
        .defaultSize(width: 292, height: 500)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        Window("Focus Planner", id: "focus-planner") {
            FocusPlannerView()
                .environmentObject(store)
                .environmentObject(dailyFocus)
                .environmentObject(focusCalendar)
                .environmentObject(projectTodos)
        }
        .defaultSize(width: 1180, height: 700)

        Window("Sample Library Cleaner", id: "sample-library-cleaner") {
            SampleLibraryCleanerView()
                .environmentObject(store)
        }
        .defaultSize(width: 960, height: 680)

        Window("goodvibrations HUD", id: "floating-widget") {
            FloatingWidgetView()
                .environmentObject(store)
                .environmentObject(store.audioPlayer)
                .environmentObject(settings)
                .environmentObject(globalHotkey)
                .environmentObject(launcherStore)
                .environmentObject(pluginCloser)
                .environmentObject(listeningStore)
                .environmentObject(listeningSync)
                .environmentObject(projectMetadata)
                .environmentObject(projectTodos)
        }
        .defaultSize(width: 330, height: 580)
        .windowStyle(.hiddenTitleBar)

        // MARK: - Settings (⌘,)
        Settings {
            SettingsView()
                .environmentObject(store)
                .environmentObject(settings)
                .environmentObject(globalHotkey)
                .environmentObject(spotlightHotkey)
                .environmentObject(dragScroll)
                .environmentObject(launcherStore)
                .environmentObject(pluginCloser)
                .environmentObject(listeningStore)
                .environmentObject(listeningSync)
                .environmentObject(projectMetadata)
                .environmentObject(projectArtwork)
        }

        // MARK: - Menu bar extra
        MenuBarExtra(
            isInserted: Binding(
                get: { settings.isMenuBarExtraEnabled },
                set: { newValue in
                    guard settings.isMenuBarExtraEnabled != newValue else { return }
                    settings.isMenuBarExtraEnabled = newValue
                }
            )
        ) {
            FavouritesMenuView()
                .environmentObject(store)
                .environmentObject(settings)
                .environmentObject(toolLaunchers)
                .environmentObject(untitledSync)
                .environmentObject(projectNotes)
                .environmentObject(references)
                .environmentObject(studioWorkflow)
                .environmentObject(globalHotkey)
                .environmentObject(dailyFocus)
                .environmentObject(pluginCloser)
                .environmentObject(launcherStore)
        } label: {
            Image(systemName: "music.note")
        }
        .menuBarExtraStyle(.window)

    }

    @ViewBuilder
    private var toolsSearchAndExportCommands: some View {
        Button("Spotlight Search (\(spotlightHotkey.shortcutDisplayString))…") {
            SpotlightPanelPresenter.shared.toggle()
        }
        .disabled(!spotlightHotkey.isEnabled)

        Divider()

        Button("Ableton Auto-Export") {
            globalHotkey.triggerExport()
        }
        .keyboardShortcut(.f1, modifiers: [])

        Button("Ableton Auto-Export (Alternative)") {
            globalHotkey.triggerExport()
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
    }

    @ViewBuilder
    private var toolsProjectWindowCommands: some View {
        Button("Versions (A/B Compare)…") {
            openWindow(id: "ab-compare")
            WindowPresenter.showABCompare()
        }
        .keyboardShortcut("v", modifiers: [.command, .shift])

        Button("Project Notes…") {
            openWindow(id: "project-notes")
            WindowPresenter.showProjectNotes()
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])

        Button("[untitled] Automation…") {
            openWindow(id: "untitled-automation")
            WindowPresenter.showUntitledAutomation(dismissingMenuBarPanel: false)
        }
        .keyboardShortcut("u", modifiers: [.command, .shift])

        Button("Channel Plugin Runner…") {
            openWindow(id: "channel-plugin-runner")
            WindowPresenter.showChannelPluginRunner()
        }
        .keyboardShortcut("p", modifiers: [.command, .option])

        Button("Close All Plugin Windows") {
            pluginCloser.closePluginWindows()
        }
        .keyboardShortcut("w", modifiers: [.command, .option])
    }

    @ViewBuilder
    private var toolsStudioWindowCommands: some View {
        Button("Name Generator…") {
            openWindow(id: "name-generator")
            WindowPresenter.showNameGenerator(dismissingMenuBarPanel: false)
        }

        Button("Workflow Editor…") {
            openWindow(id: "studio-companion")
            WindowPresenter.showWorkflowEditor()
        }

        Button("Sample Library Cleaner…") {
            openWindow(id: "sample-library-cleaner")
            WindowPresenter.showSampleLibraryCleaner()
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
    }

    @ViewBuilder
    private var toolsUtilityCommands: some View {
        Button(settings.isFloatingWidgetActive ? "Hide Floating HUD" : "Show Floating HUD") {
            settings.isFloatingWidgetActive.toggle()
            if settings.isFloatingWidgetActive {
                openWindow(id: "floating-widget")
                WindowPresenter.showFloatingWidget(pinned: settings.isFloatingWidgetPinned, collapsed: settings.isFloatingWidgetCollapsed)
            } else {
                WindowPresenter.hideFloatingWidget()
            }
        }
        .keyboardShortcut("w", modifiers: [.command, .shift])

        Button(settings.isStandaloneQuickLauncherActive ? "Hide Floating Shortcuts" : "Show Floating Shortcuts") {
            settings.isStandaloneQuickLauncherActive.toggle()
            if settings.isStandaloneQuickLauncherActive {
                QuickLauncherPanelPresenter.shared.showStandalone(
                    launcherStore: launcherStore,
                    settings: settings
                )
            } else {
                QuickLauncherPanelPresenter.shared.hideStandalone()
            }
        }

        Divider()

        Button("Focus Timer…") {
            openWindow(id: "focus-timer")
            WindowPresenter.showFocusTimer(pinned: dailyFocus.keepsTimerOnTop)
        }

        Button("Focus Planner…") {
            openWindow(id: "focus-planner")
            WindowPresenter.showFocusPlanner()
        }

        Divider()

        Button("Ableton Crash Analyzer…") {
            toolLaunchers.launchAbletonCrashAnalyzer()
        }
    }
}
