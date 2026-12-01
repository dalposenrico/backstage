import SwiftUI
import AppKit

// MARK: - Track list (right panel)

struct TrackListView: View {
    let project: Project
    var allowsExpandedWorkspace = true
    var isActive = true
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var artworkStore: ProjectArtworkStore
    @EnvironmentObject var collectionColors: CollectionColorStore
    @EnvironmentObject var metadataStore: ProjectMetadataStore
    @Environment(\.openWindow) private var openWindow
    @State private var section: ProjectInspectorSection = .overview
    @State private var arrangement: AbletonArrangement?
    @State private var isLoadingArrangement = false
    @State private var parseProgress: Double = 0.0
    @State private var parseStatus: String = "Reading Ableton set…"
    @State private var selectedVersionURL: URL? = nil
    @State private var hoveredInspectorSection: ProjectInspectorSection? = nil
    @State private var hasVisitedVersions = false
    @State private var hasVisitedStudio = false
    @AppStorage("projectWorkspaceExpanded") private var workspaceExpanded = false

    private var sortedVersions: [AbletonVersion] {
        project.versions.sorted {
            ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast)
        }
    }

    private var activeVersion: AbletonVersion? {
        if let selectedVersionURL,
           let match = project.versions.first(where: { $0.url == selectedVersionURL }) {
            return match
        }
        return project.newestAbletonVersion ?? project.versions.first
    }

    private var collectionColorHelp: String {
        guard let sourceURL = collectionColors.resolvedColorSourceURL(for: project.folderURL) else {
            return "Collection color"
        }
        return "Collection: \(sourceURL.lastPathComponent)"
    }

    var body: some View {
        VStack(spacing: 0) {

            // ── Project header ───────────────────────────────────────────────
            VStack(alignment: .leading, spacing: 8) {
                // Row 1: Project Identity & Primary Actions
                HStack(spacing: 8) {
                    if let category = collectionColors.resolvedColor(for: project.folderURL) {
                        Circle()
                            .fill(category.color.opacity(0.85))
                            .frame(width: 8, height: 8)
                            .help(collectionColorHelp)
                    }

                    Text(project.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.primaryText)
                        .lineLimit(1)

                    Button {
                        openVersionsWindow()
                    } label: {
                        ProjectBadgeView(project: project)
                    }
                    .buttonStyle(.plain)
                    .help(project.versions.count > 1 ? "Check project versions (\(project.versions.count) available)" : "Check project versions")

                    if store.isCurrentOpenProject(project) {
                        Text("LIVE")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accent.opacity(0.14), in: Capsule())
                    }

                    if store.favourites.contains(project.folderURL) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.accent)
                            .help("In Favourites")
                    }

                    if metadataStore.metadata(for: project).projectKind == .client {
                        let client = metadataStore.metadata(for: project).clientName
                        Text(client?.isEmpty == false ? client!.uppercased() : "CLIENT")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.blue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.14), in: Capsule())
                    }

                    Spacer(minLength: 8)

                    // Compact Actions
                    HStack(spacing: 8) {
                        checkVersionsButton

                        if let version = activeVersion ?? project.newestAbletonVersion {
                            Button { store.openAndExport(project, version: version) } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("Fast Export")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.orange.opacity(0.35), lineWidth: 0.8)
                                )
                                .foregroundColor(.orange)
                            }
                            .buttonStyle(.plain)
                            .help("Open in Ableton Live (waits for save dialog if needed) and export a new version automatically")

                            Button { store.openInAbleton(project, version: version) } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.forward.app.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("Open in Ableton")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.accent.opacity(0.35), lineWidth: 0.8)
                                )
                                .foregroundColor(.accent)
                            }
                            .buttonStyle(.plain)
                            .help(store.isCurrentOpenProject(project) ? "Switch to current session in Ableton Live" : "Open in Ableton Live")
                        }

                        projectActionsMenu
                    }
                }

                // Row 2: Metadata Badges (Musical key, tempo, time signature, Live version, Content, Finder tags)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        let effectiveKey = metadataStore.metadata(for: project).musicalKey ?? project.displayKey
                        if !effectiveKey.isEmpty && effectiveKey != "—" {
                            headerMetaBadge(
                                icon: "music.quarternote.3",
                                label: effectiveKey,
                                isAccent: !effectiveKey.contains("*"),
                                tooltip: "Musical Key"
                            )
                        }

                        if let bpm = project.bpmLabel {
                            headerMetaBadge(
                                icon: "metronome",
                                label: "\(bpm) BPM",
                                tooltip: "Tempo"
                            )
                        }

                        headerMetaBadge(
                            icon: "number",
                            label: project.displayTimeSignature,
                            tooltip: "Time Signature"
                        )

                        headerMetaBadge(
                            icon: "laptopcomputer",
                            label: "Live \(project.displayLiveVersion)",
                            tooltip: "Ableton Live Version"
                        )

                        headerMetaBadge(
                            icon: "slider.horizontal.3",
                            label: project.contentLabel,
                            tooltip: "Project Content"
                        )

                        ProjectGenreEditorView(project: project, emptyLabel: "Add genre", singleRow: true)

                        if !project.tags.isEmpty {
                            ForEach(project.tags, id: \.self) { tag in
                                if let color = Color.finderTagColor(tag) {
                                    HStack(spacing: 4) {
                                        Circle().fill(color).frame(width: 6, height: 6)
                                        Text(tag)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(color.opacity(0.9))
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(color.opacity(0.12))
                                    .cornerRadius(5.5)
                                } else {
                                    Text(tag)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.secondaryText)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(Color.white.opacity(0.06))
                                        .cornerRadius(5.5)
                                }
                            }
                        }
                    }
                }

                // Row 3: Activity & Timeline Info (Work time, backups, sessions, exports, modification dates)
                HStack(spacing: 6) {
                    if project.activity.backupCount > 0 {
                        headerActivityBadge(
                            icon: "clock.arrow.circlepath",
                            value: project.activity.estimatedWorkTime.estimatedWorkLabel,
                            label: "estimated work"
                        )
                        headerActivityBadge(
                            icon: "square.stack.3d.up",
                            value: "\(project.activity.backupCount)",
                            label: project.activity.backupCount == 1 ? "backup" : "backups"
                        )
                        headerActivityBadge(
                            icon: "calendar.badge.clock",
                            value: "\(project.activity.sessionCount)",
                            label: project.activity.sessionCount == 1 ? "session" : "sessions"
                        )
                        Text("·")
                            .foregroundColor(.tertiaryText)
                    }

                    Text(project.hasExports
                         ? "\(project.tracks.count) \(project.tracks.count == 1 ? "export" : "exports")"
                         : "No exports yet")
                        .foregroundColor(.secondaryText)

                    if project.latestModification != .distantPast {
                        Text("·")
                            .foregroundColor(.tertiaryText)
                        Text("Edited \(project.latestModification.relativeFull)")
                            .foregroundColor(.secondaryText)
                    }

                    if let created = project.creationDate {
                        Text("·")
                            .foregroundColor(.tertiaryText)
                        Text("Added \(created.fullDateTime)")
                            .foregroundColor(.tertiaryText)
                    }

                    Spacer(minLength: 0)
                }
                .font(.system(size: 11))
                .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider().background(Color.white.opacity(0.18))

            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: 2)
                    .frame(maxWidth: .infinity)

                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(ProjectInspectorSection.allCases) { item in
                        let isSelected = section == item
                        let isHovered = hoveredInspectorSection == item
                        Button {
                            selectSection(item)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                    .foregroundColor(isSelected ? .accent : (isHovered ? .white : Color(white: 0.65)))
                                Text(tabTitle(for: item))
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundColor(isSelected ? .white : (isHovered ? .white : Color(white: 0.72)))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background {
                                if isSelected {
                                    DawTabFill(cornerRadius: 5, bottomExtension: 2.0)
                                        .fill(Color.appBg)
                                } else if isHovered {
                                    DawTabFill(cornerRadius: 5, bottomExtension: 0)
                                        .fill(Color.white.opacity(0.06))
                                }
                            }
                            .overlay {
                                if isSelected {
                                    DawTabOutline(cornerRadius: 5, strokeWidth: 2.0, bottomExtension: 2.0)
                                        .stroke(Color.accent, lineWidth: 2.0)
                                } else if isHovered {
                                    DawTabFill(cornerRadius: 5, bottomExtension: 0)
                                        .stroke(Color.white.opacity(0.18), lineWidth: 1.0)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(
                            InstantTabClickOverlay(action: {
                                selectSection(item)
                            }, onHover: { isOver in
                                hoveredInspectorSection = isOver ? item : nil
                            })
                        )
                        .onHover { isOver in
                            hoveredInspectorSection = isOver ? item : nil
                        }
                    }
                    Spacer(minLength: 0)

                    alsVersionPicker
                        .padding(.bottom, 4)
                }
                .padding(.horizontal, 20)
            }
            .frame(height: 36)
            .background(Color.sidebarBg.opacity(0.45))

            // ── Content ──────────────────────────────────────────────────────
            ZStack {
                // Overview, Workflow, Files
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if section == .overview {
                                ProjectProgressSection(project: project)
                                ProjectTodoSection(project: project)
                                ProjectNotesSection(project: project)
                                StreamingReferencesSection(project: project)
                                    .padding(.vertical, 8)
                            } else if section == .workflow {
                                ProductionChecklistView(project: project)
                            } else if section == .files {
                                filesContent(project)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                    }

                    if allowsExpandedWorkspace && workspaceExpanded {
                        Divider().background(Color.divider)
                        ProjectDetailsPanel(project: project)
                            .frame(width: 320)
                    }
                }
                .opacity((section == .overview || section == .workflow || section == .files) ? 1 : 0)
                .allowsHitTesting(section == .overview || section == .workflow || section == .files)

                // Versions View (Preserved hot in memory once visited for 0ms instant tab switching)
                if hasVisitedVersions || section == .versions {
                    ABComparisonView(embeddedProject: project)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(section == .versions ? 1 : 0)
                        .allowsHitTesting(section == .versions)
                }

                // Studio Hub View (Preserved hot in memory once visited)
                if hasVisitedStudio || section == .studio {
                    StudioHubView(project: project)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(section == .studio ? 1 : 0)
                        .allowsHitTesting(section == .studio)
                }

                // Arrangement View
                if section == .arrangement {
                    arrangementView(project)
                }

                // MIDI View
                if section == .midi {
                    midiView(project)
                }

                // Samples View
                if section == .samples {
                    samplesView(project)
                }
            }
            .transaction { $0.disablesAnimations = true }
            .animation(nil, value: section)
            .overlay(alignment: .bottomTrailing) {
                if allowsExpandedWorkspace {
                    ExpandWindowButton()
                        .padding(10)
                }
            }
        }
        .background(Color.appBg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: project.id) {
            selectedVersionURL = nil
            if section == .arrangement || section == .midi || section == .samples {
                let alsURL = project.newestAbletonVersion?.url ?? project.versions.first?.url
                loadArrangement(for: alsURL)
            }
        }
        .onAppear {
            if section == .versions { hasVisitedVersions = true }
            if section == .studio { hasVisitedStudio = true }
            let isVersions = (section == .versions)
            if store.isVersionsTabActive != isVersions {
                store.isVersionsTabActive = isVersions
            }
            if let target = store.initialProjectInspectorSection, target == "mixer" {
                section = .arrangement
                store.initialProjectInspectorSection = nil
                store.isVersionsTabActive = false
            }
        }
        .onDisappear {
            if store.isVersionsTabActive {
                store.isVersionsTabActive = false
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                let isVersions = (section == .versions)
                if store.isVersionsTabActive != isVersions {
                    store.isVersionsTabActive = isVersions
                }
            } else {
                if store.isVersionsTabActive {
                    store.isVersionsTabActive = false
                }
            }
        }
        .onChange(of: store.initialProjectInspectorSection) { _, target in
            if target == "mixer" {
                section = .arrangement
                store.initialProjectInspectorSection = nil
                store.isVersionsTabActive = false
            }
        }
    }

    @ViewBuilder
    private func filesContent(_ project: Project) -> some View {
        PluginsUsedSection(plugins: project.plugins)
        if !project.tracks.isEmpty {
            ListSectionHeader(title: "Exports", count: project.tracks.count)

            ForEach(project.exportGroups) { group in
                if !group.folder.isEmpty {
                    ExportFolderHeader(path: group.folder, count: group.tracks.count)
                }
                ForEach(group.tracks) { track in
                    TrackRow(track: track, project: project)
                        .padding(.leading, group.folder.isEmpty ? 0 : 14)
                        .onTapGesture {
                            player.currentTrack?.id == track.id
                                ? player.togglePlayPause()
                                : store.playTrack(track)
                        }
                }
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "square.dashed")
                    .font(.system(size: 13))
                    .foregroundColor(.tertiaryText)
                Text("No audio exports found in this project folder")
                    .font(.system(size: 13))
                    .foregroundColor(.tertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 20)
        }

        if !project.versions.isEmpty {
            ListSectionHeader(title: "Project Files", count: project.versions.count)
                .padding(.top, project.tracks.isEmpty ? 4 : 0)

            ForEach(project.versions) { version in
                AbletonVersionRow(version: version)
            }
        }
    }

    @ViewBuilder
    private func arrangementView(_ project: Project) -> some View {
        if let arrangement {
            ArrangementTimelineView(
                arrangement: arrangement,
                projectName: project.name,
                projectFolderURL: project.folderURL,
                onStartClipPlayback: { player.pause() }
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isLoadingArrangement {
            arrangementLoadingView
        } else {
            VStack(spacing: 12) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 28))
                    .foregroundColor(.tertiaryText)
                Text(project.versions.isEmpty ? "No Ableton Live set (.als) found in this project" : "Unable to load arrangement from \(activeVersion?.displayName ?? "this set")")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.secondaryText)

                if project.versions.count > 1 {
                    Text("Try choosing another .als version:")
                        .font(.system(size: 11))
                        .foregroundColor(.tertiaryText)
                    alsVersionPicker
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func midiView(_ project: Project) -> some View {
        if let arrangement {
            MidiClipVaultView(arrangement: arrangement, projectName: project.name)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isLoadingArrangement {
            arrangementLoadingView
        } else {
            VStack(spacing: 10) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 26))
                    .foregroundColor(.tertiaryText)
                Text("No MIDI clips found")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func samplesView(_ project: Project) -> some View {
        if let arrangement {
            SampleHealthAuditorView(arrangement: arrangement, project: project)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isLoadingArrangement {
            arrangementLoadingView
        } else {
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.magnifyingglass")
                    .font(.system(size: 26))
                    .foregroundColor(.tertiaryText)
                Text("No samples found")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func selectSection(_ item: ProjectInspectorSection) {
        guard section != item else { return }
        if item == .versions { hasVisitedVersions = true }
        if item == .studio { hasVisitedStudio = true }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            section = item
        }
        let isVersions = (item == .versions)
        if store.isVersionsTabActive != isVersions {
            store.isVersionsTabActive = isVersions
        }
        if (item == .arrangement || item == .midi || item == .samples) && arrangement == nil && !isLoadingArrangement {
            let alsURL = activeVersion?.url ?? project.newestAbletonVersion?.url ?? project.versions.first?.url
            loadArrangement(for: alsURL)
        }
    }

    private func switchVersion(to version: AbletonVersion) {
        guard selectedVersionURL != version.url else { return }
        selectedVersionURL = version.url
        loadArrangement(for: version.url)
    }

    private func loadArrangement(for url: URL?) {
        guard let url else {
            arrangement = nil
            isLoadingArrangement = false
            return
        }
        isLoadingArrangement = true
        parseProgress = 0.05
        parseStatus = "Opening \(url.lastPathComponent)…"

        Task {
            let parsed = await Task.detached(priority: .userInitiated) {
                AbletonArrangementParser.parse(
                    from: url,
                    projectFolderURL: project.folderURL
                ) { fraction, message in
                    Task { @MainActor in
                        self.parseProgress = fraction
                        self.parseStatus = message
                    }
                }
            }.value

            await MainActor.run {
                self.arrangement = parsed
                self.isLoadingArrangement = false
            }
        }
    }

    private func reloadArrangement() {
        let alsURL = activeVersion?.url ?? project.newestAbletonVersion?.url ?? project.versions.first?.url
        loadArrangement(for: alsURL)
    }

    @ViewBuilder
    private var alsVersionPicker: some View {
        if !project.versions.isEmpty {
            Menu {
                Text("ABLETON LIVE SETS (\(project.versions.count))")
                    .font(.system(size: 9, weight: .bold))
                Divider()
                ForEach(sortedVersions) { version in
                    Button {
                        switchVersion(to: version)
                    } label: {
                        HStack {
                            Text(version.displayName + ".als")
                            if version.url == activeVersion?.url {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    openVersionsWindow()
                } label: {
                    Label("Check Versions (A/B Compare)…", systemImage: "rectangle.split.2x1")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.badge.gearshape")
                        .font(.system(size: 10.5))
                        .foregroundColor(.accent)
                    Text(activeVersion?.displayName ?? "Select Set")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if project.versions.count > 1 {
                        Text("(\(project.versions.count))")
                            .font(.system(size: 9.5, weight: .regular))
                            .foregroundColor(.secondaryText)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.secondaryText)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 25)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(project.versions.count > 1 ? "Select Ableton Live set (.als) to inspect in tabs" : "Active Ableton Live set")
        }
    }

    private func openVersionsWindow() {
        selectSection(.versions)
    }

    private func popoutVersionsWindow() {
        store.selectedProject = project
        openWindow(id: "ab-compare")
        WindowPresenter.showABCompare()
    }

    private var checkVersionsButton: some View {
        Button {
            openVersionsWindow()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("Check Versions")
                    .font(.system(size: 11, weight: .semibold))
                if project.versions.count > 1 {
                    Text("\(project.versions.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundColor(.accent)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Color.accent.opacity(0.18), in: Capsule())
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.subtleBorder, lineWidth: 0.8)
            )
            .foregroundColor(.primaryText)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in Separate Window") { popoutVersionsWindow() }
        }
        .help(project.versions.count > 1
              ? "Check project versions & A/B comparison (\(project.versions.count) versions)"
              : "Check project versions & A/B comparison")
    }

    private var arrangementLoadingView: some View {
        ArrangementParsingLoadingView(progress: parseProgress, status: parseStatus)
    }

    private var projectActionsMenu: some View {
        Menu {
            Button { NSWorkspace.shared.open(project.folderURL) } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            Button { store.toggleFavourite(project) } label: {
                Label(
                    store.favourites.contains(project.folderURL) ? "Remove from Favourites" : "Add to Favourites",
                    systemImage: store.favourites.contains(project.folderURL) ? "star.slash" : "star"
                )
            }
            Divider()
            Button { openVersionsWindow() } label: {
                Label("Check Versions", systemImage: "rectangle.split.2x1")
            }
            Button { popoutVersionsWindow() } label: {
                Label("Open Versions in Window", systemImage: "macwindow.on.rectangle")
            }
            Button { openWindow(id: "project-artwork") } label: {
                Label("Choose Artwork", systemImage: "photo")
            }
            Divider()
            if project.isOffloaded {
                Button {
                    Task {
                        try? await store.restoreOffloadedProject(project)
                    }
                } label: {
                    Label("Restore Project from Cloud", systemImage: "icloud.and.arrow.down")
                }
            } else {
                Button {
                    store.offloadModalProject = project
                } label: {
                    Label("Offload to Cloud / Dropbox…", systemImage: "icloud.and.arrow.up")
                }
            }
            Divider()
            Button { Task { await store.refreshProject(project) } } label: {
                Label("Refresh Project", systemImage: "arrow.clockwise")
            }
            .disabled(store.refreshingProjects.contains(project.folderURL))
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondaryText)
                .frame(width: 26, height: 24)
                .background(Color.elevatedBg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).stroke(Color.subtleBorder) }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("More project actions")
    }

    private func headerMetaBadge(icon: String, label: String, isAccent: Bool = false, tooltip: String? = nil) -> some View {
        HStack(spacing: 4.5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: isAccent ? .semibold : .regular))
                .foregroundColor(isAccent ? .accent : .secondaryText)
            Text(label)
                .font(.system(size: 11, weight: isAccent ? .semibold : .medium, design: .rounded))
                .foregroundColor(isAccent ? .accent : .primaryText)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(isAccent ? Color.accent.opacity(0.12) : Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 5.5))
        .overlay {
            if isAccent {
                RoundedRectangle(cornerRadius: 5.5)
                    .stroke(Color.accent.opacity(0.3), lineWidth: 0.6)
            }
        }
        .help(tooltip ?? label)
        .fixedSize()
    }

    private func headerActivityBadge(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5))
                .foregroundColor(.accent)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.primaryText)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(.secondaryText)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .fixedSize()
        .lineLimit(1)
    }

    private func tabTitle(for item: ProjectInspectorSection) -> String {
        switch item {
        case .samples:
            if let count = arrangement?.sampleRefs.count, count > 0 {
                let uniqueCount = Set(arrangement!.sampleRefs.map(\.fileName)).count
                return "Samples (\(uniqueCount))"
            }
            return "Samples"
        case .midi:
            if let count = arrangement?.midiClips.count, count > 0 {
                return "MIDI (\(count))"
            }
            return "MIDI"
        case .versions:
            let count = max(project.tracks.count, project.versions.count)
            if count > 1 {
                return "Versions (\(count))"
            }
            return "Versions"
        case .studio:
            let meta = metadataStore.metadata(for: project)
            if let client = meta.clientName, !client.isEmpty {
                return "Studio (\(client))"
            }
            return "Studio Hub"
        default:
            return item.title
        }
    }
}

private enum ProjectInspectorSection: String, CaseIterable, Identifiable {
    case arrangement, midi, samples, versions, overview, studio, workflow, files

    var id: String { rawValue }
    var title: String {
        switch self {
        case .arrangement: return "Arrangement"
        case .midi: return "MIDI"
        case .samples: return "Samples"
        case .versions: return "Versions"
        case .overview: return "Overview"
        case .studio: return "Studio Hub"
        case .workflow: return "Workflow"
        case .files: return "Files"
        }
    }
    var icon: String {
        switch self {
        case .arrangement: return "rectangle.split.3x1"
        case .midi: return "pianokeys"
        case .samples: return "waveform"
        case .versions: return "rectangle.split.2x1"
        case .overview: return "scope"
        case .studio: return "slider.horizontal.2.square.on.square"
        case .workflow: return "checklist"
        case .files: return "folder"
        }
    }
}

private struct ExportFolderHeader: View {
    let path: String
    let count: Int
    @EnvironmentObject private var collectionColors: CollectionColorStore
    @EnvironmentObject private var store: AppStore

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "folder.fill")
                .font(.system(size: 10))
                .foregroundColor(
                    store.selectedProject.flatMap { collectionColors.resolvedColor(for: $0.folderURL)?.color }
                    ?? .secondaryText
                )
            Text(path)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondaryText)
                .lineLimit(1)
            Text("\(count)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.tertiaryText)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }
}

// MARK: - Section header

struct ListSectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.tertiaryText)
                .tracking(0.8)
            Text("\(count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.tertiaryText.opacity(0.6))
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }
}

