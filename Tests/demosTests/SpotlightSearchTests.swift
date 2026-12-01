import XCTest
@testable import demos

@MainActor
final class SpotlightSearchTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "SpotlightSearchTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    // MARK: - SpotlightHotkeyManager Tests

    func testDefaultShortcutIsCommandOptionG() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let manager = SpotlightHotkeyManager(defaults: defaults, installMonitors: false)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertTrue(manager.isGlobal)
        XCTAssertTrue(manager.useCommand)
        XCTAssertTrue(manager.useOption)
        XCTAssertFalse(manager.useShift)
        XCTAssertFalse(manager.useControl)
        XCTAssertEqual(manager.key, "g")
        XCTAssertEqual(manager.shortcutDisplayString, "⌥⌘G")
    }

    func testCustomShortcutPersistsAndResets() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let manager = SpotlightHotkeyManager(defaults: defaults, installMonitors: false)
        manager.updateShortcut(
            key: "space",
            useCommand: false,
            useOption: true,
            useShift: false,
            useControl: true
        )
        manager.isGlobal = false

        XCTAssertEqual(manager.shortcutDisplayString, "⌃⌥Space")

        let reloaded = SpotlightHotkeyManager(defaults: defaults, installMonitors: false)
        XCTAssertEqual(reloaded.key, "space")
        XCTAssertEqual(reloaded.shortcutDisplayString, "⌃⌥Space")
        XCTAssertFalse(reloaded.isGlobal)

        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.shortcutDisplayString, "⌥⌘G")
        XCTAssertTrue(reloaded.isGlobal)
        XCTAssertTrue(reloaded.isEnabled)
    }

    func testQuickAccessTogglesDefaultEnabledAndPersistInSettingsStore() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let settings = SettingsStore(defaults: defaults, refreshApps: false)
        XCTAssertTrue(settings.isMenuBarExtraEnabled)
        XCTAssertTrue(settings.isFloatingWidgetActive)

        settings.isMenuBarExtraEnabled = false
        settings.isFloatingWidgetActive = false

        let reloaded = SettingsStore(defaults: defaults, refreshApps: false)
        XCTAssertFalse(reloaded.isMenuBarExtraEnabled)
        XCTAssertFalse(reloaded.isFloatingWidgetActive)
    }

    func testKeySanitizationAndFunctionKeyDetection() {
        XCTAssertEqual(SpotlightHotkeyManager.sanitizeKey("  K "), "k")
        XCTAssertEqual(SpotlightHotkeyManager.sanitizeKey("F5"), "f5")
        XCTAssertEqual(SpotlightHotkeyManager.sanitizeKey("SPACE"), "space")
        XCTAssertEqual(SpotlightHotkeyManager.sanitizeKey(""), "g")
        XCTAssertTrue(SpotlightHotkeyManager.isFunctionKey("f1"))
        XCTAssertTrue(SpotlightHotkeyManager.isFunctionKey("F12"))
        XCTAssertFalse(SpotlightHotkeyManager.isFunctionKey("g"))
    }

    // MARK: - SpotlightSearchEngine Tests

    private func makeFixtureContext() -> SpotlightSearchContext {
        let now = Date()
        let rootURL = URL(fileURLWithPath: "/Music/Ableton")
        let clientBaseURL = URL(fileURLWithPath: "/Music/MIXING - MASTERING WORK")

        let solarFolder = rootURL.appendingPathComponent("2026/Solar Drift", isDirectory: true)
        let solarExport = Track(
            url: solarFolder.appendingPathComponent("Exports/Solar Drift Master v3.wav"),
            modificationDate: now,
            creationDate: now,
            relativeFolder: "Exports"
        )
        let solarALS = AbletonVersion(
            url: solarFolder.appendingPathComponent("Solar Drift v3.als"),
            modificationDate: now,
            creationDate: now
        )
        let solarProject = Project(
            name: "Solar Drift",
            folderURL: solarFolder,
            tracks: [solarExport],
            versions: [solarALS],
            creationDate: now,
            tags: ["Ambient", "Green"],
            bpm: 124,
            plugins: ["ValhallaVintageVerb", "FabFilter Pro-Q 4"],
            activity: ProjectActivity(backupCount: 8, sessionCount: 3, estimatedWorkTime: 7200),
            latestModification: now,
            key: "F♯ minor"
        )

        let clientSongFolder = clientBaseURL.appendingPathComponent("Francisco Luz/Midnight Echo", isDirectory: true)
        let clientExport = Track(
            url: clientSongFolder.appendingPathComponent("Midnight Echo Mix2.mp3"),
            modificationDate: now.addingTimeInterval(-3600),
            creationDate: now,
            relativeFolder: ""
        )
        let clientProject = Project(
            name: "Midnight Echo",
            folderURL: clientSongFolder,
            tracks: [clientExport],
            versions: [],
            creationDate: now,
            tags: [],
            bpm: 98,
            plugins: ["SSL 4000 E"],
            activity: ProjectActivity(),
            latestModification: now.addingTimeInterval(-3600)
        )

        let yearFolderNode = FolderNode(
            url: rootURL.appendingPathComponent("2026", isDirectory: true),
            name: "2026",
            project: nil,
            children: [
                FolderNode(url: solarFolder, name: "Solar Drift", project: solarProject, children: [])
            ]
        )

        let listeningFolder = ListeningFolder(name: "Club Sets")
        let playlistTrack = ListeningTrack(
            filePath: solarExport.url.path,
            customTitle: "Solar Drift (Club Edit)",
            notes: "Needs louder kick"
        )
        let playlist = ListeningPlaylist(
            name: "Summer Live Set",
            subtitle: "Festival openers",
            folderID: listeningFolder.id,
            isPinned: true,
            tracks: [playlistTrack]
        )

        let userTool = ToolLauncher(
            id: UUID(),
            name: "Audio Router Utility",
            path: "/Applications/AudioRouter.app",
            dateAdded: now,
            kind: .file,
            activateBundleIdentifier: nil
        )
        let quickMacro = QuickLauncherItem(title: "Pro-Q 4", key: "5", category: "EQ")
        let spotifyRef = StreamingReference(
            title: "Bonobo Late Night Mix",
            url: URL(string: "https://open.spotify.com/track/123456")!,
            service: .spotify
        )

        return SpotlightSearchContext(
            projects: [solarProject, clientProject],
            folderTree: [yearFolderNode],
            favourites: [solarFolder],
            rootFolderURL: rootURL,
            playlists: [playlist],
            listeningFolders: [listeningFolder],
            clientNames: ["Francisco Luz", "Alec"],
            clientBaseURL: clientBaseURL,
            userTools: [userTool],
            quickMacros: [quickMacro],
            metadataForProject: { project in
                if project.folderURL == clientSongFolder {
                    return ProjectMetadata(projectKind: .client, clientName: "Francisco Luz", serviceType: .mixing, genres: ["Rock", "Indie"])
                }
                return ProjectMetadata(projectKind: .personal, personalCategory: "2026", genres: ["Electronic", "Ambient"])
            },
            progressForProject: { _ in
                ProjectProgress(stage: .mix, nextMove: "Tighten sub bass around drop")
            },
            noteForProject: { project in
                project.folderURL == solarFolder ? "Try analog tape saturation on pads" : ""
            },
            todosForProject: { project in
                project.folderURL == solarFolder ? [ProjectTodo(title: "Export instrumental stems")] : []
            },
            referencesForProject: { project in
                project.folderURL == solarFolder ? [spotifyRef] : []
            },
            folderExists: { url in
                url.lastPathComponent == "Francisco Luz" || url.lastPathComponent == "Solar Drift Master v3.wav"
            }
        )
    }

    func testSearchFindsProjectsByNamePluginNoteTodoAndBPM() {
        let ctx = makeFixtureContext()

        let byName = SpotlightSearchEngine.search(query: "Solar", category: .projects, context: ctx)
        XCTAssertEqual(byName.items.first?.title, "Solar Drift")

        let byPlugin = SpotlightSearchEngine.search(query: "Valhalla", category: .projects, context: ctx)
        XCTAssertEqual(byPlugin.items.first?.title, "Solar Drift")
        XCTAssertTrue(byPlugin.items.first?.subtitle.contains("ValhallaVintageVerb") == true)

        let byNote = SpotlightSearchEngine.search(query: "tape saturation", category: .projects, context: ctx)
        XCTAssertEqual(byNote.items.first?.title, "Solar Drift")
        XCTAssertTrue(byNote.items.first?.subtitle.contains("Note:") == true)

        let byTodo = SpotlightSearchEngine.search(query: "instrumental stems", category: .projects, context: ctx)
        XCTAssertEqual(byTodo.items.first?.title, "Solar Drift")
        XCTAssertTrue(byTodo.items.first?.subtitle.contains("Task:") == true)

        let byBpm = SpotlightSearchEngine.search(query: "124 bpm", category: .projects, context: ctx)
        XCTAssertEqual(byBpm.items.first?.title, "Solar Drift")
    }

    func testSearchFindsPlaylistsClientsFilesAndTools() {
        let ctx = makeFixtureContext()

        let playlists = SpotlightSearchEngine.search(query: "Summer", category: .playlists, context: ctx)
        XCTAssertEqual(playlists.items.first?.title, "Summer Live Set")

        let clients = SpotlightSearchEngine.search(query: "Francisco", category: .clients, context: ctx)
        XCTAssertEqual(clients.items.first?.title, "Francisco Luz")
        XCTAssertEqual(clients.items.first?.category, .clients)

        let wavFiles = SpotlightSearchEngine.search(query: "Master v3", category: .files, context: ctx)
        XCTAssertEqual(wavFiles.items.first?.title, "Solar Drift Master v3")
        XCTAssertEqual(wavFiles.items.first?.badge, "WAV")

        let alsFiles = SpotlightSearchEngine.search(query: "Solar Drift v3.als", category: .files, context: ctx)
        XCTAssertEqual(alsFiles.items.first?.title, "Solar Drift v3.als")
        XCTAssertEqual(alsFiles.items.first?.badge, "ALS")

        let folders = SpotlightSearchEngine.search(query: "2026", category: .files, context: ctx)
        XCTAssertTrue(folders.items.contains(where: { $0.title == "2026" && $0.badge == "Folder" }))

        let tools = SpotlightSearchEngine.search(query: "Bonobo", category: .tools, context: ctx)
        XCTAssertEqual(tools.items.first?.title, "Bonobo Late Night Mix")

        let studioHub = SpotlightSearchEngine.search(query: "Studio Hub", category: .tools, context: ctx)
        XCTAssertEqual(studioHub.items.first?.title, "Studio Hub")
    }

    func testAllCategoryAggregatesCountsAndEmptyQueryReturnsQuickJump() {
        let ctx = makeFixtureContext()

        let empty = SpotlightSearchEngine.search(query: "", category: .all, context: ctx)
        XCTAssertFalse(empty.items.isEmpty)
        XCTAssertTrue(empty.sections.contains(where: { $0.category == .projects }))
        XCTAssertTrue(empty.sections.contains(where: { $0.category == .playlists }))
        XCTAssertTrue(empty.sections.contains(where: { $0.category == .clients }))

        let broad = SpotlightSearchEngine.search(query: "Solar", category: .all, context: ctx)
        XCTAssertGreaterThan(broad.countsByCategory[.projects] ?? 0, 0)
        XCTAssertGreaterThan(broad.countsByCategory[.files] ?? 0, 0)
    }

    func testCommandReturnRevealsInFinderWhenPossibleAndFallsBackForPlaylists() throws {
        let ctx = makeFixtureContext()
        let controller = SpotlightSearchController()
        let appStore = AppStore()
        controller.appStore = appStore

        var revealedURLs: [URL] = []
        var dismissImmediateFlags: [Bool] = []
        var didShowMainWindow = false
        controller.revealInFinderAction = { url in
            revealedURLs.append(url)
        }
        controller.showMainWindowAction = {
            didShowMainWindow = true
        }
        controller.onRequestDismiss = { _, immediate in
            dismissImmediateFlags.append(immediate)
        }

        // Project has revealURL -> Command+Return reveals folder in Finder immediately
        let projectResults = SpotlightSearchEngine.search(query: "Solar Drift", category: .projects, context: ctx)
        let projectItem = try XCTUnwrap(projectResults.items.first)
        controller.execute(projectItem, revealInFinder: true)
        XCTAssertEqual(revealedURLs.map(\.path), ["/Music/Ableton/2026/Solar Drift"])
        XCTAssertEqual(dismissImmediateFlags.last, true)

        // Audio file has revealURL -> Command+Return reveals audio file in Finder immediately
        let fileResults = SpotlightSearchEngine.search(query: "Master v3", category: .files, context: ctx)
        let fileItem = try XCTUnwrap(fileResults.items.first)
        controller.execute(fileItem, revealInFinder: true)
        XCTAssertEqual(revealedURLs.last?.path, "/Music/Ableton/2026/Solar Drift/Exports/Solar Drift Master v3.wav")
        XCTAssertEqual(dismissImmediateFlags.last, true)

        // Client with folder has revealURL -> Command+Return reveals client folder in Finder immediately
        let clientResults = SpotlightSearchEngine.search(query: "Francisco", category: .clients, context: ctx)
        let clientItem = try XCTUnwrap(clientResults.items.first)
        controller.execute(clientItem, revealInFinder: true)
        XCTAssertEqual(revealedURLs.last?.path, "/Music/MIXING - MASTERING WORK/Francisco Luz")

        // Playlist has no Finder URL -> Command+Return performs the exact same action as pressing Return
        let playlistResults = SpotlightSearchEngine.search(query: "Summer Live Set", category: .playlists, context: ctx)
        let playlistItem = try XCTUnwrap(playlistResults.items.first)
        XCTAssertNil(playlistItem.revealURL)

        let revealedCountBeforePlaylist = revealedURLs.count
        controller.execute(playlistItem, revealInFinder: true)
        XCTAssertEqual(revealedURLs.count, revealedCountBeforePlaylist)
        XCTAssertTrue(didShowMainWindow)
        XCTAssertEqual(appStore.activeWorkspaceSection, .listening)
        if case .playlist(let playlist) = playlistItem.kind {
            XCTAssertEqual(appStore.listeningNavigationRequest?.playlistID, playlist.id)
        } else {
            XCTFail("Expected playlist item")
        }
    }

    func testProjectReturnOpensActionMenuWithAbletonDefaultAndArrowSelection() throws {
        let ctx = makeFixtureContext()
        let controller = SpotlightSearchController()
        let appStore = AppStore()
        controller.appStore = appStore

        var openedAbletonProjects: [String] = []
        var openedInAppProjects: [String] = []
        var revealedURLs: [URL] = []
        var playedTracks: [String] = []
        controller.openInAbletonAction = { project in
            openedAbletonProjects.append(project.name)
        }
        controller.openProjectInAppAction = { project in
            appStore.openProjectTab(project)
            openedInAppProjects.append(project.name)
        }
        controller.revealInFinderAction = { url in
            revealedURLs.append(url)
        }
        controller.playProjectTrackAction = { track, _ in
            playedTracks.append(track.displayName)
        }
        controller.onRequestDismiss = { _, _ in }

        let projectResults = SpotlightSearchEngine.search(query: "Solar Drift", category: .projects, context: ctx)
        let projectItem = try XCTUnwrap(projectResults.items.first)

        // First Enter opens action menu defaulting to Open in Ableton Live
        controller.execute(projectItem)
        XCTAssertTrue(controller.isActionMenuPresented)
        XCTAssertEqual(controller.pendingActions, [.openInAbleton, .openInApp, .revealInFinder, .play])
        XCTAssertEqual(controller.selectedActionIndex, 0)

        // Second Enter (double-Enter) opens in Ableton Live
        controller.executePendingAction()
        XCTAssertFalse(controller.isActionMenuPresented)
        XCTAssertEqual(openedAbletonProjects, ["Solar Drift"])

        // Arrow down once -> Open in App
        controller.execute(projectItem)
        controller.moveActionSelection(delta: 1)
        XCTAssertEqual(controller.pendingActions[controller.selectedActionIndex], .openInApp)
        controller.executePendingAction()
        XCTAssertEqual(openedInAppProjects, ["Solar Drift"])
        XCTAssertEqual(appStore.activeWorkspaceSection, .project)
        XCTAssertEqual(appStore.selectedProject?.name, "Solar Drift")

        // Arrow down twice -> Show in Finder
        controller.execute(projectItem)
        controller.moveActionSelection(delta: 2)
        XCTAssertEqual(controller.pendingActions[controller.selectedActionIndex], .revealInFinder)
        controller.executePendingAction()
        XCTAssertEqual(revealedURLs.last?.path, "/Music/Ableton/2026/Solar Drift")

        // Arrow down three times -> Play
        controller.execute(projectItem)
        controller.moveActionSelection(delta: 3)
        XCTAssertEqual(controller.pendingActions[controller.selectedActionIndex], .play)
        controller.executePendingAction()
        XCTAssertEqual(playedTracks.count, 1)

        // Escape dismisses back to search list
        controller.execute(projectItem)
        XCTAssertTrue(controller.isActionMenuPresented)
        controller.dismissActionMenu()
        XCTAssertFalse(controller.isActionMenuPresented)
    }

    func testProjectActionMenuNumberKeysAndDisabledPlayWhenNoOutput() {
        let now = Date()
        let folder = URL(fileURLWithPath: "/Music/Ableton/2026/Dry Sketch", isDirectory: true)
        let als = AbletonVersion(
            url: folder.appendingPathComponent("Dry Sketch.als"),
            modificationDate: now,
            creationDate: now
        )
        let silentProject = Project(
            name: "Dry Sketch",
            folderURL: folder,
            tracks: [],
            versions: [als],
            creationDate: now,
            tags: [],
            bpm: 120,
            plugins: [],
            activity: ProjectActivity(),
            latestModification: now
        )

        let controller = SpotlightSearchController()
        var openedAbleton: [String] = []
        var openedInApp: [String] = []
        var revealed: [URL] = []
        var played: [String] = []
        controller.openInAbletonAction = { openedAbleton.append($0.name) }
        controller.openProjectInAppAction = { openedInApp.append($0.name) }
        controller.revealInFinderAction = { revealed.append($0) }
        controller.playProjectTrackAction = { track, _ in played.append(track.displayName) }
        controller.onRequestDismiss = { _, _ in }

        controller.presentActionMenu(for: silentProject)
        XCTAssertEqual(controller.pendingActions, [.openInAbleton, .openInApp, .revealInFinder, .play])
        XCTAssertFalse(SpotlightProjectAction.play.isEnabled(for: silentProject))
        XCTAssertEqual(SpotlightProjectAction.play.subtitle(for: silentProject), "Can't play — no audio output")

        // Arrow navigation skips the disabled Play action
        controller.moveActionSelection(delta: 3)
        XCTAssertEqual(controller.pendingActions[controller.selectedActionIndex], .openInAbleton)
        controller.moveActionSelection(delta: -1)
        XCTAssertEqual(controller.pendingActions[controller.selectedActionIndex], .revealInFinder)

        // Pressing 4 on disabled Play handles key without dismissing or playing
        XCTAssertTrue(controller.triggerAction(atOneBasedIndex: 4))
        XCTAssertTrue(controller.isActionMenuPresented)
        XCTAssertTrue(played.isEmpty)

        // Out-of-bounds digit is ignored
        XCTAssertFalse(controller.triggerAction(atOneBasedIndex: 5))

        // Pressing 1, 2, 3 triggers the corresponding options directly
        XCTAssertTrue(controller.triggerAction(atOneBasedIndex: 1))
        XCTAssertFalse(controller.isActionMenuPresented)
        XCTAssertEqual(openedAbleton, ["Dry Sketch"])

        controller.presentActionMenu(for: silentProject)
        XCTAssertTrue(controller.triggerAction(atOneBasedIndex: 2))
        XCTAssertEqual(openedInApp, ["Dry Sketch"])

        controller.presentActionMenu(for: silentProject)
        XCTAssertTrue(controller.triggerAction(atOneBasedIndex: 3))
        XCTAssertEqual(revealed.last?.path, folder.path)
    }

    func testSearchQueryCategoryAndSelectionPersistAcrossReopens() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let controller = SpotlightSearchController(defaults: defaults)
        controller.query = "Solar"
        controller.selectedCategory = .projects
        controller.selectedIndex = 2

        controller.prepareForPresentation()
        XCTAssertEqual(controller.query, "Solar")
        XCTAssertEqual(controller.selectedCategory, .projects)
        XCTAssertFalse(controller.isActionMenuPresented)

        let reloaded = SpotlightSearchController(defaults: defaults)
        XCTAssertEqual(reloaded.query, "Solar")
        XCTAssertEqual(reloaded.selectedCategory, .projects)
    }

    func testDeactivatingSpotlightUnregistersHotkeysAndTearsDownPanel() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let manager = SpotlightHotkeyManager(defaults: defaults, installMonitors: true)
        XCTAssertTrue(manager.hasActiveHotkeys)

        manager.isEnabled = false
        XCTAssertFalse(manager.hasActiveHotkeys)

        manager.isEnabled = true
        XCTAssertTrue(manager.hasActiveHotkeys)

        SpotlightPanelPresenter.shared.deactivate()
        XCTAssertFalse(SpotlightPanelPresenter.shared.hasLoadedPanel)
    }

    func testClientDiscoveryIgnoresDirectProjectAndHiddenFolders() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClientDiscoveryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let clientA = tmp.appendingPathComponent("Studio Client A", isDirectory: true)
        let clientB = tmp.appendingPathComponent("Artist B", isDirectory: true)
        let directProject = tmp.appendingPathComponent("Standalone Song", isDirectory: true)
        let hidden = tmp.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: clientA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: clientB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directProject, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data().write(to: directProject.appendingPathComponent("Track.als"))

        let discovered = ClientWorkManager.discoverClientNames(in: tmp)
        XCTAssertEqual(discovered, ["Artist B", "Studio Client A"])
    }

    func testFileResultsExposeParentProjectAndDraggableURL() {
        let context = makeFixtureContext()
        let results = SpotlightSearchEngine.search(query: "Solar Drift", category: .files, context: context)

        let audioItem = results.items.first {
            if case .audioTrack = $0.kind { return true }
            return false
        }
        XCTAssertNotNil(audioItem)
        XCTAssertEqual(audioItem?.parentProject?.name, "Solar Drift")
        XCTAssertEqual(audioItem?.draggableFileURL?.lastPathComponent, "Solar Drift Master v3.wav")

        let alsItem = results.items.first {
            if case .abletonVersion = $0.kind { return true }
            return false
        }
        XCTAssertNotNil(alsItem)
        XCTAssertEqual(alsItem?.parentProject?.name, "Solar Drift")
        XCTAssertEqual(alsItem?.draggableFileURL?.lastPathComponent, "Solar Drift v3.als")

        let folderResults = SpotlightSearchEngine.search(query: "2026", category: .files, context: context)
        let folderItem = folderResults.items.first {
            if case .libraryFolder = $0.kind { return true }
            return false
        }
        XCTAssertNotNil(folderItem)
        XCTAssertNil(folderItem?.parentProject)
        XCTAssertEqual(folderItem?.draggableFileURL?.lastPathComponent, "2026")
    }

    func testExecuteAudioItemSupportsOpenParentProjectWhileKeepingInstantPlayDefault() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let context = makeFixtureContext()
        let results = SpotlightSearchEngine.search(query: "Solar Drift Master", category: .files, context: context)
        guard let audioItem = results.items.first(where: {
            if case .audioTrack = $0.kind { return true }
            return false
        }) else {
            return XCTFail("Expected audio track search result")
        }

        let controller = SpotlightSearchController(defaults: defaults)
        var openedProjects: [String] = []
        var showedMainWindowCount = 0
        var dismissCount = 0
        controller.openProjectInAppAction = { project in
            openedProjects.append(project.name)
        }
        controller.showMainWindowAction = {
            showedMainWindowCount += 1
        }
        controller.onRequestDismiss = { _, _ in
            dismissCount += 1
        }

        // Default execute keeps instant play and does not open the project view.
        controller.execute(audioItem)
        XCTAssertEqual(dismissCount, 1)
        XCTAssertTrue(openedProjects.isEmpty)

        // openParentProject opens the parent project in the main window.
        controller.execute(audioItem, openParentProject: true)
        XCTAssertEqual(dismissCount, 2)
        XCTAssertEqual(openedProjects, ["Solar Drift"])
        XCTAssertEqual(showedMainWindowCount, 1)
    }

    func testSearchFindsProjectsByGenreAndSupportsMultiGenreFilters() {
        let ctx = makeFixtureContext()

        // Searching "rock" surfaces the Rock project and proposes "Rock" as a matching genre tag.
        let rockResults = SpotlightSearchEngine.search(query: "rock", category: .projects, context: ctx)
        XCTAssertEqual(rockResults.items.map(\.title), ["Midnight Echo"])
        XCTAssertEqual(rockResults.items.first?.genres, ["Rock", "Indie"])
        XCTAssertEqual(rockResults.matchingGenres.map(\.genre), ["Rock"])

        // Selecting ["Rock"] with empty query returns all Rock projects (and their exports in .all).
        let taggedRock = SpotlightSearchEngine.search(
            query: "",
            category: .all,
            context: ctx,
            selectedGenres: ["Rock"]
        )
        XCTAssertEqual(
            taggedRock.sections.first(where: { $0.category == .projects })?.items.map(\.title),
            ["Midnight Echo"]
        )
        XCTAssertTrue(taggedRock.items.contains(where: { $0.title == "Midnight Echo Mix2" }))

        // Multi-genre filtering with .any vs .all
        let anyMulti = SpotlightSearchEngine.search(
            query: "",
            category: .projects,
            context: ctx,
            selectedGenres: ["Rock", "Electronic"],
            genreMatchMode: .any
        )
        XCTAssertEqual(Set(anyMulti.items.map(\.title)), ["Midnight Echo", "Solar Drift"])

        let allMulti = SpotlightSearchEngine.search(
            query: "",
            category: .projects,
            context: ctx,
            selectedGenres: ["Rock", "Indie"],
            genreMatchMode: .all
        )
        XCTAssertEqual(allMulti.items.map(\.title), ["Midnight Echo"])
    }
}
