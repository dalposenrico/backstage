import Foundation
import AppKit
import AVFoundation
import SwiftUI

// MARK: - Cover Presets & Style

struct ListeningGradientPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let colorsHex: [String]

    var colors: [Color] {
        colorsHex.map { Color(hex: $0) }
    }

    static let presets: [ListeningGradientPreset] = [
        ListeningGradientPreset(id: "obsidian", name: "Obsidian", colorsHex: ["1C1E24", "2D323D"]),
        ListeningGradientPreset(id: "lavender", name: "Lavender Mist", colorsHex: ["C9BEE8", "9F93C9"]),
        ListeningGradientPreset(id: "cobalt", name: "Dreamy Glow", colorsHex: ["60D2E8", "685CE0"]),
        ListeningGradientPreset(id: "chrome", name: "Brushed Chrome", colorsHex: ["9BA4B5", "394867"]),
        ListeningGradientPreset(id: "acid", name: "Acid Yellow", colorsHex: ["F6FF00", "D5E600"]),
        ListeningGradientPreset(id: "sunset", name: "Amber Dusk", colorsHex: ["F5B08B", "C96B4B"]),
        ListeningGradientPreset(id: "mint", name: "Sage Gradient", colorsHex: ["A8E6CF", "E295A8"]),
        ListeningGradientPreset(id: "midnight", name: "Midnight Blue", colorsHex: ["173A42", "29344D"])
    ]

    static func preset(for id: String) -> ListeningGradientPreset {
        presets.first { $0.id == id } ?? presets[0]
    }

    static func deterministicID(for seed: String) -> String {
        let index = abs(seed.hashValue) % presets.count
        return presets[index].id
    }
}

struct ListeningCoverStyle: Codable, Hashable {
    var imageFilename: String?
    var gradientID: String
    var cropPosition: ArtworkCropPosition

    init(
        imageFilename: String? = nil,
        gradientID: String = "obsidian",
        cropPosition: ArtworkCropPosition = .center
    ) {
        self.imageFilename = imageFilename
        self.gradientID = gradientID
        self.cropPosition = cropPosition
    }
}

// MARK: - Listening Models

struct ListeningFolder: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var parentFolderID: UUID?
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        parentFolderID: UUID? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.parentFolderID = parentFolderID
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct ListeningTrack: Identifiable, Codable, Hashable {
    let id: UUID
    var filePath: String
    var customTitle: String?
    var linkedProjectPath: String?
    var notes: String
    var customBpm: Double?
    var customKey: String?
    var cachedDuration: TimeInterval?
    var isFavorite: Bool
    var addedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, filePath, customTitle, linkedProjectPath, notes
        case customBpm, customKey, cachedDuration, isFavorite, addedAt
    }

    init(
        id: UUID = UUID(),
        filePath: String,
        customTitle: String? = nil,
        linkedProjectPath: String? = nil,
        notes: String = "",
        customBpm: Double? = nil,
        customKey: String? = nil,
        cachedDuration: TimeInterval? = nil,
        isFavorite: Bool = false,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.filePath = filePath
        self.customTitle = customTitle
        self.linkedProjectPath = linkedProjectPath
        self.notes = notes
        self.customBpm = customBpm
        self.customKey = customKey
        self.cachedDuration = cachedDuration
        self.isFavorite = isFavorite
        self.addedAt = addedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        filePath = try container.decode(String.self, forKey: .filePath)
        customTitle = try container.decodeIfPresent(String.self, forKey: .customTitle)
        linkedProjectPath = try container.decodeIfPresent(String.self, forKey: .linkedProjectPath)
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        customBpm = try container.decodeIfPresent(Double.self, forKey: .customBpm)
        customKey = try container.decodeIfPresent(String.self, forKey: .customKey)
        cachedDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .cachedDuration)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        addedAt = try container.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
    }

    var url: URL {
        URL(fileURLWithPath: filePath)
    }

    var title: String {
        let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        return url.deletingPathExtension().lastPathComponent
    }

    var fileExtension: String {
        url.pathExtension.lowercased()
    }

    var fileExists: Bool {
        FileManager.default.fileExists(atPath: filePath)
    }

    var fileModificationDate: Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    var fileSizeBytes: Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    func asTrack() -> Track {
        Track(
            url: url,
            modificationDate: fileModificationDate ?? addedAt,
            creationDate: addedAt,
            relativeFolder: ""
        )
    }
}

