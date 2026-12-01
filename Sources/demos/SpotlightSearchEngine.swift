import Foundation

enum SpotlightCategory: String, CaseIterable, Identifiable, Hashable {
    case all = "All"
    case projects = "Projects"
    case playlists = "Playlists"
    case files = "Files"
    case clients = "Clients"
    case tools = "Tools"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "magnifyingglass"
        case .projects: return "waveform"
        case .playlists: return "headphones"
        case .files: return "doc.on.doc"
        case .clients: return "person.2"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

enum SpotlightProjectAction: String, Identifiable, Equatable {
    case openInAbleton
    case openInApp
    case revealInFinder
    case play

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openInAbleton: return "Open in Ableton Live"
        case .openInApp: return "Open in App"
        case .revealInFinder: return "Show in Finder"
        case .play: return "Play"
        }
    }

    var iconName: String {
        switch self {
        case .openInAbleton: return "pianokeys"
        case .openInApp: return "macwindow"
        case .revealInFinder: return "folder"
        case .play: return "play.fill"
        }
    }

    func displayIconName(for project: Project) -> String {
        if self == .play && !isEnabled(for: project) {
            return "speaker.slash"
        }
        return iconName
    }

    func isEnabled(for project: Project) -> Bool {
        switch self {
        case .openInAbleton, .openInApp, .revealInFinder:
            return true
        case .play:
            return project.primaryTrack != nil
        }
    }

    func subtitle(for project: Project) -> String? {
        guard self == .play else { return nil }
        if let track = project.primaryTrack {
            return track.displayName
        }
        return "Can't play — no audio output"
    }

    static func actions(for project: Project) -> [SpotlightProjectAction] {
        if project.newestAbletonVersion != nil || project.isOffloaded {
            return [.openInAbleton, .openInApp, .revealInFinder, .play]
        }
        return [.openInApp, .revealInFinder, .play]
    }
}

enum SpotlightBuiltinDestination: String, Hashable {
    case library
    case listening
    case studioHub
    case releases
    case toolsHub
    case abCompare
    case projectNotes
    case untitledAutomation
    case channelPluginRunner
    case closePluginWindows
    case abletonAutoExport
    case nameGenerator
    case sampleLibraryCleaner
    case focusTimer
    case focusPlanner
    case workflowEditor
    case crashAnalyzer
    case toggleFloatingHUD
    case settings
}

enum SpotlightItemKind {
    case project(Project)
    case playlist(ListeningPlaylist)
    case listeningFolder(ListeningFolder)
    case audioTrack(Track, project: Project)
    case abletonVersion(AbletonVersion, project: Project)
    case listeningTrack(ListeningTrack, playlist: ListeningPlaylist)
    case libraryFolder(url: URL, name: String, relativePath: String, projectCount: Int)
    case client(name: String, projectCount: Int, pendingTasksCount: Int, folderURL: URL?)
    case builtinTool(SpotlightBuiltinDestination)
    case userTool(ToolLauncher)
    case quickLauncherMacro(QuickLauncherItem)
    case streamingReference(StreamingReference, project: Project)
}

struct SpotlightSearchItem: Identifiable {
    let id: String
    let category: SpotlightCategory
    let kind: SpotlightItemKind
    let title: String
    let subtitle: String
    let badge: String?
    let genres: [String]
    let iconName: String
    let accentHex: String?
    let actionHint: String
    let revealURL: URL?
    let playableTrack: Track?
    let playablePlaylist: ListeningPlaylist?
    let score: Int

    init(
        id: String,
        category: SpotlightCategory,
        kind: SpotlightItemKind,
        title: String,
        subtitle: String,
        badge: String?,
        genres: [String] = [],
        iconName: String,
        accentHex: String?,
        actionHint: String,
        revealURL: URL?,
        playableTrack: Track?,
        playablePlaylist: ListeningPlaylist?,
        score: Int
    ) {
        self.id = id
        self.category = category
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.genres = genres
        self.iconName = iconName
        self.accentHex = accentHex
        self.actionHint = actionHint
        self.revealURL = revealURL
        self.playableTrack = playableTrack
        self.playablePlaylist = playablePlaylist
        self.score = score
    }

    var isPlayable: Bool {
        playableTrack != nil || playablePlaylist != nil
    }

    /// Parent project for project-owned search results (audio exports, .als versions, references).
    var parentProject: Project? {
        switch kind {
        case .audioTrack(_, let project),
             .abletonVersion(_, let project),
             .streamingReference(_, let project):
            return project
        default:
            return nil
        }
    }

    /// Local file or folder URL exposed for drag-and-drop directly from Spotlight results.
    var draggableFileURL: URL? {
        switch kind {
        case .audioTrack(let track, _):
            return track.url
        case .abletonVersion(let version, _):
            return version.url
        case .listeningTrack(let track, _):
            return track.fileExists ? track.url : nil
        case .libraryFolder(let url, _, _, _):
            return url
        default:
            return nil
        }
    }
}

struct SpotlightSearchSection: Identifiable {
    let category: SpotlightCategory
    let items: [SpotlightSearchItem]
    var id: SpotlightCategory { category }
}

