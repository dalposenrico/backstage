import SwiftUI
import UniformTypeIdentifiers

private struct ListeningTrackInspectTarget: Identifiable {
    let playlistID: UUID
    let trackID: UUID
    var id: String { "\(playlistID.uuidString)-\(trackID.uuidString)" }
}

private struct ListeningAddTracksTarget: Identifiable {
    let id: UUID
}

struct ListeningView: View, Equatable {
    var isActive: Bool = true

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var listeningSync: ListeningSyncStore
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @EnvironmentObject private var comparisonMarkers: ComparisonMarkerStore

    @State private var currentFolderID: UUID? = nil
    @State private var selectedPlaylistID: UUID? = nil
    @State private var searchQuery = ""
    @State private var sortOrder: ListeningSortOrder = .recentlyUpdated
    @State private var showingSyncPopover = false

    @State private var hoveredFolderID: UUID?
    @State private var hoveredPlaylistID: UUID?
    @State private var dropTargetFolderID: UUID?

    @State private var playlistEditorMode: ListeningPlaylistEditorSheet.Mode?
    @State private var addTracksTarget: ListeningAddTracksTarget?
    @State private var inspectTarget: ListeningTrackInspectTarget?

    @State private var showingNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var renamingFolder: ListeningFolder?
    @State private var renameFolderDraft = ""
    @State private var folderPendingDelete: ListeningFolder?
    @State private var playlistPendingDelete: ListeningPlaylist?

    static func == (lhs: ListeningView, rhs: ListeningView) -> Bool {
        lhs.isActive == rhs.isActive && !lhs.isActive
    }

    var body: some View {
        Group {
            if isActive {
                content
                    .onAppear {
                        applyPendingNavigationRequest()
                        syncViewedLocation()
                    }
                    .onChange(of: store.listeningNavigationRequest) { _, _ in
                        applyPendingNavigationRequest()
                    }
                    .onChange(of: selectedPlaylistID) { _, _ in
                        syncViewedLocation()
                    }
                    .onChange(of: currentFolderID) { _, _ in
                        syncViewedLocation()
                    }
            } else {
                Color.clear
            }
        }
    }

    private func applyPendingNavigationRequest() {
        guard let req = store.listeningNavigationRequest else { return }
        searchQuery = ""
        if let playlistID = req.playlistID, let playlist = listeningStore.playlist(for: playlistID) {
            currentFolderID = playlist.folderID
            selectedPlaylistID = playlist.id
        } else {
            selectedPlaylistID = nil
            currentFolderID = req.folderID
        }
        store.listeningNavigationRequest = nil
    }

    private var currentFolder: ListeningFolder? {
        currentFolderID.flatMap { listeningStore.folder(for: $0) }
    }

    private var selectedPlaylist: ListeningPlaylist? {
        selectedPlaylistID.flatMap { listeningStore.playlist(for: $0) }
    }

    private var displayedFolders: [ListeningFolder] {
        listeningStore.folders(in: currentFolderID, search: searchQuery, sortOrder: sortOrder)
    }

    private var displayedPlaylists: [ListeningPlaylist] {
        listeningStore.playlists(in: currentFolderID, search: searchQuery, sortOrder: sortOrder)
    }

    private var isCompletelyEmptyLibrary: Bool {
        listeningStore.folders.isEmpty && listeningStore.playlists.isEmpty
    }

    private var content: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topNavigationBar
                Divider().background(Color.divider)

                if let playlist = selectedPlaylist {
                    ListeningPlaylistDetailView(
                        playlistID: playlist.id,
                        onEditPlaylist: { playlistEditorMode = .edit($0) },
                        onAddTracks: { addTracksTarget = ListeningAddTracksTarget(id: $0.id) },
                        onInspectTrack: { pl, tr in
                            inspectTarget = ListeningTrackInspectTarget(playlistID: pl.id, trackID: tr.id)
                        }
                    )
                } else if isCompletelyEmptyLibrary && currentFolderID == nil {
                    emptyLibraryState
                } else if displayedFolders.isEmpty && displayedPlaylists.isEmpty {
                    emptyFolderOrSearchState
                } else {
                    gridContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBg)

