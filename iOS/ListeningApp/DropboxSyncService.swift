import Foundation
import UIKit

private struct DropboxListResponse: Decodable {
    let entries: [DropboxEntry]
    let cursor: String
    let has_more: Bool
}

private struct DropboxEntry: Decodable {
    let tag: String
    let name: String
    let path_lower: String?
    let path_display: String?
    let rev: String?
    let size: Int64?

    private enum CodingKeys: String, CodingKey {
        case tag = ".tag"
        case name, path_lower, path_display, rev, size
    }
}

private struct LocalSyncState: Codable {
    var revisions: [String: String] = [:]
    var knownTrackIDs: [String]?
    var lastSyncAt: Date?
}

enum DropboxSyncError: LocalizedError {
    case apiError(Int, String)
    case missingManifest

    var errorDescription: String? {
        switch self {
        case .apiError(let code, let message):
            return "Dropbox error (\(code)): \(message)"
        case .missingManifest:
            return "Could not find listening-library.json in that Dropbox folder. Run iPhone Sync on your Mac first."
        }
    }
}

@MainActor
final class DropboxSyncService: ObservableObject {
    private static let remoteFolderDefaultsKey = "dropboxRemoteFolderPath"

    @Published var remoteFolderPath: String {
        didSet {
            UserDefaults.standard.set(remoteFolderPath, forKey: Self.remoteFolderDefaultsKey)
        }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var downloadedBytes: Int64 = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var lastError: String?

    let authClient: DropboxAuthClient
    private let localRootURL: URL
    private let syncStateURL: URL
    private weak var notificationManager: NotificationManager?
    private var activeOnComplete: (@MainActor () -> Void)?

    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    init(authClient: DropboxAuthClient, localRootURL: URL, notificationManager: NotificationManager? = nil) {
        self.authClient = authClient
        self.localRootURL = localRootURL
        self.notificationManager = notificationManager
        self.syncStateURL = localRootURL.appendingPathComponent("sync-state.json")
        self.remoteFolderPath = UserDefaults.standard.string(forKey: Self.remoteFolderDefaultsKey) ?? ""
        self.lastSyncAt = loadSyncState().lastSyncAt
        wireBackgroundManager()
    }

    func bind(notificationManager: NotificationManager) {
        self.notificationManager = notificationManager
    }

    func bindReloadHandler(_ handler: @escaping @MainActor () -> Void) {
        self.activeOnComplete = handler
        BackgroundDownloadManager.shared.hasActiveDownloads { [weak self] active in
            Task { @MainActor [weak self] in
                if active {
                    self?.isSyncing = true
                    self?.statusMessage = "Downloading in background…"
                }
            }
        }
    }

    private func wireBackgroundManager() {
        let manager = BackgroundDownloadManager.shared
        manager.onProgress = { [weak self] completedFiles, totalFiles, downloaded, total, status in
            guard let self else { return }
            self.isSyncing = true
            self.downloadedBytes = downloaded
            self.totalBytes = total
            if total > 0 {
                self.progress = min(1.0, Double(downloaded) / Double(total))
            } else if totalFiles > 0 {
                self.progress = min(1.0, Double(completedFiles) / Double(totalFiles))
            }
            self.statusMessage = status
        }
        manager.onFileCompleted = { [weak self] in
            self?.activeOnComplete?()
        }
        manager.onBatchFinished = { [weak self] success, downloadedCount, errorMessage in
            guard let self else { return }
            self.isSyncing = false
            if success {
                self.progress = 1
                self.statusMessage = "Synced \(downloadedCount) file(s)"
                self.lastError = nil
                self.lastSyncAt = self.loadSyncState().lastSyncAt ?? Date()
            } else {
                self.lastError = errorMessage ?? "Download paused — tap Sync to resume."
                self.statusMessage = ""
            }
            self.activeOnComplete?()
        }
    }

    var progressPercent: Int {
        Int((min(1.0, max(0.0, progress)) * 100).rounded())
    }

    var formattedProgressBytes: String? {
        guard totalBytes > 0 else { return nil }
        let down = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
        let tot = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(down) / \(tot)"
    }

    func normalizedRemoteRoot() -> String {
        let trimmed = remoteFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            return ""
        }
        return trimmed.hasPrefix("/") ? trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")).prepended("/") : "/\(trimmed)"
    }