// MARK: - Audio track row

struct TrackRow: View {
    let track: Track
    let project: Project
    @State private var isHovered = false
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var untitledSync: UntitledSyncStore
    @EnvironmentObject var listeningStore: ListeningStore

    var isCurrent: Bool { player.currentTrack?.id == track.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                // State icon
                ZStack {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.accent)
                            .symbolEffect(.variableColor.iterative.dimInactiveLayers,
                                          isActive: player.isPlaying)
                    } else {
                        Image(systemName: isHovered ? "play.fill" : "music.note")
                            .font(.system(size: isHovered ? 11 : 10))
                            .foregroundColor(isHovered ? .primaryText : .secondaryText)
                    }
                }
                .frame(width: 18, alignment: .center)

                Text(track.displayName)
                    .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(isCurrent ? .accent : .primaryText)
                    .lineLimit(1)
                    .help(track.displayName)

                // Format badge
                Text(track.fileExtension)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(4)

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Spacer().frame(width: 28)
                if isCurrent {
                    PlaybackTimeLabel(timeline: player.timeline)
                } else if let date = track.modificationDate {
                    Text("Edited \(date.relativeShort)")
                }
                Spacer()
                UntitledSyncButton(track: track, project: project)
            }
            .font(.system(size: 11))
            .foregroundColor(.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isCurrent
                      ? Color.accent.opacity(0.07)
                      : (isHovered ? Color.hoverBg : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isCurrent && player.isPlaying ? "Pause" : "Play") {
                isCurrent ? player.togglePlayPause() : store.playTrack(track)
            }
            Menu("Add to Listening Playlist") {
                ForEach(listeningStore.allPlaylistsSorted()) { playlist in
                    Button(playlist.name) {
                        listeningStore.addProjectTrack(track, from: project, to: playlist.id)
                        if let updated = listeningStore.playlist(for: playlist.id) {
                            store.syncListeningQueue(with: updated)
                        }
                    }
                }
                if !listeningStore.playlists.isEmpty {
                    Divider()
                }
                Button("New Playlist with This Export…") {
                    let created = listeningStore.createPlaylist(name: project.name)
                    listeningStore.addProjectTrack(track, from: project, to: created.id)
                    store.activeWorkspaceSection = .listening
                }
            }
            Divider()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([track.url])
            }
        }
    }
}