            // Floating "+ Add" pill in grid mode (matching Screenshot 2)
            if selectedPlaylist == nil && !isCompletelyEmptyLibrary {
                floatingAddPill
                    .padding(.bottom, 22)
            }
        }
        .sheet(item: $playlistEditorMode) { mode in
            ListeningPlaylistEditorSheet(mode: mode) { created in
                selectedPlaylistID = created.id
            }
        }
        .sheet(item: $addTracksTarget) { target in
            ListeningAddTracksSheet(playlistID: target.id)
        }
        .sheet(item: $inspectTarget) { target in
            ListeningTrackDetailsSheet(playlistID: target.playlistID, trackID: target.trackID)
        }
        .alert("New Folder", isPresented: $showingNewFolderSheet) {
            TextField("Folder name", text: $newFolderName)
            Button("Cancel", role: .cancel) { newFolderName = "" }
            Button("Create") {
                listeningStore.createFolder(name: newFolderName, parentFolderID: currentFolderID)
                newFolderName = ""
            }
            .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Organize playlists together into a folder.")
        }
        .alert(
            "Rename Folder",
            isPresented: Binding(
                get: { renamingFolder != nil },
                set: { if !$0 { renamingFolder = nil } }
            )
        ) {
            TextField("Folder name", text: $renameFolderDraft)
            Button("Cancel", role: .cancel) { renamingFolder = nil }
            Button("Save") {
                if let folder = renamingFolder {
                    listeningStore.renameFolder(folder.id, to: renameFolderDraft)
                }
                renamingFolder = nil
            }
        }
        .confirmationDialog(
            "Delete Folder?",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            presenting: folderPendingDelete
        ) { folder in
            Button("Delete Folder & Move Contents Up") {
                if currentFolderID == folder.id { currentFolderID = folder.parentFolderID }
                listeningStore.deleteFolder(folder.id, deleteContents: false)
                folderPendingDelete = nil
            }
            Button("Delete Folder & All Playlists Inside", role: .destructive) {
                if currentFolderID == folder.id { currentFolderID = folder.parentFolderID }
                listeningStore.deleteFolder(folder.id, deleteContents: true)
                folderPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { folderPendingDelete = nil }
        } message: { folder in
            Text("Your original audio files and Ableton projects on disk are never deleted.")
        }
        .confirmationDialog(
            "Delete Playlist?",
            isPresented: Binding(
                get: { playlistPendingDelete != nil },
                set: { if !$0 { playlistPendingDelete = nil } }
            ),
            presenting: playlistPendingDelete
        ) { playlist in
            Button("Delete Playlist", role: .destructive) {
                if selectedPlaylistID == playlist.id { selectedPlaylistID = nil }
                listeningStore.deletePlaylist(playlist.id)
                playlistPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { playlistPendingDelete = nil }
        } message: { playlist in
            Text("Removes \"\(playlist.name)\" from Listening. Original exports and files on disk stay untouched.")
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        HStack(spacing: 12) {
            if selectedPlaylist != nil || currentFolderID != nil {
                Button {
                    navigateBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.primaryText)
                        .frame(width: 28, height: 28)
                        .background(Color.elevatedBg, in: Circle())
                        .overlay(Circle().stroke(Color.subtleBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Back")
            }

            // Breadcrumbs
            HStack(spacing: 6) {
                Button {
                    selectedPlaylistID = nil
                    currentFolderID = nil
                } label: {
                    Text("Listening")
                        .font(.system(size: 16, weight: (currentFolderID == nil && selectedPlaylist == nil) ? .bold : .medium))
                        .foregroundColor((currentFolderID == nil && selectedPlaylist == nil) ? .primaryText : .secondaryText)
                }
                .buttonStyle(.plain)

                ForEach(listeningStore.breadcrumbFolders(for: currentFolderID)) { crumb in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.tertiaryText)
                    Button {
                        selectedPlaylistID = nil
                        currentFolderID = crumb.id
                    } label: {
                        Text(crumb.name)
                            .font(.system(size: 15, weight: (selectedPlaylist == nil && crumb.id == currentFolderID) ? .bold : .medium))
                            .foregroundColor((selectedPlaylist == nil && crumb.id == currentFolderID) ? .primaryText : .secondaryText)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }

                if let playlist = selectedPlaylist {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.tertiaryText)
                    Text(playlist.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.primaryText)
                        .lineLimit(1)
                }
            }

            Spacer()

            if selectedPlaylist == nil {
                // Search
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundColor(.tertiaryText)
                    TextField("Search playlists & folders…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .frame(width: 190)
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
                .padding(.vertical, 6)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.7))

                // Sort
                Menu {
                    ForEach(ListeningSortOrder.allCases) { option in
                        Button {
                            sortOrder = option
                        } label: {
                            Label(option.rawValue, systemImage: sortOrder == option ? "checkmark" : "")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10.5))
                        Text(sortOrder.rawValue)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.7))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // iPhone Dropbox Sync
                Button {
                    showingSyncPopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        if let pct = listeningSync.activeToolbarPercent {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.55)
                            Text("iPhone \(pct)%")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        } else {
                            Image(systemName: "iphone.gen3")
                                .font(.system(size: 11))
                            Text("iPhone")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundColor(.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("Sync Listening library to Dropbox for iPhone")
                .popover(isPresented: $showingSyncPopover, arrowEdge: .bottom) {
                    ListeningSyncPopover()
                        .environmentObject(store)
                        .environmentObject(listeningStore)
                        .environmentObject(metadataStore)
                        .environmentObject(comparisonMarkers)
                        .environmentObject(listeningSync)
                }

                // Quick actions
                Button {
                    newFolderName = ""
                    showingNewFolderSheet = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                Button {
                    playlistEditorMode = .create(folderID: currentFolderID)
                } label: {
                    Label("New Playlist", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.playBtnFg)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.playBtnBg, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .background(Color.appBg)
    }

    // MARK: - Grid Content

    private var gridContent: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 185, maximum: 225), spacing: 24)],
                alignment: .leading,
                spacing: 28
            ) {
                ForEach(displayedFolders) { folder in
                    folderCard(folder)
                }
                ForEach(displayedPlaylists) { playlist in
                    playlistCard(playlist)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 84)
        }
    }

    @ViewBuilder
    private func folderCard(_ folder: ListeningFolder) -> some View {
        let isHovered = hoveredFolderID == folder.id
        let isDropTarget = dropTargetFolderID == folder.id
        let count = listeningStore.itemCount(in: folder.id)

        VStack(alignment: .leading, spacing: 9) {
            Button {
                selectedPlaylistID = nil
                currentFolderID = folder.id
            } label: {
                ListeningFolderArtwork(folder: folder)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                isDropTarget ? Color.accent : (isHovered ? Color.white.opacity(0.22) : Color.clear),
                                lineWidth: isDropTarget ? 2 : 1
                            )
                    )
                    .scaleEffect(isHovered ? 1.012 : 1.0)
                    .animation(.easeOut(duration: 0.14), value: isHovered)
            }
            .buttonStyle(.plain)
            .onDrop(of: [.text], isTargeted: Binding(
                get: { dropTargetFolderID == folder.id },
                set: { dropTargetFolderID = $0 ? folder.id : (dropTargetFolderID == folder.id ? nil : dropTargetFolderID) }
            )) { providers in
                handleDropPlaylistOntoFolder(providers: providers, targetFolderID: folder.id)
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if folder.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.tertiaryText)
                        }
                        Text("\(count) \(count == 1 ? "item" : "items")")
                            .font(.system(size: 11.5))
                            .foregroundColor(.tertiaryText)
                    }
                }

                Spacer(minLength: 4)

                Menu {
                    folderMenuContent(folder)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isHovered ? .primaryText : .tertiaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(isHovered ? 1 : 0.65)
            }
            .padding(.horizontal, 2)
        }
        .onHover { hovering in
            hoveredFolderID = hovering ? folder.id : (hoveredFolderID == folder.id ? nil : hoveredFolderID)
        }
        .contextMenu {
            folderMenuContent(folder)
        }
    }

    @ViewBuilder
    private func playlistCard(_ playlist: ListeningPlaylist) -> some View {
        let isHovered = hoveredPlaylistID == playlist.id
        let isPlayingThis = isPlaylistPlaying(playlist)
        let isCurrentThis = store.activeListeningPlaylistID == playlist.id

        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                Button {
                    selectedPlaylistID = playlist.id
                } label: {
                    ListeningPlaylistArtwork(playlist: playlist, cornerRadius: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(
                                    isCurrentThis ? Color.accent.opacity(0.65) : (isHovered ? Color.white.opacity(0.22) : Color.clear),
                                    lineWidth: isCurrentThis ? 1.5 : 1
                                )
                        )
                        .scaleEffect(isHovered ? 1.012 : 1.0)
                        .animation(.easeOut(duration: 0.14), value: isHovered)
                }
                .buttonStyle(.plain)

                // Frosted bottom-right Play/Pause button (Screenshots 1 & 2)
                Button {
                    store.playListeningPlaylist(playlist)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isPlayingThis ? Color.accent : Color.black.opacity(0.55))
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .frame(width: 38, height: 38)
                        Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .offset(x: isPlayingThis ? 0 : 1)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(playlist.tracks.isEmpty)
                .opacity(playlist.tracks.isEmpty ? (isHovered ? 0.35 : 0) : 1)
                .padding(10)
                .help(playlist.tracks.isEmpty ? "Add tracks to play" : (isPlayingThis ? "Pause" : "Play playlist"))
            }
            .onDrag {
                NSItemProvider(object: playlist.id.uuidString as NSString)
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(isCurrentThis ? .accent : .primaryText)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if playlist.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.tertiaryText)
                        }
                        if !playlist.subtitle.isEmpty {
                            Text(playlist.subtitle)
                                .lineLimit(1)
                        } else {
                            Text("\(playlist.tracks.count) track\(playlist.tracks.count == 1 ? "" : "s")")
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundColor(.tertiaryText)
                }

                Spacer(minLength: 4)

                Menu {
                    playlistMenuContent(playlist)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isHovered ? .primaryText : .tertiaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(isHovered ? 1 : 0.65)
            }
            .padding(.horizontal, 2)
        }
        .onHover { hovering in
            hoveredPlaylistID = hovering ? playlist.id : (hoveredPlaylistID == playlist.id ? nil : hoveredPlaylistID)
        }
        .contextMenu {
            playlistMenuContent(playlist)
        }
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func folderMenuContent(_ folder: ListeningFolder) -> some View {
        Button("Open") {
            selectedPlaylistID = nil
            currentFolderID = folder.id
        }
        Button("New Playlist Inside") {
            playlistEditorMode = .create(folderID: folder.id)
        }
        Divider()
        Button(folder.isPinned ? "Unpin Folder" : "Pin Folder") {
            listeningStore.togglePinFolder(folder.id)
        }
        Button("Rename…") {
            renameFolderDraft = folder.name
            renamingFolder = folder
        }
        if folder.parentFolderID != nil || !listeningStore.folders.filter({ $0.id != folder.id }).isEmpty {
            Menu("Move to…") {
                if folder.parentFolderID != nil {
                    Button("Listening Root") {
                        listeningStore.moveFolder(folder.id, toParent: nil)
                    }
                }
                ForEach(listeningStore.folders.filter { $0.id != folder.id && listeningStore.canMoveFolder(folder.id, toParent: $0.id) }) { candidate in
                    Button(candidate.name) {
                        listeningStore.moveFolder(folder.id, toParent: candidate.id)
                    }
                }
            }
        }
        Divider()
        Button("Delete Folder…", role: .destructive) {
            folderPendingDelete = folder
        }
    }

    @ViewBuilder
    private func playlistMenuContent(_ playlist: ListeningPlaylist) -> some View {
        if !playlist.tracks.isEmpty {
            Button(isPlaylistPlaying(playlist) ? "Pause" : "Play") {
                store.playListeningPlaylist(playlist)
            }
        }
        Button("Open Playlist") {
            selectedPlaylistID = playlist.id
        }
        Button("Add Tracks…") {
            addTracksTarget = ListeningAddTracksTarget(id: playlist.id)
        }
        Divider()
        Button("Edit Playlist & Cover…") {
            playlistEditorMode = .edit(playlist)
        }
        Button(playlist.isPinned ? "Unpin Playlist" : "Pin Playlist") {
            listeningStore.togglePinPlaylist(playlist.id)
        }

        let targetFolders = listeningStore.folders.filter { $0.id != playlist.folderID }
        if playlist.folderID != nil || !targetFolders.isEmpty {
            Menu("Move to Folder…") {
                if playlist.folderID != nil {
                    Button("Listening Root") {
                        listeningStore.movePlaylist(playlist.id, toFolder: nil)
                    }
                }
                ForEach(targetFolders) { folder in
                    Button(folder.name) {
                        listeningStore.movePlaylist(playlist.id, toFolder: folder.id)
                    }
                }
            }
        }

        Divider()
        Button("Delete Playlist…", role: .destructive) {
            playlistPendingDelete = playlist
        }
    }

    // MARK: - Empty States & Floating Pill

    private var emptyLibraryState: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.04))
                    .frame(width: 78, height: 78)
                Image(systemName: "headphones")
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(.secondaryText)
            }

            VStack(spacing: 6) {
                Text("Listening")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.primaryText)
                Text("Curate playlists and folders from your Ableton project exports or local audio files.\nClick any export inside a playlist to inspect its original project.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 12) {
                Button {
                    playlistEditorMode = .create(folderID: nil)
                } label: {
                    Label("New Playlist", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.playBtnFg)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.playBtnBg, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    newFolderName = ""
                    showingNewFolderSheet = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.primaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.elevatedBg, in: Capsule())
                        .overlay(Capsule().stroke(Color.subtleBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var emptyFolderOrSearchState: some View {
        VStack(spacing: 12) {
            Image(systemName: searchQuery.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundColor(.tertiaryText)
            Text(searchQuery.isEmpty ? "This folder is empty" : "No matches for \"\(searchQuery)\"")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondaryText)
            if searchQuery.isEmpty {
                HStack(spacing: 10) {
                    Button("New Playlist") {
                        playlistEditorMode = .create(folderID: currentFolderID)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("New Folder") {
                        newFolderName = ""
                        showingNewFolderSheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var floatingAddPill: some View {
        Menu {
            Button {
                playlistEditorMode = .create(folderID: currentFolderID)
            } label: {
                Label("New Playlist", systemImage: "music.note.list")
            }
            Button {
                newFolderName = ""
                showingNewFolderSheet = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                Text("Add")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.primaryText)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color.adaptive(dark: "23252C", light: "FFFFFF"), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.9))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 5)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: - Helpers

    private func isPlaylistPlaying(_ playlist: ListeningPlaylist) -> Bool {
        guard player.isPlaying,
              store.activeListeningPlaylistID == playlist.id,
              let current = player.currentTrack else { return false }
        return playlist.tracks.contains { $0.url == current.id }
    }

    private func syncViewedLocation() {
        store.viewedListeningPlaylistID = selectedPlaylistID
        store.viewedListeningFolderID = currentFolderID
    }

    private func navigateBack() {
        if selectedPlaylistID != nil {
            selectedPlaylistID = nil
        } else if let currentFolder {
            currentFolderID = currentFolder.parentFolderID
        } else {
            currentFolderID = nil
        }
    }

    private func handleDropPlaylistOntoFolder(providers: [NSItemProvider], targetFolderID: UUID) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            return false
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, let playlistID = UUID(uuidString: raw) else { return }
            Task { @MainActor in
                listeningStore.movePlaylist(playlistID, toFolder: targetFolderID)
            }
        }
        return true
    }
}