    private var lastAutoCheckAt: Date?

    /// Automatically checks Dropbox on foreground activation (throttled to once per 60s).
    func syncIfStale(minInterval: TimeInterval = 60, onComplete: @escaping @MainActor () -> Void) async {
        guard !isSyncing else { return }
        if let lastAutoCheckAt, Date().timeIntervalSince(lastAutoCheckAt) < minInterval {
            return
        }
        lastAutoCheckAt = Date()
        await sync(isBackground: false, onComplete: onComplete)
    }

    /// Checks Dropbox manifest, then hands off all file downloads to iOS's background
    /// `URLSession` daemon so downloads finish even if the screen locks or you switch apps.
    func sync(isBackground: Bool = false, onComplete: @escaping @MainActor () -> Void) async {
        self.activeOnComplete = onComplete
        guard !isSyncing else { return }

        isSyncing = true
        lastError = nil
        progress = 0
        downloadedBytes = 0
        totalBytes = 0
        statusMessage = "Checking Dropbox…"

        do {
            let token = try await authClient.validAccessToken()
            let remoteRoot = normalizedRemoteRoot()
            let entries = try await listAllFiles(at: remoteRoot, token: token)

            let remoteRootLower = remoteRoot.lowercased()
            var fileEntries: [(relativePath: String, remotePath: String, rev: String, size: Int64)] = []
            for entry in entries where entry.tag == "file" {
                guard let pathLower = entry.path_lower,
                      let pathDisplay = entry.path_display,
                      let rev = entry.rev else { continue }
                let rel: String
                if remoteRootLower.isEmpty {
                    rel = pathDisplay.hasPrefix("/") ? String(pathDisplay.dropFirst()) : pathDisplay
                } else if pathLower.hasPrefix(remoteRootLower + "/") {
                    rel = String(pathDisplay.dropFirst(remoteRootLower.count + 1))
                } else {
                    continue
                }
                fileEntries.append((rel, pathDisplay, rev, entry.size ?? 0))
            }

            guard let manifestEntry = fileEntries.first(where: {
                $0.relativePath.lowercased() == ListeningSyncManifest.manifestFilename.lowercased()
            }) else {
                throw DropboxSyncError.missingManifest
            }

            try FileManager.default.createDirectory(at: localRootURL, withIntermediateDirectories: true)

            var state = loadSyncState()
            let localManifestURL = localRootURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
            if state.revisions[ListeningSyncManifest.manifestFilename] != manifestEntry.rev
                || !FileManager.default.fileExists(atPath: localManifestURL.path) {
                statusMessage = "Downloading library manifest…"
                try await fetchManifest(remotePath: manifestEntry.remotePath, to: localManifestURL, token: token)
                state.revisions[ListeningSyncManifest.manifestFilename] = manifestEntry.rev
                saveSyncState(state)
            }

            let manifestData = try Data(contentsOf: localManifestURL)
            let manifest = try ListeningSyncManifest.makeDecoder().decode(ListeningSyncManifest.self, from: manifestData)

            // Detect newly dropped tracks compared to previous baseline sync
            var allCurrentTrackEntries: [(id: String, title: String, playlistName: String)] = []
            var seenInManifest = Set<String>()
            for playlist in manifest.playlists {
                for track in playlist.tracks {
                    let key = track.id.uuidString
                    if seenInManifest.insert(key).inserted {
                        allCurrentTrackEntries.append((id: key, title: track.title, playlistName: playlist.name))
                    }
                }
            }

            let newTracksToNotify: [BackgroundNewTrack]
            if let known = state.knownTrackIDs {
                let knownSet = Set(known)
                newTracksToNotify = allCurrentTrackEntries
                    .filter { !knownSet.contains($0.id) }
                    .map { BackgroundNewTrack(title: $0.title, playlistName: $0.playlistName) }
            } else {
                newTracksToNotify = []
            }

            // Build list of missing/updated artwork & audio files
            var neededRelativePaths = Set<String>()
            for playlist in manifest.playlists {
                if let art = playlist.cover.imageRelativePath {
                    neededRelativePaths.insert(art)
                }
                for track in playlist.tracks {
                    neededRelativePaths.insert(track.audioRelativePath)
                }
            }

            let entryByLower = Dictionary(
                uniqueKeysWithValues: fileEntries.map { ($0.relativePath.lowercased(), $0) }
            )

            let toDownload = neededRelativePaths.sorted().compactMap { rel -> (relativePath: String, remotePath: String, rev: String, size: Int64)? in
                guard let entry = entryByLower[rel.lowercased()] else { return nil }
                let localURL = localRootURL.appendingPathComponent(rel)
                if state.revisions[rel] == entry.rev && FileManager.default.fileExists(atPath: localURL.path) {
                    return nil
                }
                return entry
            }

            if toDownload.isEmpty {
                pruneUnusedFiles(keeping: neededRelativePaths)
                state.knownTrackIDs = allCurrentTrackEntries.map(\.id)
                state.lastSyncAt = Date()
                saveSyncState(state)
                lastSyncAt = state.lastSyncAt
                progress = 1
                statusMessage = "Up to date"
                isSyncing = false
                onComplete()
                if !newTracksToNotify.isEmpty {
                    await notificationManager?.notifyNewTracks(newTracksToNotify.map { ($0.title, $0.playlistName) })
                }
                return
            }

            // Reload manifest right away so new playlists/folders show up while audio downloads in background
            onComplete()

            // Request notification permission softly so the completion alert works when finished in background
            if !isBackground {
                Task { await notificationManager?.requestPermissionIfNeeded() }
            }

            let plannedTotalBytes = toDownload.reduce(Int64(0)) { $0 + max(0, $1.size) }
            totalBytes = plannedTotalBytes
            statusMessage = "Starting background download (\(toDownload.count) files)…"

            let job = BackgroundSyncJob(
                neededRelativePaths: Array(neededRelativePaths),
                allTrackIDs: allCurrentTrackEntries.map(\.id),
                newTracks: newTracksToNotify,
                totalFiles: toDownload.count,
                totalBytes: plannedTotalBytes,
                completedFiles: 0,
                completedBytes: 0,
                isBackgroundRefresh: isBackground
            )

            BackgroundDownloadManager.shared.startBatch(
                items: toDownload,
                job: job,
                token: token,
                asciiSafeArg: Self.asciiSafeDropboxArg
            )
            // Keep `isSyncing = true`; BackgroundDownloadManager flips it back when all downloads complete.
        } catch {
            lastError = error.localizedDescription
            statusMessage = ""
            isSyncing = false
        }
    }

