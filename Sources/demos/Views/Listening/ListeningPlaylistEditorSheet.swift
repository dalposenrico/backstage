import SwiftUI

struct ListeningPlaylistEditorSheet: View {
    enum Mode: Identifiable {
        case create(folderID: UUID?)
        case edit(ListeningPlaylist)

        var id: String {
            switch self {
            case .create(let folderID): return "create-\(folderID?.uuidString ?? "root")"
            case .edit(let playlist): return "edit-\(playlist.id.uuidString)"
            }
        }
    }

    let mode: Mode
    var onCreated: ((ListeningPlaylist) -> Void)?

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var projectArtworkStore: ProjectArtworkStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var subtitle: String = ""
    @State private var selectedGradientID: String = ListeningGradientPreset.presets[0].id
    @State private var defaultProjectPath: String = ""
    @State private var syncExistingExports: Bool = true
    @State private var showCoverSearch = false
    @State private var coverQuery = "moody abstract"
    @State private var savingResultID: String?

    private var sortedProjects: [Project] {
        store.projects.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var editingPlaylist: ListeningPlaylist? {
        if case .edit(let original) = mode {
            return listeningStore.playlist(for: original.id) ?? original
        }
        return nil
    }

    private var linkedProjectsWithArtwork: [Project] {
        guard let playlist = editingPlaylist else { return [] }
        var seen = Set<URL>()
        var result: [Project] = []
        for track in playlist.tracks {
            if let project = listeningStore.linkedProject(for: track, in: store.projects),
               !seen.contains(project.folderURL),
               projectArtworkStore.imageURL(for: project) != nil {
                seen.insert(project.folderURL)
                result.append(project)
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(editingPlaylist == nil ? "New Playlist" : "Edit Playlist")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.primaryText)
                    Text(editingPlaylist == nil ? "Curate exports and audio files in a grid" : "Update title, subtitle, and cover artwork")
                        .font(.system(size: 11))
                        .foregroundColor(.secondaryText)
                }
                Spacer()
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

            Divider().background(Color.divider)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 18) {
                        // Live cover preview
                        coverPreview
                            .frame(width: 136, height: 136)

                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("NAME")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundColor(.tertiaryText)
                                TextField("Playlist name (e.g. NOVEMBER SKETCHES)", text: $name)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14, weight: .semibold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.8))
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                Text("SUBTITLE / NOTE (OPTIONAL)")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundColor(.tertiaryText)
                                TextField("e.g. goodvibrations · demo pack", text: $subtitle)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.8))
                            }
                        }
                    }

                    // Default watched project for automatic export import + phone sync
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AUTO-WATCH PROJECT (DEFAULT EXPORT)")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundColor(.tertiaryText)

                        Picker("Default project", selection: $defaultProjectPath) {
                            Text("None (manual only)").tag("")
                            ForEach(sortedProjects, id: \.folderURL) { project in
                                Text(project.name)
                                    .tag(project.folderURL.standardizedFileURL.path)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 0.8))

                        if !defaultProjectPath.isEmpty {
                            HStack(spacing: 10) {
                                Toggle("Add existing exports now", isOn: $syncExistingExports)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.primaryText)
                                Spacer()
                            }
                            Text("New audio exports inside this project folder are automatically added here and queued for phone sync.")
                                .font(.system(size: 11))
                                .foregroundColor(.tertiaryText)
                        }
                    }

                    // Cover gradient presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("COVER STYLE")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundColor(.tertiaryText)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                            ForEach(ListeningGradientPreset.presets) { preset in
                                let isSelected = editingPlaylist?.cover.imageFilename == nil && selectedGradientID == preset.id
                                Button {
                                    selectedGradientID = preset.id
                                    if let playlist = editingPlaylist {
                                        listeningStore.setPlaylistGradient(preset.id, for: playlist.id)
                                    }
                                } label: {
                                    VStack(spacing: 5) {
                                        LinearGradient(colors: preset.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                            .frame(height: 46)
                                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .stroke(isSelected ? Color.accent : Color.white.opacity(0.08), lineWidth: isSelected ? 2.5 : 0.8)
                                            )
                                        Text(preset.name)
                                            .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                            .foregroundColor(isSelected ? .primaryText : .secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let playlist = editingPlaylist {
                        Divider().background(Color.divider)

                        VStack(alignment: .leading, spacing: 10) {
                            Text("CUSTOM ARTWORK")
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundColor(.tertiaryText)

                            HStack(spacing: 10) {
                                Button {
                                    listeningStore.chooseLocalCoverImage(for: playlist.id)
                                } label: {
                                    Label("Upload Photo…", systemImage: "photo.on.rectangle")
                                }
                                .buttonStyle(.bordered)

                                Button {
                                    showCoverSearch.toggle()
                                    if showCoverSearch && projectArtworkStore.searchResults.isEmpty && !projectArtworkStore.needsUnsplashKey {
                                        Task { await projectArtworkStore.search(coverQuery) }
                                    }
                                } label: {
                                    Label(showCoverSearch ? "Hide Cover Search" : "Unsplash & Openverse…", systemImage: "magnifyingglass")
                                }
                                .buttonStyle(.bordered)

                                if playlist.cover.imageFilename != nil {
                                    Button("Remove Photo") {
                                        listeningStore.setPlaylistGradient(playlist.cover.gradientID, for: playlist.id)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }

                            if playlist.cover.imageFilename != nil {
                                HStack(spacing: 10) {
                                    Text("Crop:")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondaryText)
                                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 4), count: 3), spacing: 4) {
                                        ForEach(ArtworkCropPosition.allCases, id: \.self) { position in
                                            Button {
                                                listeningStore.setPlaylistCropPosition(position, for: playlist.id)
                                            } label: {
                                                Circle()
                                                    .fill(playlist.cover.cropPosition == position ? Color.accent : Color.primary.opacity(0.12))
                                                    .frame(width: 8, height: 8)
                                                    .frame(width: 24, height: 24)
                                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .frame(width: 80)
                                }
                            }

                            if !linkedProjectsWithArtwork.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("USE COVER FROM LINKED PROJECT")
                                        .font(.system(size: 9, weight: .bold))
                                        .tracking(0.7)
                                        .foregroundColor(.tertiaryText)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 10) {
                                            ForEach(linkedProjectsWithArtwork) { project in
                                                Button {
                                                    listeningStore.setPlaylistArtworkFromProject(
                                                        project,
                                                        projectArtworkStore: projectArtworkStore,
                                                        for: playlist.id
                                                    )
                                                } label: {
                                                    VStack(spacing: 4) {
                                                        ProjectArtworkImage(project: project)
                                                            .frame(width: 56, height: 56)
                                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                                        Text(project.name)
                                                            .font(.system(size: 9.5))
                                                            .foregroundColor(.secondaryText)
                                                            .lineLimit(1)
                                                            .frame(width: 58)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }

                            if showCoverSearch {
                                VStack(alignment: .leading, spacing: 10) {
                                    ArtworkSearchSourceControls(query: $coverQuery)

                                    ArtworkSearchResultsView(
                                        query: $coverQuery,
                                        savingID: $savingResultID,
                                        minimumCardWidth: 110,
                                        maxResults: 12,
                                        onSelect: { item in
                                            try await listeningStore.setPlaylistArtwork(
                                                from: item,
                                                projectArtworkStore: projectArtworkStore,
                                                for: playlist.id
                                            )
                                        },
                                        onSelectURL: { url in
                                            try await listeningStore.setPlaylistArtwork(fromRemoteURL: url, for: playlist.id)
                                        }
                                    )
                                    .frame(minHeight: 230, maxHeight: 280)
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                }
                .padding(20)
            }

            Divider().background(Color.divider)

            HStack {
                if editingPlaylist == nil {
                    Text("You can upload a custom photo cover right after creating the playlist.")
                        .font(.system(size: 11))
                        .foregroundColor(.tertiaryText)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(editingPlaylist == nil ? "Create Playlist" : "Save Changes") {
                    commit()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
            .background(Color.sidebarBg)
        }
        .frame(width: 580, height: editingPlaylist == nil ? 520 : 620)
        .background(Color.appBg)
        .onAppear {
            if let playlist = editingPlaylist {
                name = playlist.name
                subtitle = playlist.subtitle
                selectedGradientID = playlist.cover.gradientID
                defaultProjectPath = playlist.defaultProjectPath ?? ""
                syncExistingExports = false
            } else {
                selectedGradientID = ListeningGradientPreset.presets.randomElement()?.id ?? ListeningGradientPreset.presets[0].id
                defaultProjectPath = ""
                syncExistingExports = true
            }
        }
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let playlist = editingPlaylist {
            ListeningPlaylistArtwork(playlist: playlist, cornerRadius: 16)
        } else {
            let preset = ListeningGradientPreset.preset(for: selectedGradientID)
            LinearGradient(colors: preset.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.1), lineWidth: 1)
                )
        }
    }

    private func commit() {
        let resolvedDefault = defaultProjectPath.isEmpty ? nil : defaultProjectPath
        switch mode {
        case .create(let folderID):
            let created = listeningStore.createPlaylist(
                name: name,
                subtitle: subtitle,
                folderID: folderID,
                gradientID: selectedGradientID,
                defaultProjectPath: resolvedDefault
            )
            if resolvedDefault != nil && syncExistingExports {
                listeningStore.syncDefaultProjectExports(for: store.projects, playlistID: created.id)
            }
            onCreated?(listeningStore.playlist(for: created.id) ?? created)
        case .edit(let playlist):
            listeningStore.updatePlaylist(playlist.id, name: name, subtitle: subtitle)
            listeningStore.setDefaultProject(
                resolvedDefault,
                for: playlist.id,
                existingProjects: store.projects,
                syncExisting: syncExistingExports
            )
        }
        dismiss()
    }
}