private struct UntitledSyncButton: View {
    let track: Track
    let project: Project
    @EnvironmentObject var sync: UntitledSyncStore
    @Environment(\.openWindow) private var openWindow

    private var status: UntitledSyncStatus { sync.status(for: track) }

    var body: some View {
        Menu {
            if status != .synced {
                Button(status == .updateAvailable ? "Send New Version" : "Send to [untitled]") {
                    sync.prepare(track, project: project)
                    openWindow(id: "untitled-automation")
                    WindowPresenter.showUntitledAutomation(dismissingMenuBarPanel: false)
                }
            }
            if status == .sending {
                Button("Mark as On [untitled]") { sync.markSynced(track) }
            }
            if status != .notSynced {
                Divider()
                Button("Reset Sync Status") { sync.reset(track) }
            }
        } label: {
            Label(label, systemImage: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(color)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(helpText)
    }

    private var label: String {
        switch status {
        case .notSynced: return "Not synced"
        case .sending: return "Sending"
        case .synced: return "On [untitled]"
        case .updateAvailable: return "New version"
        }
    }

    private var icon: String {
        switch status {
        case .notSynced: return "icloud.slash"
        case .sending: return "icloud.and.arrow.up"
        case .synced: return "icloud.fill"
        case .updateAvailable: return "arrow.triangle.2.circlepath.icloud"
        }
    }

    private var color: Color {
        switch status {
        case .synced: return .accent
        case .sending, .updateAvailable: return .orange
        case .notSynced: return .tertiaryText
        }
    }

    private var helpText: String {
        switch status {
        case .notSynced: return "Send this export to [untitled]"
        case .sending: return "Waiting for confirmation from [untitled]"
        case .synced: return "This exact export is marked as on [untitled]"
        case .updateAvailable: return "This file changed after it was synced"
        }
    }
}

// MARK: - Ableton version row (.als file)

struct AbletonVersionRow: View {
    let version: AbletonVersion
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                // Document icon — visually distinct from the music note
                Image(systemName: "doc.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.secondaryText.opacity(0.6))
                    .frame(width: 18, alignment: .center)

                Text(version.displayName)
                    .font(.system(size: 14))
                    .foregroundColor(.primaryText)
                    .lineLimit(1)
                    .help(version.displayName)

                // .als badge
                Text("als")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.accent.opacity(0.7))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accent.opacity(0.10))
                    .cornerRadius(4)

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Spacer().frame(width: 28)
                if let date = version.modificationDate {
                    Text("Edited \(date.relativeShort)")
                }
                Spacer()
                if let created = version.creationDate {
                    Text("Added \(created.formatted(.dateTime.month(.abbreviated).day().year()))")
                }
            }
            .font(.system(size: 11))
            .foregroundColor(.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isHovered ? Color.hoverBg : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

// MARK: - Expand window button

struct ExpandWindowButton: View {
    @AppStorage("projectWorkspaceExpanded") private var isExpanded = false
    @State private var isHovered    = false

    var body: some View {
        Button { isExpanded.toggle() } label: {
            Image(systemName: isExpanded
                  ? "arrow.down.right.and.arrow.up.left"
                  : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11))
                .foregroundColor(isHovered ? .secondaryText : .tertiaryText)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isHovered ? Color.hoverBg : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isExpanded ? "Return to project library" : "Expand project workspace")
        .animation(.easeInOut(duration: 0.1), value: isHovered)
    }
}

// MARK: - Plug-ins used

private struct PluginsUsedSection: View {
    let plugins: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.accent)
                Text("PLUGINS USED")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.tertiaryText)
                    .tracking(0.8)
                Text("\(plugins.count)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.tertiaryText)
                Spacer()
            }

            if plugins.isEmpty {
                Text("No third-party plug-ins found in the newest Ableton set.")
                    .font(.system(size: 12))
                    .foregroundColor(.tertiaryText)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(plugins, id: \.self) { plugin in
                        Text(plugin)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.elevatedBg)
                            .clipShape(Capsule())
                            .overlay { Capsule().stroke(Color.subtleBorder, lineWidth: 1) }
                    }
                }
            }
        }
        .padding(14)
        .background(Color.surfaceBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.subtleBorder, lineWidth: 1) }
        .padding(.vertical, 10)
    }
}

private struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(proposal: ProposedViewSize(width: bounds.width, height: proposal.height), subviews: subviews)
        for (index, point) in result.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        let width = proposal.width ?? 600
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: width, height: y + lineHeight), points)
    }
}


