import Foundation

enum ProjectKeyAccidental: String, CaseIterable, Identifiable {
    case flat = "♭"
    case natural = ""
    case sharp = "♯"

    var id: String { rawValue }
    var pickerTitle: String { self == .natural ? "♮" : rawValue }
    var spokenTitle: String {
        switch self {
        case .flat: return "Flat"
        case .natural: return "Natural"
        case .sharp: return "Sharp"
        }
    }
}

enum ProjectKeyMode: String, CaseIterable, Identifiable {
    case major
    case minor
    case dorian
    case mixolydian
    case lydian
    case phrygian
    case locrian
    case wholeTone = "whole tone"
    case halfWholeDiminished = "half-whole diminished"
    case wholeHalfDiminished = "whole-half diminished"
    case minorBlues = "minor blues"
    case minorPentatonic = "minor pentatonic"
    case majorPentatonic = "major pentatonic"
    case harmonicMinor = "harmonic minor"
    case harmonicMajor = "harmonic major"
    case dorianSharpFour = "dorian #4"
    case phrygianDominant = "phrygian dominant"
    case melodicMinor = "melodic minor"
    case lydianAugmented = "lydian augmented"
    case lydianDominant = "lydian dominant"
    case superLocrian = "super locrian"
    case eightToneSpanish = "8-tone spanish"
    case bhairav
    case hungarianMinor = "hungarian minor"
    case hirajoshi
    case inSen = "in-sen"
    case iwato
    case kumoi
    case pelogSelisir = "pelog selisir"
    case pelogTembung = "pelog tembung"
    case messiaenThree = "messiaen 3"
    case messiaenFour = "messiaen 4"
    case messiaenFive = "messiaen 5"
    case messiaenSix = "messiaen 6"
    case messiaenSeven = "messiaen 7"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .halfWholeDiminished: return "Half-whole Dim."
        case .wholeHalfDiminished: return "Whole-half Dim."
        case .dorianSharpFour: return "Dorian #4"
        case .eightToneSpanish: return "8-Tone Spanish"
        case .inSen: return "In-Sen"
        default: return rawValue.capitalized
        }
    }
    var storedTitle: String {
        switch self {
        case .dorianSharpFour: return "Dorian #4"
        case .eightToneSpanish: return "8-Tone Spanish"
        case .inSen: return "In-Sen"
        default: return rawValue.capitalized
        }
    }
    var compactTitle: String { title }
}

struct ProjectMusicalKeySelection: Equatable {
    var note: String
    var accidental: ProjectKeyAccidental
    var mode: ProjectKeyMode

    var displayName: String { "\(note)\(accidental.rawValue) \(mode.storedTitle)" }
}

enum ProjectMusicalKeys {
    static let notes = ["C", "D", "E", "F", "G", "A", "B"]

    static func selection(from storedValue: String?) -> ProjectMusicalKeySelection? {
        guard let storedValue else { return nil }
        let trimmed = storedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = trimmed.lowercased()
        guard let mode = ProjectKeyMode.allCases
            .sorted(by: { $0.rawValue.count > $1.rawValue.count })
            .first(where: { lowercased.hasSuffix(" \($0.rawValue)") }) else {
            return nil
        }

        let root = String(trimmed.dropLast(mode.rawValue.count + 1))
            .components(separatedBy: "/")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let noteCharacter = root.first else { return nil }
        let note = String(noteCharacter).uppercased()
        guard notes.contains(note) else { return nil }

        let accidental: ProjectKeyAccidental
        if root.contains("♭") || root.dropFirst().lowercased().hasPrefix("b") {
            accidental = .flat
        } else if root.contains("♯") || root.contains("#") {
            accidental = .sharp
        } else {
            accidental = .natural
        }
        return ProjectMusicalKeySelection(note: note, accidental: accidental, mode: mode)
    }
}

enum ProjectRating: String, Codable, CaseIterable, Identifiable {
    case s = "S", a = "A", b = "B", c = "C", d = "D", f = "F"
    var id: String { rawValue }
}

enum ProjectPriority: Int, Codable, CaseIterable, Identifiable {
    case p1 = 1, p2, p3, p4, p5
    var id: Int { rawValue }
    var title: String { "P\(rawValue)" }
}

enum ProjectKind: String, Codable, CaseIterable, Identifiable {
    case personal = "Personal"
    case client = "Client"
    var id: String { rawValue }
}

enum ProductionPhase: String, Codable, CaseIterable, Identifiable {
    case sketching = "SKETCHING"
    case producing = "PRODUCING"
    case mixing = "MIXING"
    case masteringPolishing = "MASTERING / POLISHING"

