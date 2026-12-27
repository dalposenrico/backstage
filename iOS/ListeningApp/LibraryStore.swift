import Foundation
import UIKit

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var folders: [ListeningSyncFolder] = []
    @Published private(set) var playlists: [ListeningSyncPlaylist] = []
    @Published private(set) var lastExportedAt: Date?
    @Published private(set) var localCacheBytes: Int64 = 0

    let rootURL: URL
    private let imageCache = NSCache<NSURL, UIImage>()

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.rootURL = appSupport.appendingPathComponent("goodvibrationsListening", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        imageCache.removeAllObjects()
        let manifestURL = rootURL.appendingPathComponent(ListeningSyncManifest.manifestFilename)
        if let data = try? Data(contentsOf: manifestURL),
           let manifest = try? ListeningSyncManifest.makeDecoder().decode(ListeningSyncManifest.self, from: data) {
            folders = manifest.folders
            playlists = manifest.playlists
            lastExportedAt = manifest.exportedAt
        } else {
            folders = []
            playlists = []
            lastExportedAt = nil
        }
        refreshCacheSize()
    }

    func folder(for id: UUID) -> ListeningSyncFolder? {
        folders.first { $0.id == id }
    }

    func playlist(for id: UUID) -> ListeningSyncPlaylist? {
        playlists.first { $0.id == id }
    }

    func folders(in parentID: UUID?, search: String = "", sort: ListeningSortOption = .recentlyUpdated) -> [ListeningSyncFolder] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = folders.filter { folder in
            guard folder.parentFolderID == parentID else { return false }
            guard !trimmed.isEmpty else { return true }
            return folder.name.localizedCaseInsensitiveContains(trimmed)
        }
        return matching.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch sort {
            case .recentlyUpdated: return lhs.updatedAt > rhs.updatedAt
            case .name: return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .dateCreated: return lhs.createdAt > rhs.createdAt
            }
        }
    }

    func playlists(in folderID: UUID?, search: String = "", sort: ListeningSortOption = .recentlyUpdated) -> [ListeningSyncPlaylist] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = playlists.filter { playlist in
            guard playlist.folderID == folderID else { return false }
            guard !trimmed.isEmpty else { return true }
            return playlist.name.localizedCaseInsensitiveContains(trimmed)
                || playlist.subtitle.localizedCaseInsensitiveContains(trimmed)
                || playlist.tracks.contains { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
        return matching.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch sort {
            case .recentlyUpdated: return lhs.updatedAt > rhs.updatedAt
            case .name: return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .dateCreated: return lhs.createdAt > rhs.createdAt
            }
        }
    }

    func itemCount(in folderID: UUID) -> Int {
        folders.filter { $0.parentFolderID == folderID }.count
            + playlists.filter { $0.folderID == folderID }.count
    }

    func coverPreviews(in folderID: UUID, limit: Int = 4) -> [ListeningSyncPlaylist] {
        var collected: [ListeningSyncPlaylist] = []
        var visited = Set<UUID>()
        var queue: [UUID] = [folderID]

        while !queue.isEmpty && collected.count < limit {
            let current = queue.removeFirst()
            guard visited.insert(current).inserted else { continue }
            let direct = playlists.filter { $0.folderID == current }.sorted { $0.updatedAt > $1.updatedAt }
            for pl in direct {
                collected.append(pl)
                if collected.count == limit { break }
            }
            let children = folders.filter { $0.parentFolderID == current }.map(\.id)
            queue.append(contentsOf: children)
        }
        return collected
    }

    func artworkImage(for playlist: ListeningSyncPlaylist) -> UIImage? {
        guard let rel = playlist.cover.imageRelativePath else { return nil }
        let url = rootURL.appendingPathComponent(rel)
        if let cached = imageCache.object(forKey: url as NSURL) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        imageCache.setObject(image, forKey: url as NSURL)
        return image
    }

    func audioURL(for track: ListeningSyncTrack) -> URL {
        rootURL.appendingPathComponent(track.audioRelativePath)
    }

    func isAudioDownloaded(for track: ListeningSyncTrack) -> Bool {
        FileManager.default.fileExists(atPath: audioURL(for: track).path)
    }

    func clearAudioCache() {
        let fm = FileManager.default
        try? fm.removeItem(at: rootURL.appendingPathComponent("audio", isDirectory: true))
        try? fm.removeItem(at: rootURL.appendingPathComponent("sync-state.json"))
        refreshCacheSize()
    }

    var formattedCacheSize: String {
        ByteCountFormatter.string(fromByteCount: localCacheBytes, countStyle: .file)
    }

    func refreshCacheSize() {
        let root = rootURL
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            var total: Int64 = 0
            if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in enumerator {
                    if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                        total += Int64(size)
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.localCacheBytes = total
            }
        }
    }
}
