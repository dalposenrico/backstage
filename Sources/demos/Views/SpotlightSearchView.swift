import SwiftUI
import AppKit

struct SpotlightSearchView: View {
    @ObservedObject var controller: SpotlightSearchController
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var hotkey: SpotlightHotkeyManager
    @FocusState private var isSearchFocused: Bool
    @State private var hoveredID: String?
    @State private var hoveredAction: SpotlightProjectAction?

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if controller.shouldShowGenrePopupBar {
                Divider().background(Color.divider.opacity(0.6))
                SearchGenreTagPopupBar(
                    selectedGenres: $controller.selectedGenres,
                    matchMode: $controller.genreFilterMatchMode,
                    suggestions: controller.results.matchingGenres,
                    query: controller.query,
                    horizontalPadding: 16,
                    onSelectSuggestion: { genre in
                        controller.selectGenreTag(genre)
                    },
                    onRemoveSelected: { genre in
                        controller.removeGenreTag(genre)
                    },
                    onClearAll: {
                        controller.clearGenreTags()
                    }
                )
            }
            Divider().background(Color.divider)
            categoryStrip
            Divider().background(Color.divider.opacity(0.6))
            resultsArea
            Divider().background(Color.divider)
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.surfaceBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.subtleBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.black.opacity(0.45), radius: 28, x: 0, y: 14)
        .padding(12)
        .preferredColorScheme(settings.appearanceMode.colorSchemeOverride)
        .onAppear {
            focusSearchField(selectAll: true)
        }
        .onChange(of: controller.focusToken) { _, _ in
            focusSearchField(selectAll: false)
        }
        .onChange(of: controller.selectAllToken) { _, _ in
            focusSearchField(selectAll: true)
        }
    }

    private func focusSearchField(selectAll: Bool = false) {
        isSearchFocused = true
        DispatchQueue.main.async {
            isSearchFocused = true
            guard selectAll, !controller.query.isEmpty else { return }
            let keyWindow = NSApp.keyWindow ?? NSApp.windows.first(where: { $0 is SpotlightNSPanel })
            if let editor = keyWindow?.firstResponder as? NSTextView {
                editor.selectAll(nil)
            }
        }
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(controller.query.isEmpty ? .tertiaryText : .accent)

            TextField("Search projects, playlists, files, clients, tools…", text: $controller.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .regular))
                .foregroundColor(.primaryText)
                .focused($isSearchFocused)
                .textContentType(nil)
                .autocorrectionDisabled(true)

            if !controller.query.isEmpty {
                Button {
                    controller.query = ""
                    focusSearchField()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }

            Text(hotkey.shortcutDisplayString)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.subtleBorder, lineWidth: 0.6)
                )
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
    }

    // MARK: - Category Filter Strip

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(SpotlightCategory.allCases) { cat in
                    let isSelected = controller.selectedCategory == cat
                    let count = controller.results.countsByCategory[cat] ?? 0

                    Button {
                        controller.selectedCategory = cat
                        focusSearchField()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: cat.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(cat.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            if !controller.query.isEmpty && count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(isSelected ? Color.playBtnFg.opacity(0.8) : .tertiaryText)
                            }
                        }
                        .foregroundColor(isSelected ? .playBtnFg : .secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.playBtnBg : Color.elevatedBg)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : Color.subtleBorder.opacity(0.6), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
    }

    // MARK: - Results List

    private var resultsArea: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if controller.results.items.isEmpty {
                    emptyResultsView
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                if controller.selectedCategory == .all {
                                    ForEach(controller.results.sections) { section in
                                        sectionHeader(section.category)
                                        ForEach(section.items) { item in
                                            resultRow(for: item)
                                        }
                                    }
                                } else {
                                    ForEach(controller.results.items) { item in
                                        resultRow(for: item)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        }
                        .onChange(of: controller.selectedIndex) { _, newIndex in
                            if controller.results.items.indices.contains(newIndex) {
                                let id = controller.results.items[newIndex].id
                                withAnimation(.easeOut(duration: 0.1)) {
                                    proxy.scrollTo(id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let project = controller.pendingActionProject, !controller.pendingActions.isEmpty {
                Color.black.opacity(0.22)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        controller.dismissActionMenu()
                    }

                projectActionMenuCard(for: project)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: controller.isActionMenuPresented)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func projectActionMenuCard(for project: Project) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.accent)
                Text(project.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    controller.dismissActionMenu()
                } label: {
                    Text("ESC")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.tertiaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().background(Color.divider)

            VStack(spacing: 2) {
                ForEach(Array(controller.pendingActions.enumerated()), id: \.element.id) { index, action in
                    let isEnabled = action.isEnabled(for: project)
                    let isSelected = isEnabled && index == controller.selectedActionIndex
                    let isHovered = isEnabled && hoveredAction == action
                    let subtitle = action.subtitle(for: project)

                    Button {
                        guard isEnabled else { return }
                        controller.selectedActionIndex = index
                        controller.executeProjectAction(action, for: project)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: action.displayIconName(for: project))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(isEnabled ? (isSelected ? .accent : .secondaryText) : .tertiaryText)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(action.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundColor(isEnabled ? .primaryText : .tertiaryText)

                                if let subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(isEnabled ? .secondaryText : .tertiaryText)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            HStack(spacing: 4) {
                                if isSelected {
                                    Text("↩")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }

                                Text("\(index + 1)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(isEnabled ? (isSelected ? .accent : .secondaryText) : .tertiaryText)
                                    .frame(width: 18, height: 18)
                                    .background(
                                        (isSelected ? Color.accent.opacity(0.14) : Color.elevatedBg),
                                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    )
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, subtitle == nil ? 0 : 6)
                        .frame(minHeight: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.selectedBg : (isHovered ? Color.hoverBg : Color.clear))
                        )
                        .contentShape(Rectangle())
                        .opacity(isEnabled ? 1.0 : 0.55)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                    .onHover { over in
                        hoveredAction = (over && isEnabled) ? action : nil
                    }
                }
            }
            .padding(6)
        }
        .frame(width: 280)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.surfaceBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.subtleBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 8)
    }

    private func sectionHeader(_ category: SpotlightCategory) -> some View {
        HStack {
            Text(controller.query.isEmpty ? "QUICK JUMP · \(category.rawValue.uppercased())" : category.rawValue.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundColor(.tertiaryText)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func resultRow(for item: SpotlightSearchItem) -> some View {
        let index = controller.results.items.firstIndex(where: { $0.id == item.id }) ?? -1
        let isSelected = index == controller.selectedIndex
        let isHovered = hoveredID == item.id
        let isPlayingThis = isItemCurrentlyPlaying(item)

        let row = HStack(spacing: 11) {
            itemBadgeIcon(item, isSelected: isSelected)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primaryText)
                        .lineLimit(1)

                    if let badge = item.badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondaryText)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    if !item.genres.isEmpty {
                        ForEach(item.genres.prefix(3), id: \.self) { genre in
                            ProjectGenrePill(genre: genre, compact: true)
                        }
                        if item.genres.count > 3 {
                            Text("+\(item.genres.count - 3)")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.tertiaryText)
                        }
                    }
                }

                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if item.draggableFileURL != nil {
                Image(systemName: "circle.grid.2x3.fill")
                    .font(.system(size: 9.5))
                    .foregroundColor((isSelected || isHovered) ? .secondaryText : .tertiaryText.opacity(0.45))
                    .frame(width: 18, height: 26)
                    .help("Drag file into Ableton Live, Finder, or a playlist")
            }

            if item.isPlayable && (isSelected || isHovered || isPlayingThis) {
                Button {
                    controller.toggleQuickPlay(for: item)
                } label: {
                    Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(isPlayingThis ? .accent : .primaryText)
                        .frame(width: 26, height: 26)
                        .background(Color.elevatedBg, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Quick play / pause (⌥↩)")
            }

            if let parentProject = item.parentProject, (isSelected || isHovered) {
                inlineShortcutButton(
                    icon: "macwindow",
                    shortcut: "⇧↩",
                    isSelected: isSelected,
                    help: "Open parent project \"\(parentProject.name)\" (⇧↩)"
                ) {
                    controller.openParentProject(for: item)
                }
            }

            if item.revealURL != nil, (isSelected || isHovered) {
                inlineShortcutButton(
                    icon: "folder",
                    shortcut: "⌘↩",
                    isSelected: isSelected,
                    help: "Reveal in Finder (⌘↩)"
                ) {
                    controller.execute(item, revealInFinder: true)
                }
            }

            if isSelected {
                HStack(spacing: 4) {
                    Text(item.actionHint)
                        .font(.system(size: 10.5, weight: .medium))
                    Text("↩")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundColor(.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.selectedBg : (isHovered ? Color.hoverBg : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { over in
            hoveredID = over ? item.id : nil
        }
        .onTapGesture {
            if index >= 0 {
                controller.selectedIndex = index
            }
            controller.execute(item)
        }
        .contextMenu {
            rowContextMenu(for: item)
        }

        Group {
            if let dragURL = item.draggableFileURL {
                row.onDrag {
                    NSItemProvider(contentsOf: dragURL) ?? NSItemProvider()
                }
            } else {
                row
            }
        }
        .id(item.id)
    }

    @ViewBuilder
    private func rowContextMenu(for item: SpotlightSearchItem) -> some View {
        if let project = item.parentProject {
            if item.isPlayable {
                Button {
                    controller.execute(item)
                } label: {
                    Label("Play Audio", systemImage: "play.fill")
                }
            }

            Button {
                controller.openParentProject(for: item)
            } label: {
                Label("Open Parent Project (\(project.name))", systemImage: "macwindow")
            }

            if project.newestAbletonVersion != nil || project.isOffloaded {
                Button {
                    controller.executeProjectAction(.openInAbleton, for: project)
                } label: {
                    Label("Open Parent Project in Ableton Live", systemImage: "pianokeys")
                }
            }

            Button {
                controller.executeProjectAction(.revealInFinder, for: project)
            } label: {
                Label("Show Parent Project in Finder", systemImage: "folder")
            }

            if item.revealURL != nil {
                Divider()
                Button {
                    controller.execute(item, revealInFinder: true)
                } label: {
                    Label("Show File in Finder", systemImage: "doc")
                }
            }
        } else if case .project(let project) = item.kind {
            ForEach(SpotlightProjectAction.actions(for: project)) { action in
                Button {
                    controller.executeProjectAction(action, for: project)
                } label: {
                    Label(action.title, systemImage: action.displayIconName(for: project))
                }
                .disabled(!action.isEnabled(for: project))
            }
        } else if item.revealURL != nil {
            Button {
                controller.execute(item, revealInFinder: true)
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }
        }
    }

    private func inlineShortcutButton(
        icon: String,
        shortcut: String,
        isSelected: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                if isSelected {
                    Text(shortcut)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                }
            }
            .foregroundColor(.secondaryText)
            .padding(.horizontal, isSelected ? 7 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func itemBadgeIcon(_ item: SpotlightSearchItem, isSelected: Bool) -> some View {
        let tint = item.accentHex.map { Color(hex: $0) } ?? Color.accent
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(isSelected ? 0.24 : 0.14))
            Image(systemName: item.iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
        }
        .frame(width: 30, height: 30)
    }

    private func isItemCurrentlyPlaying(_ item: SpotlightSearchItem) -> Bool {
        guard player.isPlaying, let current = player.currentTrack else { return false }
        if let track = item.playableTrack, track.id == current.id {
            return true
        }
        if let playlist = item.playablePlaylist,
           controller.appStore?.activeListeningPlaylistID == playlist.id {
            return playlist.tracks.contains { $0.url == current.id }
        }
        return false
    }

    private var emptyResultsView: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .light))
                .foregroundColor(.tertiaryText)
            Text(emptyMessage)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 20)
    }

    private var emptyMessage: String {
        if controller.query.isEmpty && controller.selectedGenres.isEmpty {
            return "Start typing to search your studio"
        }
        if controller.query.isEmpty {
            return "No projects tagged \(controller.selectedGenres.joined(separator: ", "))"
        }
        return "No results for \"\(controller.query)\""
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        let hasParentProject = controller.selectedItem?.parentProject != nil
        return HStack(spacing: hasParentProject ? 10 : 14) {
            if controller.isActionMenuPresented {
                footerHint(key: "↑↓", label: "Choose")
                footerHint(key: "1–\(controller.pendingActions.count)", label: "Pick")
                footerHint(key: "↩", label: "Confirm")
                footerHint(key: "Esc", label: "Back")
            } else {
                footerHint(key: "↑↓", label: "Navigate")
                footerHint(key: "↩", label: "Open")
                footerHint(key: "⌥↩", label: "Play")
                if hasParentProject {
                    footerHint(key: "⇧↩", label: "Project")
                }
                footerHint(key: "⌘↩", label: "Finder")
                footerHint(key: "⇥", label: "Filter")
            }
            Spacer()
            Button {
                controller.onRequestDismiss?(false, false)
                NSApp.activate(ignoringOtherApps: true)
                controller.openSettingsAction?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 9.5))
                    Text("Shortcut")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundColor(.tertiaryText)
            }
            .buttonStyle(.plain)
            .help("Change Spotlight shortcut in Settings")
        }
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(Color.elevatedBg.opacity(0.6))
    }

    private func footerHint(key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(.secondaryText)
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1.5)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(.tertiaryText)
        }
    }
}