    var id: String { rawValue }
    var title: String { rawValue }

    var shortTitle: String {
        switch self {
        case .sketching: return "Sketch"
        case .producing: return "Produce"
        case .mixing: return "Mix"
        case .masteringPolishing: return "Master"
        }
    }

    var icon: String {
        switch self {
        case .sketching: return "pencil.and.outline"
        case .producing: return "waveform.badge.plus"
        case .mixing: return "slider.vertical.3"
        case .masteringPolishing: return "sparkles"
        }
    }

    var suggestedTasks: [String] {
        switch self {
        case .sketching:
            return ["Melody / topline idea", "Chord progression", "Drum rhythm skeleton", "Sound palette choice"]
        case .producing:
            return ["Intro to drop build", "Drum fills & transitions", "Second verse variation", "FX sweeps & impacts"]
        case .mixing:
            return ["Vocal EQ & de-ess", "Kick & bass low-end mono", "Reverb / delay space", "Automation rides"]
        case .masteringPolishing:
            return ["Target LUFS & true peak", "Car & phone speaker check", "Export full WAV & stems", "Client preview review"]
        }
    }
}

enum ClientWorkflowScope: String, Codable, CaseIterable, Identifiable {
    case full = "Full Production"
    case mixAndMaster = "Mixing & Mastering"
    case masteringOnly = "Mastering Only"

    var id: String { rawValue }
    var title: String { rawValue }

    var allowedPhases: [ProductionPhase] {
        switch self {
        case .full:
            return [.sketching, .producing, .mixing, .masteringPolishing]
        case .mixAndMaster:
            return [.mixing, .masteringPolishing]
        case .masteringOnly:
            return [.masteringPolishing]
        }
    }
}

enum AudioServiceType: String, Codable, CaseIterable, Identifiable {
    case mixing = "Mixing"
    case mastering = "Mastering"
    case stemMastering = "Stem Mastering"
    case production = "Production"
    case recording = "Recording"
    var id: String { rawValue }
}

struct DeliverableItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var isCompleted: Bool = false

    static let standardMixMasterDeliverables: [DeliverableItem] = [
        DeliverableItem(title: "Main Mix (24/48k WAV)"),
        DeliverableItem(title: "Streaming Master (-14 LUFS)"),
        DeliverableItem(title: "Club / Loud Master"),
        DeliverableItem(title: "Instrumental"),
        DeliverableItem(title: "Acapella"),
        DeliverableItem(title: "TV Track (Lead Muted)"),
        DeliverableItem(title: "Clean / Radio Edit"),
        DeliverableItem(title: "Stems / Multitracks")
    ]
}

struct ProjectRevisionItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var timestampSeconds: Double? = nil
    var timestampLabel: String? = nil
    var text: String
    var isResolved: Bool = false
    var createdDate: Date = Date()
}

struct ProjectMetadata: Codable {
    var rating: ProjectRating? = nil
    var priority: ProjectPriority? = nil
    var musicalKey: String? = nil
    var projectKind: ProjectKind? = nil
    var clientName: String? = nil
    var serviceType: AudioServiceType? = nil
    var clientWorkflowScope: ClientWorkflowScope? = nil
    var productionPhase: ProductionPhase? = nil
    var targetDeadline: Date? = nil
    var dropboxFolderPath: String? = nil
    var dropboxShareLink: String? = nil
    var targetLUFS: Double? = nil
    var manualDeliverables: [DeliverableItem]? = nil
    var revisions: [ProjectRevisionItem]? = nil
    var personalCategory: String? = nil
    var genres: [String]? = nil
}

enum GenreFilterMatchMode: String, CaseIterable, Identifiable {
    case any = "Any"
    case all = "All"

    var id: String { rawValue }
}

enum ProjectGenreCatalog {
    static let starterGenres: [String] = [
        "Rock", "Indie", "Pop", "Electronic", "House", "Techno",
        "Hip-Hop", "Trap", "R&B", "Soul", "Funk", "Jazz",
        "Blues", "Folk", "Acoustic", "Ambient", "Lo-Fi", "Metal",
        "Punk", "Alternative", "Synthwave", "Drum & Bass", "Dubstep",
        "Latin", "Afrobeats", "Reggae", "Classical", "Cinematic",
        "Experimental", "Dance", "Disco", "Country"
    ]

