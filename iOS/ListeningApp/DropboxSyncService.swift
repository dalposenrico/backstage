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
    var partialRevisions: [String: String] = [:]
    var knownTrackIDs: [String]?
    var lastSyncAt: Date?
}

enum DropboxSyncError: LocalizedError {
    case apiError(Int, String)
    case missingManifest
    case unexpectedRangeReset

    var errorDescription: String? {
        switch self {
        case .apiError(let code, let message):
            return "Dropbox error (\(code)): \(message)"
        case .missingManifest:
            return "Could not find listening-library.json in that Dropbox folder. Run iPhone Sync on your Mac first."
        case .unexpectedRangeReset:
            return "Download offset mismatch; retrying file from the start."
        }
    }
}

/// Streams bytes directly to a `.part` file on disk so downloads resume from the exact
/// byte offset after screen locks, app switches, or transient Wi-Fi drops.
private final class ResumableDropboxDownloadDelegate: NSObject, URLSessionDataDelegate {
    private let partURL: URL
    private let requestedOffset: Int64
    private let onBytesWritten: (Int64) -> Void

    private var fileHandle: FileHandle?
    private var totalWritten: Int64 = 0
    private var statusCode: Int = 0
    private var errorBody = Data()
    private var httpResponse: HTTPURLResponse?
    private var didFailOpening = false
    private var continuation: CheckedContinuation<Int, Error>?

    init(
        partURL: URL,
        requestedOffset: Int64,
        onBytesWritten: @escaping (Int64) -> Void
    ) {
        self.partURL = partURL
        self.requestedOffset = requestedOffset
        self.totalWritten = requestedOffset
        self.onBytesWritten = onBytesWritten
    }