    /// Zero-key fallback: imports a user-selected folder from the iOS Files picker.
    func importLocalFolder(_ folderURL: URL, onComplete: @escaping @MainActor () -> Void) async {
        guard !isSyncing else { return }
        isSyncing = true
        lastError = nil
        progress = 0
        downloadedBytes = 0
        totalBytes = 0
        statusMessage = "Importing folder…"
        defer { isSyncing = false }

        let didAccess = folderURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { folderURL.stopAccessingSecurityScopedResource() }
        }

        do {
            let fm = FileManager.default
            let srcManifest = folderURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
            guard fm.fileExists(atPath: srcManifest.path) else {
                throw DropboxSyncError.missingManifest
            }

            try fm.createDirectory(at: localRootURL, withIntermediateDirectories: true)
            let manifestData = try Data(contentsOf: srcManifest)
            let manifest = try ListeningSyncManifest.makeDecoder().decode(ListeningSyncManifest.self, from: manifestData)

            let dstManifest = localRootURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
            try manifestData.write(to: dstManifest, options: .atomic)

            var needed = Set<String>()
            for playlist in manifest.playlists {
                if let art = playlist.cover.imageRelativePath { needed.insert(art) }
                for track in playlist.tracks { needed.insert(track.audioRelativePath) }
            }

            let sorted = needed.sorted()
            for (idx, rel) in sorted.enumerated() {
                let src = folderURL.appendingPathComponent(rel)
                guard fm.fileExists(atPath: src.path) else { continue }
                let dst = localRootURL.appendingPathComponent(rel)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                statusMessage = "Copying \(idx + 1)/\(sorted.count)…"
                if fm.fileExists(atPath: dst.path) {
                    try? fm.removeItem(at: dst)
                }
                try fm.copyItem(at: src, to: dst)
                progress = Double(idx + 1) / Double(max(1, sorted.count))
            }

            pruneUnusedFiles(keeping: needed)

            var state = loadSyncState()
            state.knownTrackIDs = manifest.playlists.flatMap { $0.tracks.map { $0.id.uuidString } }
            state.lastSyncAt = Date()
            saveSyncState(state)
            lastSyncAt = state.lastSyncAt
            statusMessage = "Imported \(sorted.count) file(s)"
            onComplete()
        } catch {
            lastError = error.localizedDescription
            statusMessage = ""
        }
    }

    // MARK: - Dropbox HTTP Helpers

    private func listAllFiles(at path: String, token: String) async throws -> [DropboxEntry] {
        var collected: [DropboxEntry] = []
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/files/list_folder")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "path": path,
            "recursive": true,
            "include_deleted": false
        ])

        var page: DropboxListResponse = try await performJSONRequest(request)
        collected.append(contentsOf: page.entries)

        while page.has_more {
            var nextReq = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/files/list_folder/continue")!)
            nextReq.httpMethod = "POST"
            nextReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            nextReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            nextReq.httpBody = try JSONSerialization.data(withJSONObject: ["cursor": page.cursor])
            page = try await performJSONRequest(nextReq)
            collected.append(contentsOf: page.entries)
        }

        return collected
    }

    private func performJSONRequest<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DropboxSyncError.apiError(-1, "Invalid server response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Request failed"
            throw DropboxSyncError.apiError(http.statusCode, message)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func fetchManifest(remotePath: String, to destinationURL: URL, token: String) async throws {
        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.asciiSafeDropboxArg(["path": remotePath]), forHTTPHeaderField: "Dropbox-API-Arg")

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DropboxSyncError.apiError(-1, "Invalid download response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Download failed"
            throw DropboxSyncError.apiError(http.statusCode, message)
        }
        try data.write(to: destinationURL, options: .atomic)
    }

    private static func asciiSafeDropboxArg(_ object: [String: String]) -> String {
        guard let rawData = try? JSONSerialization.data(withJSONObject: object),
              let rawString = String(data: rawData, encoding: .utf8) else {
            return "{}"
        }
        var result = ""
        result.reserveCapacity(rawString.count)
        for scalar in rawString.unicodeScalars {
            if scalar.value < 0x80 {
                result.append(Character(scalar))
            } else if scalar.value <= 0xFFFF {
                result.append(String(format: "\\u%04x", scalar.value))
            } else {
                let adjusted = scalar.value - 0x10000
                let high = 0xD800 + (adjusted >> 10)
                let low = 0xDC00 + (adjusted & 0x3FF)
                result.append(String(format: "\\u%04x\\u%04x", high, low))
            }
        }
        return result
    }

    private func pruneUnusedFiles(keeping: Set<String>) {
        let fm = FileManager.default
        let keepingLower = Set(keeping.map { $0.lowercased() })
        for folder in ["audio", "artwork"] {
            let dir = localRootURL.appendingPathComponent(folder, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                let rel = "\(folder)/\(item.lastPathComponent)".lowercased()
                if !keepingLower.contains(rel) {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    private func loadSyncState() -> LocalSyncState {
        guard let data = try? Data(contentsOf: syncStateURL),
              let state = try? JSONDecoder().decode(LocalSyncState.self, from: data) else {
            return LocalSyncState()
        }
        return state
    }

    private func saveSyncState(_ state: LocalSyncState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: syncStateURL, options: .atomic)
        }
    }
}

private extension String {
    func prepended(_ prefix: String) -> String {
        hasPrefix(prefix) ? self : prefix + self
    }
}