    static func normalizeGenre(_ raw: String) -> String? {
        let collapsed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    static func splitGenreInput(_ raw: String) -> [String] {
        raw
            .components(separatedBy: CharacterSet(charactersIn: ",\n;"))
            .compactMap(normalizeGenre)
    }

    static func deduplicated(_ genres: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in genres {
            guard let normalized = normalizeGenre(raw) else { continue }
            let key = normalized.lowercased()
            if seen.insert(key).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    static func merged(_ existing: [String], adding newGenres: [String], knownPalette: [String] = []) -> [String] {
        var canonicalByLower: [String: String] = [:]
        for item in starterGenres + knownPalette + existing {
            canonicalByLower[item.lowercased()] = item
        }
        var result = deduplicated(existing)
        var seen = Set(result.map { $0.lowercased() })
        for raw in newGenres {
            guard let normalized = normalizeGenre(raw) else { continue }
            let lower = normalized.lowercased()
            guard seen.insert(lower).inserted else { continue }
            result.append(canonicalByLower[lower] ?? normalized)
        }
        return result
    }

    static func matchesSelectedGenres(
        projectGenres: [String],
        selectedGenres: [String],
        matchMode: GenreFilterMatchMode
    ) -> Bool {
        let normalizedSelected = deduplicated(selectedGenres).map { $0.lowercased() }
        guard !normalizedSelected.isEmpty else { return true }
        let projectSet = Set(projectGenres.compactMap(normalizeGenre).map { $0.lowercased() })
        switch matchMode {
        case .any:
            return normalizedSelected.contains(where: { projectSet.contains($0) })
        case .all:
            return normalizedSelected.allSatisfy { projectSet.contains($0) }
        }
    }

    static func matchesSearchQuery(
        projectName: String,
        projectGenres: [String],
        query: String
    ) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if projectName.localizedCaseInsensitiveContains(trimmed) {
            return true
        }
        if projectGenres.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }) {
            return true
        }
        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard tokens.count > 1 else { return false }
        let combined = ([projectName] + projectGenres).joined(separator: " ").lowercased()
        return tokens.allSatisfy { combined.contains($0) }
    }

    static func accentHex(for genre: String) -> String {
        let palette = [
            "F97316", // orange
            "38BDF8", // sky
            "A78BFA", // violet
            "34D399", // emerald
            "F472B6", // pink
            "FBBF24", // amber
            "60A5FA", // blue
            "FB7185", // rose
            "2DD4BF", // teal
            "C084FC"  // purple
        ]
        let lower = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var hash: UInt64 = 5381
        for byte in lower.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }
}

@MainActor
final class ProjectMetadataStore: ObservableObject {
    static weak var shared: ProjectMetadataStore?
    @Published private var values: [String: ProjectMetadata] = [:]
    private let fileURL: URL