struct SpotlightSearchContext {
    let projects: [Project]
    let folderTree: [FolderNode]
    let favourites: Set<URL>
    let rootFolderURL: URL?
    let playlists: [ListeningPlaylist]
    let listeningFolders: [ListeningFolder]
    let clientNames: [String]
    let clientBaseURL: URL
    let userTools: [ToolLauncher]
    let quickMacros: [QuickLauncherItem]
    let metadataForProject: (Project) -> ProjectMetadata
    let progressForProject: (Project) -> ProjectProgress
    let noteForProject: (Project) -> String
    let todosForProject: (Project) -> [ProjectTodo]
    let referencesForProject: (Project) -> [StreamingReference]
    let folderExists: (URL) -> Bool

    init(
        projects: [Project],
        folderTree: [FolderNode],
        favourites: Set<URL>,
        rootFolderURL: URL?,
        playlists: [ListeningPlaylist],
        listeningFolders: [ListeningFolder],
        clientNames: [String],
        clientBaseURL: URL,
        userTools: [ToolLauncher],
        quickMacros: [QuickLauncherItem],
        metadataForProject: @escaping (Project) -> ProjectMetadata,
        progressForProject: @escaping (Project) -> ProjectProgress,
        noteForProject: @escaping (Project) -> String,
        todosForProject: @escaping (Project) -> [ProjectTodo],
        referencesForProject: @escaping (Project) -> [StreamingReference],
        folderExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) {
        self.projects = projects
        self.folderTree = folderTree
        self.favourites = favourites
        self.rootFolderURL = rootFolderURL
        self.playlists = playlists
        self.listeningFolders = listeningFolders
        self.clientNames = clientNames
        self.clientBaseURL = clientBaseURL
        self.userTools = userTools
        self.quickMacros = quickMacros
        self.metadataForProject = metadataForProject
        self.progressForProject = progressForProject
        self.noteForProject = noteForProject
        self.todosForProject = todosForProject
        self.referencesForProject = referencesForProject
        self.folderExists = folderExists
    }
}

struct SpotlightSearchResults {
    let items: [SpotlightSearchItem]
    let countsByCategory: [SpotlightCategory: Int]
    let sections: [SpotlightSearchSection]
    let matchingGenres: [(genre: String, count: Int)]

    init(
        items: [SpotlightSearchItem],
        countsByCategory: [SpotlightCategory: Int],
        sections: [SpotlightSearchSection],
        matchingGenres: [(genre: String, count: Int)] = []
    ) {
        self.items = items
        self.countsByCategory = countsByCategory
        self.sections = sections
        self.matchingGenres = matchingGenres
    }
}

enum SpotlightSearchEngine {
    static let maxPerCategoryInAll = 5
    static let maxInSpecificCategory = 30
    static let maxEmptyQueryItems = 14

    static func search(
        query rawQuery: String,
        category: SpotlightCategory,
        context: SpotlightSearchContext,
        selectedGenres: [String] = [],
        genreMatchMode: GenreFilterMatchMode = .any
    ) -> SpotlightSearchResults {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSelectedGenres = ProjectGenreCatalog.deduplicated(selectedGenres)
        let matchingGenres = computeMatchingGenres(
            query: query,
            context: context,
            excluding: normalizedSelectedGenres
        )

        let allCandidates: [SpotlightSearchItem]
        if query.isEmpty {
            allCandidates = buildQuickJumpItems(
                context: context,
                selectedGenres: normalizedSelectedGenres,
                genreMatchMode: genreMatchMode
            )
        } else {
            allCandidates = buildMatchedItems(
                query: query,
                context: context,
                selectedGenres: normalizedSelectedGenres,
                genreMatchMode: genreMatchMode
            )
        }

        var counts: [SpotlightCategory: Int] = [:]
        for cat in SpotlightCategory.allCases where cat != .all {
            counts[cat] = 0
        }
        for item in allCandidates {
            counts[item.category, default: 0] += 1
        }
        counts[.all] = allCandidates.count

        let filteredItems: [SpotlightSearchItem]
        let sections: [SpotlightSearchSection]

        if category == .all {
            let orderedCategories: [SpotlightCategory] = [.projects, .playlists, .clients, .files, .tools]
            var builtSections: [SpotlightSearchSection] = []
            var flattened: [SpotlightSearchItem] = []

            let limitPerGroup: Int
            if !normalizedSelectedGenres.isEmpty {
                limitPerGroup = maxInSpecificCategory
            } else {
                limitPerGroup = query.isEmpty ? 4 : maxPerCategoryInAll
            }
            for cat in orderedCategories {
                let catItems = allCandidates
                    .filter { $0.category == cat }
                    .prefix(limitPerGroup)
                let slice = Array(catItems)
                if !slice.isEmpty {
                    builtSections.append(SpotlightSearchSection(category: cat, items: slice))
                    flattened.append(contentsOf: slice)
                }
            }
            sections = builtSections
            filteredItems = flattened
        } else {
            let catItems = Array(
                allCandidates
                    .filter { $0.category == category }
                    .prefix(maxInSpecificCategory)
            )
            sections = catItems.isEmpty ? [] : [SpotlightSearchSection(category: category, items: catItems)]
            filteredItems = catItems
        }

        return SpotlightSearchResults(
            items: filteredItems,
            countsByCategory: counts,
            sections: sections,
            matchingGenres: matchingGenres
        )
    }