    func start(request: URLRequest, configuration: URLSessionConfiguration) async throws -> (statusCode: Int, errorBody: Data) {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer {
            session.finishTasksAndInvalidate()
            try? fileHandle?.close()
            fileHandle = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let task = session.dataTask(with: request)
            task.resume()
        }.asTuple(errorBody: errorBody)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        httpResponse = http
        statusCode = http.statusCode

        if http.statusCode == 206 {
            // Partial content: append to existing .part file
            do {
                let handle = try FileHandle(forWritingTo: partURL)
                try handle.seekToEnd()
                fileHandle = handle
                totalWritten = requestedOffset
                completionHandler(.allow)
            } catch {
                didFailOpening = true
                completionHandler(.cancel)
            }
        } else if http.statusCode == 200 {
            // Fresh full response: truncate/create .part from byte 0
            do {
                FileManager.default.createFile(atPath: partURL.path, contents: nil)
                fileHandle = try FileHandle(forWritingTo: partURL)
                totalWritten = 0
                onBytesWritten(0)
                completionHandler(.allow)
            } catch {
                didFailOpening = true
                completionHandler(.cancel)
            }
        } else {
            // Non-2xx (e.g. 416, 401, 500): allow small error body to be collected
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let fileHandle {
            do {
                try fileHandle.write(contentsOf: data)
                totalWritten += Int64(data.count)
                onBytesWritten(totalWritten)
            } catch {
                didFailOpening = true
                dataTask.cancel()
            }
        } else if errorBody.count < 8192 {
            errorBody.append(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? fileHandle?.synchronize()
        try? fileHandle?.close()
        fileHandle = nil

        guard let continuation else { return }
        self.continuation = nil

        if let error {
            continuation.resume(throwing: error)
        } else if didFailOpening {
            continuation.resume(throwing: DropboxSyncError.apiError(-1, "Could not write partial download to disk."))
        } else {
            continuation.resume(returning: statusCode)
        }
    }
}

private extension Int {
    func asTuple(errorBody: Data) -> (statusCode: Int, errorBody: Data) {
        (statusCode: self, errorBody: errorBody)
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
    @Published private(set) var shouldResumeOnForeground = false

    let authClient: DropboxAuthClient
    private let localRootURL: URL
    private let syncStateURL: URL
    private weak var notificationManager: NotificationManager?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private lazy var sessionConfiguration: URLSessionConfiguration = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        config.httpMaximumConnectionsPerHost = 2
        return config
    }()
    private lazy var urlSession: URLSession = {
        URLSession(configuration: sessionConfiguration)
    }()

    init(authClient: DropboxAuthClient, localRootURL: URL, notificationManager: NotificationManager? = nil) {
        self.authClient = authClient
        self.localRootURL = localRootURL
        self.notificationManager = notificationManager
        self.syncStateURL = localRootURL.appendingPathComponent("sync-state.json")
        self.remoteFolderPath = UserDefaults.standard.string(forKey: Self.remoteFolderDefaultsKey) ?? ""
        self.lastSyncAt = loadSyncState().lastSyncAt
    }

    func bind(notificationManager: NotificationManager) {
        self.notificationManager = notificationManager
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

    func sync(isBackground: Bool = false, onComplete: @escaping @MainActor () -> Void) async {
        guard !isSyncing else { return }
        isSyncing = true
        shouldResumeOnForeground = false
        lastError = nil
        progress = 0
        downloadedBytes = 0
        totalBytes = 0
        statusMessage = "Checking Dropbox…"

        if !isBackground {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        beginBackgroundProtection()

        defer {
            isSyncing = false
            if !isBackground {
                UIApplication.shared.isIdleTimerDisabled = false
            }
            endBackgroundProtection()
        }

        do {
            var token = try await authClient.validAccessToken()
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

            // Fetch latest manifest first if changed
            var state = loadSyncState()
            let localManifestURL = localRootURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
            if state.revisions[ListeningSyncManifest.manifestFilename] != manifestEntry.rev
                || !FileManager.default.fileExists(atPath: localManifestURL.path) {
                statusMessage = "Downloading library manifest…"
                try await downloadFileResumable(
                    relativePath: ListeningSyncManifest.manifestFilename,
                    remotePath: manifestEntry.remotePath,
                    remoteRev: manifestEntry.rev,
                    expectedSize: manifestEntry.size,
                    to: localManifestURL,
                    state: &state,
                    token: token
                ) { _ in }
                state.revisions[ListeningSyncManifest.manifestFilename] = manifestEntry.rev
                saveSyncState(state)
            }

            let manifestData = try Data(contentsOf: localManifestURL)
            let manifest = try ListeningSyncManifest.makeDecoder().decode(ListeningSyncManifest.self, from: manifestData)

            // Detect newly dropped tracks compared to the previous baseline sync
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

            let newTracksToNotify: [(title: String, playlistName: String)]
            if let known = state.knownTrackIDs {
                let knownSet = Set(known)
                newTracksToNotify = allCurrentTrackEntries
                    .filter { !knownSet.contains($0.id) }
                    .map { (title: $0.title, playlistName: $0.playlistName) }
            } else {
                newTracksToNotify = []
            }

            // Determine only files referenced by the manifest (artwork + audio)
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

            let plannedTotalBytes = toDownload.reduce(Int64(0)) { $0 + max(0, $1.size) }
            totalBytes = plannedTotalBytes

            // Account for any already-saved `.part` bytes matching the current remote `rev`
            let existingPartialBytes = toDownload.reduce(Int64(0)) { sum, item in
                guard state.partialRevisions[item.relativePath] == item.rev else { return sum }
                let partURL = localRootURL.appendingPathComponent(item.relativePath + ".part")
                let sz = (try? partURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
                return sum + min(sz, item.size)
            }
            downloadedBytes = existingPartialBytes
            if plannedTotalBytes > 0 {
                progress = min(1.0, Double(existingPartialBytes) / Double(plannedTotalBytes))
            }

            if toDownload.isEmpty {
                progress = 1
                statusMessage = "Up to date"
            } else {
                var completedBytesBeforeCurrent: Int64 = 0
                var remainingPartialSum = existingPartialBytes

                for (index, item) in toDownload.enumerated() {
                    let filename = (item.relativePath as NSString).lastPathComponent
                    statusMessage = "Downloading \(index + 1)/\(toDownload.count): \(filename)"
                    let destURL = localRootURL.appendingPathComponent(item.relativePath)
                    try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                    // Subtract this file's pre-existing partial bytes from remaining pool before streaming
                    let itemPartialStart: Int64 = {
                        guard state.partialRevisions[item.relativePath] == item.rev else { return 0 }
                        let partURL = URL(fileURLWithPath: destURL.path + ".part")
                        let sz = (try? partURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
                        return min(sz, item.size)
                    }()
                    remainingPartialSum = max(0, remainingPartialSum - itemPartialStart)

                    // Refresh token if needed during long multi-file syncs
                    token = try await authClient.validAccessToken()

                    let baseBytes = completedBytesBeforeCurrent
                    let trailingPartialBytes = remainingPartialSum
                    try await downloadFileResumableWithRetry(
                        relativePath: item.relativePath,
                        remotePath: item.remotePath,
                        remoteRev: item.rev,
                        expectedSize: item.size,
                        to: destURL,
                        state: &state,
                        token: token
                    ) { [weak self] fileTotalBytes in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let currentTotal = baseBytes + fileTotalBytes + trailingPartialBytes
                            self.downloadedBytes = min(currentTotal, max(self.totalBytes, currentTotal))
                            if self.totalBytes > 0 {
                                self.progress = min(1.0, Double(currentTotal) / Double(self.totalBytes))
                            }
                        }
                    }

                    completedBytesBeforeCurrent += max(0, item.size)
                    downloadedBytes = min(completedBytesBeforeCurrent + remainingPartialSum, max(totalBytes, completedBytesBeforeCurrent))
                    progress = totalBytes > 0
                        ? min(1.0, Double(completedBytesBeforeCurrent + remainingPartialSum) / Double(totalBytes))
                        : Double(index + 1) / Double(toDownload.count)

                    state.revisions[item.relativePath] = item.rev
                    state.partialRevisions.removeValue(forKey: item.relativePath)
                    saveSyncState(state)

                    // Make each finished track playable immediately even if later tracks are still downloading
                    onComplete()
                }
                progress = 1
                statusMessage = "Synced \(toDownload.count) updated file(s)"
            }

            // Prune stale local files strictly inside audio/ and artwork/ (preserving active .part files)
            pruneUnusedFiles(in: localRootURL.appendingPathComponent("audio", isDirectory: true), prefix: "audio/", keeping: neededRelativePaths)
            pruneUnusedFiles(in: localRootURL.appendingPathComponent("artwork", isDirectory: true), prefix: "artwork/", keeping: neededRelativePaths)

            state.knownTrackIDs = allCurrentTrackEntries.map(\.id)
            state.lastSyncAt = Date()
            saveSyncState(state)
            lastSyncAt = state.lastSyncAt
            onComplete()

            if !newTracksToNotify.isEmpty {
                await notificationManager?.notifyNewTracks(newTracksToNotify)
            } else if isBackground {
                statusMessage = "Up to date"
            }
        } catch {
            if Self.isTransientNetworkError(error) {
                shouldResumeOnForeground = true
                lastError = "Connessione interrotta — i byte scaricati sono salvati. Ritorna nell'app o premi Sync per continuare."
            } else {
                lastError = error.localizedDescription
            }
            statusMessage = ""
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

            pruneUnusedFiles(in: localRootURL.appendingPathComponent("audio", isDirectory: true), prefix: "audio/", keeping: needed)
            pruneUnusedFiles(in: localRootURL.appendingPathComponent("artwork", isDirectory: true), prefix: "artwork/", keeping: needed)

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

    // MARK: - Background Protection

    private func beginBackgroundProtection() {
        endBackgroundProtection()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ListeningDropboxSync") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endBackgroundProtection()
            }
        }
    }

    private func endBackgroundProtection() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }

    private static func isTransientNetworkError(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let transientCodes: Set<Int> = [
            NSURLErrorNetworkConnectionLost,
            NSURLErrorTimedOut,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotConnectToHost,
            NSURLErrorDataNotAllowed
        ]
        return transientCodes.contains(ns.code)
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

    private func downloadFileResumableWithRetry(
        relativePath: String,
        remotePath: String,
        remoteRev: String,
        expectedSize: Int64,
        to destinationURL: URL,
        state: inout LocalSyncState,
        token: String,
        onBytes: @escaping (Int64) -> Void
    ) async throws {
        var lastError: Error?
        for attempt in 0..<4 {
            do {
                try await downloadFileResumable(
                    relativePath: relativePath,
                    remotePath: remotePath,
                    remoteRev: remoteRev,
                    expectedSize: expectedSize,
                    to: destinationURL,
                    state: &state,
                    token: token,
                    onBytes: onBytes
                )
                return
            } catch {
                lastError = error
                guard Self.isTransientNetworkError(error), attempt < 3 else {
                    throw error
                }
                let delaySeconds = UInt64(attempt + 1)
                statusMessage = "Connessione persa, riprendo… (\(attempt + 1)/3)"
                try? await Task.sleep(nanoseconds: delaySeconds * 1_500_000_000)
            }
        }
        if let lastError { throw lastError }
    }

    private func downloadFileResumable(
        relativePath: String,
        remotePath: String,
        remoteRev: String,
        expectedSize: Int64,
        to destinationURL: URL,
        state: inout LocalSyncState,
        token: String,
        onBytes: @escaping (Int64) -> Void
    ) async throws {
        let fm = FileManager.default
        let partURL = URL(fileURLWithPath: destinationURL.path + ".part")

        // Discard stale partial file if the remote revision changed
        if let savedPartialRev = state.partialRevisions[relativePath], savedPartialRev != remoteRev {
            try? fm.removeItem(at: partURL)
            state.partialRevisions.removeValue(forKey: relativePath)
        }

        var existingOffset: Int64 = 0
        if fm.fileExists(atPath: partURL.path),
           let size = (try? partURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            existingOffset = Int64(size)
            if expectedSize > 0 && existingOffset > expectedSize {
                try? fm.removeItem(at: partURL)
                existingOffset = 0
            }
        }

        // If the `.part` file already reached the exact expected byte count, finalize immediately
        if expectedSize > 0 && existingOffset == expectedSize && state.partialRevisions[relativePath] == remoteRev {
            try finalizePartialFile(partURL: partURL, to: destinationURL, fileManager: fm)
            onBytes(expectedSize)
            return
        }

        state.partialRevisions[relativePath] = remoteRev
        saveSyncState(state)

        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.asciiSafeDropboxArg(["path": remotePath]), forHTTPHeaderField: "Dropbox-API-Arg")
        if existingOffset > 0 {
            request.setValue("bytes=\(existingOffset)-", forHTTPHeaderField: "Range")
        }

        let delegate = ResumableDropboxDownloadDelegate(
            partURL: partURL,
            requestedOffset: existingOffset,
            onBytesWritten: onBytes
        )
        let result = try await delegate.start(request: request, configuration: sessionConfiguration)

        if result.statusCode == 416 {
            let finalSize = (try? partURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
            if expectedSize > 0 && finalSize >= expectedSize {
                try finalizePartialFile(partURL: partURL, to: destinationURL, fileManager: fm)
                onBytes(expectedSize)
                return
            }
            try? fm.removeItem(at: partURL)
            state.partialRevisions.removeValue(forKey: relativePath)
            saveSyncState(state)
            throw DropboxSyncError.unexpectedRangeReset
        }

        guard (200..<300).contains(result.statusCode) else {
            let message = String(data: result.errorBody, encoding: .utf8) ?? "Download failed"
            throw DropboxSyncError.apiError(result.statusCode, message)
        }

        try finalizePartialFile(partURL: partURL, to: destinationURL, fileManager: fm)
    }

    private func finalizePartialFile(partURL: URL, to destinationURL: URL, fileManager fm: FileManager) throws {
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: partURL)
        } else {
            try fm.moveItem(at: partURL, to: destinationURL)
        }
    }

    /// Escapes non-ASCII Unicode characters as `\uXXXX` as required by Dropbox's HTTP header spec.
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

    private func pruneUnusedFiles(in dir: URL, prefix: String, keeping: Set<String>) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return
        }
        let keepingLower = Set(keeping.map { $0.lowercased() })
        for item in items {
            let name = item.lastPathComponent
            let baseName = name.hasSuffix(".part") ? String(name.dropLast(5)) : name
            let rel = (prefix + baseName).lowercased()
            if !keepingLower.contains(rel) {
                try? fm.removeItem(at: item)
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