    init(fileURL: URL? = nil, registerShared: Bool = true) {
        if let fileURL {
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let directory = support.appendingPathComponent("Backstage", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.fileURL = directory.appendingPathComponent("project-metadata.json")
        }
        if let data = try? Data(contentsOf: self.fileURL),
           let saved = try? JSONDecoder().decode([String: ProjectMetadata].self, from: data) {
            values = saved
        }
        if registerShared {
            Self.shared = self
        }
    }

    func metadata(for project: Project) -> ProjectMetadata {
        values[project.folderURL.path] ?? ProjectMetadata()
    }

    func genres(for project: Project) -> [String] {
        values[project.folderURL.path]?.genres ?? []
    }

    func setGenres(_ genres: [String], for project: Project) {
        let cleaned = ProjectGenreCatalog.deduplicated(genres)
        update(project) { $0.genres = cleaned.isEmpty ? nil : cleaned }
    }

    func addGenre(_ rawInput: String, for project: Project) {
        let newTags = ProjectGenreCatalog.splitGenreInput(rawInput)
        guard !newTags.isEmpty else { return }
        let known = allUsedGenreNames()
        update(project) { meta in
            let merged = ProjectGenreCatalog.merged(meta.genres ?? [], adding: newTags, knownPalette: known)
            meta.genres = merged.isEmpty ? nil : merged
        }
    }

    func removeGenre(_ genre: String, for project: Project) {
        let target = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        update(project) { meta in
            let remaining = (meta.genres ?? []).filter { $0.lowercased() != target }
            meta.genres = remaining.isEmpty ? nil : remaining
        }
    }

    func toggleGenre(_ genre: String, for project: Project) {
        let target = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let current = genres(for: project)
        if current.contains(where: { $0.lowercased() == target }) {
            removeGenre(genre, for: project)
        } else {
            addGenre(genre, for: project)
        }
    }

    func allUsedGenreNames() -> [String] {
        genreCounts(among: nil).map(\.genre)
    }

    func genreCounts(among projects: [Project]?) -> [(genre: String, count: Int)] {
        var countsByLower: [String: (label: String, count: Int)] = [:]
        let genreLists: [[String]]
        if let projects {
            genreLists = projects.map { genres(for: $0) }
        } else {
            genreLists = values.values.compactMap(\.genres)
        }

        for list in genreLists {
            let uniqueForProject = ProjectGenreCatalog.deduplicated(list)
            for genre in uniqueForProject {
                let lower = genre.lowercased()
                if var existing = countsByLower[lower] {
                    existing.count += 1
                    countsByLower[lower] = existing
                } else {
                    countsByLower[lower] = (genre, 1)
                }
            }
        }

        return countsByLower.values
            .map { (genre: $0.label, count: $0.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.genre.localizedCaseInsensitiveCompare(rhs.genre) == .orderedAscending
            }
    }

    func matchingUsedGenres(
        for query: String,
        among projects: [Project]?,
        excluding selected: [String] = []
    ) -> [(genre: String, count: Int)] {
        let excludedLower = Set(selected.compactMap(ProjectGenreCatalog.normalizeGenre).map { $0.lowercased() })
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let used = genreCounts(among: projects).filter { !excludedLower.contains($0.genre.lowercased()) }
        guard !trimmed.isEmpty else { return used }

        return used
            .filter { entry in
                if entry.genre.localizedCaseInsensitiveContains(trimmed) { return true }
                return tokens.contains { token in
                    token.count >= 2 && entry.genre.localizedCaseInsensitiveContains(token)
                }
            }
            .sorted { lhs, rhs in
                let lowerQuery = trimmed.lowercased()
                let lExact = lhs.genre.lowercased() == lowerQuery
                let rExact = rhs.genre.lowercased() == lowerQuery
                if lExact != rExact { return lExact }
                let lPrefix = lhs.genre.lowercased().hasPrefix(lowerQuery)
                let rPrefix = rhs.genre.lowercased().hasPrefix(lowerQuery)
                if lPrefix != rPrefix { return lPrefix }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.genre.localizedCaseInsensitiveCompare(rhs.genre) == .orderedAscending
            }
    }

    func suggestedGenres(for query: String, excluding current: [String]) -> [String] {
        let excluded = Set(current.compactMap(ProjectGenreCatalog.normalizeGenre).map { $0.lowercased() })
        let used = allUsedGenreNames()
        let pool = ProjectGenreCatalog.merged(used, adding: ProjectGenreCatalog.starterGenres)
            .filter { !excluded.contains($0.lowercased()) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return pool }
        return pool
            .filter { $0.localizedCaseInsensitiveContains(trimmed) }
            .sorted { lhs, rhs in
                let lower = trimmed.lowercased()
                let lPrefix = lhs.lowercased().hasPrefix(lower)
                let rPrefix = rhs.lowercased().hasPrefix(lower)
                if lPrefix != rPrefix { return lPrefix }
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
    }

    func setRating(_ rating: ProjectRating?, for project: Project) {
        update(project) { $0.rating = rating }
    }

    func setPriority(_ priority: ProjectPriority?, for project: Project) {
        update(project) { $0.priority = priority }
    }

    func setMusicalKey(_ key: String?, for project: Project) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        update(project) { $0.musicalKey = trimmed.isEmpty ? nil : trimmed }
    }

    func setProjectKind(_ kind: ProjectKind?, for project: Project) {
        update(project) { $0.projectKind = kind }
    }

    func setClientName(_ name: String?, for project: Project) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        update(project) { $0.clientName = trimmed.isEmpty ? nil : trimmed }
    }

    func setPersonalCategory(_ category: String?, for project: Project) {
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        update(project) { $0.personalCategory = trimmed.isEmpty ? nil : trimmed }
    }

    func setPersonalCategory(_ category: String?, forPath path: String) {
        var meta = values[path] ?? ProjectMetadata()
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        meta.personalCategory = trimmed.isEmpty ? nil : trimmed
        values[path] = meta
        save()
    }

    func setServiceType(_ type: AudioServiceType?, for project: Project) {
        update(project) { $0.serviceType = type }
    }

    func setProductionPhase(_ phase: ProductionPhase?, for project: Project) {
        update(project) { $0.productionPhase = phase }
    }

    func setClientWorkflowScope(_ scope: ClientWorkflowScope?, for project: Project) {
        update(project) { $0.clientWorkflowScope = scope }
    }

    func effectiveClientScope(for project: Project) -> ClientWorkflowScope {
        let meta = metadata(for: project)
        if let explicit = meta.clientWorkflowScope {
            return explicit
        }
        if let service = meta.serviceType {
            switch service {
            case .mastering, .stemMastering:
                return .masteringOnly
            case .mixing:
                return .mixAndMaster
            default:
                return .full
            }
        }
        return .full
    }

    func effectivePhases(for project: Project) -> [ProductionPhase] {
        let meta = metadata(for: project)
        if meta.projectKind == .client {
            return effectiveClientScope(for: project).allowedPhases
        } else {
            return ProductionPhase.allCases
        }
    }

    func advanceToNextPhase(for project: Project) {
        let available = effectivePhases(for: project)
        guard !available.isEmpty else { return }
        let current = metadata(for: project).productionPhase
        if let current, let idx = available.firstIndex(of: current) {
            let nextIdx = (idx + 1) % available.count
            setProductionPhase(available[nextIdx], for: project)
        } else {
            setProductionPhase(available.first, for: project)
        }
    }

    func setTargetDeadline(_ date: Date?, for project: Project) {
        update(project) { $0.targetDeadline = date }
    }

    func setDropboxFolderPath(_ path: String?, for project: Project) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        update(project) { $0.dropboxFolderPath = trimmed.isEmpty ? nil : trimmed }
    }

