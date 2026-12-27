import CryptoKit
import Foundation
import SwiftUI

// MARK: - Portable Sync Manifest (Schema v1)

struct ListeningSyncManifest: Codable, Equatable {
    static let currentSchemaVersion = 1
    static let manifestFilename = "listening-library.json"

    let schemaVersion: Int
    let exportedAt: Date
    let folders: [ListeningSyncFolder]
    let playlists: [ListeningSyncPlaylist]
}

struct ListeningSyncFolder: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let parentFolderID: UUID?
    let isPinned: Bool
    let createdAt: Date
    let updatedAt: Date
}

struct ListeningSyncCover: Codable, Equatable {
    let imageRelativePath: String?
    let gradientID: String
    let cropPosition: String
}

struct ListeningSyncMarker: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let fraction: Double
    let endFraction: Double?
    let title: String
    let note: String
    let isAbletonLocator: Bool
}

struct ListeningSyncTrack: Codable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let audioRelativePath: String
    let fileExtension: String
    let fileSizeBytes: Int64?
    let duration: TimeInterval?
    let bpm: Double?
    let key: String?
    let notes: String
    let isFavorite: Bool
    let addedAt: Date
    let markers: [ListeningSyncMarker]?
}

struct ListeningSyncPlaylist: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let subtitle: String
    let folderID: UUID?
    let isPinned: Bool
    let cover: ListeningSyncCover
    let tracks: [ListeningSyncTrack]
    let createdAt: Date
    let updatedAt: Date
}

// MARK: - Exporter Inputs, Progress & Summary

struct ListeningSyncPlaylistInput: Sendable {
    let playlist: ListeningPlaylist
    let artworkSourceURL: URL?
    let resolvedTrackMeta: [UUID: (bpm: Double?, key: String?)]
    let resolvedMarkers: [UUID: [ListeningSyncMarker]]

    init(
        playlist: ListeningPlaylist,
        artworkSourceURL: URL?,
        resolvedTrackMeta: [UUID: (bpm: Double?, key: String?)],
        resolvedMarkers: [UUID: [ListeningSyncMarker]] = [:]
    ) {
        self.playlist = playlist
        self.artworkSourceURL = artworkSourceURL
        self.resolvedTrackMeta = resolvedTrackMeta
        self.resolvedMarkers = resolvedMarkers
    }
}

struct ListeningExportProgress: Equatable, Sendable {
    let completedBytes: Int64
    let totalBytes: Int64
    let completedFiles: Int
    let totalFiles: Int
    let currentFileName: String

    var fraction: Double {
        if totalBytes > 0 {
            return min(1.0, max(0.0, Double(completedBytes) / Double(totalBytes)))
        }
        if totalFiles > 0 {
            return min(1.0, max(0.0, Double(completedFiles) / Double(totalFiles)))
        }
        return 1.0
    }

    var percent: Int {
        Int((fraction * 100).rounded())
    }
}

struct ListeningCloudUploadStatus: Equatable, Sendable {
    let totalFiles: Int
    let uploadedFiles: Int
    let uploadingFiles: Int
    let failedFiles: Int
    let totalBytes: Int64
    let uploadedBytes: Int64
    let checkedAt: Date

    var isComplete: Bool {
        totalFiles > 0 && uploadedFiles == totalFiles && uploadingFiles == 0 && failedFiles == 0
    }

    var fraction: Double {
        if totalBytes > 0 {
            return min(1.0, max(0.0, Double(uploadedBytes) / Double(totalBytes)))
        }
        if totalFiles > 0 {
            return min(1.0, max(0.0, Double(uploadedFiles) / Double(totalFiles)))
        }
        return 1.0
    }

    var percent: Int {
        Int((fraction * 100).rounded())
    }

    var formattedBytes: String {
        let up = ByteCountFormatter.string(fromByteCount: uploadedBytes, countStyle: .file)
        let tot = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(up) / \(tot)"
    }
}

