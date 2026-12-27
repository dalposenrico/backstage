import Foundation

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
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var lastError: String?

    let authClient: DropboxAuthClient
    private let localRootURL: URL
    private let syncStateURL: URL

    init(authClient: DropboxAuthClient, localRootURL: URL) {
        self.authClient = authClient
        self.localRootURL = localRootURL
        self.syncStateURL = localRootURL.appendingPathComponent("sync-state.json")
        self.remoteFolderPath = UserDefaults.standard.string(forKey: Self.remoteFolderDefaultsKey) ?? ""
        self.lastSyncAt = loadSyncState().lastSyncAt
    }

    func normalizedRemoteRoot() -> String {
        let trimmed = remoteFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            return ""
        }
        return trimmed.hasPrefix("/") ? trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")).prepended("/") : "/\(trimmed)"
    }

    func sync(onComplete: @escaping @MainActor () -> Void) async {
        guard !isSyncing else { return }
        isSyncing = true
        lastError = nil
        progress = 0
        statusMessage = "Checking Dropbox…"
        defer { isSyncing = false }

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

            // Always fetch the latest manifest first if changed
            var state = loadSyncState()
            let localManifestURL = localRootURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
            if state.revisions[ListeningSyncManifest.manifestFilename] != manifestEntry.rev
                || !FileManager.default.fileExists(atPath: localManifestURL.path) {
                statusMessage = "Downloading library manifest…"
                try await downloadFile(remotePath: manifestEntry.remotePath, to: localManifestURL, token: token)
                state.revisions[ListeningSyncManifest.manifestFilename] = manifestEntry.rev
                saveSyncState(state)
            }

            let manifestData = try Data(contentsOf: localManifestURL)
            let manifest = try ListeningSyncManifest.makeDecoder().decode(ListeningSyncManifest.self, from: manifestData)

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

            if toDownload.isEmpty {
                progress = 1
                statusMessage = "Up to date"
            } else {
                for (index, item) in toDownload.enumerated() {
                    let filename = (item.relativePath as NSString).lastPathComponent
                    statusMessage = "Downloading \(index + 1)/\(toDownload.count): \(filename)"
                    let destURL = localRootURL.appendingPathComponent(item.relativePath)
                    try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try await downloadFile(remotePath: item.remotePath, to: destURL, token: token)
                    state.revisions[item.relativePath] = item.rev
                    saveSyncState(state)
                    progress = Double(index + 1) / Double(toDownload.count)
                }
                statusMessage = "Synced \(toDownload.count) updated file(s)"
            }

            // Prune stale local files strictly inside audio/ and artwork/
            pruneUnusedFiles(in: localRootURL.appendingPathComponent("audio", isDirectory: true), prefix: "audio/", keeping: neededRelativePaths)
            pruneUnusedFiles(in: localRootURL.appendingPathComponent("artwork", isDirectory: true), prefix: "artwork/", keeping: neededRelativePaths)

            state.lastSyncAt = Date()
            saveSyncState(state)
            lastSyncAt = state.lastSyncAt
            onComplete()
        } catch {
            lastError = error.localizedDescription
            statusMessage = ""
        }
    }

    /// Zero-key fallback: imports a user-selected folder from the iOS Files picker
    /// (including a Dropbox folder visible in Files) into local offline storage.
    func importLocalFolder(_ folderURL: URL, onComplete: @escaping @MainActor () -> Void) async {
        guard !isSyncing else { return }
        isSyncing = true
        lastError = nil
        progress = 0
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
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DropboxSyncError.apiError(-1, "Invalid server response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Request failed"
            throw DropboxSyncError.apiError(http.statusCode, message)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func downloadFile(remotePath: String, to destinationURL: URL, token: String) async throws {
        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.asciiSafeDropboxArg(["path": remotePath]), forHTTPHeaderField: "Dropbox-API-Arg")

        let (tempURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DropboxSyncError.apiError(-1, "Invalid download response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let errData = (try? Data(contentsOf: tempURL)) ?? Data()
            let message = String(data: errData, encoding: .utf8) ?? "Download failed"
            throw DropboxSyncError.apiError(http.statusCode, message)
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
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
                // UTF-16 surrogate pair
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
            let rel = (prefix + item.lastPathComponent).lowercased()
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