    func setDropboxShareLink(_ link: String?, for project: Project) {
        let trimmed = link?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        update(project) { $0.dropboxShareLink = trimmed.isEmpty ? nil : trimmed }
    }

    func setTargetLUFS(_ lufs: Double?, for project: Project) {
        update(project) { $0.targetLUFS = lufs }
    }

    func setDeliverables(_ items: [DeliverableItem], for project: Project) {
        update(project) { $0.manualDeliverables = items }
    }

    func toggleDeliverable(_ id: UUID, for project: Project) {
        update(project) { meta in
            var items = meta.manualDeliverables ?? DeliverableItem.standardMixMasterDeliverables
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].isCompleted.toggle()
                meta.manualDeliverables = items
            }
        }
    }

    func addDeliverable(title: String, for project: Project) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(project) { meta in
            var items = meta.manualDeliverables ?? DeliverableItem.standardMixMasterDeliverables
            items.append(DeliverableItem(title: trimmed))
            meta.manualDeliverables = items
        }
    }

    func deleteDeliverable(_ id: UUID, for project: Project) {
        update(project) { meta in
            var items = meta.manualDeliverables ?? DeliverableItem.standardMixMasterDeliverables
            items.removeAll { $0.id == id }
            meta.manualDeliverables = items
        }
    }

    func setRevisions(_ items: [ProjectRevisionItem], for project: Project) {
        update(project) { $0.revisions = items }
    }

    func addRevision(text: String, timestampSeconds: Double? = nil, timestampLabel: String? = nil, for project: Project) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(project) { meta in
            var list = meta.revisions ?? []
            list.append(ProjectRevisionItem(
                timestampSeconds: timestampSeconds,
                timestampLabel: timestampLabel,
                text: trimmed,
                isResolved: false
            ))
            meta.revisions = list
        }
    }

    func toggleRevision(_ id: UUID, for project: Project) {
        update(project) { meta in
            var list = meta.revisions ?? []
            if let idx = list.firstIndex(where: { $0.id == id }) {
                list[idx].isResolved.toggle()
                meta.revisions = list
            }
        }
    }

    func deleteRevision(_ id: UUID, for project: Project) {
        update(project) { meta in
            var list = meta.revisions ?? []
            list.removeAll { $0.id == id }
            meta.revisions = list
        }
    }

    func migratePath(from oldPath: String, to newPath: String) {
        guard let meta = values.removeValue(forKey: oldPath) else { return }
        values[newPath] = meta
        save()
    }

    func setProjectKind(_ kind: ProjectKind?, forPath path: String) {
        var meta = values[path] ?? ProjectMetadata()
        meta.projectKind = kind
        values[path] = meta
        save()
    }

    func setClientName(_ name: String?, forPath path: String) {
        var meta = values[path] ?? ProjectMetadata()
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        meta.clientName = trimmed.isEmpty ? nil : trimmed
        values[path] = meta
        save()
    }

    private func update(_ project: Project, change: (inout ProjectMetadata) -> Void) {
        var metadata = self.metadata(for: project)
        change(&metadata)
        values[project.folderURL.path] = metadata
        save()
    }

    private func save() {
        if Self.shared === self {
            AppStore.shared?.invalidateFilteredProjectsCache()
        }
        guard let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