struct ListeningSyncSummary: Equatable, Sendable {
    let destinationURL: URL
    let folderCount: Int
    let playlistCount: Int
    let trackCount: Int
    let copiedAudioCount: Int
    let skippedAudioCount: Int
    let copiedArtworkCount: Int
    let prunedFileCount: Int
    let missingTrackTitles: [String]
    let totalAudioBytes: Int64
    let exportedAt: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalAudioBytes, countStyle: .file)
    }
}

enum ListeningSyncError: LocalizedError {
    case noDestinationFolder
    case destinationUnwritable(URL, Error)

    var errorDescription: String? {
        switch self {
        case .noDestinationFolder:
            return "Choose a Dropbox folder for Listening sync first."
        case .destinationUnwritable(let url, let underlying):
            return "Cannot write to \(url.path): \(underlying.localizedDescription)"
        }
    }
}

// MARK: - Background Exporter

enum ListeningSyncExporter {
    static let audioFolderName = "audio"
    static let artworkFolderName = "artwork"

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Produces a deterministic, filesystem-safe relative filename inside `audio/`
    /// so duplicate references to the same source audio share a single synced copy.
    static func audioRelativePath(forSourcePath sourcePath: String) -> String {
        let standardized = URL(fileURLWithPath: sourcePath).standardizedFileURL.path
        let digest = SHA256.hash(data: Data(standardized.utf8))
        let hashPrefix = digest.prefix(6).map { String(format: "%02x", $0) }.joined()

        let sourceURL = URL(fileURLWithPath: standardized)
        let ext = sourceURL.pathExtension.lowercased()
        let rawBase = sourceURL.deletingPathExtension().lastPathComponent
        let sanitized = sanitizeFilenameComponent(rawBase)
        let base = sanitized.isEmpty ? "track" : String(sanitized.prefix(64))

        if ext.isEmpty {
            return "\(audioFolderName)/\(hashPrefix)-\(base)"
        }
        return "\(audioFolderName)/\(hashPrefix)-\(base).\(ext)"
    }

