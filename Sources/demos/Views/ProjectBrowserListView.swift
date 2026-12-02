import SwiftUI
import AppKit

enum ProjectDateFilter: String, CaseIterable, Identifiable {
    case anytime = "Any time"
    case week = "Past week"
    case month = "Past month"
    case quarter = "Past 3 months"

    var id: String { rawValue }

    func includes(_ date: Date) -> Bool {
        guard self != .anytime else { return true }
        guard date != .distantPast else { return false }
        let days: Double
        switch self {
        case .anytime: return true
        case .week: days = 7
        case .month: days = 30
        case .quarter: days = 90
        }
        return date.timeIntervalSinceNow >= -days * 86_400
    }
}

private struct ProjectFilterBar: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var metadataStore: ProjectMetadataStore
    @Binding var stage: ProjectStage?
    @Binding var priority: ProjectPriority?
    @Binding var rating: ProjectRating?
    @Binding var date: ProjectDateFilter
    @Binding var rediscoverEnabled: Bool
    let clear: () -> Void

    private var hasFilters: Bool {
        stage != nil || priority != nil || rating != nil || date != .anytime || rediscoverEnabled || !store.selectedGenreFilters.isEmpty || store.selectedSidebarSection == .autoOffloadReady
    }

    private var availableGenres: [(genre: String, count: Int)] {
        metadataStore.genreCounts(among: store.visibleProjects)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Menu {
                    if !store.selectedGenreFilters.isEmpty {
                        Button("Clear genres") { store.clearGenreFilters() }
                        Divider()
                    }
                    if availableGenres.isEmpty {
                        Text("No genres tagged yet")
                    } else {
                        ForEach(availableGenres, id: \.genre) { item in
                            let isSelected = store.selectedGenreFilters.contains {
                                $0.lowercased() == item.genre.lowercased()
                            }
                            Button {
                                store.toggleGenreFilter(item.genre)
                            } label: {
                                Label(
                                    "\(item.genre) (\(item.count))",
                                    systemImage: isSelected ? "checkmark" : "tag"
                                )
                            }
                        }
                    }
                } label: {
                    let count = store.selectedGenreFilters.count
                    let title = count == 0
                        ? "Genre"
                        : (count == 1 ? store.selectedGenreFilters[0] : "Genres · \(count)")
                    filterLabel(title, icon: "tag", active: count > 0)
                }

                Menu {
                    Button("Any stage") { stage = nil }
                    Divider()
                    ForEach(ProjectStage.allCases, id: \.rawValue) { item in
                        Button(item.title) { stage = item }
                    }
                } label: { filterLabel(stage?.title ?? "Stage", icon: "flag", active: stage != nil) }

                Menu {
                    Button("Any priority") { priority = nil }
                    Divider()
                    ForEach(ProjectPriority.allCases) { item in
                        Button {
                            priority = item
                        } label: {
                            Label(item.title, systemImage: priority == item ? "checkmark" : "exclamationmark")
                        }
                    }
                } label: { filterLabel(priority.map { "Priority · \($0.title)" } ?? "Priority", icon: "exclamationmark", active: priority != nil) }

                Menu {
                    Button("Any rating") { rating = nil }
                    Divider()
                    ForEach(ProjectRating.allCases) { item in
                        Button {
                            rating = item
                        } label: {
                            Label(item.rawValue, systemImage: rating == item ? "checkmark" : "medal")
                        }
                    }
                } label: { filterLabel(rating.map { "Rating · \($0.rawValue)" } ?? "Rating", icon: "medal", active: rating != nil) }

                Menu {
                    ForEach(ProjectDateFilter.allCases) { item in Button(item.rawValue) { date = item } }
                } label: { filterLabel(date == .anytime ? "Modified" : date.rawValue, icon: "calendar", active: date != .anytime) }

                Button { rediscoverEnabled.toggle() } label: {
                    filterLabel("Rediscover", icon: "shuffle", active: rediscoverEnabled)
                }
                .buttonStyle(.plain)

                let eligibleCount = ProjectOffloadStore.shared.eligibleProjectsForAutoOffload(
                    in: store.visibleProjects,
                    threshold: settings.autoOffloadThreshold
                ).count

                if settings.isAutoOffloadEnabled || eligibleCount > 0 {
                    Button {
                        if store.selectedSidebarSection == .autoOffloadReady {
                            store.selectedSidebarSection = .all
                        } else {
                            store.selectedSidebarSection = .autoOffloadReady
                            store.selectedCollectionURL = nil
                        }
                    } label: {
                        filterLabel(
                            "Ready to Offload\(eligibleCount > 0 ? " (\(eligibleCount))" : "")",
                            icon: "icloud.and.arrow.up",
                            active: store.selectedSidebarSection == .autoOffloadReady
                        )
                    }
                    .buttonStyle(.plain)
                }

                if hasFilters {
                    Button("Clear", action: clear)
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondaryText)
                        .padding(.leading, 3)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 42)
        .background(Color.sidebarBg.opacity(0.28))
    }

    private func filterLabel(_ title: String, icon: String, active: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(active ? .accent : .secondaryText)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(active ? Color.accent.opacity(0.10) : Color.elevatedBg)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).stroke(active ? Color.accent.opacity(0.45) : Color.subtleBorder) }
    }
}

