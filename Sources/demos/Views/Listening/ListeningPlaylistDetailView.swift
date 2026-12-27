import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ListeningPlaylistDetailView: View {
    let playlistID: UUID
    let onEditPlaylist: (ListeningPlaylist) -> Void
    let onAddTracks: (ListeningPlaylist) -> Void
    let onInspectTrack: (ListeningPlaylist, ListeningTrack) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var progressStore: ProjectProgressStore

    @State private var searchQuery = ""
    @State private var prioritizeFavorites = false
    @State private var hoveredTrackID: UUID?
    @State private var draggingTrackID: UUID?
    @State private var dropTargetTrackID: UUID?
    @State private var isCoverHovered = false
    @State private var isDropTargeted = false

    private var playlist: ListeningPlaylist? {
        listeningStore.playlist(for: playlistID)
    }

    private func displayedTracks(in playlist: ListeningPlaylist) -> [ListeningTrack] {
        let baseTracks = playlist.orderedTracks(prioritizingFavorites: prioritizeFavorites)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return baseTracks }
        return baseTracks.filter { track in
            if track.title.localizedCaseInsensitiveContains(q) { return true }
            if let project = listeningStore.linkedProject(for: track, in: store.projects) {
                return project.name.localizedCaseInsensitiveContains(q)
            }
            return false
        }
    }

    private func isPlaylistCurrentlyPlaying(_ playlist: ListeningPlaylist) -> Bool {
        guard player.isPlaying,
              store.activeListeningPlaylistID == playlist.id,
              let current = player.currentTrack else { return false }
        return playlist.tracks.contains { $0.url == current.id }
    }

    var body: some View {
        if let playlist {
            let folderName = playlist.folderID.flatMap { listeningStore.folder(for: $0)?.name }
            let totalDuration = playlist.totalDuration
            let durationString = totalDuration > 0 ? formattedPlaylistDuration(totalDuration) : nil
            let filtered = displayedTracks(in: playlist)

            ScrollView {
                HStack(alignment: .top, spacing: 30) {
                    // Left column: Cover art + subtle metadata
                    VStack(alignment: .leading, spacing: 14) {
                        ZStack(alignment: .bottomTrailing) {
                            ListeningPlaylistArtwork(playlist: playlist, cornerRadius: 18)
                                .frame(width: 248, height: 248)
                                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)

                            if isCoverHovered {
                                Button {
                                    onEditPlaylist(playlist)
                                } label: {
                                    Label("Edit Cover", systemImage: "photo")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.7))
                                }
                                .buttonStyle(.plain)
                                .padding(12)
                            }
                        }
                        .onHover { isCoverHovered = $0 }
                        .onTapGesture { onEditPlaylist(playlist) }

                        if !playlist.subtitle.isEmpty {
                            Text(playlist.subtitle)
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondaryText)
                                .lineLimit(3)
                                .frame(width: 248, alignment: .leading)
                        }

                        HStack(spacing: 8) {
                            Button {
                                onEditPlaylist(playlist)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                listeningStore.togglePinPlaylist(playlist.id)
                            } label: {
                                Label(playlist.isPinned ? "Pinned" : "Pin", systemImage: playlist.isPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(width: 248)

                    // Right column: Header, + Add tracks bar, and numbered tracklist
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(playlist.name)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundColor(.primaryText)
                                    .lineLimit(2)

                                let summaryParts: [String] = [
                                    folderName,
                                    "\(playlist.tracks.count) track\(playlist.tracks.count == 1 ? "" : "s")",
                                    durationString
                                ].compactMap { $0 }

                                Text(summaryParts.joined(separator: " · "))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondaryText)

                                if let watchedProject = listeningStore.defaultProject(for: playlist, in: store.projects) {
                                    Button {
                                        onEditPlaylist(playlist)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "dot.radiowaves.left.and.right")
                                                .font(.system(size: 9.5, weight: .semibold))
                                            Text("Auto-watching · \(watchedProject.name)")
                                                .font(.system(size: 10.5, weight: .semibold))
                                        }
                                        .foregroundColor(.accent)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.accent.opacity(0.12), in: Capsule())
                                        .overlay(Capsule().stroke(Color.accent.opacity(0.28), lineWidth: 0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .help("New exports in this project folder are automatically added here and synced")
                                    .padding(.top, 2)
                                }
                            }

                            Spacer()

                            let favoriteCount = playlist.favoriteCount
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    prioritizeFavorites.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: prioritizeFavorites ? "star.fill" : "star")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text("Favorites")
                                        .font(.system(size: 12, weight: .semibold))
                                    if favoriteCount > 0 {
                                        Text("\(favoriteCount)")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                Capsule()
                                                    .fill(prioritizeFavorites ? Color.accent.opacity(0.24) : Color.white.opacity(0.08))
                                            )
                                    }
                                }
                                .foregroundColor(prioritizeFavorites ? .accent : .secondaryText)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(
                                    Capsule()
                                        .fill(prioritizeFavorites ? Color.accent.opacity(0.14) : Color.elevatedBg)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(prioritizeFavorites ? Color.accent.opacity(0.55) : Color.subtleBorder, lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(playlist.tracks.isEmpty)
                            .opacity(playlist.tracks.isEmpty ? 0.35 : 1)
                            .help(prioritizeFavorites ? "Showing favorites first — click to restore playlist order" : "Put favorite tracks on top and grey out the rest")

                            Button {
                                store.playListeningPlaylist(playlist, prioritizingFavorites: prioritizeFavorites)
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.playBtnBg)
                                        .frame(width: 44, height: 44)
                                    Image(systemName: isPlaylistCurrentlyPlaying(playlist) ? "pause.fill" : "play.fill")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(.playBtnFg)
                                        .offset(x: isPlaylistCurrentlyPlaying(playlist) ? 0 : 1.5)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(playlist.tracks.isEmpty)
                            .opacity(playlist.tracks.isEmpty ? 0.35 : 1)
                            .help(isPlaylistCurrentlyPlaying(playlist) ? "Pause playlist" : "Play playlist")
                        }

                        // Full-width "+ Add tracks" button (Screenshot 3 style)
                        Button {
                            onAddTracks(playlist)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                Text("Add tracks")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(.primaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isDropTargeted ? Color.accent.opacity(0.18) : Color.adaptive(dark: "1D1F25", light: "EAECEF"))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isDropTargeted ? Color.accent : Color.white.opacity(0.08), lineWidth: 0.9)
                            )
                        }
                        .buttonStyle(.plain)

                        if playlist.tracks.count > 5 {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11))
                                    .foregroundColor(.tertiaryText)
                                TextField("Filter tracks in playlist…", text: $searchQuery)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                if !searchQuery.isEmpty {
                                    Button { searchQuery = "" } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(.tertiaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                        }

                        if playlist.tracks.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "waveform.path.badge.plus")
                                    .font(.system(size: 26, weight: .light))
                                    .foregroundColor(.tertiaryText)
                                Text("No tracks in this playlist yet")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(.secondaryText)
                                Text("Click \"Add tracks\" above to pick exports from your Ableton projects or drop audio files from Finder.")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.tertiaryText)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 360)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                                    .foregroundColor(isDropTargeted ? .accent : Color.subtleBorder)
                            )
                        } else {
                            LazyVStack(spacing: 3) {
                                let hasFavorites = filtered.contains(where: \.isFavorite)
                                let firstOtherID = filtered.first(where: { !$0.isFavorite })?.id

                                ForEach(Array(filtered.enumerated()), id: \.element.id) { displayIndex, track in
                                    if prioritizeFavorites && hasFavorites && track.id == firstOtherID {
                                        HStack(spacing: 8) {
                                            Rectangle()
                                                .fill(Color.divider.opacity(0.6))
                                                .frame(height: 1)
                                            Text("Other tracks")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(.tertiaryText)
                                            Rectangle()
                                                .fill(Color.divider.opacity(0.6))
                                                .frame(height: 1)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                    }

                                    let originalIndex = playlist.tracks.firstIndex(where: { $0.id == track.id }) ?? displayIndex
                                    draggableTrackRow(
                                        playlist: playlist,
                                        track: track,
                                        number: originalIndex + 1,
                                        originalIndex: originalIndex,
                                        displayedTracks: filtered
                                    )
                                }
                            }
                            .animation(.easeInOut(duration: 0.2), value: prioritizeFavorites)
                            .onChange(of: prioritizeFavorites) { _, _ in
                                draggingTrackID = nil
                                dropTargetTrackID = nil
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers, to: playlist.id)
            }
        }
    }

    @ViewBuilder
    private func draggableTrackRow(
        playlist: ListeningPlaylist,
        track: ListeningTrack,
        number: Int,
        originalIndex: Int,
        displayedTracks: [ListeningTrack]
    ) -> some View {
        let canReorder = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!prioritizeFavorites || track.isFavorite)
        let row = trackRow(
            playlist: playlist,
            track: track,
            number: number,
            originalIndex: originalIndex,
            displayedTracks: displayedTracks
        )

        if canReorder {
            row
                .onDrag {
                    draggingTrackID = track.id
                    return NSItemProvider(object: "listening-track:\(track.id.uuidString)" as NSString)
                }
                .onDrop(
                    of: [.text],
                    delegate: ListeningTrackDropDelegate(
                        targetTrack: track,
                        prioritizeFavorites: prioritizeFavorites,
                        draggingTrackID: $draggingTrackID,
                        dropTargetTrackID: $dropTargetTrackID,
                        canAcceptDrop: { sourceID in
                            playlist.tracks.contains { $0.id == sourceID && (!prioritizeFavorites || $0.isFavorite) }
                        },
                        onReorder: { sourceID, targetID in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if prioritizeFavorites {
                                    listeningStore.moveFavoriteTrack(in: playlist.id, sourceTrackID: sourceID, targetTrackID: targetID)
                                } else {
                                    listeningStore.moveTrack(in: playlist.id, sourceTrackID: sourceID, targetTrackID: targetID)
                                }
                            }
                            if let updated = listeningStore.playlist(for: playlist.id) {
                                store.syncListeningQueue(with: updated, prioritizingFavorites: prioritizeFavorites)
                            }
                        }
                    )
                )
        } else {
            row
        }
    }

    @ViewBuilder
    private func trackRow(
        playlist: ListeningPlaylist,
        track: ListeningTrack,
        number: Int,
        originalIndex: Int,
        displayedTracks: [ListeningTrack]
    ) -> some View {
        let isCurrent = player.currentTrack?.id == track.url
        let isHovered = hoveredTrackID == track.id
        let isDimmed = prioritizeFavorites && !track.isFavorite
        let linkedProject = listeningStore.linkedProject(for: track, in: store.projects)
        let effectiveDuration = isCurrent && player.duration > 0 ? player.duration : track.cachedDuration
        let dropEdge: VerticalEdge? = {
            guard let draggingTrackID,
                  dropTargetTrackID == track.id,
                  draggingTrackID != track.id,
                  let dragIdx = displayedTracks.firstIndex(where: { $0.id == draggingTrackID }),
                  let targetIdx = displayedTracks.firstIndex(where: { $0.id == track.id }) else {
                return nil
            }
            return dragIdx < targetIdx ? .bottom : .top
        }()

        HStack(spacing: 14) {
            if prioritizeFavorites && track.isFavorite {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isHovered ? .secondaryText : .tertiaryText.opacity(0.75))
                    .frame(width: 14)
                    .help("Drag to reorder favorites")
            }

            // Track index / play indicator
            Button {
                toggleTrackPlayback(track: track, in: playlist)
            } label: {
                ZStack {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.accent)
                            .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: player.isPlaying)
                    } else if isHovered {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.primaryText)
                    } else {
                        Text("\(number)")
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.tertiaryText)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!track.fileExists)

            // Title + date / linked project chip
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(track.title)
                        .font(.system(size: 14, weight: isCurrent ? .semibold : .medium))
                        .foregroundColor(isCurrent ? .accent : (track.fileExists ? .primaryText : .tertiaryText))
                        .lineLimit(1)

                    if !track.fileExists {
                        Text("Missing")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Label(
                        (track.fileModificationDate ?? track.addedAt).compactCalendarDate,
                        systemImage: "arrow.down.circle.fill"
                    )
                    .font(.system(size: 11))
                    .foregroundColor(.tertiaryText)

                    if let linkedProject {
                        Button {
                            onInspectTrack(playlist, track)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 9, weight: .bold))
                                Text(linkedProject.name)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                                if let bpm = linkedProject.bpmLabel {
                                    Text("· \(bpm) BPM")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondaryText)
                                }
                            }
                            .foregroundColor(.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Connected to \(linkedProject.name) — click for project & track details")
                    } else if !track.notes.isEmpty {
                        Image(systemName: "note.text")
                            .font(.system(size: 10))
                            .foregroundColor(.tertiaryText)
                    }
                }
            }

            Spacer(minLength: 10)

            if let effectiveDuration, effectiveDuration > 0 {
                Text(effectiveDuration.mmss)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.tertiaryText)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    listeningStore.toggleFavoriteTrack(track.id, in: playlist.id)
                }
            } label: {
                Image(systemName: track.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 13))
                    .foregroundColor(track.isFavorite ? .accent : (isHovered ? .secondaryText : .tertiaryText))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(track.isFavorite ? "Remove from Favorites" : "Add to Favorites")

            // Explicit info button so inspecting an export's connected project is 1-click obvious
            Button {
                onInspectTrack(playlist, track)
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundColor(isHovered || linkedProject != nil ? .secondaryText : .tertiaryText)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(linkedProject != nil ? "Track & Connected Project Info" : "Track Details")

            Menu {
                rowMenuContent(playlist: playlist, track: track, originalIndex: originalIndex, linkedProject: linkedProject)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isHovered ? .primaryText : .secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .opacity(isDimmed ? (isHovered ? 0.68 : 0.38) : 1.0)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? Color.accent.opacity(0.08) : (isHovered ? Color.hoverBg.opacity(0.85) : Color.clear))
        )
        .overlay(alignment: .top) {
            if dropEdge == .top {
                Capsule()
                    .fill(Color.accent)
                    .frame(height: 2)
                    .padding(.horizontal, 10)
            }
        }
        .overlay(alignment: .bottom) {
            if dropEdge == .bottom {
                Capsule()
                    .fill(Color.accent)
                    .frame(height: 2)
                    .padding(.horizontal, 10)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered in
            hoveredTrackID = isHovered ? track.id : (hoveredTrackID == track.id ? nil : hoveredTrackID)
        }
        .onTapGesture {
            toggleTrackPlayback(track: track, in: playlist)
        }
        .contextMenu {
            rowMenuContent(playlist: playlist, track: track, originalIndex: originalIndex, linkedProject: linkedProject)
        }
    }

    @ViewBuilder
    private func rowMenuContent(
        playlist: ListeningPlaylist,
        track: ListeningTrack,
        originalIndex: Int,
        linkedProject: Project?
    ) -> some View {
        let isCurrent = player.currentTrack?.id == track.url
        Button(isCurrent && player.isPlaying ? "Pause" : "Play") {
            toggleTrackPlayback(track: track, in: playlist)
        }
        .disabled(!track.fileExists)

        Button(track.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            withAnimation(.easeInOut(duration: 0.2)) {
                listeningStore.toggleFavoriteTrack(track.id, in: playlist.id)
            }
        }

        Button("Track & Project Details…") {
            onInspectTrack(playlist, track)
        }

        if let linkedProject {
            Divider()
            Button("Open Project in HQ") {
                store.openProjectTab(linkedProject)
            }
            Button("Open in Ableton Live") {
                store.openInAbleton(linkedProject)
            }
        }

        Divider()

        Button("Show in Finder") {
            FinderPresenter.reveal(track.url)
        }

        if prioritizeFavorites {
            if track.isFavorite {
                let favoriteTracks = playlist.tracks.filter(\.isFavorite)
                if let favIndex = favoriteTracks.firstIndex(where: { $0.id == track.id }) {
                    if favIndex > 0 {
                        Button("Move Up") {
                            let previousFavorite = favoriteTracks[favIndex - 1]
                            withAnimation(.easeInOut(duration: 0.2)) {
                                listeningStore.moveFavoriteTrack(in: playlist.id, sourceTrackID: track.id, targetTrackID: previousFavorite.id)
                            }
                            if let updated = listeningStore.playlist(for: playlist.id) {
                                store.syncListeningQueue(with: updated, prioritizingFavorites: true)
                            }
                        }
                    }
                    if favIndex + 1 < favoriteTracks.count {
                        Button("Move Down") {
                            let nextFavorite = favoriteTracks[favIndex + 1]
                            withAnimation(.easeInOut(duration: 0.2)) {
                                listeningStore.moveFavoriteTrack(in: playlist.id, sourceTrackID: track.id, targetTrackID: nextFavorite.id)
                            }
                            if let updated = listeningStore.playlist(for: playlist.id) {
                                store.syncListeningQueue(with: updated, prioritizingFavorites: true)
                            }
                        }
                    }
                }
            }
        } else {
            if originalIndex > 0 {
                Button("Move Up") {
                    listeningStore.moveTrack(in: playlist.id, from: originalIndex, to: originalIndex - 1)
                    if let updated = listeningStore.playlist(for: playlist.id) {
                        store.syncListeningQueue(with: updated)
                    }
                }
            }
            if originalIndex + 1 < playlist.tracks.count {
                Button("Move Down") {
                    listeningStore.moveTrack(in: playlist.id, from: originalIndex, to: originalIndex + 2)
                    if let updated = listeningStore.playlist(for: playlist.id) {
                        store.syncListeningQueue(with: updated)
                    }
                }
            }
        }

        Divider()

        Button("Remove from Playlist", role: .destructive) {
            listeningStore.removeTrack(track.id, from: playlist.id)
            if let updated = listeningStore.playlist(for: playlist.id) {
                store.syncListeningQueue(with: updated, prioritizingFavorites: prioritizeFavorites)
            }
        }
    }

    private func toggleTrackPlayback(track: ListeningTrack, in playlist: ListeningPlaylist) {
        guard track.fileExists else {
            onInspectTrack(playlist, track)
            return
        }
        if player.currentTrack?.id == track.url {
            player.togglePlayPause()
        } else {
            store.playListeningTrack(track.asTrack(), in: playlist, prioritizingFavorites: prioritizeFavorites)
        }
    }

    private func formattedPlaylistDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        if mins > 0 {
            return "\(mins)m \(secs)s"
        }
        return "\(secs)s"
    }

    private func handleDrop(providers: [NSItemProvider], to playlistID: UUID) -> Bool {
        let valid = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !valid.isEmpty else { return false }
        for provider in valid {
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

private struct ListeningTrackDropDelegate: DropDelegate {
    let targetTrack: ListeningTrack
    let prioritizeFavorites: Bool
    @Binding var draggingTrackID: UUID?
    @Binding var dropTargetTrackID: UUID?
    let canAcceptDrop: (UUID) -> Bool
    let onReorder: (UUID, UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let draggingTrackID, canAcceptDrop(draggingTrackID) else { return false }
        if prioritizeFavorites && !targetTrack.isFavorite { return false }
        return true
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info), draggingTrackID != targetTrack.id else { return }
        dropTargetTrackID = targetTrack.id
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard validateDrop(info: info) else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetTrackID == targetTrack.id {
            dropTargetTrackID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingTrackID = nil
            dropTargetTrackID = nil
        }
        guard let sourceID = draggingTrackID, validateDrop(info: info), sourceID != targetTrack.id else {
            return false
        }
        onReorder(sourceID, targetTrack.id)
        return true
    }
}