    static func sanitizeFilenameComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filtered = raw.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "-"
        }
        let collapsed = String(filtered)
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_ "))
        return collapsed
    }

    /// Reads real macOS FileProvider / Dropbox cloud upload status for all files in the sync folder.
    /// Returns `nil` when the folder is not backed by a ubiquitous cloud provider (e.g. local disk).
    static func inspectCloudUploadStatus(in destinationURL: URL, now: Date = Date()) -> ListeningCloudUploadStatus? {
        let fm = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
            .isUbiquitousItemKey,
            .ubiquitousItemIsUploadedKey,
            .ubiquitousItemIsUploadingKey,
            .ubiquitousItemUploadingErrorKey
        ]

        var files: [URL] = []
        let manifestURL = destinationURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
        if fm.fileExists(atPath: manifestURL.path) {
            files.append(manifestURL)
        }
        for sub in [artworkFolderName, audioFolderName] {
            let dir = destinationURL.appendingPathComponent(sub, isDirectory: true)
            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            ) else { continue }
            files.append(contentsOf: contents)
        }

        guard !files.isEmpty else { return nil }

        var sawUbiquitous = false
        var totalFiles = 0
        var uploadedFiles = 0
        var uploadingFiles = 0
        var failedFiles = 0
        var totalBytes: Int64 = 0
        var uploadedBytes: Int64 = 0

        for url in files {
            guard let values = try? url.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true else { continue }
            guard values.isUbiquitousItem == true else { continue }

            sawUbiquitous = true
            let size = Int64(values.fileSize ?? 0)
            totalFiles += 1
            totalBytes += size

            if values.ubiquitousItemUploadingError != nil {
                failedFiles += 1
            } else if values.ubiquitousItemIsUploaded == true {
                uploadedFiles += 1
                uploadedBytes += size
            } else if values.ubiquitousItemIsUploading == true {
                uploadingFiles += 1
            }
        }

        guard sawUbiquitous else { return nil }

        return ListeningCloudUploadStatus(
            totalFiles: totalFiles,
            uploadedFiles: uploadedFiles,
            uploadingFiles: uploadingFiles,
            failedFiles: failedFiles,
            totalBytes: totalBytes,
            uploadedBytes: uploadedBytes,
            checkedAt: now
        )
    }

    /// Exports only Listening folders, playlists, cover images, and referenced audio copies
    /// into `destinationURL`. Source music files are strictly read-only and never altered.
    static func export(
        folders: [ListeningFolder],
        playlists: [ListeningSyncPlaylistInput],
        to destinationURL: URL,
        now: Date = Date(),
        onProgress: (@Sendable (ListeningExportProgress) -> Void)? = nil
    ) throws -> ListeningSyncSummary {
        let fm = FileManager.default
        let audioDir = destinationURL.appendingPathComponent(audioFolderName, isDirectory: true)
        let artworkDir = destinationURL.appendingPathComponent(artworkFolderName, isDirectory: true)

        do {
            try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
            try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        } catch {
            throw ListeningSyncError.destinationUnwritable(destinationURL, error)
        }

        // Pre-compute total unique files/bytes so export progress is smooth and accurate.
        var uniqueAudioSizes: [String: Int64] = [:]
        var uniqueArtSizes: [String: Int64] = [:]
        for input in playlists {
            if let artURL = input.artworkSourceURL, fm.fileExists(atPath: artURL.path) {
                let key = "\(artworkFolderName)/\(artURL.lastPathComponent)"
                if uniqueArtSizes[key] == nil {
                    let size = Int64((try? artURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    uniqueArtSizes[key] = size
                }
            }
            for track in input.playlist.tracks {
                let sourceURL = URL(fileURLWithPath: track.filePath).standardizedFileURL
                guard fm.fileExists(atPath: sourceURL.path) else { continue }
                let key = audioRelativePath(forSourcePath: sourceURL.path)
                if uniqueAudioSizes[key] == nil {
                    let size = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    uniqueAudioSizes[key] = size
                }
            }
        }

        let totalUniqueFiles = uniqueAudioSizes.count + uniqueArtSizes.count
        let totalUniqueBytes = uniqueAudioSizes.values.reduce(0, +) + uniqueArtSizes.values.reduce(0, +)
        var completedFiles = 0
        var completedBytes: Int64 = 0

        var referencedAudioFiles = Set<String>()
        var referencedArtworkFiles = Set<String>()
        var copiedAudioPaths = Set<String>()
        var skippedAudioPaths = Set<String>()
        var copiedArtworkPaths = Set<String>()
        var processedArtworkPaths = Set<String>()
        var missingTitles: [String] = []
        var totalAudioBytes: Int64 = 0
        var totalExportedTracks = 0

        let syncFolders = folders.map { folder in
            ListeningSyncFolder(
                id: folder.id,
                name: folder.name,
                parentFolderID: folder.parentFolderID,
                isPinned: folder.isPinned,
                createdAt: folder.createdAt,
                updatedAt: folder.updatedAt
            )
        }

        var syncPlaylists: [ListeningSyncPlaylist] = []
        syncPlaylists.reserveCapacity(playlists.count)

        for input in playlists {
            let playlist = input.playlist

            // Cover artwork copy (read-only from app support)
            var imageRelativePath: String?
            if let sourceArtURL = input.artworkSourceURL,
               fm.fileExists(atPath: sourceArtURL.path) {
                let filename = sourceArtURL.lastPathComponent
                let relPath = "\(artworkFolderName)/\(filename)"
                let destArtURL = destinationURL.appendingPathComponent(relPath)
                referencedArtworkFiles.insert(filename)

                if !processedArtworkPaths.contains(relPath) {
                    onProgress?(ListeningExportProgress(
                        completedBytes: completedBytes,
                        totalBytes: totalUniqueBytes,
                        completedFiles: completedFiles,
                        totalFiles: totalUniqueFiles,
                        currentFileName: filename
                    ))
                    let didCopy = try copyFileIfNeeded(from: sourceArtURL, to: destArtURL, fileManager: fm)
                    if didCopy {
                        copiedArtworkPaths.insert(relPath)
                    }
                    processedArtworkPaths.insert(relPath)
                    completedFiles += 1
                    completedBytes += uniqueArtSizes[relPath] ?? 0
                    onProgress?(ListeningExportProgress(
                        completedBytes: completedBytes,
                        totalBytes: totalUniqueBytes,
                        completedFiles: completedFiles,
                        totalFiles: totalUniqueFiles,
                        currentFileName: filename
                    ))
                }
                imageRelativePath = relPath
            }

            let cover = ListeningSyncCover(
                imageRelativePath: imageRelativePath,
                gradientID: playlist.cover.gradientID,
                cropPosition: playlist.cover.cropPosition.rawValue
            )

            // Tracks
            var syncTracks: [ListeningSyncTrack] = []
            for track in playlist.tracks {
                let sourceURL = URL(fileURLWithPath: track.filePath).standardizedFileURL
                guard fm.fileExists(atPath: sourceURL.path) else {
                    missingTitles.append(track.title)
                    continue
                }

                let relAudioPath = audioRelativePath(forSourcePath: sourceURL.path)
                let filename = (relAudioPath as NSString).lastPathComponent
                let destAudioURL = destinationURL.appendingPathComponent(relAudioPath)
                referencedAudioFiles.insert(filename)

                if !copiedAudioPaths.contains(relAudioPath) && !skippedAudioPaths.contains(relAudioPath) {
                    onProgress?(ListeningExportProgress(
                        completedBytes: completedBytes,
                        totalBytes: totalUniqueBytes,
                        completedFiles: completedFiles,
                        totalFiles: totalUniqueFiles,
                        currentFileName: track.title
                    ))
                    let didCopy = try copyFileIfNeeded(from: sourceURL, to: destAudioURL, fileManager: fm)
                    if didCopy {
                        copiedAudioPaths.insert(relAudioPath)
                    } else {
                        skippedAudioPaths.insert(relAudioPath)
                    }
                    completedFiles += 1
                    completedBytes += uniqueAudioSizes[relAudioPath] ?? 0
                    onProgress?(ListeningExportProgress(
                        completedBytes: completedBytes,
                        totalBytes: totalUniqueBytes,
                        completedFiles: completedFiles,
                        totalFiles: totalUniqueFiles,
                        currentFileName: track.title
                    ))
                }

                let fileSize = (try? destAudioURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
                    ?? (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)

                let resolved = input.resolvedTrackMeta[track.id]
                let bpm = resolved?.bpm ?? track.customBpm
                let key = resolved?.key ?? track.customKey
                let markers = input.resolvedMarkers[track.id]

                syncTracks.append(ListeningSyncTrack(
                    id: track.id,
                    title: track.title,
                    audioRelativePath: relAudioPath,
                    fileExtension: sourceURL.pathExtension.lowercased(),
                    fileSizeBytes: fileSize,
                    duration: track.cachedDuration,
                    bpm: bpm,
                    key: key,
                    notes: track.notes,
                    isFavorite: track.isFavorite,
                    addedAt: track.addedAt,
                    markers: (markers?.isEmpty == false) ? markers : nil
                ))
                totalExportedTracks += 1
            }

            syncPlaylists.append(ListeningSyncPlaylist(
                id: playlist.id,
                name: playlist.name,
                subtitle: playlist.subtitle,
                folderID: playlist.folderID,
                isPinned: playlist.isPinned,
                cover: cover,
                tracks: syncTracks,
                createdAt: playlist.createdAt,
                updatedAt: playlist.updatedAt
            ))
        }

        // Prune stale files strictly inside <destinationURL>/audio and <destinationURL>/artwork
        var prunedCount = 0
        prunedCount += pruneUnreferencedFiles(in: audioDir, keeping: referencedAudioFiles, fileManager: fm)
        prunedCount += pruneUnreferencedFiles(in: artworkDir, keeping: referencedArtworkFiles, fileManager: fm)

        // Compute unique synced audio size
        for filename in referencedAudioFiles {
            let url = audioDir.appendingPathComponent(filename)
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                totalAudioBytes += Int64(size)
            }
        }

        // Write manifest atomically last so iPhone only sees new track entries once files are in place.
        let manifest = ListeningSyncManifest(
            schemaVersion: ListeningSyncManifest.currentSchemaVersion,
            exportedAt: now,
            folders: syncFolders,
            playlists: syncPlaylists
        )
        let manifestURL = destinationURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
        let data = try makeEncoder().encode(manifest)
        try data.write(to: manifestURL, options: .atomic)

        return ListeningSyncSummary(
            destinationURL: destinationURL,
            folderCount: syncFolders.count,
            playlistCount: syncPlaylists.count,
            trackCount: totalExportedTracks,
            copiedAudioCount: copiedAudioPaths.count,
            skippedAudioCount: skippedAudioPaths.count,
            copiedArtworkCount: copiedArtworkPaths.count,
            prunedFileCount: prunedCount,
            missingTrackTitles: missingTitles,
            totalAudioBytes: totalAudioBytes,
            exportedAt: now
        )
    }

    /// Returns true if the file was copied, false if the existing copy already matched size & mtime.
    private static func copyFileIfNeeded(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager fm: FileManager
    ) throws -> Bool {
        let sourceValues = try sourceURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let sourceSize = sourceValues.fileSize
        let sourceDate = sourceValues.contentModificationDate

        if fm.fileExists(atPath: destinationURL.path),
           let destValues = try? destinationURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
           let sourceSize, let destSize = destValues.fileSize, sourceSize == destSize,
           let sourceDate, let destDate = destValues.contentModificationDate,
           abs(sourceDate.timeIntervalSince(destDate)) < 2.0 {
            return false
        }

        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempURL) }

        try fm.copyItem(at: sourceURL, to: tempURL)
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }

        // Preserve modification date so future incremental syncs accurately skip unchanged files.
        if let sourceDate {
            try? fm.setAttributes([.modificationDate: sourceDate], ofItemAtPath: destinationURL.path)
        }
        return true
    }

    private static func pruneUnreferencedFiles(
        in directory: URL,
        keeping validFilenames: Set<String>,
        fileManager fm: FileManager
    ) -> Int {
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var removed = 0
        for url in entries {
            let name = url.lastPathComponent
            guard !validFilenames.contains(name) else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }
}

