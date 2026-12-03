import SwiftUI

struct GenreTagFlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + rowSpacing
                rowHeight = 0
            }
            measuredWidth = max(measuredWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(
            width: proposal.width ?? measuredWidth,
            height: subviews.isEmpty ? 0 : currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct ProjectGenrePill: View {
    let genre: String
    var count: Int? = nil
    var isSelected: Bool = false
    var compact: Bool = false
    var onRemove: (() -> Void)? = nil
    var onTap: (() -> Void)? = nil

    private var tint: Color {
        Color(hex: ProjectGenreCatalog.accentHex(for: genre))
    }

    var body: some View {
        let content = HStack(spacing: compact ? 4 : 5) {
            Circle()
                .fill(isSelected ? Color.white : tint)
                .frame(width: compact ? 4.5 : 5.5, height: compact ? 4.5 : 5.5)

            Text(genre)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                .foregroundColor(isSelected ? .white : .primaryText)
                .lineLimit(1)

            if let count {
                Text("\(count)")
                    .font(.system(size: compact ? 8.5 : 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isSelected ? .white.opacity(0.85) : .tertiaryText)
            }

            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: compact ? 7.5 : 8, weight: .bold))
                        .foregroundColor(isSelected ? .white.opacity(0.85) : .secondaryText)
                        .padding(2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove \(genre)")
            }
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2.5 : 4)
        .background(
            Capsule().fill(isSelected ? tint : tint.opacity(0.14))
        )
        .overlay(
            Capsule().stroke(isSelected ? tint : tint.opacity(0.32), lineWidth: 0.7)
        )

        if let onTap {
            Button(action: onTap) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }
}

struct ProjectGenreEditorView: View {
    let project: Project
    var emptyLabel: String = "Add genre"
    var singleRow: Bool = false
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @State private var showPopover = false

    private var genres: [String] {
        metadataStore.genres(for: project)
    }

    var body: some View {
        Group {
            if singleRow {
                HStack(spacing: 6) {
                    tagContent
                }
            } else {
                GenreTagFlowLayout(spacing: 6, rowSpacing: 6) {
                    tagContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var tagContent: some View {
        ForEach(genres, id: \.self) { genre in
            ProjectGenrePill(
                genre: genre,
                compact: singleRow,
                onRemove: { metadataStore.removeGenre(genre, for: project) },
                onTap: { showPopover = true }
            )
        }

        Button {
            showPopover.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                Text(genres.isEmpty ? emptyLabel : "Genre")
                    .font(.system(size: singleRow ? 10 : 10.5, weight: .medium))
            }
            .foregroundColor(.secondaryText)
            .padding(.horizontal, singleRow ? 7 : 8)
            .padding(.vertical, singleRow ? 3 : 4)
            .background(Color.elevatedBg, in: Capsule())
            .overlay(Capsule().stroke(Color.subtleBorder, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .help("Add or edit genres for \(project.name)")
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            ProjectGenrePopoverContent(project: project)
                .environmentObject(metadataStore)
        }
    }
}

struct BrowserRowGenresCell: View {
    let project: Project
    var maxVisible: Int = 2
    var isRowHovered: Bool = false
    var showWhenEmpty: Bool = true
    var onFilterGenre: ((String) -> Void)? = nil

    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @State private var showPopover = false
    @State private var isHovered = false

    private var genres: [String] {
        metadataStore.genres(for: project)
    }

    private var showAddAffordance: Bool {
        isHovered || isRowHovered || showPopover
    }

    var body: some View {
        HStack(spacing: 4) {
            if genres.isEmpty {
                if showWhenEmpty {
                    Button {
                        showPopover = true
                    } label: {
                        HStack(spacing: 3) {
                            if showAddAffordance {
                                Image(systemName: "plus")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("Genre")
                                    .font(.system(size: 9.5, weight: .medium))
                            } else {
                                Text("—")
                                    .font(.system(size: 11, design: .monospaced))
                            }
                        }
                        .foregroundColor(showAddAffordance ? .secondaryText : .tertiaryText)
                        .padding(.horizontal, showAddAffordance ? 6 : 0)
                        .padding(.vertical, showAddAffordance ? 2 : 0)
                        .background(
                            Capsule().fill(showAddAffordance ? Color.white.opacity(0.06) : Color.clear)
                        )
                        .overlay(
                            Capsule().stroke(showAddAffordance ? Color.subtleBorder : Color.clear, lineWidth: 0.6)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ForEach(genres.prefix(maxVisible), id: \.self) { genre in
                    ProjectGenrePill(
                        genre: genre,
                        compact: true,
                        onTap: {
                            if let onFilterGenre, NSEvent.modifierFlags.contains(.option) {
                                onFilterGenre(genre)
                            } else {
                                showPopover = true
                            }
                        }
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }

                if genres.count > maxVisible {
                    Button {
                        showPopover = true
                    } label: {
                        Text("+\(genres.count - maxVisible)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.tertiaryText)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showPopover = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.secondaryText)
                        .frame(width: 16, height: 16)
                        .background(Color.white.opacity(0.06), in: Circle())
                        .opacity(showAddAffordance ? 1 : 0)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(showAddAffordance)

                Button {
                    showPopover = true
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            ProjectGenrePopoverContent(project: project)
                .environmentObject(metadataStore)
        }
        .help(helpText)
    }

    private var helpText: String {
        if genres.isEmpty {
            return "Click to add genres"
        }
        let joined = genres.joined(separator: ", ")
        return onFilterGenre == nil
            ? "\(joined) — click to edit genres"
            : "\(joined) — click to edit genres (⌥-click a tag to filter)"
    }
}

struct ProjectGenrePopoverContent: View {
    let project: Project
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @State private var inputText = ""
    @FocusState private var isInputFocused: Bool

    private var currentGenres: [String] {
        metadataStore.genres(for: project)
    }

    private var libraryGenres: [(genre: String, count: Int)] {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        return metadataStore.genreCounts(among: AppStore.shared?.projects)
            .filter { entry in
                trimmed.isEmpty || entry.genre.localizedCaseInsensitiveContains(trimmed)
            }
    }

    private var suggestedGenres: [String] {
        let usedLower = Set(libraryGenres.map { $0.genre.lowercased() })
        return metadataStore.suggestedGenres(for: inputText, excluding: currentGenres)
            .filter { !usedLower.contains($0.lowercased()) }
    }

    private var canAddTyped: Bool {
        !ProjectGenreCatalog.splitGenreInput(inputText).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.accent)
                Text("Genres & Tags")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primaryText)
                Spacer()
                if !currentGenres.isEmpty {
                    Text("\(currentGenres.count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.tertiaryText)
                }
            }

            HStack(spacing: 6) {
                TextField("Add genre (e.g. Rock, Indie)…", text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isInputFocused)
                    .onSubmit(commitTypedGenres)

                Button("Add", action: commitTypedGenres)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(canAddTyped ? .accent : .tertiaryText)
                    .disabled(!canAddTyped)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.subtleBorder, lineWidth: 0.7))

            if !currentGenres.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ASSIGNED")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(.tertiaryText)

                    GenreTagFlowLayout(spacing: 5, rowSpacing: 5) {
                        ForEach(currentGenres, id: \.self) { genre in
                            ProjectGenrePill(
                                genre: genre,
                                isSelected: true,
                                onRemove: { metadataStore.removeGenre(genre, for: project) },
                                onTap: { metadataStore.removeGenre(genre, for: project) }
                            )
                        }
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !libraryGenres.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("IN YOUR LIBRARY")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(.tertiaryText)

                            GenreTagFlowLayout(spacing: 5, rowSpacing: 5) {
                                ForEach(libraryGenres, id: \.genre) { item in
                                    let assigned = currentGenres.contains {
                                        $0.lowercased() == item.genre.lowercased()
                                    }
                                    ProjectGenrePill(
                                        genre: item.genre,
                                        count: item.count,
                                        isSelected: assigned,
                                        onTap: { metadataStore.toggleGenre(item.genre, for: project) }
                                    )
                                }
                            }
                        }
                    }

                    if !suggestedGenres.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("SUGGESTED GENRES")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(.tertiaryText)

                            GenreTagFlowLayout(spacing: 5, rowSpacing: 5) {
                                ForEach(suggestedGenres.prefix(24), id: \.self) { genre in
                                    ProjectGenrePill(
                                        genre: genre,
                                        onTap: { metadataStore.addGenre(genre, for: project) }
                                    )
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 190)
        }
        .padding(14)
        .frame(width: 310)
        .background(Color.surfaceBg)
        .onAppear {
            DispatchQueue.main.async {
                isInputFocused = true
            }
        }
    }

    private func commitTypedGenres() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        metadataStore.addGenre(trimmed, for: project)
        inputText = ""
    }
}

struct SearchGenreTagPopupBar: View {
    @Binding var selectedGenres: [String]
    @Binding var matchMode: GenreFilterMatchMode
    let suggestions: [(genre: String, count: Int)]
    let query: String
    var horizontalPadding: CGFloat = 14
    var onSelectSuggestion: (String) -> Void
    var onRemoveSelected: (String) -> Void
    var onClearAll: () -> Void

    private var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "tag.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(selectedGenres.isEmpty ? "GENRES" : "TAGGED")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                }
                .foregroundColor(selectedGenres.isEmpty ? .tertiaryText : .accent)

                ForEach(selectedGenres, id: \.self) { genre in
                    ProjectGenrePill(
                        genre: genre,
                        isSelected: true,
                        compact: true,
                        onRemove: { onRemoveSelected(genre) },
                        onTap: { onRemoveSelected(genre) }
                    )
                }

                if selectedGenres.count >= 2 {
                    Button {
                        matchMode = matchMode == .any ? .all : .any
                    } label: {
                        Text(matchMode == .any ? "Match: Any" : "Match: All")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.elevatedBg, in: Capsule())
                            .overlay(Capsule().stroke(Color.subtleBorder, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(matchMode == .any
                          ? "Showing projects with any selected genre (click for All)"
                          : "Showing projects with all selected genres (click for Any)")
                }

                if !selectedGenres.isEmpty && !suggestions.isEmpty {
                    Rectangle()
                        .fill(Color.divider)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 2)
                }

                ForEach(suggestions.prefix(12), id: \.genre) { item in
                    ProjectGenrePill(
                        genre: item.genre,
                        count: item.count,
                        isSelected: false,
                        compact: true,
                        onTap: { onSelectSuggestion(item.genre) }
                    )
                    .help("Filter by \(item.genre) (\(item.count) project\(item.count == 1 ? "" : "s"))")
                }

                if !selectedGenres.isEmpty {
                    Button("Clear") {
                        onClearAll()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.tertiaryText)
                    .padding(.leading, 2)
                } else if suggestions.isEmpty && hasQuery {
                    Text("No matching genre tags")
                        .font(.system(size: 10))
                        .foregroundColor(.tertiaryText)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 6)
        }
        .background(Color.sidebarBg.opacity(0.45))
    }
}