    private static func computeMatchingGenres(
        query: String,
        context: SpotlightSearchContext,
        excluding selectedGenres: [String]
    ) -> [(genre: String, count: Int)] {
        var countsByLower: [String: (label: String, count: Int)] = [:]
        for project in context.projects {
            let genres = ProjectGenreCatalog.deduplicated(context.metadataForProject(project).genres ?? [])
            for genre in genres {
                let lower = genre.lowercased()
                if var entry = countsByLower[lower] {
                    entry.count += 1
                    countsByLower[lower] = entry
                } else {
                    countsByLower[lower] = (genre, 1)
                }
            }
        }

        let excludedLower = Set(selectedGenres.map { $0.lowercased() })
        let used = countsByLower.values
            .filter { !excludedLower.contains($0.label.lowercased()) }
            .map { (genre: $0.label, count: $0.count) }

        guard !query.isEmpty else {
            return used.sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.genre.localizedCaseInsensitiveCompare(rhs.genre) == .orderedAscending
            }
        }

        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return used
            .filter { entry in
                if entry.genre.localizedCaseInsensitiveContains(query) { return true }
                return tokens.contains { token in
                    token.count >= 2 && entry.genre.localizedCaseInsensitiveContains(token)
                }
            }
            .sorted { lhs, rhs in
                let lowerQuery = query.lowercased()
                let lExact = lhs.genre.lowercased() == lowerQuery
                let rExact = rhs.genre.lowercased() == lowerQuery
                if lExact != rExact { return lExact }
                let lPrefix = lhs.genre.lowercased().hasPrefix(lowerQuery)
                let rPrefix = rhs.genre.lowercased().hasPrefix(lowerQuery)
                if lPrefix != rPrefix { return lPrefix }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.genre.localizedCaseInsensitiveCompare(rhs.genre) == .orderedAscending
            }
    }

    // MARK: - Empty Query (Quick Jump)

    private static func buildQuickJumpItems(
        context: SpotlightSearchContext,
        selectedGenres: [String],
        genreMatchMode: GenreFilterMatchMode
    ) -> [SpotlightSearchItem] {
        var items: [SpotlightSearchItem] = []

        let matchingProjects = context.projects.filter { project in
            ProjectGenreCatalog.matchesSelectedGenres(
                projectGenres: context.metadataForProject(project).genres ?? [],
                selectedGenres: selectedGenres,
                matchMode: genreMatchMode
            )
        }

        // Recent & favourite projects
        let sortedProjects = matchingProjects.sorted { lhs, rhs in
            let lFav = context.favourites.contains(lhs.folderURL)
            let rFav = context.favourites.contains(rhs.folderURL)
            if lFav != rFav { return lFav }
            return lhs.latestModification > rhs.latestModification
        }

        let projectLimit = selectedGenres.isEmpty ? 6 : maxInSpecificCategory
        for (idx, project) in sortedProjects.prefix(projectLimit).enumerated() {
            items.append(makeProjectItem(
                project: project,
                context: context,
                matchContext: nil,
                score: 1000 - idx
            ))
        }

        if !selectedGenres.isEmpty {
            let exports = sortedProjects
                .compactMap { project -> (Track, Project)? in
                    guard let track = project.sortedTracks.first else { return nil }
                    return (track, project)
                }
                .prefix(8)
            for (idx, pair) in exports.enumerated() {
                items.append(makeAudioTrackItem(track: pair.0, project: pair.1, score: 800 - idx))
            }
            return items
        }

        // Playlists (pinned first, then recently updated)
        let sortedPlaylists = context.playlists.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
        for (idx, playlist) in sortedPlaylists.prefix(4).enumerated() {
            items.append(makePlaylistItem(playlist: playlist, context: context, score: 900 - idx))
        }

        // Clients
        let clientItems = buildClientRecords(context: context)
        for (idx, client) in clientItems.prefix(4).enumerated() {
            items.append(makeClientItem(client, score: 850 - idx))
        }

        // Latest audio bounces
        let recentExports = sortedProjects
            .compactMap { project -> (Track, Project)? in
                guard let track = project.sortedTracks.first else { return nil }
                return (track, project)
            }
            .prefix(4)
        for (idx, pair) in recentExports.enumerated() {
            items.append(makeAudioTrackItem(track: pair.0, project: pair.1, score: 800 - idx))
        }

        // Key workspaces & tools
        for (idx, spec) in builtinToolSpecs.prefix(6).enumerated() {
            items.append(makeBuiltinToolItem(spec, score: 750 - idx))
        }

        return items
    }

    // MARK: - Query Matching

    private static func buildMatchedItems(
        query: String,
        context: SpotlightSearchContext,
        selectedGenres: [String],
        genreMatchMode: GenreFilterMatchMode
    ) -> [SpotlightSearchItem] {
        let tokens = query
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return [] }

        var results: [SpotlightSearchItem] = []

        // 1. Projects
        for project in context.projects {
            let meta = context.metadataForProject(project)
            let projectGenres = meta.genres ?? []
            if !selectedGenres.isEmpty && !ProjectGenreCatalog.matchesSelectedGenres(
                projectGenres: projectGenres,
                selectedGenres: selectedGenres,
                matchMode: genreMatchMode
            ) {
                continue
            }
            let progress = context.progressForProject(project)
            let note = context.noteForProject(project)
            let todos = context.todosForProject(project)
            let refs = context.referencesForProject(project)

            var bestScore = scoreText(project.name, query: query, tokens: tokens, weight: 120)
            var matchHint: String?

            for genre in projectGenres {
                let s = scoreText(genre, query: query, tokens: tokens, weight: 95)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Genre: \(genre)"
                }
            }

            if let client = meta.clientName, !client.isEmpty {
                let s = scoreText(client, query: query, tokens: tokens, weight: 80)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Client: \(client)"
                }
            }

            if let cat = meta.personalCategory, !cat.isEmpty {
                let s = scoreText(cat, query: query, tokens: tokens, weight: 68)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Category: \(cat)"
                }
            }

            if let key = meta.musicalKey ?? project.key {
                let s = scoreText(key, query: query, tokens: tokens, weight: 62)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Key: \(key)"
                }
            }

            if let bpm = project.bpmLabel {
                let s = scoreText("\(bpm) bpm", query: query, tokens: tokens, weight: 60)
                if s > bestScore {
                    bestScore = s
                    matchHint = "\(bpm) BPM"
                }
            }

            for tag in project.tags {
                let s = scoreText(tag, query: query, tokens: tokens, weight: 72)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Tag: \(tag)"
                }
            }

            for plugin in project.plugins {
                let s = scoreText(plugin, query: query, tokens: tokens, weight: 58)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Plugin: \(plugin)"
                }
            }

            let stageScore = scoreText(progress.stage.title, query: query, tokens: tokens, weight: 54)
            if stageScore > bestScore {
                bestScore = stageScore
                matchHint = "Stage: \(progress.stage.title)"
            }

            if !progress.nextMove.isEmpty {
                let s = scoreText(progress.nextMove, query: query, tokens: tokens, weight: 66)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Next: \(progress.nextMove)"
                }
            }

            if !note.isEmpty {
                let s = scoreText(note, query: query, tokens: tokens, weight: 55)
                if s > bestScore {
                    bestScore = s
                    let snippet = note.replacingOccurrences(of: "\n", with: " ").prefix(48)
                    matchHint = "Note: \(snippet)"
                }
            }

            for todo in todos {
                let s = scoreText(todo.title, query: query, tokens: tokens, weight: 60)
                if s > bestScore {
                    bestScore = s
                    matchHint = "Task: \(todo.title)"
                }
            }

            // Combined multi-token match across project fields (e.g. "128 techno")
            if bestScore == 0 && tokens.count > 1 {
                let combined = [
                    project.name,
                    (meta.genres ?? []).joined(separator: " "),
                    meta.clientName ?? "",
                    meta.personalCategory ?? "",
                    project.bpmLabel.map { "\($0) bpm" } ?? "",
                    meta.musicalKey ?? project.key ?? "",
                    project.tags.joined(separator: " "),
                    project.plugins.joined(separator: " "),
                    progress.stage.title
                ].joined(separator: " ")
                let s = scoreText(combined, query: query, tokens: tokens, weight: 70)
                if s > 0 { bestScore = s }
            }

            // Streaming references belonging to project
            for ref in refs {
                let refScore = scoreText(ref.title, query: query, tokens: tokens, weight: 78)
                if refScore > 0 {
                    results.append(SpotlightSearchItem(
                        id: "ref-\(project.folderURL.path)-\(ref.id.uuidString)",
                        category: .tools,
                        kind: .streamingReference(ref, project: project),
                        title: ref.title,
                        subtitle: "\(ref.service.title) reference · \(project.name)",
                        badge: ref.service.title,
                        iconName: ref.service.icon,
                        accentHex: ref.service == .spotify ? "1DB954" : "FA2D48",
                        actionHint: "Open Link",
                        revealURL: nil,
                        playableTrack: nil,
                        playablePlaylist: nil,
                        score: refScore
                    ))
                }
            }

            if bestScore > 0 {
                let favBonus = context.favourites.contains(project.folderURL) ? 18 : 0
                let recentBonus = recencyBonus(for: project.latestModification)
                results.append(makeProjectItem(
                    project: project,
                    context: context,
                    matchContext: matchHint,
                    score: bestScore + favBonus + recentBonus
                ))
            }
        }

        // 2. Playlists & Listening Folders & Listening Tracks
        for folder in context.listeningFolders {
            let s = scoreText(folder.name, query: query, tokens: tokens, weight: 95)
            if s > 0 {
                let count = context.playlists.filter { $0.folderID == folder.id }.count
                    + context.listeningFolders.filter { $0.parentFolderID == folder.id }.count
                results.append(SpotlightSearchItem(
                    id: "lfolder-\(folder.id.uuidString)",
                    category: .playlists,
                    kind: .listeningFolder(folder),
                    title: folder.name,
                    subtitle: "Listening folder · \(count) item\(count == 1 ? "" : "s")",
                    badge: "Folder",
                    iconName: "folder.fill",
                    accentHex: "7EB1FF",
                    actionHint: "Open Folder",
                    revealURL: nil,
                    playableTrack: nil,
                    playablePlaylist: nil,
                    score: s + (folder.isPinned ? 12 : 0)
                ))
            }
        }

        for playlist in context.playlists {
            let folderName = playlist.folderID.flatMap { fid in
                context.listeningFolders.first(where: { $0.id == fid })?.name
            }
            let titleScore = scoreText(playlist.name, query: query, tokens: tokens, weight: 112)
            let subtitleScore = scoreText(playlist.subtitle, query: query, tokens: tokens, weight: 74)
            let folderScore = folderName.map { scoreText($0, query: query, tokens: tokens, weight: 62) } ?? 0
            let bestPlaylistScore = max(titleScore, subtitleScore, folderScore)

            if bestPlaylistScore > 0 {
                results.append(makePlaylistItem(
                    playlist: playlist,
                    context: context,
                    score: bestPlaylistScore + (playlist.isPinned ? 14 : 0)
                ))
            }

            for track in playlist.tracks {
                let tScore = scoreText(track.title, query: query, tokens: tokens, weight: 92)
                let notesScore = scoreText(track.notes, query: query, tokens: tokens, weight: 58)
                let combinedTrackScore = max(tScore, notesScore)
                if combinedTrackScore > 0 {
                    results.append(SpotlightSearchItem(
                        id: "ltrack-\(playlist.id.uuidString)-\(track.id.uuidString)",
                        category: .files,
                        kind: .listeningTrack(track, playlist: playlist),
                        title: track.title,
                        subtitle: "Playlist track · \(playlist.name)\(track.fileExists ? "" : " · Missing")",
                        badge: track.fileExtension.uppercased(),
                        iconName: "music.note",
                        accentHex: "A78BFA",
                        actionHint: "Play Track",
                        revealURL: track.fileExists ? track.url : nil,
                        playableTrack: track.fileExists ? track.asTrack() : nil,
                        playablePlaylist: playlist,
                        score: combinedTrackScore
                    ))
                }
            }
        }

        // 3. Files: Audio Exports, Ableton Sets (.als), and Library Folders
        for project in context.projects {
            if !selectedGenres.isEmpty && !ProjectGenreCatalog.matchesSelectedGenres(
                projectGenres: context.metadataForProject(project).genres ?? [],
                selectedGenres: selectedGenres,
                matchMode: genreMatchMode
            ) {
                continue
            }
            for track in project.sortedTracks {
                let nameScore = scoreText(track.displayName, query: query, tokens: tokens, weight: 98)
                let fileScore = scoreText(track.url.lastPathComponent, query: query, tokens: tokens, weight: 92)
                let folderScore = scoreText(track.relativeFolder, query: query, tokens: tokens, weight: 56)
                let combined = scoreText("\(track.displayName) \(project.name) \(track.fileExtension)", query: query, tokens: tokens, weight: 76)
                let s = max(nameScore, fileScore, folderScore, combined)
                if s > 0 {
                    results.append(makeAudioTrackItem(
                        track: track,
                        project: project,
                        score: s + recencyBonus(for: track.modificationDate)
                    ))
                }
            }

            for version in project.versions {
                let nameScore = scoreText(version.displayName, query: query, tokens: tokens, weight: 94)
                let fileScore = scoreText(version.url.lastPathComponent, query: query, tokens: tokens, weight: 90)
                let combined = scoreText("\(version.displayName) \(project.name) als", query: query, tokens: tokens, weight: 70)
                let s = max(nameScore, fileScore, combined)
                if s > 0 {
                    let datePart = version.modificationDate?.relativeShort ?? ""
                    let subParts = ["Ableton Set (.als)", project.name, datePart.isEmpty ? nil : datePart].compactMap { $0 }
                    results.append(SpotlightSearchItem(
                        id: "als-\(version.url.path)",
                        category: .files,
                        kind: .abletonVersion(version, project: project),
                        title: version.url.lastPathComponent,
                        subtitle: subParts.joined(separator: " · "),
                        badge: "ALS",
                        iconName: "pianokeys",
                        accentHex: "F59E0B",
                        actionHint: "Open in Live",
                        revealURL: version.url,
                        playableTrack: nil,
                        playablePlaylist: nil,
                        score: s + recencyBonus(for: version.modificationDate)
                    ))
                }
            }
        }

        // Library collection folders
        for folder in collectFolderNodes(from: context.folderTree, rootURL: context.rootFolderURL) {
            let s = scoreText(folder.name, query: query, tokens: tokens, weight: 92)
            let pathS = scoreText(folder.relativePath, query: query, tokens: tokens, weight: 64)
            let best = max(s, pathS)
            if best > 0 {
                results.append(SpotlightSearchItem(
                    id: "folder-\(folder.url.path)",
                    category: .files,
                    kind: .libraryFolder(url: folder.url, name: folder.name, relativePath: folder.relativePath, projectCount: folder.projectCount),
                    title: folder.name,
                    subtitle: "Library folder · \(folder.projectCount) project\(folder.projectCount == 1 ? "" : "s") · \(folder.relativePath)",
                    badge: "Folder",
                    iconName: "folder.fill",
                    accentHex: "60A5FA",
                    actionHint: "Open Folder",
                    revealURL: folder.url,
                    playableTrack: nil,
                    playablePlaylist: nil,
                    score: best
                ))
            }
        }

        // 4. Clients
        for client in buildClientRecords(context: context) {
            let nameScore = scoreText(client.name, query: query, tokens: tokens, weight: 115)
            let projectMatchScore = client.projectNames.map { scoreText($0, query: query, tokens: tokens, weight: 52) }.max() ?? 0
            let best = max(nameScore, projectMatchScore)
            if best > 0 {
                results.append(makeClientItem(client, score: best))
            }
        }

        // 5. Built-in Tools, Workspaces, User Tools & Quick Macros
        for spec in builtinToolSpecs {
            let titleScore = scoreText(spec.title, query: query, tokens: tokens, weight: 105)
            let keywordScore = scoreText(spec.keywords, query: query, tokens: tokens, weight: 76)
            let best = max(titleScore, keywordScore)
            if best > 0 {
                results.append(makeBuiltinToolItem(spec, score: best))
            }
        }

        for tool in context.userTools {
            let s = scoreText(tool.name, query: query, tokens: tokens, weight: 96)
            if s > 0 {
                results.append(SpotlightSearchItem(
                    id: "usertool-\(tool.id.uuidString)",
                    category: .tools,
                    kind: .userTool(tool),
                    title: tool.name,
                    subtitle: tool.isKeyboardMaestroMacro ? "Keyboard Maestro macro" : tool.url.path,
                    badge: tool.isKeyboardMaestroMacro ? "Macro" : "Tool",
                    iconName: tool.isKeyboardMaestroMacro ? "command" : "arrow.up.forward.app",
                    accentHex: "34D399",
                    actionHint: "Launch",
                    revealURL: tool.isKeyboardMaestroMacro ? nil : tool.url,
                    playableTrack: nil,
                    playablePlaylist: nil,
                    score: s
                ))
            }
        }

        for macro in context.quickMacros {
            let s = max(
                scoreText(macro.title, query: query, tokens: tokens, weight: 88),
                scoreText(macro.category ?? "", query: query, tokens: tokens, weight: 62)
            )
            if s > 0 {
                results.append(SpotlightSearchItem(
                    id: "quickmacro-\(macro.id)",
                    category: .tools,
                    kind: .quickLauncherMacro(macro),
                    title: macro.title,
                    subtitle: "Ableton Quick Launcher\(macro.category.map { " · \($0)" } ?? "") · Key \(macro.key)",
                    badge: macro.key,
                    iconName: "bolt.fill",
                    accentHex: macro.colorHex ?? "FBBF24",
                    actionHint: "Trigger in Live",
                    revealURL: nil,
                    playableTrack: nil,
                    playablePlaylist: nil,
                    score: s
                ))
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: - Item Builders

    private static func makeProjectItem(
        project: Project,
        context: SpotlightSearchContext,
        matchContext: String?,
        score: Int
    ) -> SpotlightSearchItem {
        let meta = context.metadataForProject(project)
        let progress = context.progressForProject(project)
        let isFav = context.favourites.contains(project.folderURL)

        var subtitleParts: [String] = []
        if let client = meta.clientName, !client.isEmpty {
            subtitleParts.append(client)
        } else if let cat = meta.personalCategory, !cat.isEmpty {
            subtitleParts.append(cat)
        }
        subtitleParts.append(progress.stage.title)
        if let bpm = project.bpmLabel {
            subtitleParts.append("\(bpm) BPM")
        }
        if let key = meta.musicalKey ?? project.key {
            subtitleParts.append(key)
        }
        if let matchContext, !matchContext.isEmpty {
            subtitleParts.append(matchContext)
        }

        return SpotlightSearchItem(
            id: "project-\(project.folderURL.path)",
            category: .projects,
            kind: .project(project),
            title: project.name,
            subtitle: subtitleParts.joined(separator: " · "),
            badge: isFav ? "★ Favourite" : (project.isOffloaded ? "Offloaded" : nil),
            genres: meta.genres ?? [],
            iconName: "waveform",
            accentHex: "7EB1FF",
            actionHint: "Open…",
            revealURL: project.folderURL,
            playableTrack: project.primaryTrack,
            playablePlaylist: nil,
            score: score
        )
    }

    private static func makePlaylistItem(
        playlist: ListeningPlaylist,
        context: SpotlightSearchContext,
        score: Int
    ) -> SpotlightSearchItem {
        let folderName = playlist.folderID.flatMap { fid in
            context.listeningFolders.first(where: { $0.id == fid })?.name
        }
        var parts = ["\(playlist.tracks.count) track\(playlist.tracks.count == 1 ? "" : "s")"]
        if let folderName, !folderName.isEmpty { parts.append(folderName) }
        if !playlist.subtitle.isEmpty { parts.append(playlist.subtitle) }

        return SpotlightSearchItem(
            id: "playlist-\(playlist.id.uuidString)",
            category: .playlists,
            kind: .playlist(playlist),
            title: playlist.name,
            subtitle: parts.joined(separator: " · "),
            badge: playlist.isPinned ? "Pinned" : "Playlist",
            iconName: "headphones",
            accentHex: "C084FC",
            actionHint: "Open Playlist",
            revealURL: nil,
            playableTrack: playlist.tracks.first(where: \.fileExists)?.asTrack(),
            playablePlaylist: playlist,
            score: score
        )
    }

    private static func makeAudioTrackItem(
        track: Track,
        project: Project,
        score: Int
    ) -> SpotlightSearchItem {
        let ext = track.fileExtension.uppercased()
        var parts = [ext.isEmpty ? "Audio" : ext, project.name]
        if !track.relativeFolder.isEmpty { parts.append(track.relativeFolder) }
        if let date = track.modificationDate { parts.append(date.relativeShort) }

        return SpotlightSearchItem(
            id: "track-\(track.url.path)",
            category: .files,
            kind: .audioTrack(track, project: project),
            title: track.displayName,
            subtitle: parts.joined(separator: " · "),
            badge: ext.isEmpty ? "AUDIO" : ext,
            iconName: "waveform.circle.fill",
            accentHex: "38BDF8",
            actionHint: "Play Audio",
            revealURL: track.url,
            playableTrack: track,
            playablePlaylist: nil,
            score: score
        )
    }

    private struct ClientRecord {
        let name: String
        let projectCount: Int
        let pendingTasksCount: Int
        let projectNames: [String]
        let folderURL: URL?
    }

    private static func buildClientRecords(context: SpotlightSearchContext) -> [ClientRecord] {
        var byLowerKey: [String: (name: String, projects: [Project])] = [:]

        for discovered in context.clientNames {
            let trimmed = discovered.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if byLowerKey[key] == nil {
                byLowerKey[key] = (trimmed, [])
            }
        }

        for project in context.projects {
            let meta = context.metadataForProject(project)
            let resolved = FocusStudioOrganizer.resolveClientStatus(
                project: project,
                metadata: meta,
                clientBaseURL: context.clientBaseURL
            )
            guard resolved.isClient else { continue }
            let name = resolved.clientName
            guard !name.isEmpty, name != FocusStudioOrganizer.unassignedClientName else { continue }
            let key = name.lowercased()
            var entry = byLowerKey[key] ?? (name, [])
            entry.projects.append(project)
            byLowerKey[key] = entry
        }

        let discoveredLower = Set(context.clientNames.map { $0.lowercased() })
        return byLowerKey.values.map { entry in
            let pendingCount = entry.projects.reduce(0) { total, project in
                let meta = context.metadataForProject(project)
                let todos = context.todosForProject(project).filter { !$0.isCompleted }.count
                let unresolvedRevs = (meta.revisions ?? []).filter { !$0.isResolved }.count
                let delivs = meta.manualDeliverables ?? DeliverableItem.standardMixMasterDeliverables
                let pendingDelivs = delivs.filter { !$0.isCompleted }.count
                return total + todos + unresolvedRevs + pendingDelivs
            }
            let candidateFolder = context.clientBaseURL.appendingPathComponent(entry.name, isDirectory: true)
            let fallbackFolder = entry.projects.first?.folderURL
            let folderURL: URL? = discoveredLower.contains(entry.name.lowercased())
                ? candidateFolder
                : (context.folderExists(candidateFolder)
                    ? candidateFolder
                    : (fallbackFolder.flatMap { context.folderExists($0) ? $0 : nil }))
            return ClientRecord(
                name: entry.name,
                projectCount: entry.projects.count,
                pendingTasksCount: pendingCount,
                projectNames: entry.projects.map(\.name),
                folderURL: folderURL
            )
        }
        .sorted { lhs, rhs in
            if lhs.projectCount != rhs.projectCount { return lhs.projectCount > rhs.projectCount }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func makeClientItem(_ client: ClientRecord, score: Int) -> SpotlightSearchItem {
        var parts = ["\(client.projectCount) project\(client.projectCount == 1 ? "" : "s")"]
        if client.pendingTasksCount > 0 {
            parts.append("\(client.pendingTasksCount) open item\(client.pendingTasksCount == 1 ? "" : "s")")
        }
        if client.folderURL != nil {
            parts.append("Client folder")
        }

        return SpotlightSearchItem(
            id: "client-\(client.name.lowercased())",
            category: .clients,
            kind: .client(
                name: client.name,
                projectCount: client.projectCount,
                pendingTasksCount: client.pendingTasksCount,
                folderURL: client.folderURL
            ),
            title: client.name,
            subtitle: parts.joined(separator: " · "),
            badge: "Client",
            iconName: "person.crop.circle.fill",
            accentHex: "60A5FA",
            actionHint: "Open in Studio Hub",
            revealURL: client.folderURL,
            playableTrack: nil,
            playablePlaylist: nil,
            score: score
        )
    }

    private struct BuiltinToolSpec {
        let destination: SpotlightBuiltinDestination
        let title: String
        let subtitle: String
        let keywords: String
        let icon: String
        let badge: String
    }

    private static let builtinToolSpecs: [BuiltinToolSpec] = [
        BuiltinToolSpec(destination: .library, title: "Project Library", subtitle: "Browse folders, projects, and exports", keywords: "workspace tab projects library browser", icon: "line.3.horizontal", badge: "Workspace"),
        BuiltinToolSpec(destination: .listening, title: "Listening", subtitle: "Curated playlists and bounce listening room", keywords: "workspace tab playlists listening audio", icon: "headphones", badge: "Workspace"),
        BuiltinToolSpec(destination: .studioHub, title: "Studio Hub", subtitle: "Clients, deadlines, deliverables, and focus overview", keywords: "workspace tab home dashboard clients studio hub", icon: "sparkles", badge: "Workspace"),
        BuiltinToolSpec(destination: .releases, title: "Releases", subtitle: "Candidate, final check, and ready tracks", keywords: "workspace tab releases pipeline", icon: "shippingbox", badge: "Workspace"),
        BuiltinToolSpec(destination: .toolsHub, title: "Tools Hub", subtitle: "Producer utilities and custom launchers", keywords: "workspace tab tools utilities", icon: "wrench.and.screwdriver", badge: "Workspace"),
        BuiltinToolSpec(destination: .abCompare, title: "Versions (A/B Compare)", subtitle: "Compare exports, markers, and arrangement sections", keywords: "versions ab compare loudness waveform markers", icon: "rectangle.split.2x1", badge: "Window"),
        BuiltinToolSpec(destination: .projectNotes, title: "Project Notes", subtitle: "Capture production notes and next moves", keywords: "notes decisions memo", icon: "note.text", badge: "Window"),
        BuiltinToolSpec(destination: .focusTimer, title: "Focus Timer", subtitle: "Floating Pomodoro timer linked to current project", keywords: "pomodoro timer focus session", icon: "timer", badge: "Window"),
        BuiltinToolSpec(destination: .focusPlanner, title: "Focus Planner", subtitle: "Schedule studio sessions on your calendar", keywords: "calendar schedule planner sessions", icon: "calendar", badge: "Window"),
        BuiltinToolSpec(destination: .channelPluginRunner, title: "Channel Plugin Runner", subtitle: "Batch paste plugins & VSTs across channels in Live", keywords: "vst plugin runner macro batch ableton", icon: "slider.vertical.3", badge: "Window"),
        BuiltinToolSpec(destination: .closePluginWindows, title: "Close All Plugin Windows", subtitle: "Close floating VST / AU windows in Ableton Live", keywords: "close plugins vst au floating windows ableton", icon: "xmark.rectangle.stack", badge: "Action"),
        BuiltinToolSpec(destination: .abletonAutoExport, title: "Ableton Auto-Export", subtitle: "Auto-version and export active Ableton Live set", keywords: "export bounce version f1 ableton", icon: "square.and.arrow.up.on.square", badge: "Action"),
        BuiltinToolSpec(destination: .untitledAutomation, title: "[untitled] Automation", subtitle: "Prepare and upload audio handoff to [untitled]", keywords: "untitled upload handoff sync", icon: "arrow.up.doc", badge: "Window"),
        BuiltinToolSpec(destination: .sampleLibraryCleaner, title: "Sample Library Cleaner", subtitle: "Audit and clean unused samples across projects", keywords: "sample library cleaner disk space audit", icon: "waveform.badge.magnifyingglass", badge: "Window"),
        BuiltinToolSpec(destination: .nameGenerator, title: "Name Generator", subtitle: "Generate song & project names from vibe and tags", keywords: "song title name generator ideas", icon: "textformat.alt", badge: "Window"),
        BuiltinToolSpec(destination: .workflowEditor, title: "Workflow Editor", subtitle: "Customize production checklist template", keywords: "checklist workflow template stages", icon: "checklist", badge: "Window"),
        BuiltinToolSpec(destination: .crashAnalyzer, title: "Ableton Crash Analyzer", subtitle: "Inspect macOS Ableton crash logs locally", keywords: "crash log analyzer diagnostics", icon: "waveform.path.ecg", badge: "App"),
        BuiltinToolSpec(destination: .toggleFloatingHUD, title: "Toggle Floating HUD", subtitle: "Show or hide the floating goodvibrations HUD", keywords: "floating widget hud puck toggle", icon: "pip", badge: "Action"),
        BuiltinToolSpec(destination: .settings, title: "Settings", subtitle: "Preferences, shortcuts, Ableton Live, and accounts", keywords: "settings preferences shortcuts hotkeys", icon: "gearshape", badge: "Window")
    ]

    private static func makeBuiltinToolItem(_ spec: BuiltinToolSpec, score: Int) -> SpotlightSearchItem {
        SpotlightSearchItem(
            id: "builtin-\(spec.destination.rawValue)",
            category: .tools,
            kind: .builtinTool(spec.destination),
            title: spec.title,
            subtitle: spec.subtitle,
            badge: spec.badge,
            iconName: spec.icon,
            accentHex: "9CA3AF",
            actionHint: "Open",
            revealURL: nil,
            playableTrack: nil,
            playablePlaylist: nil,
            score: score
        )
    }

    private struct FolderNodeInfo {
        let url: URL
        let name: String
        let relativePath: String
        let projectCount: Int
    }

    private static func collectFolderNodes(from nodes: [FolderNode], rootURL: URL?) -> [FolderNodeInfo] {
        var collected: [FolderNodeInfo] = []
        let rootPath = rootURL?.standardizedFileURL.path

        func walk(_ list: [FolderNode]) {
            for node in list where !node.isProject {
                let fullPath = node.url.standardizedFileURL.path
                let rel: String
                if let rootPath, fullPath.hasPrefix(rootPath + "/") {
                    rel = String(fullPath.dropFirst(rootPath.count + 1))
                } else {
                    rel = node.name
                }
                collected.append(FolderNodeInfo(
                    url: node.url,
                    name: node.name,
                    relativePath: rel,
                    projectCount: node.projectCount
                ))
                walk(node.children)
            }
        }
        walk(nodes)
        return collected
    }

    // MARK: - Scoring

    static func scoreText(_ candidate: String, query: String, tokens: [String], weight: Int) -> Int {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        let lower = trimmed.lowercased()
        let lowerQuery = query.lowercased()

        if lower == lowerQuery {
            return weight * 12
        }
        if lower.hasPrefix(lowerQuery) {
            return weight * 9
        }

        // Word-boundary prefix match (e.g. "luz" matches "Francisco Luz")
        let words = lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        if words.contains(where: { $0.hasPrefix(lowerQuery) }) {
            return weight * 7
        }

        if lower.contains(lowerQuery) {
            return weight * 5
        }

        // Multi-token check: all tokens must appear somewhere in candidate
        if tokens.count > 1 && tokens.allSatisfy({ lower.contains($0) }) {
            return weight * 4
        }

        // Subsequence fuzzy match on single compact query (e.g. "fl" -> "Francisco Luz" or "sng" -> "Song")
        if tokens.count == 1 && lowerQuery.count >= 2 && isSubsequence(lowerQuery, of: lower) {
            return weight * 2
        }

        return 0
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var needleIdx = needle.startIndex
        for ch in haystack {
            if ch == needle[needleIdx] {
                needleIdx = needle.index(after: needleIdx)
                if needleIdx == needle.endIndex {
                    return true
                }
            }
        }
        return false
    }

    private static func recencyBonus(for date: Date?) -> Int {
        guard let date, date != .distantPast else { return 0 }
        let days = -date.timeIntervalSinceNow / 86_400
        if days < 1 { return 24 }
        if days < 7 { return 16 }
        if days < 30 { return 8 }
        return 0
    }
}