// MARK: - ListeningSyncStore

@MainActor
final class ListeningSyncStore: ObservableObject {
    static let folderPathDefaultsKey = "listeningDropboxSyncFolderPath"
    static let autoSyncDefaultsKey = "listeningDropboxAutoSync"
    static let dropboxAppFolderName = "Goodvibrations App"
    static let defaultFolderName = "goodvibrations Listening"

    /// Resolves the Dropbox App Folder path matching the user's Dropbox locale (`Applicazioni` / `Apps`).
    static func defaultDropboxAppFolderURL(dropboxRoot: URL) -> URL {
        let fm = FileManager.default
        let candidates = ["Applicazioni", "Apps"]
        for container in candidates {
            let containerURL = dropboxRoot.appendingPathComponent(container, isDirectory: true)
            let appURL = containerURL.appendingPathComponent(dropboxAppFolderName, isDirectory: true)
            if fm.fileExists(atPath: appURL.path) {
                return appURL
            }
        }
        for container in candidates {
            let containerURL = dropboxRoot.appendingPathComponent(container, isDirectory: true)
            if fm.fileExists(atPath: containerURL.path) {
                return containerURL.appendingPathComponent(dropboxAppFolderName, isDirectory: true)
            }
        }
        return dropboxRoot
            .appendingPathComponent("Apps", isDirectory: true)
            .appendingPathComponent(dropboxAppFolderName, isDirectory: true)
    }

