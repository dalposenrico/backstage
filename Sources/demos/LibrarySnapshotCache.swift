import Foundation

struct LibraryFileStamp: Codable, Equatable, Sendable {
    let name: String
    let modTime: TimeInterval
    let size: Int64
}

struct LibraryFolderStamp: Codable, Equatable, Sendable {
    let relativePath: String
    let modTime: TimeInterval
    let fileCount: Int
    let latestChildModTime: TimeInterval
}

struct ProjectFolderStamp: Codable, Equatable, Sendable {
    let alsEntries: [LibraryFileStamp]
    let rootAudioEntries: [LibraryFileStamp]
    let backupFolderModTime: TimeInterval?
    let exportFolderStamps: [LibraryFolderStamp]
    let offloadMarkerModTime: TimeInterval?
}

struct LibrarySnapshot: Codable, Sendable {
    static let currentVersion = 1

    var version: Int = currentVersion
    var rootPath: String
    var folderTree: [FolderNode]
    var projectStamps: [String: ProjectFolderStamp]
    var totalFoldersScanned: Int
    var updatedAt: Date

    func projectsByStandardizedPath() -> [String: Project] {
        var map: [String: Project] = [:]
        for project in folderTree.flatMap({ $0.allProjects() }) {
            map[project.folderURL.standardizedFileURL.path] = project
        }
        return map
    }
}

final class LibrarySnapshotCache: @unchecked Sendable {
    nonisolated static let defaultFileURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = appSupport.appendingPathComponent("Backstage", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("library-snapshot.json")
    }()

    private let fileURL: URL

    init(fileURL: URL = LibrarySnapshotCache.defaultFileURL) {
        self.fileURL = fileURL
    }

    func load(forRootURL rootURL: URL) -> LibrarySnapshot? {
        let standardizedRoot = rootURL.standardizedFileURL.path
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data),
              snapshot.version == LibrarySnapshot.currentVersion,
              snapshot.rootPath == standardizedRoot else {
            return nil
        }
        return snapshot
    }

    func save(_ snapshot: LibrarySnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }

    func replacingProject(_ project: Project, stamp: ProjectFolderStamp?, in existing: LibrarySnapshot) -> LibrarySnapshot {
        var updated = existing
        updated.folderTree = updated.folderTree.map { $0.replacingProject(project) }
        if let stamp {
            updated.projectStamps[project.folderURL.standardizedFileURL.path] = stamp
        }
        updated.updatedAt = Date()
        return updated
    }
}

final class ScanProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastEmitTime: CFAbsoluteTime = 0
    private let minInterval: CFAbsoluteTime

    init(minInterval: CFAbsoluteTime = 0.09) {
        self.minInterval = minInterval
    }

    func shouldEmit() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastEmitTime >= minInterval {
            lastEmitTime = now
            return true
        }
        return false
    }
}