struct ListeningPlaylist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var subtitle: String
    var folderID: UUID?
    var isPinned: Bool
    var cover: ListeningCoverStyle
    var tracks: [ListeningTrack]
    var defaultProjectPath: String?
    var ignoredAutoAddPaths: Set<String>
    var createdAt: Date
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, name, subtitle, folderID, isPinned, cover, tracks
        case defaultProjectPath, ignoredAutoAddPaths, createdAt, updatedAt
    }

    init(
        id: UUID = UUID(),
        name: String,
        subtitle: String = "",
        folderID: UUID? = nil,
        isPinned: Bool = false,
        cover: ListeningCoverStyle? = nil,
        tracks: [ListeningTrack] = [],
        defaultProjectPath: String? = nil,
        ignoredAutoAddPaths: Set<String> = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.folderID = folderID
        self.isPinned = isPinned
        self.cover = cover ?? ListeningCoverStyle(gradientID: ListeningGradientPreset.deterministicID(for: name))
        self.tracks = tracks
        self.defaultProjectPath = defaultProjectPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        self.ignoredAutoAddPaths = Set(ignoredAutoAddPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        cover = try container.decodeIfPresent(ListeningCoverStyle.self, forKey: .cover)
            ?? ListeningCoverStyle(gradientID: ListeningGradientPreset.deterministicID(for: name))
        tracks = try container.decodeIfPresent([ListeningTrack].self, forKey: .tracks) ?? []
        defaultProjectPath = try container.decodeIfPresent(String.self, forKey: .defaultProjectPath)
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let decodedIgnored = try container.decodeIfPresent([String].self, forKey: .ignoredAutoAddPaths) ?? []
        ignoredAutoAddPaths = Set(decodedIgnored.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    var totalDuration: TimeInterval {
        tracks.compactMap(\.cachedDuration).reduce(0, +)
    }

    var favoriteCount: Int {
        tracks.filter(\.isFavorite).count
    }

    func orderedTracks(prioritizingFavorites: Bool) -> [ListeningTrack] {
        guard prioritizingFavorites else { return tracks }
        return tracks.filter(\.isFavorite) + tracks.filter { !$0.isFavorite }
    }
}

enum ListeningSortOrder: String, CaseIterable, Identifiable {
    case recentlyUpdated = "Recently Updated"
    case name = "Name"
    case dateCreated = "Date Created"

    var id: String { rawValue }
}

private struct ListeningLibraryPayload: Codable {
    var folders: [ListeningFolder]
    var playlists: [ListeningPlaylist]
}

// MARK: - ListeningStore

@MainActor
final class ListeningStore: ObservableObject {
    static let supportedAudioExtensions: Set<String> = [
        "wav", "aif", "aiff", "mp3", "m4a", "flac", "aac", "ogg", "caf"
    ]

    @Published private(set) var folders: [ListeningFolder] = []
    @Published private(set) var playlists: [ListeningPlaylist] = []

    private let storageURL: URL
    private let artworkDirectory: URL
    private let imageCache = NSCache<NSURL, NSImage>()
    private var activeDurationTasks: Set<UUID> = []
    var onLibraryPersisted: (() -> Void)?

    init(storageURL: URL? = nil, artworkDirectory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Backstage", isDirectory: true)
        self.storageURL = storageURL ?? support.appendingPathComponent("listening-library.json")
        self.artworkDirectory = artworkDirectory ?? support.appendingPathComponent("Listening Artwork", isDirectory: true)

        try? FileManager.default.createDirectory(at: self.storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: self.artworkDirectory, withIntermediateDirectories: true)

        load()
        probeMissingDurations()
    }

    // MARK: - Queries

    func folder(for id: UUID) -> ListeningFolder? {
        folders.first { $0.id == id }
    }

    func playlist(for id: UUID) -> ListeningPlaylist? {
        playlists.first { $0.id == id }
    }

    func folders(in parentID: UUID?, search: String = "", sortOrder: ListeningSortOrder = .recentlyUpdated) -> [ListeningFolder] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = folders.filter { folder in
            guard folder.parentFolderID == parentID else { return false }
            if trimmed.isEmpty { return true }
            return folder.name.localizedCaseInsensitiveContains(trimmed)
        }
        return sortFolders(matching, by: sortOrder)
    }

    func playlists(in folderID: UUID?, search: String = "", sortOrder: ListeningSortOrder = .recentlyUpdated) -> [ListeningPlaylist] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = playlists.filter { playlist in
            guard playlist.folderID == folderID else { return false }
            if trimmed.isEmpty { return true }
            return playlist.name.localizedCaseInsensitiveContains(trimmed)
                || playlist.subtitle.localizedCaseInsensitiveContains(trimmed)
                || playlist.tracks.contains { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
        return sortPlaylists(matching, by: sortOrder)
    }

    func allPlaylistsSorted() -> [ListeningPlaylist] {
        sortPlaylists(playlists, by: .recentlyUpdated)
    }

    func playlists(insideFolderTree rootFolderID: UUID) -> [ListeningPlaylist] {
        var visited = Set<UUID>()
        var queue: [UUID] = [rootFolderID]
        var collected: [ListeningPlaylist] = []

        while !queue.isEmpty {
            let currentID = queue.removeFirst()
            guard !visited.contains(currentID) else { continue }
            visited.insert(currentID)
            collected.append(contentsOf: playlists.filter { $0.folderID == currentID })
            let childFolderIDs = folders.filter { $0.parentFolderID == currentID }.map(\.id)
            queue.append(contentsOf: childFolderIDs)
        }
        return collected
    }

    func randomTrackCandidate(
        preferredPlaylistID: UUID?,
        fallbackPlaylistID: UUID?,
        folderID: UUID?,
        excludingTrackID: URL?
    ) -> (playlist: ListeningPlaylist, track: Track)? {
        func pick(in candidatePlaylists: [ListeningPlaylist]) -> (playlist: ListeningPlaylist, track: Track)? {
            let existingPairs: [(playlist: ListeningPlaylist, track: Track)] = candidatePlaylists.flatMap { playlist in
                playlist.tracks.filter(\.fileExists).map { (playlist: playlist, track: $0.asTrack()) }
            }
            let pairs: [(playlist: ListeningPlaylist, track: Track)] = existingPairs.isEmpty
                ? candidatePlaylists.flatMap { playlist in playlist.tracks.map { (playlist: playlist, track: $0.asTrack()) } }
                : existingPairs
            guard !pairs.isEmpty else { return nil }
            if let excludingTrackID {
                let filtered = pairs.filter { $0.track.id != excludingTrackID }
                if let pick = filtered.randomElement() {
                    return pick
                }
            }
            return pairs.randomElement()
        }

        if let preferredPlaylistID,
           let playlist = playlist(for: preferredPlaylistID),
           let pick = pick(in: [playlist]) {
            return pick
        }
        if let fallbackPlaylistID,
           fallbackPlaylistID != preferredPlaylistID,
           let playlist = playlist(for: fallbackPlaylistID),
           let pick = pick(in: [playlist]) {
            return pick
        }
        if let folderID {
            let folderPlaylists = playlists(insideFolderTree: folderID)
            if let pick = pick(in: folderPlaylists) {
                return pick
            }
        }
        return pick(in: playlists)
    }

    func breadcrumbFolders(for folderID: UUID?) -> [ListeningFolder] {
        var chain: [ListeningFolder] = []
        var visited = Set<UUID>()
        var currentID = folderID
        while let id = currentID, !visited.contains(id), let folder = folder(for: id) {
            visited.insert(id)
            chain.append(folder)
            currentID = folder.parentFolderID
        }
        return chain.reversed()
    }

    func itemCount(in folderID: UUID) -> Int {
        let childFolders = folders.filter { $0.parentFolderID == folderID }.count
        let childPlaylists = playlists.filter { $0.folderID == folderID }.count
        return childFolders + childPlaylists
    }

    func coverPreviews(in folderID: UUID, limit: Int = 4) -> [ListeningPlaylist] {
        var collected: [ListeningPlaylist] = []
        var visitedFolderIDs = Set<UUID>()
        var queue: [UUID] = [folderID]

        while !queue.isEmpty && collected.count < limit {
            let currentID = queue.removeFirst()
            guard !visitedFolderIDs.contains(currentID) else { continue }
            visitedFolderIDs.insert(currentID)

            let directPlaylists = sortPlaylists(
                playlists.filter { $0.folderID == currentID },
                by: .recentlyUpdated
            )
            for playlist in directPlaylists {
                collected.append(playlist)
                if collected.count >= limit { break }
            }

            let childFolderIDs = sortFolders(
                folders.filter { $0.parentFolderID == currentID },
                by: .recentlyUpdated
            ).map(\.id)
            queue.append(contentsOf: childFolderIDs)
        }
        return collected
    }

    func canMoveFolder(_ folderID: UUID, toParent targetParentID: UUID?) -> Bool {
        guard let targetParentID else { return true }
        if folderID == targetParentID { return false }
        var cursor: UUID? = targetParentID
        var visited = Set<UUID>()
        while let current = cursor, !visited.contains(current) {
            if current == folderID { return false }
            visited.insert(current)
            cursor = folder(for: current)?.parentFolderID
        }
        return true
    }

    func linkedProject(for track: ListeningTrack, in projects: [Project]) -> Project? {
        if let linkedPath = track.linkedProjectPath {
            let standardized = URL(fileURLWithPath: linkedPath).standardizedFileURL.path
            if let exact = projects.first(where: { $0.folderURL.standardizedFileURL.path == standardized }) {
                return exact
            }
        }
        return Self.matchingProject(forFileURL: track.url, in: projects)
    }

    func linkedProject(forTrackURL url: URL, in projects: [Project]) -> Project? {
        let standardizedFilePath = url.standardizedFileURL.path
        for playlist in playlists {
            if let track = playlist.tracks.first(where: {
                URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == standardizedFilePath
            }), let linked = linkedProject(for: track, in: projects) {
                return linked
            }
        }
        return Self.matchingProject(forFileURL: url, in: projects)
    }

    func playlistContaining(trackURL: URL) -> ListeningPlaylist? {
        let standardized = trackURL.standardizedFileURL.path
        return playlists.first { playlist in
            playlist.tracks.contains { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == standardized }
        }
    }

    func trackMatch(forURL url: URL, preferredPlaylistID: UUID? = nil) -> (playlist: ListeningPlaylist, track: ListeningTrack)? {
        let standardized = url.standardizedFileURL.path
        if let preferredPlaylistID,
           let playlist = playlist(for: preferredPlaylistID),
           let track = playlist.tracks.first(where: {
               URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == standardized
           }) {
            return (playlist: playlist, track: track)
        }
        for playlist in playlists {
            if let track = playlist.tracks.first(where: {
                URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == standardized
            }) {
                return (playlist: playlist, track: track)
            }
        }
        return nil
    }

    static func matchingProject(forFileURL url: URL, in projects: [Project]) -> Project? {
        let fileComponents = url.standardizedFileURL.pathComponents
        var bestMatch: (project: Project, depth: Int)?
        for project in projects {
            let folderComponents = project.folderURL.standardizedFileURL.pathComponents
            guard fileComponents.count > folderComponents.count else { continue }
            if Array(fileComponents.prefix(folderComponents.count)) == folderComponents {
                if bestMatch == nil || folderComponents.count > bestMatch!.depth {
                    bestMatch = (project, folderComponents.count)
                }
            }
        }
        return bestMatch?.project
    }

    static func isSupportedAudioURL(_ url: URL) -> Bool {
        supportedAudioExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Folder CRUD

    @discardableResult
    func createFolder(name: String, parentFolderID: UUID? = nil) -> ListeningFolder {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = ListeningFolder(
            name: clean.isEmpty ? "Untitled Folder" : clean,
            parentFolderID: parentFolderID
        )
        folders.append(folder)
        persist()
        return folder
    }

    func renameFolder(_ folderID: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[idx].name = clean
        folders[idx].updatedAt = Date()
        persist()
    }

    func togglePinFolder(_ folderID: UUID) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[idx].isPinned.toggle()
        folders[idx].updatedAt = Date()
        persist()
    }

    func moveFolder(_ folderID: UUID, toParent parentID: UUID?) {
        guard canMoveFolder(folderID, toParent: parentID),
              let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[idx].parentFolderID = parentID
        folders[idx].updatedAt = Date()
        persist()
    }

    func deleteFolder(_ folderID: UUID, deleteContents: Bool = false) {
        guard let folder = folder(for: folderID) else { return }
        if deleteContents {
            let childFolderIDs = folders.filter { $0.parentFolderID == folderID }.map(\.id)
            for childID in childFolderIDs {
                deleteFolder(childID, deleteContents: true)
            }
            let childPlaylists = playlists.filter { $0.folderID == folderID }.map(\.id)
            for playlistID in childPlaylists {
                deletePlaylist(playlistID)
            }
        } else {
            for idx in folders.indices where folders[idx].parentFolderID == folderID {
                folders[idx].parentFolderID = folder.parentFolderID
            }
            for idx in playlists.indices where playlists[idx].folderID == folderID {
                playlists[idx].folderID = folder.parentFolderID
            }
        }
        folders.removeAll { $0.id == folderID }
        persist()
    }

    // MARK: - Playlist CRUD

    func defaultProject(for playlist: ListeningPlaylist, in projects: [Project]) -> Project? {
        guard let path = playlist.defaultProjectPath else { return nil }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return projects.first { $0.folderURL.standardizedFileURL.path == standardized }
    }

    func hasWatchedPlaylist(forProjectFolder folderURL: URL) -> Bool {
        let target = folderURL.standardizedFileURL.path
        return playlists.contains { playlist in
            guard let path = playlist.defaultProjectPath else { return false }
            return URL(fileURLWithPath: path).standardizedFileURL.path == target
        }
    }

    @discardableResult
    func createPlaylist(
        name: String,
        subtitle: String = "",
        folderID: UUID? = nil,
        gradientID: String? = nil,
        defaultProjectPath: String? = nil
    ) -> ListeningPlaylist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = clean.isEmpty ? "Untitled Playlist" : clean
        let normalizedDefaultPath = defaultProjectPath.flatMap { path -> String? in
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        let playlist = ListeningPlaylist(
            name: resolvedName,
            subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
            folderID: folderID,
            cover: ListeningCoverStyle(
                gradientID: gradientID ?? ListeningGradientPreset.deterministicID(for: resolvedName)
            ),
            defaultProjectPath: normalizedDefaultPath
        )
        playlists.append(playlist)
        persist()
        return playlist
    }

    func setDefaultProject(
        _ projectFolderPath: String?,
        for playlistID: UUID,
        existingProjects: [Project] = [],
        syncExisting: Bool = true
    ) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let normalized = projectFolderPath.flatMap { path -> String? in
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        let didChange = playlists[idx].defaultProjectPath != normalized
        if didChange {
            playlists[idx].defaultProjectPath = normalized
            playlists[idx].ignoredAutoAddPaths.removeAll()
            playlists[idx].updatedAt = Date()
            persist()
        }
        if normalized != nil, syncExisting, !existingProjects.isEmpty {
            _ = syncDefaultProjectExports(for: existingProjects, playlistID: playlistID)
        }
    }

    /// Checks playlists with a configured default project and appends any new audio exports.
    /// Returns the total number of tracks added.
    @discardableResult
    func syncDefaultProjectExports(for projects: [Project], playlistID: UUID? = nil) -> Int {
        guard !projects.isEmpty else { return 0 }
        var projectsByPath: [String: Project] = [:]
        for project in projects {
            projectsByPath[project.folderURL.standardizedFileURL.path] = project
        }

        var newlyAdded: [(playlistID: UUID, track: ListeningTrack)] = []
        var modifiedPlaylistIndices = Set<Int>()

        for pIdx in playlists.indices {
            if let playlistID, playlists[pIdx].id != playlistID { continue }
            guard let rawPath = playlists[pIdx].defaultProjectPath else { continue }
            let projectPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            guard let project = projectsByPath[projectPath] else { continue }

            let existingPaths = Set(playlists[pIdx].tracks.map {
                URL(fileURLWithPath: $0.filePath).standardizedFileURL.path
            })
            let ignoredPaths = playlists[pIdx].ignoredAutoAddPaths

            let candidates = project.tracks
                .filter { Self.isSupportedAudioURL($0.url) }
                .sorted { lhs, rhs in
                    let lDate = lhs.modificationDate ?? lhs.creationDate ?? .distantPast
                    let rDate = rhs.modificationDate ?? rhs.creationDate ?? .distantPast
                    return lDate < rDate
                }

            for track in candidates {
                let standardized = track.url.standardizedFileURL.path
                guard !existingPaths.contains(standardized),
                      !ignoredPaths.contains(standardized) else { continue }
                let size = (try? track.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size > 0 else { continue }

                let item = ListeningTrack(
                    filePath: standardized,
                    linkedProjectPath: project.folderURL.standardizedFileURL.path,
                    addedAt: Date()
                )
                playlists[pIdx].tracks.append(item)
                modifiedPlaylistIndices.insert(pIdx)
                newlyAdded.append((playlistID: playlists[pIdx].id, track: item))
            }
        }

        guard !newlyAdded.isEmpty else { return 0 }
        let now = Date()
        for pIdx in modifiedPlaylistIndices {
            playlists[pIdx].updatedAt = now
        }
        persist()

        for entry in newlyAdded {
            probeDuration(for: entry.track, in: entry.playlistID)
        }
        return newlyAdded.count
    }

    func updatePlaylist(
        _ playlistID: UUID,
        name: String? = nil,
        subtitle: String? = nil,
        isPinned: Bool? = nil
    ) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if let name {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { playlists[idx].name = clean }
        }
        if let subtitle {
            playlists[idx].subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let isPinned {
            playlists[idx].isPinned = isPinned
        }
        playlists[idx].updatedAt = Date()
        persist()
    }

    func togglePinPlaylist(_ playlistID: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[idx].isPinned.toggle()
        playlists[idx].updatedAt = Date()
        persist()
    }

    func movePlaylist(_ playlistID: UUID, toFolder folderID: UUID?) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[idx].folderID = folderID
        playlists[idx].updatedAt = Date()
        persist()
    }

    func deletePlaylist(_ playlistID: UUID) {
        if let existing = playlist(for: playlistID), let filename = existing.cover.imageFilename {
            removeArtworkFileIfUnused(filename, excludingPlaylistID: playlistID)
        }
        playlists.removeAll { $0.id == playlistID }
        persist()
    }

    // MARK: - Playlist Cover Artwork

    func artworkFileURL(for playlist: ListeningPlaylist) -> URL? {
        guard let filename = playlist.cover.imageFilename else { return nil }
        let url = artworkDirectory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func artworkImage(for playlist: ListeningPlaylist) -> NSImage? {
        guard let filename = playlist.cover.imageFilename else { return nil }
        let url = artworkDirectory.appendingPathComponent(filename)
        if let cached = imageCache.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(image, forKey: url as NSURL)
        return image
    }

    func setPlaylistGradient(_ gradientID: String, for playlistID: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if let oldFilename = playlists[idx].cover.imageFilename {
            removeArtworkFileIfUnused(oldFilename, excludingPlaylistID: playlistID)
        }
        playlists[idx].cover.imageFilename = nil
        playlists[idx].cover.gradientID = gradientID
        playlists[idx].updatedAt = Date()
        persist()
    }

    func setPlaylistCropPosition(_ position: ArtworkCropPosition, for playlistID: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[idx].cover.cropPosition = position
        playlists[idx].updatedAt = Date()
        persist()
    }

    func chooseLocalCoverImage(for playlistID: UUID) {
        guard let playlist = playlist(for: playlistID) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose cover artwork for \(playlist.name)"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                try? self?.setPlaylistArtworkImage(from: url, for: playlistID)
            }
        }
    }

    func setPlaylistArtworkImage(from sourceURL: URL, for playlistID: UUID) throws {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let filename = UUID().uuidString + ".jpg"
        let destination = artworkDirectory.appendingPathComponent(filename)
        guard let image = NSImage(contentsOf: sourceURL),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try jpeg.write(to: destination, options: .atomic)
        imageCache.setObject(image, forKey: destination as NSURL)
        if let oldFilename = playlists[idx].cover.imageFilename {
            removeArtworkFileIfUnused(oldFilename, excludingPlaylistID: playlistID)
        }
        playlists[idx].cover.imageFilename = filename
        playlists[idx].updatedAt = Date()
        persist()
    }

    func setPlaylistArtwork(
        from image: ArtworkSearchResult,
        projectArtworkStore: ProjectArtworkStore? = nil,
        for playlistID: UUID
    ) async throws {
        guard let remoteURL = image.imageURL ?? image.thumbnailURL else { throw URLError(.badURL) }
        projectArtworkStore?.trackUnsplashDownloadIfNeeded(for: image)
        try await setPlaylistArtwork(fromRemoteURL: remoteURL, for: playlistID)
    }

    func setPlaylistArtwork(fromRemoteURL remoteURL: URL, for playlistID: UUID) async throws {
        let (temporaryURL, _) = try await URLSession.shared.download(from: remoteURL)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try setPlaylistArtworkImage(from: temporaryURL, for: playlistID)
    }

    func setPlaylistArtworkFromProject(
        _ project: Project,
        projectArtworkStore: ProjectArtworkStore,
        for playlistID: UUID
    ) {
        guard let sourceURL = projectArtworkStore.imageURL(for: project) else { return }
        try? setPlaylistArtworkImage(from: sourceURL, for: playlistID)
        setPlaylistCropPosition(projectArtworkStore.cropPosition(for: project), for: playlistID)
    }

    // MARK: - Tracks

    @discardableResult
    func addProjectTrack(_ track: Track, from project: Project, to playlistID: UUID) -> ListeningTrack? {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return nil }
        let item = ListeningTrack(
            filePath: track.url.path,
            linkedProjectPath: project.folderURL.path,
            addedAt: Date()
        )
        playlists[idx].tracks.append(item)
        playlists[idx].updatedAt = Date()
        persist()
        probeDuration(for: item, in: playlistID)
        return item
    }

    @discardableResult
    func addAudioFiles(_ urls: [URL], projects: [Project], to playlistID: UUID) -> [ListeningTrack] {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return [] }
        let validURLs = urls.filter { Self.isSupportedAudioURL($0) }
        guard !validURLs.isEmpty else { return [] }

        var added: [ListeningTrack] = []
        for url in validURLs {
            let matchedProject = Self.matchingProject(forFileURL: url, in: projects)
            let item = ListeningTrack(
                filePath: url.path,
                linkedProjectPath: matchedProject?.folderURL.path,
                addedAt: Date()
            )
            playlists[idx].tracks.append(item)
            added.append(item)
        }
        playlists[idx].updatedAt = Date()
        persist()

        for item in added {
            probeDuration(for: item, in: playlistID)
        }
        return added
    }

    func removeTrack(_ trackID: UUID, from playlistID: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if let removed = playlists[idx].tracks.first(where: { $0.id == trackID }),
           playlists[idx].defaultProjectPath != nil {
            let standardized = URL(fileURLWithPath: removed.filePath).standardizedFileURL.path
            playlists[idx].ignoredAutoAddPaths.insert(standardized)
        }
        playlists[idx].tracks.removeAll { $0.id == trackID }
        playlists[idx].updatedAt = Date()
        persist()
    }

    func moveTrack(in playlistID: UUID, from sourceIndex: Int, to destinationIndex: Int) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }),
              playlists[idx].tracks.indices.contains(sourceIndex),
              destinationIndex >= 0,
              destinationIndex <= playlists[idx].tracks.count else { return }
        let item = playlists[idx].tracks.remove(at: sourceIndex)
        let target = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        playlists[idx].tracks.insert(item, at: max(0, min(target, playlists[idx].tracks.count)))
        playlists[idx].updatedAt = Date()
        persist()
    }

    func moveTracks(in playlistID: UUID, fromOffsets: IndexSet, toOffset: Int) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[idx].tracks.move(fromOffsets: fromOffsets, toOffset: toOffset)
        playlists[idx].updatedAt = Date()
        persist()
    }

    func moveTrack(in playlistID: UUID, sourceTrackID: UUID, targetTrackID: UUID) {
        guard let pIdx = playlists.firstIndex(where: { $0.id == playlistID }),
              let sourceIdx = playlists[pIdx].tracks.firstIndex(where: { $0.id == sourceTrackID }),
              let targetIdx = playlists[pIdx].tracks.firstIndex(where: { $0.id == targetTrackID }),
              sourceIdx != targetIdx else { return }
        let item = playlists[pIdx].tracks.remove(at: sourceIdx)
        playlists[pIdx].tracks.insert(item, at: targetIdx)
        playlists[pIdx].updatedAt = Date()
        persist()
    }

    /// Reorders favorite tracks relative to one another while keeping non-favorites in their slots.
    func moveFavoriteTrack(in playlistID: UUID, sourceTrackID: UUID, targetTrackID: UUID) {
        guard let pIdx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let favoriteIndices = playlists[pIdx].tracks.indices.filter { playlists[pIdx].tracks[$0].isFavorite }
        var favoriteTracks = favoriteIndices.map { playlists[pIdx].tracks[$0] }
        guard let sourceFavIdx = favoriteTracks.firstIndex(where: { $0.id == sourceTrackID }),
              let targetFavIdx = favoriteTracks.firstIndex(where: { $0.id == targetTrackID }),
              sourceFavIdx != targetFavIdx else { return }

        let moved = favoriteTracks.remove(at: sourceFavIdx)
        favoriteTracks.insert(moved, at: targetFavIdx)
        for (offset, originalIdx) in favoriteIndices.enumerated() {
            playlists[pIdx].tracks[originalIdx] = favoriteTracks[offset]
        }
        playlists[pIdx].updatedAt = Date()
        persist()
    }

    func toggleFavoriteTrack(_ trackID: UUID, in playlistID: UUID) {
        guard let pIdx = playlists.firstIndex(where: { $0.id == playlistID }),
              let tIdx = playlists[pIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }
        playlists[pIdx].tracks[tIdx].isFavorite.toggle()
        playlists[pIdx].updatedAt = Date()
        persist()
    }

    func updateTrack(
        _ trackID: UUID,
        in playlistID: UUID,
        customTitle: String?? = nil,
        notes: String? = nil,
        linkedProjectPath: String?? = nil,
        customBpm: Double?? = nil,
        customKey: String?? = nil
    ) {
        guard let pIdx = playlists.firstIndex(where: { $0.id == playlistID }),
              let tIdx = playlists[pIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }

        if let customTitle {
            let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            playlists[pIdx].tracks[tIdx].customTitle = (trimmed?.isEmpty == false) ? trimmed : nil
        }
        if let notes {
            playlists[pIdx].tracks[tIdx].notes = notes
        }
        if let linkedProjectPath {
            playlists[pIdx].tracks[tIdx].linkedProjectPath = linkedProjectPath
        }
        if let customBpm {
            playlists[pIdx].tracks[tIdx].customBpm = customBpm
        }
        if let customKey {
            let trimmed = customKey?.trimmingCharacters(in: .whitespacesAndNewlines)
            playlists[pIdx].tracks[tIdx].customKey = (trimmed?.isEmpty == false) ? trimmed : nil
        }
        playlists[pIdx].updatedAt = Date()
        persist()
    }

    func replaceAudio(for trackID: UUID, in playlistID: UUID, with url: URL, projects: [Project]) {
        guard Self.isSupportedAudioURL(url),
              let pIdx = playlists.firstIndex(where: { $0.id == playlistID }),
              let tIdx = playlists[pIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }

        playlists[pIdx].tracks[tIdx].filePath = url.path
        playlists[pIdx].tracks[tIdx].cachedDuration = nil
        if let matched = Self.matchingProject(forFileURL: url, in: projects) {
            playlists[pIdx].tracks[tIdx].linkedProjectPath = matched.folderURL.path
        }
        playlists[pIdx].updatedAt = Date()
        persist()

        let updatedTrack = playlists[pIdx].tracks[tIdx]
        probeDuration(for: updatedTrack, in: playlistID)
    }

    // MARK: - Helpers & Persistence

    private func sortFolders(_ list: [ListeningFolder], by order: ListeningSortOrder) -> [ListeningFolder] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch order {
            case .recentlyUpdated:
                return lhs.updatedAt > rhs.updatedAt
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .dateCreated:
                return lhs.createdAt > rhs.createdAt
            }
        }
    }

    private func sortPlaylists(_ list: [ListeningPlaylist], by order: ListeningSortOrder) -> [ListeningPlaylist] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch order {
            case .recentlyUpdated:
                return lhs.updatedAt > rhs.updatedAt
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .dateCreated:
                return lhs.createdAt > rhs.createdAt
            }
        }
    }

    private func removeArtworkFileIfUnused(_ filename: String, excludingPlaylistID: UUID) {
        let stillUsed = playlists.contains { $0.id != excludingPlaylistID && $0.cover.imageFilename == filename }
        guard !stillUsed else { return }
        let url = artworkDirectory.appendingPathComponent(filename)
        imageCache.removeObject(forKey: url as NSURL)
        try? FileManager.default.removeItem(at: url)
    }

    private func probeMissingDurations() {
        for playlist in playlists {
            for track in playlist.tracks where track.cachedDuration == nil && track.fileExists {
                probeDuration(for: track, in: playlist.id)
            }
        }
    }

    private func probeDuration(for track: ListeningTrack, in playlistID: UUID) {
        guard !activeDurationTasks.contains(track.id), track.fileExists else { return }
        activeDurationTasks.insert(track.id)
        let url = track.url
        let trackID = track.id

        Task.detached(priority: .utility) { [weak self] in
            let asset = AVURLAsset(url: url)
            let seconds: TimeInterval?
            if let cmTime = try? await asset.load(.duration), cmTime.seconds.isFinite && cmTime.seconds > 0 {
                seconds = cmTime.seconds
            } else if let audioFile = try? AVAudioFile(forReading: url) {
                let sr = audioFile.processingFormat.sampleRate
                seconds = sr > 0 ? Double(audioFile.length) / sr : nil
            } else {
                seconds = nil
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeDurationTasks.remove(trackID)
                guard let seconds,
                      let pIdx = self.playlists.firstIndex(where: { $0.id == playlistID }),
                      let tIdx = self.playlists[pIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }
                self.playlists[pIdx].tracks[tIdx].cachedDuration = seconds
                self.persist()
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode(ListeningLibraryPayload.self, from: data) else {
            return
        }
        folders = decoded.folders
        playlists = decoded.playlists
    }

    private func persist() {
        let payload = ListeningLibraryPayload(folders: folders, playlists: playlists)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: storageURL, options: .atomic)
        onLibraryPersisted?()
    }
}