    @Published private(set) var destinationPath: String?
    @Published var autoSyncEnabled: Bool {
        didSet {
            defaults.set(autoSyncEnabled, forKey: Self.autoSyncDefaultsKey)
        }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var exportProgress: ListeningExportProgress?
    @Published private(set) var cloudUploadStatus: ListeningCloudUploadStatus?
    @Published private(set) var lastSummary: ListeningSyncSummary?
    @Published private(set) var lastErrorMessage: String?

    private let defaults: UserDefaults
    private var debounceTask: Task<Void, Never>?
    private var uploadPollTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedPath = defaults.string(forKey: Self.folderPathDefaultsKey)
        if let savedPath, !savedPath.isEmpty {
            self.destinationPath = savedPath
        } else if let root = DropboxManager.shared.dropboxRootURL {
            self.destinationPath = Self.defaultDropboxAppFolderURL(dropboxRoot: root).path
        } else {
            self.destinationPath = nil
        }
        self.autoSyncEnabled = defaults.bool(forKey: Self.autoSyncDefaultsKey)
        if self.destinationPath != nil {
            refreshCloudUploadStatus(pollUntilComplete: true)
        }
    }

    var destinationURL: URL? {
        guard let destinationPath, !destinationPath.isEmpty else { return nil }
        return URL(fileURLWithPath: destinationPath, isDirectory: true)
    }

