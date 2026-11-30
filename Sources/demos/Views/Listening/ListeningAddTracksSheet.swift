import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ListeningAddTracksSheet: View {
    let playlistID: UUID
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var progressStore: ProjectProgressStore
    @Environment(\.dismiss) private var dismiss

    @State private var searchQuery = ""
    @State private var expandedProjectIDs: Set<Project.ID> = []
    @State private var hoveredTrackID: Track.ID?
    @State private var hoveredArtworkProjectID: Project.ID?
    @State private var isDropTargeted = false

    private var playlist: ListeningPlaylist? {
        listeningStore.playlist(for: playlistID)
    }

    private var existingPaths: Set<String> {
        Set((playlist?.tracks ?? []).map { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path })
    }

    private var projectsWithExports: [Project] {
        let base = store.visibleProjects
            .filter { !$0.sortedTracks.isEmpty }
            .sorted { $0.latestModification > $1.latestModification }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter { project in
            project.name.localizedCaseInsensitiveContains(query)
                || (project.bpmLabel?.localizedCaseInsensitiveContains(query) ?? false)
                || project.sortedTracks.contains { $0.displayName.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Tracks")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.primaryText)
                    if let playlist {
                        Text("to \(playlist.name)")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondaryText)
                    }
                }
                Spacer()
                Button {
                    browseLocalFiles()
                } label: {
                    Label("Choose Audio Files…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)

                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(18)

            // Drop zone banner
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 13))
                    .foregroundColor(isDropTargeted ? .accent : .secondaryText)
                Text("Drop .wav, .mp3, .aiff, .m4a, or .flac files here, or pick exports from your Ableton projects below.")
                    .font(.system(size: 11.5))
                    .foregroundColor(isDropTargeted ? .primaryText : .secondaryText)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? Color.accent.opacity(0.14) : Color.elevatedBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundColor(isDropTargeted ? .accent : Color.subtleBorder)
            )
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            // Search bar for Library Projects
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(.tertiaryText)
                TextField("Search projects or export names…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.subtleBorder, lineWidth: 0.8))
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            Divider().background(Color.divider)

            // Project Exports List
            if projectsWithExports.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(.tertiaryText)
                    Text(store.projects.isEmpty ? "No scanned library projects yet" : "No matching project exports")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondaryText)
                    Text("You can still add any audio file from your Mac using \"Choose Audio Files…\" above.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.tertiaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(projectsWithExports) { project in
                            projectPickerCard(project)
                        }
                    }
                    .padding(16)
                }
            }

            Divider().background(Color.divider)

            HStack(spacing: 12) {
                Text("\(playlist?.tracks.count ?? 0) tracks in playlist")
                    .font(.system(size: 11))
                    .foregroundColor(.tertiaryText)

                if let current = player.currentTrack {
                    Button {
                        player.togglePlayPause()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.accent)
                            Text(current.displayName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondaryText)
                                .lineLimit(1)
                                .frame(maxWidth: 220, alignment: .leading)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(player.isPlaying ? "Pause preview" : "Resume preview")
                }

                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(Color.sidebarBg)
        }
        .frame(width: 640, height: 560)
        .background(Color.appBg)
    }

    @ViewBuilder
    private func projectPickerCard(_ project: Project) -> some View {
        let isExpanded = expandedProjectIDs.contains(project.id) || !searchQuery.isEmpty
        let progress = progressStore.progress(for: project)
        let latestTrack = project.sortedTracks.first

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Click artwork to preview the project's latest export without expanding
                if let latestTrack {
                    let isLatestActive = player.currentTrack?.id == latestTrack.id
                    let isArtworkHovered = hoveredArtworkProjectID == project.id
                    Button {
                        togglePreview(latestTrack)
                    } label: {
                        ZStack {
                            ProjectArtworkImage(project: project)
                                .frame(width: 42, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                            if isLatestActive || isArtworkHovered {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.black.opacity(0.45))
                                    .frame(width: 42, height: 42)
                                Image(systemName: (isLatestActive && player.isPlaying) ? "pause.fill" : "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isLatestActive ? Color.accent : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { isOver in
                        hoveredArtworkProjectID = isOver ? project.id : (hoveredArtworkProjectID == project.id ? nil : hoveredArtworkProjectID)
                    }
                    .help("Preview latest export")
                } else {
                    ProjectArtworkImage(project: project)
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if expandedProjectIDs.contains(project.id) {
                            expandedProjectIDs.remove(project.id)
                        } else {
                            expandedProjectIDs.insert(project.id)
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(project.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(.primaryText)
                                    .lineLimit(1)
                                Text(progress.stage.title)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.secondaryText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.06), in: Capsule())
                            }

                            HStack(spacing: 6) {
                                Text("\(project.sortedTracks.count) export\(project.sortedTracks.count == 1 ? "" : "s")")
                                if let bpm = project.bpmLabel {
                                    Text("· \(bpm) BPM")
                                }
                                if let key = project.key {
                                    Text("· \(key)")
                                }
                            }
                            .font(.system(size: 11))
                            .foregroundColor(.tertiaryText)
                        }
                        Spacer()

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.tertiaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let latestTrack {
                    let alreadyAdded = existingPaths.contains(latestTrack.url.standardizedFileURL.path)
                    Button {
                        addTrack(latestTrack, from: project)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: alreadyAdded ? "checkmark" : "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text(alreadyAdded ? "Added" : "Add Latest")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundColor(alreadyAdded ? .accent : .primaryText)
                        .background(
                            alreadyAdded ? Color.accent.opacity(0.14) : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(alreadyAdded)
                }
            }
            .padding(11)

            if isExpanded {
                Divider().background(Color.divider)
                VStack(spacing: 2) {
                    ForEach(project.sortedTracks) { track in
                        exportPreviewRow(track: track, project: project)
                    }
                }
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.15))
            }
        }
        .background(Color.surfaceBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.subtleBorder, lineWidth: 0.7))
    }

    @ViewBuilder
    private func exportPreviewRow(track: Track, project: Project) -> some View {
        let alreadyAdded = existingPaths.contains(track.url.standardizedFileURL.path)
        let isCurrent = player.currentTrack?.id == track.id
        let isHovered = hoveredTrackID == track.id

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.accent)
                            .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: player.isPlaying)
                    } else if isHovered {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.primaryText)
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 10))
                            .foregroundColor(.tertiaryText)
                    }
                }
                .frame(width: 16, height: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.displayName)
                        .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                        .foregroundColor(isCurrent ? .accent : .primaryText)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(track.fileExtension.uppercased())
                        if let date = track.modificationDate {
                            Text("· \(date.compactCalendarDate)")
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundColor(.tertiaryText)
                }

                Spacer()

                if isCurrent {
                    AddTracksPreviewTimeLabel(timeline: player.timeline)
                }

                Button {
                    addTrack(track, from: project)
                } label: {
                    Label(alreadyAdded ? "Added" : "Add", systemImage: alreadyAdded ? "checkmark" : "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(alreadyAdded ? .accent : .primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            alreadyAdded ? Color.accent.opacity(0.12) : Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                }
                .buttonStyle(.plain)
                .disabled(alreadyAdded)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            if isCurrent {
                AddTracksPreviewProgressBar(timeline: player.timeline) { frac in
                    player.seek(to: frac * player.duration)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isCurrent ? Color.accent.opacity(0.08) : (isHovered ? Color.white.opacity(0.04) : Color.clear))
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredTrackID = hovering ? track.id : (hoveredTrackID == track.id ? nil : hoveredTrackID)
        }
        .onTapGesture {
            togglePreview(track)
        }
    }

    private func togglePreview(_ track: Track) {
        if player.currentTrack?.id == track.id {
            player.togglePlayPause()
        } else {
            store.playTrack(track)
        }
    }

    private func addTrack(_ track: Track, from project: Project) {
        listeningStore.addProjectTrack(track, from: project, to: playlistID)
        if let updated = listeningStore.playlist(for: playlistID) {
            store.syncListeningQueue(with: updated)
        }
    }

    private func browseLocalFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio]
        panel.message = "Select audio files to add to your playlist"
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in
                listeningStore.addAudioFiles(urls, projects: store.projects, to: playlistID)
                if let updated = listeningStore.playlist(for: playlistID) {
                    store.syncListeningQueue(with: updated)
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !validProviders.isEmpty else { return false }
        for provider in validProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    listeningStore.addAudioFiles([url], projects: store.projects, to: playlistID)
                    if let updated = listeningStore.playlist(for: playlistID) {
                        store.syncListeningQueue(with: updated)
                    }
                }
            }
        }
        return true
    }
}

private struct AddTracksPreviewTimeLabel: View {
    @ObservedObject var timeline: PlaybackTimeline

    var body: some View {
        if timeline.duration > 0 {
            Text("\(timeline.currentTime.mmss) / \(timeline.duration.mmss)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondaryText)
        }
    }
}

private struct AddTracksPreviewProgressBar: View {
    @ObservedObject var timeline: PlaybackTimeline
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.09))
                    .frame(height: 2.5)
                Capsule()
                    .fill(Color.accent)
                    .frame(width: geo.size.width * max(0, min(1, timeline.progress)), height: 2.5)
            }
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let frac = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        onSeek(frac)
                    }
            )
        }
        .frame(height: 10)
    }
}