private struct ProjectShortcutBar: View {
    var body: some View {
        HStack(spacing: 14) {
            shortcut("↑ ↓", "navigate")
            shortcut("↩", "open")
            shortcut("Space", "play")
            shortcut("Esc", "back")
            shortcut("P", "details")
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color.sidebarBg.opacity(0.58))
        .overlay(alignment: .top) { Divider().background(Color.divider) }
    }

    private func shortcut(_ key: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Color.elevatedBg)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(action).font(.system(size: 9)).foregroundColor(.tertiaryText)
        }
    }
}

struct ProjectBrowserListView: View {
    @Binding var showProjectInspector: Bool
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var collectionColors: CollectionColorStore
    @EnvironmentObject var progressStore: ProjectProgressStore
    @EnvironmentObject var metadataStore: ProjectMetadataStore
    @AppStorage("projectBrowserViewStyle") private var viewStyle = "list"
    @State private var stageFilter: ProjectStage?
    @State private var priorityFilter: ProjectPriority?
    @State private var ratingFilter: ProjectRating?
    @State private var dateFilter: ProjectDateFilter = .anytime
    @State private var rediscoverEnabled = false
    @State private var showFilters = false
    @FocusState private var isSearchFocused: Bool
    @State private var liveSearchDraft = ""

    private var hasLocalFilters: Bool {
        stageFilter != nil || priorityFilter != nil || ratingFilter != nil || dateFilter != .anytime || rediscoverEnabled
    }

    private var hasActiveFilters: Bool {
        hasLocalFilters || !store.selectedGenreFilters.isEmpty
    }

    private var activeSearchText: String {
        liveSearchDraft.isEmpty ? store.searchQuery : liveSearchDraft
    }

    private var matchingSearchGenreSuggestions: [(genre: String, count: Int)] {
        metadataStore.matchingUsedGenres(
            for: activeSearchText,
            among: store.visibleProjects,
            excluding: store.selectedGenreFilters
        )
    }

    private var shouldShowGenrePopupBar: Bool {
        if !store.selectedGenreFilters.isEmpty { return true }
        let hasText = !activeSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasText { return !matchingSearchGenreSuggestions.isEmpty }
        return isSearchFocused && !matchingSearchGenreSuggestions.isEmpty
    }