    var isInsideDropbox: Bool {
        guard let url = destinationURL else { return false }
        return DropboxManager.shared.isUnderDropbox(url: url)
    }

    /// Concise live percentage for the toolbar pill (local export first, then Dropbox cloud upload).
    var activeToolbarPercent: Int? {
        if isSyncing, let exportProgress {
            return exportProgress.percent
        }
        if let cloud = cloudUploadStatus, !cloud.isComplete, cloud.totalFiles > 0 {
            return cloud.percent
        }
        return nil
    }

    func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose your Dropbox App Folder (e.g. Dropbox/Applicazioni/Goodvibrations App) for Listening sync."
        if let current = destinationURL {
            panel.directoryURL = current.deletingLastPathComponent()
        } else if let root = DropboxManager.shared.dropboxRootURL {
            panel.directoryURL = root
        }

        if panel.runModal() == .OK, let url = panel.url {
            setDestinationURL(url)
        }
    }

    func setDestinationURL(_ url: URL) {
        destinationPath = url.path
        defaults.set(url.path, forKey: Self.folderPathDefaultsKey)
        lastErrorMessage = nil
        refreshCloudUploadStatus(pollUntilComplete: false)
    }

    func resetToDefaultDropboxFolder() {
        guard let root = DropboxManager.shared.dropboxRootURL else { return }
        setDestinationURL(Self.defaultDropboxAppFolderURL(dropboxRoot: root))
    }

    func revealDestinationInFinder() {
        guard let url = destinationURL else { return }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        FinderPresenter.reveal(url)
    }

    func refreshCloudUploadStatus(pollUntilComplete: Bool = true) {
        guard let url = destinationURL else {
            cloudUploadStatus = nil
            return
        }
        uploadPollTask?.cancel()
        uploadPollTask = Task { [weak self] in
            let maxAttempts = pollUntilComplete ? 90 : 1
            for attempt in 0..<maxAttempts {
                guard !Task.isCancelled else { return }
                let status = await Task.detached(priority: .utility) {
                    ListeningSyncExporter.inspectCloudUploadStatus(in: url)
                }.value
                guard !Task.isCancelled else { return }
                self?.cloudUploadStatus = status
                if let status, status.isComplete {
                    return
                }
                if status == nil && attempt >= 3 {
                    return
                }
                if attempt + 1 < maxAttempts {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
    }

    func scheduleAutoSyncIfEnabled(
        listeningStore: ListeningStore,
        projects: [Project],
        metadataStore: ProjectMetadataStore,
        comparisonMarkers: ComparisonMarkerStore? = nil
    ) {
        guard autoSyncEnabled, destinationURL != nil else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.syncNow(
                listeningStore: listeningStore,
                projects: projects,
                metadataStore: metadataStore,
                comparisonMarkers: comparisonMarkers
            )
        }
    }

    func syncNow(
        listeningStore: ListeningStore,
        projects: [Project],
        metadataStore: ProjectMetadataStore,
        comparisonMarkers: ComparisonMarkerStore? = nil
    ) {
        guard !isSyncing else { return }
        guard let destinationURL else {
            lastErrorMessage = ListeningSyncError.noDestinationFolder.localizedDescription
            return
        }

        let folders = listeningStore.folders
        let playlistsSnapshot = listeningStore.playlists
        let projectMetaByTrack: [UUID: (project: Project?, bpm: Double?, key: String?)] = {
            var dict: [UUID: (project: Project?, bpm: Double?, key: String?)] = [:]
            for playlist in playlistsSnapshot {
                for track in playlist.tracks {
                    let project = listeningStore.linkedProject(for: track, in: projects)
                    let bpm = project?.bpm ?? track.customBpm
                    let key = project.flatMap { metadataStore.metadata(for: $0).musicalKey ?? $0.key } ?? track.customKey
                    dict[track.id] = (project: project, bpm: bpm, key: key)
                }
            }
            return dict
        }()

        let artworkURLByPlaylist: [UUID: URL?] = Dictionary(
            uniqueKeysWithValues: playlistsSnapshot.map { ($0.id, listeningStore.artworkFileURL(for: $0)) }
        )

        isSyncing = true
        exportProgress = ListeningExportProgress(completedBytes: 0, totalBytes: 0, completedFiles: 0, totalFiles: 0, currentFileName: "Preparing…")
        lastErrorMessage = nil

        Task { [weak self] in
            let syncRef = self
            var playlistInputs: [ListeningSyncPlaylistInput] = []
            playlistInputs.reserveCapacity(playlistsSnapshot.count)

            for playlist in playlistsSnapshot {
                var metaMap: [UUID: (bpm: Double?, key: String?)] = [:]
                var markersMap: [UUID: [ListeningSyncMarker]] = [:]

                for track in playlist.tracks {
                    let info = projectMetaByTrack[track.id]
                    metaMap[track.id] = (bpm: info?.bpm, key: info?.key)

                    let trackURL = URL(fileURLWithPath: track.filePath)
                    guard FileManager.default.fileExists(atPath: trackURL.path) else { continue }

                    // Include manual section end fractions if present in ComparisonMarkerStore
                    var sectionEndsByID: [String: Double] = [:]
                    if let project = info?.project, let comparisonMarkers {
                        let legacyPath = project.sortedTracks.first?.url.path
                        for m in comparisonMarkers.markers(for: project) where m.kind == .section {
                            if let range = m.range(for: trackURL.path, legacySourcePath: legacyPath) {
                                sectionEndsByID[m.id.uuidString] = range.upperBound
                            }
                        }
                    }

                    let resolvedMarkers = await WaveformMarkerResolver.resolveMarkers(
                        for: trackURL,
                        duration: track.cachedDuration ?? 0,
                        project: info?.project,
                        comparisonMarkers: comparisonMarkers
                    )
                    if !resolvedMarkers.isEmpty {
                        markersMap[track.id] = resolvedMarkers.map { marker in
                            ListeningSyncMarker(
                                id: marker.id,
                                fraction: marker.fraction,
                                endFraction: sectionEndsByID[marker.id],
                                title: marker.title,
                                note: marker.note,
                                isAbletonLocator: marker.isAbletonLocator
                            )
                        }
                    }
                }

                playlistInputs.append(ListeningSyncPlaylistInput(
                    playlist: playlist,
                    artworkSourceURL: artworkURLByPlaylist[playlist.id] ?? nil,
                    resolvedTrackMeta: metaMap,
                    resolvedMarkers: markersMap
                ))
            }

            let finalizedInputs = playlistInputs
            Task.detached(priority: .utility) {
                do {
                    let summary = try ListeningSyncExporter.export(
                        folders: folders,
                        playlists: finalizedInputs,
                        to: destinationURL,
                        onProgress: { progress in
                            Task { @MainActor in
                                syncRef?.exportProgress = progress
                            }
                        }
                    )
                    await MainActor.run {
                        syncRef?.lastSummary = summary
                        syncRef?.exportProgress = nil
                        syncRef?.isSyncing = false
                        syncRef?.refreshCloudUploadStatus(pollUntilComplete: true)
                    }
                } catch {
                    await MainActor.run {
                        syncRef?.lastErrorMessage = error.localizedDescription
                        syncRef?.exportProgress = nil
                        syncRef?.isSyncing = false
                    }
                }
            }
        }
    }
}
