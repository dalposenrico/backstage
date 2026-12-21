import SwiftUI
import AppKit

struct ListeningTrackDetailsSheet: View {
    let playlistID: UUID
    let trackID: UUID

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var progressStore: ProjectProgressStore
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @EnvironmentObject private var notesStore: ProjectNotesStore
    @Environment(\.dismiss) private var dismiss

    @State private var waveformBars: [Float] = []
    @State private var isEditingTrack = false
    @State private var titleDraft = ""
    @State private var bpmDraft = ""
    @State private var keyDraft = ""
    @State private var notesDraft = ""
    @State private var showNotesEditor = false
    @State private var showProjectLinker = false
    @State private var projectSearch = ""

    private var playlist: ListeningPlaylist? {
        listeningStore.playlist(for: playlistID)
    }

    private var track: ListeningTrack? {
        playlist?.tracks.first { $0.id == trackID }
    }

    private var linkedProject: Project? {
        guard let track else { return nil }
        return listeningStore.linkedProject(for: track, in: store.projects)
    }

    private var isCurrentTrack: Bool {
        guard let track else { return false }
        return player.currentTrack?.id == track.url
    }

    var body: some View {
        if let playlist, let track {
            HStack(spacing: 0) {
                // Left column: Vinyl cover + metadata + waveform (Screenshot 4 inspiration)
                leftShowcasePane(playlist: playlist, track: track)
                    .frame(width: 268)
                    .frame(maxHeight: .infinity)
                    .background(Color.adaptive(dark: "131418", light: "F1F3F7"))

                Divider().background(Color.divider)

                // Right column: Details & connected project inspector
                rightDetailsPane(playlist: playlist, track: track)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.adaptive(dark: "181A20", light: "FFFFFF"))
            }
            .frame(width: 740, height: 530)
            .onAppear {
                titleDraft = track.customTitle ?? ""
                notesDraft = track.notes
                bpmDraft = track.customBpm.map { $0.rounded() == $0 ? String(Int($0)) : String(format: "%.1f", $0) } ?? ""
                keyDraft = track.customKey ?? ""
                loadWaveform(for: track)
            }
        } else {
            VStack {
                Text("Track unavailable")
                    .foregroundColor(.secondaryText)
                Button("Close") { dismiss() }
            }
            .frame(width: 400, height: 240)
        }
    }

    // MARK: - Left Showcase Pane

    @ViewBuilder
    private func leftShowcasePane(playlist: ListeningPlaylist, track: ListeningTrack) -> some View {
        let project = linkedProject
        let effectiveBPM: String? = project?.bpmLabel ?? track.customBpm.map { $0.rounded() == $0 ? String(Int($0)) : String(format: "%.1f", $0) }
        let effectiveKey: String? = project.flatMap { metadataStore.metadata(for: $0).musicalKey ?? $0.key } ?? track.customKey
        let durationLabel: String? = {
            let seconds = isCurrentTrack && player.duration > 0 ? player.duration : track.cachedDuration
            guard let seconds, seconds > 0 else { return nil }
            if seconds < 60 { return "\(Int(seconds.rounded())) sec" }
            return seconds.mmss
        }()

        let metaLine = [durationLabel, effectiveKey, effectiveBPM.map { "\($0) BPM" }]
            .compactMap { $0 }
            .joined(separator: " · ")

        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    listeningStore.toggleFavoriteTrack(track.id, in: playlist.id)
                } label: {
                    Image(systemName: track.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(track.isFavorite ? .accent : .secondaryText)
                        .frame(width: 26, height: 26)
                        .background(
                            (track.isFavorite ? Color.accent.opacity(0.16) : Color.white.opacity(0.08)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help(track.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            }
            .padding(16)

            Spacer()

            VStack(spacing: 16) {
                Button {
                    togglePlayback(track: track, in: playlist)
                } label: {
                    ListeningVinylArtwork(
                        playlist: playlist,
                        project: project,
                        isPlaying: isCurrentTrack && player.isPlaying,
                        size: 112
                    )
                }
                .buttonStyle(.plain)
                .disabled(!track.fileExists)
                .help(isCurrentTrack && player.isPlaying ? "Pause" : "Play")

                VStack(spacing: 6) {
                    Text(track.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.primaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)

                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondaryText)
                            .lineLimit(1)
                    } else {
                        Text(track.fileExtension.uppercased())
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.tertiaryText)
                    }
                }
                .padding(.horizontal, 18)

                // Compact vertical-bar waveform preview
                waveformBarStrip(track: track, playlist: playlist)
                    .padding(.horizontal, 24)

                if !track.fileExists {
                    Label("Audio file not found on disk", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.orange)
                }
            }

            Spacer()

            if isCurrentTrack {
                ListeningDetailTimeView(timeline: player.timeline)
                    .padding(.bottom, 18)
            } else {
                Text(track.addedAt.compactCalendarDate)
                    .font(.system(size: 10.5))
                    .foregroundColor(.tertiaryText)
                    .padding(.bottom, 18)
            }
        }
    }

    @ViewBuilder
    private func waveformBarStrip(track: ListeningTrack, playlist: ListeningPlaylist) -> some View {
        let bars: [Float] = waveformBars.isEmpty
            ? (0..<48).map { idx in
                let wave = sin(Double(idx) * 0.45) * 0.25 + cos(Double(idx) * 0.23) * 0.2 + 0.45
                return Float(max(0.15, min(0.95, wave)))
            }
            : waveformBars

        GeometryReader { geo in
            let barCount = bars.count
            let spacing: CGFloat = 2
            let barWidth = max(1.5, (geo.size.width - spacing * CGFloat(max(0, barCount - 1))) / CGFloat(max(1, barCount)))

            HStack(alignment: .center, spacing: spacing) {
                ForEach(Array(bars.enumerated()), id: \.offset) { index, amp in
                    let fraction = Double(index) / Double(max(1, barCount - 1))
                    let isPlayed = isCurrentTrack && player.duration > 0 && fraction <= player.progress
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isPlayed ? Color.accent : Color.primaryText.opacity(waveformBars.isEmpty ? 0.22 : 0.62))
                        .frame(width: barWidth, height: max(4, CGFloat(amp) * 32))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard track.fileExists else { return }
                        let frac = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        if isCurrentTrack && player.duration > 0 {
                            player.seek(to: frac * player.duration)
                        } else {
                            let startSeconds = (track.cachedDuration ?? 0) * frac
                            let playable = track.asTrack()
                            store.playListeningTrack(playable, in: playlist)
                            if startSeconds > 0 {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    player.seek(to: startSeconds)
                                }
                            }
                        }
                    }
            )
        }
        .frame(height: 36)
    }

    // MARK: - Right Details Pane

    @ViewBuilder
    private func rightDetailsPane(playlist: ListeningPlaylist, track: ListeningTrack) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Details")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.primaryText)
                Spacer()
                if let project = linkedProject {
                    Text("CONNECTED PROJECT")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.8)
                        .foregroundColor(.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accent.opacity(0.14), in: Capsule())
                        .help("Linked to \(project.name)")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Connected Original Project Card
                    projectConnectionSection(track: track)

                    // 2. Grouped Action Rows (inspired by Screenshot 4)
                    VStack(spacing: 1) {
                        detailActionRow(
                            icon: "note.text",
                            title: "Notes",
                            trailing: track.notes.isEmpty ? "Add note" : "Edit",
                            isExpanded: showNotesEditor
                        ) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showNotesEditor.toggle()
                            }
                        }

                        if showNotesEditor {
                            VStack(alignment: .leading, spacing: 8) {
                                TextEditor(text: $notesDraft)
                                    .font(.system(size: 12))
                                    .frame(height: 76)
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                                    .onChange(of: notesDraft) { _, newValue in
                                        listeningStore.updateTrack(track.id, in: playlist.id, notes: newValue)
                                    }
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                            .background(Color.adaptive(dark: "21242C", light: "F4F6FA"))
                        }

                        detailActionRow(
                            icon: "slider.horizontal.3",
                            title: "Edit track",
                            trailing: isEditingTrack ? "Done" : "Title & tags",
                            isExpanded: isEditingTrack
                        ) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                isEditingTrack.toggle()
                            }
                        }

                        if isEditingTrack {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Text("Title")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.secondaryText)
                                        .frame(width: 44, alignment: .leading)
                                    TextField(track.url.deletingPathExtension().lastPathComponent, text: $titleDraft)
                                        .textFieldStyle(.roundedBorder)
                                }

                                if linkedProject == nil {
                                    HStack(spacing: 8) {
                                        Text("BPM")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(.secondaryText)
                                            .frame(width: 44, alignment: .leading)
                                        TextField("e.g. 128", text: $bpmDraft)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 90)
                                        Text("Key")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(.secondaryText)
                                        TextField("e.g. F min", text: $keyDraft)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                }

                                HStack {
                                    Spacer()
                                    Button("Save") {
                                        let parsedBpm = Double(bpmDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                                        listeningStore.updateTrack(
                                            track.id,
                                            in: playlist.id,
                                            customTitle: .some(titleDraft),
                                            customBpm: linkedProject == nil ? .some(parsedBpm) : nil,
                                            customKey: linkedProject == nil ? .some(keyDraft) : nil
                                        )
                                        isEditingTrack = false
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.adaptive(dark: "21242C", light: "F4F6FA"))
                        }

                        detailActionRow(
                            icon: "waveform.badge.plus",
                            title: "Replace audio",
                            trailing: track.fileExtension.uppercased()
                        ) {
                            replaceAudioFile(for: track, in: playlist)
                        }

                        detailActionRow(
                            icon: "folder",
                            title: "Show in Finder",
                            trailing: track.url.lastPathComponent
                        ) {
                            FinderPresenter.reveal(track.url)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.07), lineWidth: 0.8)
                    )

                    // 3. File Metadata card
                    fileMetadataCard(track: track)

                    // 4. Remove from playlist
                    Button(role: .destructive) {
                        listeningStore.removeTrack(track.id, from: playlist.id)
                        if let updated = listeningStore.playlist(for: playlist.id) {
                            store.syncListeningQueue(with: updated)
                        }
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "minus.circle")
                            Text("Remove from Playlist")
                            Spacer()
                            Text("Keeps file on disk")
                                .font(.system(size: 10))
                                .foregroundColor(.tertiaryText)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.red.opacity(0.9))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Color.adaptive(dark: "21242C", light: "F4F6FA"), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder
    private func projectConnectionSection(track: ListeningTrack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let project = linkedProject {
                let progress = progressStore.progress(for: project)
                let meta = metadataStore.metadata(for: project)
                let projectNote = notesStore.note(for: project).trimmingCharacters(in: .whitespacesAndNewlines)

                HStack(spacing: 12) {
                    ProjectArtworkImage(project: project)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 9))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.primaryText)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(progress.stage.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accent.opacity(0.14), in: Capsule())

                            if let bpm = project.bpmLabel {
                                Text("\(bpm) BPM")
                            }
                            if let key = meta.musicalKey ?? project.key {
                                Text("· \(key)")
                            }
                            if let rating = meta.rating {
                                Text("· Rated \(rating.rawValue)")
                            }
                        }
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondaryText)
                        .lineLimit(1)
                    }

                    Spacer()
                }

                // Rich project context snippet
                HStack(spacing: 12) {
                    Label("\(project.versions.count) .als", systemImage: "doc.fill")
                    Label("\(project.tracks.count) exports", systemImage: "waveform")
                    if !project.plugins.isEmpty {
                        Label("\(project.plugins.count) plugins", systemImage: "puzzlepiece.extension")
                    }
                    if project.latestModification != .distantPast {
                        Label(project.latestModification.relativeShort, systemImage: "clock")
                    }
                }
                .font(.system(size: 10.5))
                .foregroundColor(.tertiaryText)

                if !progress.nextMove.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Text("NEXT:")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.accent)
                        Text(progress.nextMove)
                            .font(.system(size: 11))
                            .foregroundColor(.secondaryText)
                            .lineLimit(2)
                    }
                } else if !projectNote.isEmpty {
                    Text(projectNote)
                        .font(.system(size: 11))
                        .foregroundColor(.secondaryText)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    Button {
                        store.openProjectTab(project)
                        dismiss()
                    } label: {
                        Label("Open Project", systemImage: "arrow.up.forward.square")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        store.openInAbleton(project)
                    } label: {
                        Label("Open in Live", systemImage: "play.square")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Menu {
                        Button("Change Linked Project…") { showProjectLinker.toggle() }
                        Button("Unlink Project") {
                            listeningStore.updateTrack(track.id, in: playlistID, linkedProjectPath: .some(nil))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 13))
                            .foregroundColor(.secondaryText)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 14))
                        .foregroundColor(.secondaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Standalone audio file")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.primaryText)
                        Text("Connect this track to an Ableton project in your library to see BPM, key, notes, and versions.")
                            .font(.system(size: 10.5))
                            .foregroundColor(.tertiaryText)
                    }
                    Spacer()
                    Button("Link Project") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showProjectLinker.toggle()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if showProjectLinker {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Search library projects…", text: $projectSearch)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            let matches = store.visibleProjects.filter {
                                projectSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || $0.name.localizedCaseInsensitiveContains(projectSearch)
                            }
                            ForEach(matches.prefix(15)) { candidate in
                                Button {
                                    listeningStore.updateTrack(
                                        track.id,
                                        in: playlistID,
                                        linkedProjectPath: .some(candidate.folderURL.path)
                                    )
                                    showProjectLinker = false
                                } label: {
                                    HStack {
                                        Text(candidate.name)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundColor(.primaryText)
                                        Spacer()
                                        if let bpm = candidate.bpmLabel {
                                            Text("\(bpm) BPM")
                                                .font(.system(size: 10))
                                                .foregroundColor(.tertiaryText)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 130)
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .background(Color.adaptive(dark: "21242C", light: "F4F6FA"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private func detailActionRow(
        icon: String,
        title: String,
        trailing: String,
        isExpanded: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondaryText)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primaryText)
                Spacer()
                Text(trailing)
                    .font(.system(size: 11))
                    .foregroundColor(.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 160, alignment: .trailing)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.tertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.adaptive(dark: "21242C", light: "F4F6FA"))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func fileMetadataCard(track: ListeningTrack) -> some View {
        let sizeText = track.fileSizeBytes.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "—"
        let modifiedText = track.fileModificationDate?.fullDateTime ?? "—"

        VStack(alignment: .leading, spacing: 6) {
            Text("FILE")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundColor(.tertiaryText)
            HStack {
                Text("Format")
                    .foregroundColor(.secondaryText)
                Spacer()
                Text("\(track.fileExtension.uppercased()) · \(sizeText)")
                    .foregroundColor(.primaryText)
            }
            .font(.system(size: 11))
            HStack {
                Text("Modified")
                    .foregroundColor(.secondaryText)
                Spacer()
                Text(modifiedText)
                    .foregroundColor(.primaryText)
            }
            .font(.system(size: 11))
            Text(track.filePath)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.tertiaryText)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(12)
        .background(Color.adaptive(dark: "1D1F26", light: "F4F6FA"), in: RoundedRectangle(cornerRadius: 11))
    }

    // MARK: - Helpers

    private func togglePlayback(track: ListeningTrack, in playlist: ListeningPlaylist) {
        if isCurrentTrack {
            player.togglePlayPause()
        } else {
            store.playListeningTrack(track.asTrack(), in: playlist)
        }
    }

    private func replaceAudioFile(for track: ListeningTrack, in playlist: ListeningPlaylist) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a new audio file for \(track.title)"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                listeningStore.replaceAudio(for: track.id, in: playlist.id, with: url, projects: store.projects)
                if let updated = listeningStore.playlist(for: playlist.id) {
                    store.syncListeningQueue(with: updated)
                }
                loadWaveform(for: listeningStore.playlist(for: playlist.id)?.tracks.first { $0.id == track.id } ?? track)
            }
        }
    }

    private func loadWaveform(for track: ListeningTrack) {
        guard track.fileExists else { return }
        let url = track.url
        Task {
            let samples = await WaveformSampler.samples(for: url, count: 48)
            await MainActor.run {
                self.waveformBars = samples
            }
        }
    }
}

private struct ListeningDetailTimeView: View {
    @ObservedObject var timeline: PlaybackTimeline

    var body: some View {
        Text("\(timeline.currentTime.mmss) / \(timeline.duration.mmss)")
            .font(.system(size: 11, design: .monospaced))
            .foregroundColor(.secondaryText)
    }
}
