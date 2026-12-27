import SwiftUI

struct RootView: View {
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var authClient: DropboxAuthClient
    @EnvironmentObject private var syncService: DropboxSyncService
    @EnvironmentObject private var player: AudioPlayerController

    @State private var showingSyncSheet = false
    @State private var showingNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationStack {
                FolderBrowserView(folderID: nil, title: "Listening") {
                    showingSyncSheet = true
                }
            }
            .tint(Color.gvAccent)

            if player.currentTrack != nil {
                MiniPlayerBar {
                    showingNowPlaying = true
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.gvBg.ignoresSafeArea())
        .sheet(isPresented: $showingSyncSheet) {
            SyncSettingsSheet()
        }
        .sheet(isPresented: $showingNowPlaying) {
            NowPlayingSheet()
        }
    }
}

struct FolderBrowserView: View {
    let folderID: UUID?
    let title: String
    var onOpenSync: () -> Void

    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var authClient: DropboxAuthClient
    @EnvironmentObject private var syncService: DropboxSyncService
    @EnvironmentObject private var player: AudioPlayerController

    @State private var searchQuery = ""
    @State private var sortOption: ListeningSortOption = .recentlyUpdated

    private var displayedFolders: [ListeningSyncFolder] {
        libraryStore.folders(in: folderID, search: searchQuery, sort: sortOption)
    }

    private var displayedPlaylists: [ListeningSyncPlaylist] {
        libraryStore.playlists(in: folderID, search: searchQuery, sort: sortOption)
    }

    var body: some View {
        ScrollView {
            if libraryStore.folders.isEmpty && libraryStore.playlists.isEmpty && folderID == nil {
                emptyState
            } else if displayedFolders.isEmpty && displayedPlaylists.isEmpty {
                ContentUnavailableView(
                    searchQuery.isEmpty ? "Empty Folder" : "No Matches",
                    systemImage: searchQuery.isEmpty ? "folder" : "magnifyingglass",
                    description: Text(searchQuery.isEmpty ? "Sync from your Mac to add playlists here." : "Try another search.")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)],
                    spacing: 22
                ) {
                    ForEach(displayedFolders) { folder in
                        NavigationLink(value: folder) {
                            VStack(alignment: .leading, spacing: 8) {
                                FolderArtworkView(folder: folder)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        if folder.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.gvAccent)
                                        }
                                        Text(folder.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                    }
                                    let count = libraryStore.itemCount(in: folder.id)
                                    Text("\(count) \(count == 1 ? "item" : "items")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(displayedPlaylists) { playlist in
                        NavigationLink(value: playlist) {
                            VStack(alignment: .leading, spacing: 8) {
                                CoverArtworkView(playlist: playlist)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        if playlist.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.gvAccent)
                                        }
                                        Text(playlist.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                    }
                                    Text(playlist.subtitle.isEmpty ? "\(playlist.tracks.count) tracks" : playlist.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, player.currentTrack == nil ? 32 : 96)
            }
        }
        .background(Color.gvBg.ignoresSafeArea())
        .navigationTitle(title)
        .searchable(text: $searchQuery, prompt: "Search playlists")
        .navigationDestination(for: ListeningSyncFolder.self) { folder in
            FolderBrowserView(folderID: folder.id, title: folder.name, onOpenSync: onOpenSync)
        }
        .navigationDestination(for: ListeningSyncPlaylist.self) { playlist in
            PlaylistDetailView(playlistID: playlist.id)
        }
        .safeAreaInset(edge: .top) {
            if syncService.isSyncing {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(syncService.statusMessage.isEmpty ? "Syncing from Dropbox…" : syncService.statusMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        Text("\(syncService.progressPercent)%")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.gvAccent)
                    }
                    ProgressView(value: syncService.progress)
                        .tint(Color.gvAccent)
                    if let bytes = syncService.formattedProgressBytes {
                        Text(bytes)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.gvBorder, lineWidth: 0.7))
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    Menu {
                        ForEach(ListeningSortOption.allCases) { option in
                            Button {
                                sortOption = option
                            } label: {
                                Label(option.rawValue, systemImage: sortOption == option ? "checkmark" : "")
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }

                    Button {
                        onOpenSync()
                    } label: {
                        if syncService.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: authClient.isConnected ? "icloud.and.arrow.down" : "arrow.triangle.2.circlepath.circle")
                        }
                    }
                }
            }
        }
        .refreshable {
            guard authClient.isConnected else {
                onOpenSync()
                return
            }
            await syncService.sync {
                libraryStore.reload()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.circle")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(Color.gvAccent.opacity(0.9))

            Text("Your Listening Library")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)

            Text(authClient.isConnected
                 ? "Signed in to Dropbox. Pull down or tap Sync to download your Listening playlists."
                 : "Sign in with Dropbox to sync only your Listening playlists for offline playback.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            Button {
                if authClient.isConnected {
                    Task {
                        await syncService.sync {
                            libraryStore.reload()
                        }
                    }
                } else {
                    onOpenSync()
                }
            } label: {
                Label(
                    authClient.isConnected
                        ? (syncService.isSyncing ? "Syncing…" : "Sync Now")
                        : "Sign in with Dropbox",
                    systemImage: authClient.isConnected ? "arrow.triangle.2.circlepath" : "icloud.and.arrow.down"
                )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Color.gvAccent, in: Capsule())
            }
            .disabled(syncService.isSyncing)
            .padding(.top, 4)

            if let err = syncService.lastError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
    }
}