    private var displayedProjects: [Project] {
        if !hasLocalFilters {
            return store.filteredProjects
        }
        let filtered = store.filteredProjects.filter { project in
            let progress = progressStore.progress(for: project)
            let metadata = metadataStore.metadata(for: project)
            return (stageFilter == nil || progress.stage == stageFilter)
                && (priorityFilter == nil || metadata.priority == priorityFilter)
                && (ratingFilter == nil || metadata.rating == ratingFilter)
                && dateFilter.includes(project.latestModification)
        }
        let ordered = rediscoverEnabled
            ? filtered.sorted { rediscoveryScore($0) > rediscoveryScore($1) }
            : filtered
        return ordered
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    Button {
                        selectAllProjects()
                    } label: {
                        Label("All Projects", systemImage: store.selectedCollectionURL == nil ? "checkmark" : "square.grid.2x2")
                    }
                    if !collectionChoices.isEmpty { Divider() }
                    ForEach(collectionChoices) { choice in
                        Button {
                            selectCollection(choice.url)
                        } label: {
                            Label(
                                choice.title,
                                systemImage: store.selectedCollectionURL == choice.url ? "checkmark" : "folder"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        if let color = selectedCategoryColor {
                            Circle().fill(color.color).frame(width: 8, height: 8)
                        }
                        if let emoji = selectedCollectionEmoji {
                            Text(emoji).font(.system(size: 14))
                        }
                        Text(collectionTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primaryText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(.tertiaryText)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Current collection — click to switch folders")

                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(activeSearchText.isEmpty && store.selectedGenreFilters.isEmpty ? .secondaryText : .accent)
                    DebouncedTextField(
                        "Search projects or genres in \(collectionTitle)",
                        text: $store.searchQuery,
                        delayMilliseconds: 150,
                        onDraftChange: { draft in
                            liveSearchDraft = draft
                        }
                    )
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isSearchFocused)
                        .textContentType(nil)
                        .autocorrectionDisabled(true)
                    if !store.selectedGenreFilters.isEmpty {
                        Button {
                            store.clearGenreFilters()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "tag.fill")
                                    .font(.system(size: 9))
                                Text("\(store.selectedGenreFilters.count)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Clear selected genre tags")
                    }
                    if !store.searchQuery.isEmpty || !liveSearchDraft.isEmpty {
                        Button {
                            store.searchQuery = ""
                            liveSearchDraft = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: 460)
                .frame(height: 34)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(isSearchFocused ? Color.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                )

                Spacer(minLength: 10)

                if store.isScanning, !store.folderTree.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(store.scanProgress?.percentComplete.map { "Syncing \($0)%" } ?? "Syncing…")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondaryText)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.elevatedBg, in: Capsule())
                }

                let eligibleProjects = ProjectOffloadStore.shared.eligibleProjectsForAutoOffload(
                    in: store.visibleProjects,
                    threshold: settings.autoOffloadThreshold
                )
                if (settings.isAutoOffloadEnabled || store.selectedSidebarSection == .autoOffloadReady) && !eligibleProjects.isEmpty {
                    Button {
                        ProjectOffloadStore.shared.performAutoOffload(
                            projects: store.projects,
                            threshold: settings.autoOffloadThreshold
                        )
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "icloud.and.arrow.up")
                            Text("Offload Ready (\(eligibleProjects.count))")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Offload all \(eligibleProjects.count) inactive projects ready for cloud archiving")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { showFilters.toggle() }
                } label: {
                    Image(systemName: (showFilters || hasActiveFilters) ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 15))
                        .foregroundColor(hasActiveFilters ? .accent : .secondaryText)
                }
                .buttonStyle(.plain)
                .help(showFilters ? "Hide filters" : "Filter projects")

                Text("\(displayedProjects.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.tertiaryText)

                Menu {
                    Section("Layout") {
                        Button { viewStyle = "list" } label: {
                            Label("List", systemImage: viewStyle == "list" ? "checkmark" : "list.bullet")
                        }
                        Button { viewStyle = "gallery" } label: {
                            Label("Gallery", systemImage: viewStyle == "gallery" ? "checkmark" : "square.grid.2x2")
                        }
                    }
                    Section("Display") {
                        Button { settings.showInlineWaveforms.toggle() } label: {
                            Label(
                                settings.showInlineWaveforms ? "Show Artwork Instead" : "Show Inline Waveforms",
                                systemImage: settings.showInlineWaveforms ? "photo" : "waveform"
                            )
                        }
                    }
                    Divider()
                    Button {
                        if let selected = store.selectedProject {
                            store.openProjectTab(selected)
                        }
                    } label: {
                        Label("View Project Details", systemImage: "rectangle.center.inset.filled")
                    }
                    .disabled(store.selectedProject == nil)
                } label: {
                    Label(viewStyle == "list" ? "List" : "Gallery", systemImage: viewStyle == "list" ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Change layout and visible panels")
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(selectedCategoryColor?.color.opacity(0.055) ?? Color.clear)

            Divider().background(Color.divider)

            if shouldShowGenrePopupBar {
                SearchGenreTagPopupBar(
                    selectedGenres: $store.selectedGenreFilters,
                    matchMode: $store.genreFilterMatchMode,
                    suggestions: matchingSearchGenreSuggestions,
                    query: activeSearchText,
                    onSelectSuggestion: { genre in
                        store.addGenreFilter(genre)
                        if !activeSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            store.searchQuery = ""
                            liveSearchDraft = ""
                        }
                        isSearchFocused = true
                    },
                    onRemoveSelected: { genre in
                        store.removeGenreFilter(genre)
                    },
                    onClearAll: {
                        store.clearGenreFilters()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
                Divider().background(Color.divider)
            }

            if showFilters || hasActiveFilters {
                ProjectFilterBar(
                    stage: $stageFilter,
                    priority: $priorityFilter,
                    rating: $ratingFilter,
                    date: $dateFilter,
                    rediscoverEnabled: $rediscoverEnabled,
                    clear: clearFilters
                )
                Divider().background(Color.divider)
            }

            AutoOffloadLibraryBannerView()

            if store.folderTree.isEmpty && store.isScanning {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Text(store.scanProgress?.isMeasuring == true ? "Measuring library…" : "Loading your library…")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primaryText)
                        if let percent = store.scanProgress?.percentComplete {
                            Text("\(percent)%")
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundColor(.accent)
                        }
                    }

                    Group {
                        if let fraction = store.scanProgress?.fractionComplete {
                            ProgressView(value: fraction)
                        } else {
                            ProgressView()
                        }
                    }
                    .progressViewStyle(.linear)
                    .tint(.accent)
                    .frame(width: 260)

                    if let progress = store.scanProgress {
                        Text(progress.currentFolder)
                            .font(.system(size: 11))
                            .foregroundColor(.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 320)

                        Text(progress.totalFolders.map {
                            "\(progress.foldersScanned) of \($0) folders · \(progress.projectsFound) projects found"
                        } ?? "Counting folders (\(progress.foldersScanned))…")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.tertiaryText)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewStyle == "list" {
                GeometryReader { proxy in
                    let minTableWidth: CGFloat = 1240
                    let tableWidth = max(proxy.size.width, minTableWidth)
                    let compact = proxy.size.width < 1040

                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(spacing: 0) {
                            ProjectListHeader(compact: compact)
                            ScrollView(.vertical) {
                                LazyVStack(spacing: 2) {
                                    ForEach(displayedProjects) { project in
                                        BrowserProjectRow(project: project, compact: compact)
                                            .onTapGesture { toggleProjectInspector(for: project) }
                                    }
                                }
                                .padding(8)
                            }
                        }
                        .frame(width: tableWidth)
                    }
                }
            } else {
                ProjectGalleryView(
                    projects: displayedProjects,
                    showProjectInspector: $showProjectInspector
                )
            }
        }
        .background {
            ZStack {
                Color.appBg
                if let backgroundURL = selectedCollectionBackgroundURL {
                    CollectionBackgroundImage(url: backgroundURL)
                        .opacity(0.11)
                    Color.appBg.opacity(0.72)
                }
                selectedCategoryColor?.color.opacity(0.018) ?? Color.clear
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { moveSelection(by: -1); return .handled }
        .onKeyPress(.downArrow) { moveSelection(by: 1); return .handled }
        .onKeyPress(.return) {
            guard store.selectedProject != nil else { return .ignored }
            showProjectInspector = true
            return .handled
        }
        .onKeyPress(.escape) {
            if showProjectInspector { showProjectInspector = false }
            else { store.selectedProject = nil }
            return .handled
        }
        .onKeyPress("p") { showProjectInspector.toggle(); return .handled }
    }

    private func moveSelection(by offset: Int) {
        guard !displayedProjects.isEmpty else { return }
        let current = store.selectedProject.flatMap { selected in
            displayedProjects.firstIndex(where: { $0.id == selected.id })
        } ?? (offset > 0 ? -1 : displayedProjects.count)
        store.selectedProject = displayedProjects[max(0, min(displayedProjects.count - 1, current + offset))]
        showProjectInspector = true
    }

    private func rediscoveryScore(_ project: Project) -> Double {
        let age = project.latestModification == .distantPast ? 365 : max(0, -project.latestModification.timeIntervalSinceNow / 86_400)
        let progress = progressStore.progress(for: project)
        return age + Double(progress.sparkRating) * 18 + (progress.stage == .done ? -100 : 25)
    }

    private func clearFilters() {
        stageFilter = nil
        priorityFilter = nil
        ratingFilter = nil
        dateFilter = .anytime
        rediscoverEnabled = false
        store.clearGenreFilters()
        if store.selectedSidebarSection == .autoOffloadReady {
            store.selectedSidebarSection = .all
        }
    }

    private var collectionTitle: String {
        switch store.selectedSidebarSection {
        case .all:
            return "All Projects"
        case .recents:
            return "Recent Projects"
        case .favorites:
            return "Favorite Projects"
        case .autoOffloadReady:
            return "Ready to Offload"
        case .folder(let url):
            return store.folderTree.findNode(at: url)?.name ?? "Projects"
        }
    }

    private var selectedCategoryColor: CollectionColor? {
        store.selectedCollectionURL.flatMap { collectionColors.resolvedColor(for: $0) }
    }

    private var selectedCollectionEmoji: String? {
        store.selectedCollectionURL.flatMap { collectionColors.resolvedEmoji(for: $0) }
    }

    private var selectedCollectionBackgroundURL: URL? {
        store.selectedCollectionURL.flatMap { collectionColors.resolvedBackgroundURL(for: $0) }
    }

    private var collectionChoices: [CollectionChoice] {
        flattenCollections(store.folderTree, parents: [])
    }

    private func flattenCollections(_ nodes: [FolderNode], parents: [String]) -> [CollectionChoice] {
        nodes.flatMap { node -> [CollectionChoice] in
            guard !node.isProject, store.showHidden || !store.isFolderHidden(node.url) else { return [] }
            let path = parents + [node.name]
            let choice = CollectionChoice(url: node.url, title: path.joined(separator: " / "))
            return [choice] + flattenCollections(node.children, parents: path)
        }
    }

    private func selectAllProjects() {
        store.selectedSidebarSection = .all
    }

    private func selectCollection(_ url: URL) {
        store.selectedSidebarSection = .folder(url)
        if let first = store.folderTree.findNode(at: url)?.allProjects().first {
            store.selectedProject = first
        }
    }

    private func toggleProjectInspector(for project: Project) {
        store.openProjectTab(project)
    }
}

@MainActor
private enum CollectionBackgroundCache {
    static let images = NSCache<NSURL, NSImage>()

    static func image(at url: URL) -> NSImage? {
        if let cached = images.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        images.setObject(image, forKey: url as NSURL)
        return image
    }
}

private struct CollectionBackgroundImage: View {
    let url: URL

    var body: some View {
        Group {
            if let image = CollectionBackgroundCache.image(at: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipped()
    }
}

private struct PickupStrip: View {
    let projects: [Project]
    let select: (Project) -> Void
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var progressStore: ProjectProgressStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("PICK UP WHERE YOU LEFT OFF")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.7)
                    .foregroundColor(.tertiaryText)
                Spacer()
                Text("Recent projects")
                    .font(.system(size: 9))
                    .foregroundColor(.tertiaryText)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(projects) { project in
                        PickupProjectCard(
                            project: project,
                            progress: progressStore.progress(for: project),
                            select: { select(project) },
                            play: {
                                guard let export = project.sortedTracks.first else { return }
                                store.playTrack(export)
                            }
                        )
                        .frame(width: 235)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.sidebarBg.opacity(0.3))
    }
}

private struct PickupProjectCard: View {
    let project: Project
    let progress: ProjectProgress
    let select: () -> Void
    let play: () -> Void

    private var supportingText: String {
        let nextMove = progress.nextMove.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nextMove.isEmpty { return "Next · \(nextMove)" }
        if let export = project.sortedTracks.first { return "Latest · \(export.displayName)" }
        return "Add a next move"
    }

    var body: some View {
        HStack(spacing: 9) {
            Button(action: select) {
                HStack(spacing: 9) {
                    ProjectArtworkImage(project: project)
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primaryText)
                            .lineLimit(1)
                        Text(supportingText)
                            .font(.system(size: 9))
                            .foregroundColor(.secondaryText)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(progress.stage.title)
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundColor(progress.stage.companionColor)
                            if let pct = progress.completionPercent {
                                Text("· \(pct)%")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundColor(CompletionPercentStyle.color(for: pct))
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 4) {
                Button(action: play) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(project.hasExports ? .primaryText : .tertiaryText)
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(!project.hasExports)
                .help(project.hasExports ? "Play latest export" : "No audio exports")
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.divider))
    }
}

private struct CollectionChoice: Identifiable {
    var id: URL { url }
    let url: URL
    let title: String
}

private struct ProjectGalleryView: View {
    let projects: [Project]
    @Binding var showProjectInspector: Bool
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var artworkStore: ProjectArtworkStore
    @EnvironmentObject var metadataStore: ProjectMetadataStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205, maximum: 285), spacing: 26)], spacing: 34) {
                ForEach(projects) { project in
                    VStack(alignment: .leading, spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    ProjectArtworkImage(project: project)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                                .shadow(color: .black.opacity(0.13), radius: 12, y: 7)
                            if store.selectedProject?.id == project.id {
                                LinearGradient(
                                    colors: [
                                        Color.accent.opacity(0.42),
                                        Color.accent.opacity(0.12),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                                .allowsHitTesting(false)
                            }
                            if project.hasExports {
                                Button { if let track = project.sortedTracks.first { store.playTrack(track) } } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundColor(.white)
                                        .frame(width: 58, height: 58)
                                        .background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 17))
                                        .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                                }
                                .buttonStyle(.plain)
                                .offset(x: 9, y: 9)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggleProjectInspector(for: project) }
                        .contextMenu {
                            Button("Check Versions (A/B)…") {
                                store.selectedProject = project
                                openWindow(id: "ab-compare")
                                WindowPresenter.showABCompare()
                            }
                            Button("Choose Artwork…") {
                                store.selectedProject = project
                                openWindow(id: "project-artwork")
                            }
                            Button("Open in Finder") { NSWorkspace.shared.open(project.folderURL) }
                        }

                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(project.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                Text(project.folderURL.deletingLastPathComponent().lastPathComponent)
                                    .font(.system(size: 11)).foregroundColor(.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            CompactDraggableCompletionBar(project: project, width: 54, height: 18)
                            Menu {
                                Button("Check Versions (A/B)…") {
                                    store.selectedProject = project
                                    openWindow(id: "ab-compare")
                                    WindowPresenter.showABCompare()
                                }
                                Button("Choose Artwork…") {
                                    store.selectedProject = project
                                    openWindow(id: "project-artwork")
                                }
                                if artworkStore.imageURL(for: project) != nil {
                                    Button("Remove Artwork") { artworkStore.remove(for: project) }
                                }
                                Divider()
                                Button("Show in Finder") { NSWorkspace.shared.open(project.folderURL) }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(width: 24, height: 20)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .help("Project options")
                        }

                        let cardGenres = metadataStore.genres(for: project)
                        if !cardGenres.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(cardGenres.prefix(3), id: \.self) { genre in
                                    ProjectGenrePill(genre: genre, compact: true)
                                }
                                if cardGenres.count > 3 {
                                    Text("+\(cardGenres.count - 3)")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(.tertiaryText)
                                }
                            }
                        }

                        if let metadata = artworkStore.metadata(for: project), let creator = metadata.creator {
                            Button("Photo by \(creator)") {
                                if let source = metadata.sourceURL { NSWorkspace.shared.open(source) }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 9))
                            .foregroundColor(.tertiaryText)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func toggleProjectInspector(for project: Project) {
        store.openProjectTab(project)
    }
}

private struct ProjectListHeader: View {
    let compact: Bool
    @EnvironmentObject var store: AppStore

    var body: some View {
        HStack(spacing: 10) {
            Text("Master")
                .frame(width: compact ? 95 : 120, alignment: .leading)

            sortHeader("Name", order: .name, alignment: .leading)
                .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)

            Text("Genres")
                .frame(width: compact ? 150 : 190, alignment: .leading)

            Text("Key")
                .frame(width: 80, alignment: .leading)

            sortHeader("Tempo", order: .bpm, width: 48, alignment: .leading)

            Text("Time")
                .frame(width: 40, alignment: .leading)

            sortHeader("Edited", order: .recentlyEdited, width: compact ? 105 : 125, alignment: .leading)

            Text("v")
                .frame(width: 46, alignment: .center)

            sortHeader("Done", order: .completion, width: 72, alignment: .leading)

            sortHeader("Cloud", order: .size, width: compact ? 88 : 105, alignment: .leading)

            Text("Version")
                .frame(width: 60, alignment: .leading)

            Text("Content")
                .frame(width: compact ? 120 : 145, alignment: .leading)

            Spacer().frame(width: 76)
        }
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundColor(.tertiaryText)
        .padding(.horizontal, 20)
        .frame(height: 28)
        .background(Color.sidebarBg.opacity(0.35))
        .overlay(alignment: .bottom) { Divider().background(Color.divider) }
    }

    private func sortHeader(
        _ title: String,
        order: SortOrder,
        width: CGFloat? = nil,
        alignment: Alignment
    ) -> some View {
        Button { store.toggleSort(order) } label: {
            HStack(spacing: 3) {
                Text(title)
                if store.sortOrder == order {
                    Image(systemName: store.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
            }
            .foregroundColor(store.sortOrder == order ? .accent : .tertiaryText)
            .frame(maxWidth: width == nil ? .infinity : width, alignment: alignment)
        }
        .buttonStyle(.plain)
        .frame(width: width, alignment: alignment)
        .help("Sort by \(title.lowercased())\(store.sortOrder == order ? "; click again to reverse" : "")")
    }
}

private struct BrowserProjectRow: View {
    let project: Project
    let compact: Bool
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var collectionColors: CollectionColorStore
    @EnvironmentObject var metadataStore: ProjectMetadataStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.openWindow) private var openWindow
    @State private var hovered = false

    private static let editedDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f
    }()

    private var selected: Bool { store.selectedProject?.id == project.id }
    private var isCurrentOpenProject: Bool { store.isCurrentOpenProject(project) }
    private var playing: Bool {
        guard let current = player.currentTrack else { return false }
        return project.tracks.contains { $0.id == current.id }
    }

    var body: some View {
        HStack(spacing: 10) {
            // 1. Master column: Inline waveform + quick-play, or (no master)
            Group {
                if let newestExport = project.sortedTracks.first {
                    InlineProjectWaveformView(
                        track: newestExport,
                        isPlaying: playing && player.isPlaying,
                        progress: playing ? player.progress : 0,
                        onPlayToggle: {
                            if playing {
                                player.togglePlayPause()
                            } else {
                                store.playTrack(newestExport)
                            }
                        }
                    )
                } else {
                    Text("(no master)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.tertiaryText)
                }
            }
            .frame(width: compact ? 95 : 120, alignment: .leading)

            // 2. Name column (clean project name + optional LIVE badge)
            HStack(spacing: 6) {
                if let sourceURL = collectionColors.resolvedColorSourceURL(for: project.folderURL),
                   let category = collectionColors.exactColor(for: sourceURL) {
                    Circle()
                        .fill(category.color.opacity(0.75))
                        .frame(width: 6, height: 6)
                        .help("Collection: \(sourceURL.lastPathComponent)")
                }
                Text(project.name)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.primaryText)
                    .lineLimit(1)

                if isCurrentOpenProject {
                    Text("LIVE")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.accent.opacity(0.14), in: Capsule())
                }
            }
            .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)

            // 3. Genres column (dedicated column so pills never truncate the project name)
            let rowGenres = metadataStore.genres(for: project)
            HStack(spacing: 4) {
                if rowGenres.isEmpty {
                    Text("—")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.tertiaryText)
                } else {
                    ForEach(rowGenres.prefix(2), id: \.self) { genre in
                        ProjectGenrePill(
                            genre: genre,
                            compact: true,
                            onTap: { store.toggleGenreFilter(genre) }
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if rowGenres.count > 2 {
                        Text("+\(rowGenres.count - 2)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.tertiaryText)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .frame(width: compact ? 150 : 190, alignment: .leading)
            .clipped()
            .help(rowGenres.isEmpty ? "No genres assigned" : rowGenres.joined(separator: ", "))

            // 3. Key column (e.g. E minor, F# major, C major *)
            let effectiveKey = metadataStore.metadata(for: project).musicalKey ?? project.displayKey
            Text(effectiveKey)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(effectiveKey.contains("*") ? .secondaryText : .accent)
                .frame(width: 80, alignment: .leading)

            // 4. Tempo column (e.g. 100, 140, 135)
            Text(project.bpmLabel ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondaryText)
                .frame(width: 48, alignment: .leading)

            // 5. Time column (e.g. 4/4)
            Text(project.displayTimeSignature)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondaryText)
                .frame(width: 40, alignment: .leading)

            // 6. Edited column (e.g. 06.10.2026 22:04)
            Text(project.latestModification == .distantPast ? "—" : Self.editedDateFormatter.string(from: project.latestModification))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.tertiaryText)
                .frame(width: compact ? 105 : 125, alignment: .leading)

            // 7. Badge column: v1, v10, DEMO, MIX, etc.
            ProjectBadgeView(project: project)
                .frame(width: 46, alignment: .center)

            // 8. Done column: draggable completion percentage estimate
            CompactDraggableCompletionBar(project: project, width: 64, height: 18)
                .frame(width: 72, alignment: .leading)

            // 9. Cloud / Storage column: Cloud 2.4 GB, Dropbox, Local
            ProjectStorageBadgeView(project: project)
                .frame(width: compact ? 88 : 105, alignment: .leading)

            // 9. Version column (e.g. 12.4.6)
            Text(project.displayLiveVersion)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.tertiaryText)
                .frame(width: 60, alignment: .leading)

            // 10. Content column (e.g. 13 tracks, 8 samples)
            Text(project.contentLabel)
                .font(.system(size: 11))
                .foregroundColor(.secondaryText)
                .lineLimit(1)
                .frame(width: compact ? 120 : 145, alignment: .leading)

            // 9. Hover Actions / Favourite
            HStack(spacing: 5) {
                if store.favourites.contains(project.folderURL) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.accent)
                }

                Group {
                    Button { store.openAndExport(project) } label: {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11))
                            .foregroundColor(project.newestAbletonVersion == nil ? .tertiaryText : .orange)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .disabled(project.newestAbletonVersion == nil)
                    .help("Fast Export: Open in Live & Export New Version")

                    Button { store.openInAbleton(project) } label: {
                        Image(systemName: "doc.badge.gearshape")
                            .font(.system(size: 11))
                            .foregroundColor(project.newestAbletonVersion == nil ? .tertiaryText : .accent)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .disabled(project.newestAbletonVersion == nil)
                    .help("Open in Ableton Live")

                    Button { NSWorkspace.shared.open(project.folderURL) } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundColor(.secondaryText)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("Reveal in Finder")
                }
                .opacity(hovered ? 1 : 0)
            }
            .frame(width: 76, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(selected ? Color.white.opacity(0.08) : (hovered ? Color.white.opacity(0.035) : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered in hovered = isHovered }
        .opacity(store.isProjectHidden(project) ? 0.5 : 1)
        .contextMenu {
            if let version = project.newestAbletonVersion {
                Button("Fast Export New Version…") { store.openAndExport(project, version: version) }
                Button("Open in Ableton Live") { store.openInAbleton(project, version: version) }
            }
            Button("Check Versions (A/B)…") {
                store.selectedProject = project
                openWindow(id: "ab-compare")
                WindowPresenter.showABCompare()
            }
            Button((ProjectNotesStore.shared?.note(for: project).isEmpty ?? true) ? "Add Project Note" : "View Project Notes") {
                store.selectedProject = project
                openWindow(id: "project-notes")
                WindowPresenter.showProjectNotes()
            }
            Button(store.isProjectHidden(project) ? "Unhide Project" : "Hide Project") {
                store.toggleProjectHidden(project)
            }
            Divider()
            if project.isOffloaded {
                Button("Restore Project from Cloud…") {
                    Task {
                        try? await store.restoreOffloadedProject(project)
                    }
                }
            } else {
                Button("Offload to Cloud / Dropbox…") {
                    store.offloadModalProject = project
                }
            }
            Divider()
            Button(store.favourites.contains(project.folderURL) ? "Remove Favourite" : "Favourite") {
                store.toggleFavourite(project)
            }
            Menu("Genres") {
                let assigned = metadataStore.genres(for: project)
                let quickChoices = ProjectGenreCatalog.merged(
                    assigned,
                    adding: metadataStore.allUsedGenreNames() + ProjectGenreCatalog.starterGenres
                )
                ForEach(quickChoices.prefix(18), id: \.self) { genre in
                    let isSet = assigned.contains { $0.lowercased() == genre.lowercased() }
                    Button {
                        metadataStore.toggleGenre(genre, for: project)
                    } label: {
                        Label(genre, systemImage: isSet ? "checkmark" : "tag")
                    }
                }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.open(project.folderURL) }
        }
    }

    private var effortColor: Color {
        switch project.activity.activityPercent {
        case 75...: return Color(hex: "35D06F")
        case 45..<75: return Color(hex: "A7E84B")
        case 20..<45: return Color(hex: "F4C542")
        case 1..<20: return Color(hex: "F29B38")
        default: return Color.divider
        }
    }
}

private struct ActivityMeter: View {
    let percent: Int
    let backupCount: Int
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.divider)
                    if percent > 100 {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(
                                LinearGradient(
                                    colors: rainbowColors,
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .shadow(color: rainbowColors.last?.opacity(glowOpacity) ?? .clear, radius: 4)
                    } else {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(color)
                            .frame(width: proxy.size.width * CGFloat(percent) / 100)
                    }
                }
            }
            .frame(width: 32, height: 8)

            ZStack(alignment: .trailing) {
                Text("\(percent)")
                    .font(.system(size: 9, weight: percent > 100 ? .bold : .regular, design: .monospaced))
                    .foregroundColor(percent > 100 ? rainbowColors.last : .tertiaryText)
                if percent > 100 {
                    Image(systemName: "sparkles")
                        .font(.system(size: 6, weight: .bold))
                        .foregroundColor(rainbowColors.last)
                        .offset(x: 5, y: -7)
                }
            }
            .frame(width: 27, alignment: .trailing)
        }
        .help(helpText)
    }

    private var rainbowColors: [Color] {
        switch percent {
        case 200...:
            return [.pink, .purple, .blue, .cyan, .green, .yellow, .orange, .pink]
        case 150..<200:
            return [.purple, .blue, .cyan, .green, .yellow, .orange]
        case 120..<150:
            return [.blue, .cyan, .green, .yellow]
        default:
            return [.green, .cyan, .blue]
        }
    }

    private var glowOpacity: Double {
        min(0.7, 0.25 + Double(max(0, percent - 100)) / 200)
    }

    private var helpText: String {
        let count = "\(backupCount) \(backupCount == 1 ? "backup" : "backups") · \(percent)% activity"
        if percent >= 200 { return "\(count) · Certified studio obsession ✨🌈" }
        if percent >= 150 { return "\(count) · This one has lived in the studio 🌈" }
        if percent > 100 { return "\(count) · Extra love detected ✨" }
        return "\(count) · 30 backups = 100%"
    }
}