struct PlaylistDetailView: View {
    let playlistID: UUID

    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var player: AudioPlayerController

    @State private var favoritesOnly = false
    @State private var inspectedTrack: ListeningSyncTrack?

    private var playlist: ListeningSyncPlaylist? {
        libraryStore.playlist(for: playlistID)
    }

    var body: some View {
        if let playlist {
            let visibleTracks = favoritesOnly
                ? playlist.tracks.filter(\.isFavorite)
                : playlist.tracks

            List {
                Section {
                    VStack(spacing: 14) {
                        CoverArtworkView(playlist: playlist, cornerRadius: 18)
                            .frame(width: 210, height: 210)
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)

                        VStack(spacing: 4) {
                            Text(playlist.name)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)

                            if !playlist.subtitle.isEmpty {
                                Text(playlist.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            HStack(spacing: 6) {
                                Text("\(playlist.tracks.count) \(playlist.tracks.count == 1 ? "track" : "tracks")")
                                if playlist.totalDuration > 0 {
                                    Text("·")
                                    Text(playlist.totalDuration.mmss)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 12) {
                            Button {
                                guard let first = visibleTracks.first else { return }
                                player.isShuffleEnabled = false
                                player.play(track: first, in: playlist, queue: visibleTracks)
                            } label: {
                                Label("Play", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.gvAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(visibleTracks.isEmpty)

                            Button {
                                guard let first = visibleTracks.randomElement() else { return }
                                player.isShuffleEnabled = true
                                player.play(track: first, in: playlist, queue: visibleTracks)
                            } label: {
                                Label("Shuffle", systemImage: "shuffle")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.gvElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(visibleTracks.isEmpty)
                        }
                        .padding(.top, 2)

                        if playlist.favoriteCount > 0 {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    favoritesOnly.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: favoritesOnly ? "star.fill" : "star")
                                        .font(.caption.weight(.semibold))
                                    Text(favoritesOnly ? "Showing Favorites (\(playlist.favoriteCount))" : "Favorites Only (\(playlist.favoriteCount))")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(favoritesOnly ? .black : Color.gvAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(favoritesOnly ? Color.gvAccent : Color.gvSurface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(Array(visibleTracks.enumerated()), id: \.element.id) { index, track in
                        let isCurrent = player.currentTrack?.id == track.id
                        let isDownloaded = libraryStore.isAudioDownloaded(for: track)

                        Button {
                            player.play(track: track, in: playlist, queue: visibleTracks)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    if isCurrent {
                                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color.gvAccent)
                                    } else {
                                        Text("\(index + 1)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 24)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        Text(track.title)
                                            .font(.body.weight(isCurrent ? .semibold : .regular))
                                            .foregroundStyle(isCurrent ? Color.gvAccent : (isDownloaded ? .white : .secondary))
                                            .lineLimit(1)
                                        if track.isFavorite {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.gvAccent)
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        if let bpm = track.bpmLabel {
                                            Text("\(bpm) BPM")
                                        }
                                        if let key = track.key, !key.isEmpty {
                                            Text(key)
                                        }
                                        if let markerCount = track.markers?.count, markerCount > 0 {
                                            Label("\(markerCount)", systemImage: "flag.fill")
                                                .foregroundStyle(Color.gvAccent.opacity(0.85))
                                        }
                                        if !isDownloaded {
                                            Text("Not downloaded")
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if let dur = track.formattedDuration {
                                    Text(dur)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                if !track.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || track.bpm != nil || track.key != nil {
                                    Button {
                                        inspectedTrack = track
                                    } label: {
                                        Image(systemName: "info.circle")
                                            .font(.body)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.gvBg)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.gvBg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: player.currentTrack == nil ? 12 : 84)
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $inspectedTrack) { track in
                TrackNotesSheet(track: track, playlistName: playlist.name)
            }
        } else {
            ContentUnavailableView("Playlist Unavailable", systemImage: "music.note.list")
        }
    }
}

struct TrackNotesSheet: View {
    let track: ListeningSyncTrack
    let playlistName: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        Text(playlistName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        if let bpm = track.bpmLabel {
                            metaPill("\(bpm) BPM", systemImage: "metronome")
                        }
                        if let key = track.key, !key.isEmpty {
                            metaPill(key, systemImage: "music.note")
                        }
                        if let dur = track.formattedDuration {
                            metaPill(dur, systemImage: "clock")
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        let trimmed = track.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        Text(trimmed.isEmpty ? "No notes yet." : trimmed)
                            .font(.body)
                            .foregroundStyle(trimmed.isEmpty ? Color.secondary : Color.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.gvSurface, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(20)
            }
            .background(Color.gvBg.ignoresSafeArea())
            .navigationTitle("Track Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func metaPill(_ label: String, systemImage: String) -> some View {
        Label(label, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.gvElevated, in: Capsule())
    }
}
