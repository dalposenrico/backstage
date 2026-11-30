import Foundation

struct ProjectScanProgress: Equatable, Sendable {
    let currentFolder: String
    let foldersScanned: Int
    let projectsFound: Int
    let totalFolders: Int?
    let isMeasuring: Bool

    init(
        currentFolder: String,
        foldersScanned: Int,
        projectsFound: Int,
        totalFolders: Int? = nil,
        isMeasuring: Bool = false
    ) {
        self.currentFolder = currentFolder
        self.foldersScanned = foldersScanned
        self.projectsFound = projectsFound
        self.totalFolders = totalFolders
        self.isMeasuring = isMeasuring
    }

    var fractionComplete: Double? {
        guard let totalFolders, totalFolders > 0 else { return nil }
        return min(max(Double(foldersScanned) / Double(totalFolders), 0), 1)
    }

    var percentComplete: Int? {
        fractionComplete.map { min(100, max(0, Int(($0 * 100).rounded()))) }
    }
}

struct IncrementalScanResult: Sendable {
    let tree: [FolderNode]
    let snapshot: LibrarySnapshot
    let hasChanges: Bool
    let reusedProjectCount: Int
    let rescannedProjectCount: Int
}

enum ProjectScanner {
    static let audioExtensions: Set<String> = [
        "mp3", "wav", "aiff", "aif", "m4a", "flac", "ogg", "caf", "opus", "alac", "aac"
    ]

    private static let trackKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey
    ]

    private static let scanFolderKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey
    ]

    private static let exportFolderNames: Set<String> = [
        "version", "versions", "export", "exports", "bounce", "bounces",
        "mix", "mixes", "master", "masters", "render", "renders", "demo", "demos"
    ]

    private static let ignoredAudioFolderNames: Set<String> = [
        "samples", "recorded", "processed", "freeze", "backup", "ableton project info"
    ]

    private static let ignoredOrganizationalFolderNames: Set<String> = [
        "samples", "recorded", "processed", "freeze", "backup", "ableton project info",
        "node_modules", ".git", "deriveddata", "previous builds"
    ]

    static func scan(
        root: URL,
        cache: ProjectInspectionCache? = nil,
        progress: @escaping @Sendable (ProjectScanProgress) -> Void = { _ in }
    ) async -> [FolderNode] {
        await Task.detached(priority: .userInitiated) {
            progress(ProjectScanProgress(
                currentFolder: "Measuring \(root.lastPathComponent)…",
                foldersScanned: 0,
                projectsFound: 0
            ))
            var countVisited = Set<String>()
            let totalFolders = countScannableFolders(at: root, depth: 0, visited: &countVisited) { _ in }
            var reporter = ScanReporter(root: root, totalFolders: totalFolders, progress: progress)
            var buildVisited = Set<String>()
            var state = IncrementalBuildState(
                previousProjects: [:],
                previousStamps: [:],
                newStamps: [:]
            )
            let tree = buildTree(
                at: root,
                depth: 0,
                reporter: &reporter,
                cache: cache,
                visited: &buildVisited,
                state: &state
            )?.children ?? []
            return tree
        }.value
    }

    /// Single-pass incremental scan that reuses unchanged project entries from `existingSnapshot`
    /// without re-reading `.als` XML, `Backup/`, or export subfolders unless a project's stamp changed.
    static func scanIncremental(
        root: URL,
        existingSnapshot: LibrarySnapshot?,
        cache: ProjectInspectionCache? = nil,
        progress: @escaping @Sendable (ProjectScanProgress) -> Void = { _ in }
    ) async -> IncrementalScanResult {
        await Task.detached(priority: .userInitiated) {
            let previousProjects = existingSnapshot?.projectsByStandardizedPath() ?? [:]
            let previousStamps = existingSnapshot?.projectStamps ?? [:]
            let estimatedTotal: Int
            if let existingSnapshot {
                estimatedTotal = max(1, existingSnapshot.totalFoldersScanned)
            } else {
                var countVisited = Set<String>()
                var measuredCount = 0
                estimatedTotal = max(1, countScannableFolders(at: root, depth: 0, visited: &countVisited) { folder in
                    measuredCount += 1
                    progress(ProjectScanProgress(
                        currentFolder: folder.lastPathComponent,
                        foldersScanned: measuredCount,
                        projectsFound: 0,
                        totalFolders: nil,
                        isMeasuring: true
                    ))
                })
            }

            var reporter = ScanReporter(root: root, totalFolders: estimatedTotal, progress: progress)
            var visited = Set<String>()
            var state = IncrementalBuildState(
                previousProjects: previousProjects,
                previousStamps: previousStamps,
                newStamps: [:]
            )

            let tree = buildTree(
                at: root,
                depth: 0,
                reporter: &reporter,
                cache: cache,
                visited: &visited,
                state: &state
            )?.children ?? []

            let currentPaths = Set(state.newStamps.keys)
            let previousPaths = Set(previousProjects.keys)
            let hasChanges = existingSnapshot == nil
                || state.rescannedCount > 0
                || currentPaths != previousPaths

            let snapshot = LibrarySnapshot(
                rootPath: root.standardizedFileURL.path,
                folderTree: tree,
                projectStamps: state.newStamps,
                totalFoldersScanned: reporter.foldersScanned,
                updatedAt: Date()
            )

            return IncrementalScanResult(
                tree: tree,
                snapshot: snapshot,
                hasChanges: hasChanges,
                reusedProjectCount: state.reusedCount,
                rescannedProjectCount: state.rescannedCount
            )
        }.value
    }

    static func scanProject(at folder: URL, cache: ProjectInspectionCache? = nil) async -> Project? {
        await Task.detached(priority: .userInitiated) {
            var reporter = ScanReporter(root: folder, totalFolders: 1, progress: { _ in })
            var visited = Set<String>()
            var state = IncrementalBuildState(
                previousProjects: [:],
                previousStamps: [:],
                newStamps: [:]
            )
            return buildTree(
                at: folder,
                depth: 0,
                reporter: &reporter,
                cache: cache,
                visited: &visited,
                state: &state
            )?.project
        }.value
    }

    static func computeProjectStamp(at folder: URL, rootContents: [URL]? = nil) -> ProjectFolderStamp? {
        let fm = FileManager.default
        let contents: [URL]
        if let rootContents {
            contents = rootContents
        } else if let fetched = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(trackKeys),
            options: .skipsHiddenFiles
        ) {
            contents = fetched
        } else {
            return nil
        }

        var alsEntries: [LibraryFileStamp] = []
        var rootAudioEntries: [LibraryFileStamp] = []
        var offloadMarkerModTime: TimeInterval?
        var exportDirs: [URL] = []

        for url in contents {
            let res = try? url.resourceValues(forKeys: trackKeys)
            let isDir = res?.isDirectory ?? false
            let modTime = res?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            let size = Int64(res?.fileSize ?? 0)
            let ext = url.pathExtension.lowercased()

            if isDir {
                if exportFolderNames.contains(url.lastPathComponent.lowercased()) {
                    exportDirs.append(url)
                }
            } else if ext == "als" {
                alsEntries.append(LibraryFileStamp(name: url.lastPathComponent, modTime: modTime, size: size))
            } else if audioExtensions.contains(ext) {
                rootAudioEntries.append(LibraryFileStamp(name: url.lastPathComponent, modTime: modTime, size: size))
            } else if url.lastPathComponent == ProjectOffloadStore.markerFileName {
                offloadMarkerModTime = modTime
            }
        }

        alsEntries.sort { $0.name < $1.name }
        rootAudioEntries.sort { $0.name < $1.name }

        let backupFolder = folder.appendingPathComponent("Backup", isDirectory: true)
        let backupModDate = (try? fm.attributesOfItem(atPath: backupFolder.path)[.modificationDate] as? Date)?
            .timeIntervalSinceReferenceDate

        var exportFolderStamps: [LibraryFolderStamp] = []
        for exportDir in exportDirs {
            collectExportFolderStamps(at: exportDir, relativeTo: folder, depth: 0, into: &exportFolderStamps)
        }
        exportFolderStamps.sort { $0.relativePath < $1.relativePath }

        return ProjectFolderStamp(
            alsEntries: alsEntries,
            rootAudioEntries: rootAudioEntries,
            backupFolderModTime: backupModDate,
            exportFolderStamps: exportFolderStamps,
            offloadMarkerModTime: offloadMarkerModTime
        )
    }

    private static func collectExportFolderStamps(
        at dir: URL,
        relativeTo projectFolder: URL,
        depth: Int,
        into stamps: inout [LibraryFolderStamp]
    ) {
        guard depth < 5,
              !ignoredAudioFolderNames.contains(dir.lastPathComponent.lowercased()),
              let contents = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: .skipsHiddenFiles
              ) else { return }

        let dirModTime = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date)?
            .timeIntervalSinceReferenceDate ?? 0

        var latestChildMod: TimeInterval = 0
        var subDirs: [URL] = []
        for item in contents {
            let res = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            if let mod = res?.contentModificationDate?.timeIntervalSinceReferenceDate, mod > latestChildMod {
                latestChildMod = mod
            }
            if res?.isDirectory == true {
                subDirs.append(item)
            }
        }

        let relativePath = String(dir.path.dropFirst(projectFolder.path.count + 1))
        stamps.append(LibraryFolderStamp(
            relativePath: relativePath,
            modTime: dirModTime,
            fileCount: contents.count,
            latestChildModTime: latestChildMod
        ))

        for subDir in subDirs {
            collectExportFolderStamps(at: subDir, relativeTo: projectFolder, depth: depth + 1, into: &stamps)
        }
    }

    private struct IncrementalBuildState {
        let previousProjects: [String: Project]
        let previousStamps: [String: ProjectFolderStamp]
        var newStamps: [String: ProjectFolderStamp]
        var reusedCount = 0
        var rescannedCount = 0
    }

    private static func isScannableSubdirectory(_ url: URL) -> Bool {
        let lowerName = url.lastPathComponent.lowercased()
        guard !ignoredOrganizationalFolderNames.contains(lowerName) else { return false }
        let res = try? url.resourceValues(forKeys: Set(scanFolderKeys))
        guard res?.isDirectory == true else { return false }
        if res?.isPackage == true { return false }
        return true
    }

    /// A lightweight first pass gives the UI a truthful denominator without
    /// walking inside Ableton projects, samples, backups, bundles, or export folders.
    private static func countScannableFolders(
        at folder: URL,
        depth: Int,
        visited: inout Set<String>,
        onVisit: ((URL) -> Void)? = nil
    ) -> Int {
        guard depth < 8 else { return 0 }
        let canonical = folder.resolvingSymlinksInPath().path
        guard visited.insert(canonical).inserted else { return 0 }
        onVisit?(folder)

        guard let contents = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: scanFolderKeys,
                options: .skipsHiddenFiles
              ) else { return 1 }

        if contents.contains(where: { $0.pathExtension.lowercased() == "als" || $0.lastPathComponent == ProjectOffloadStore.markerFileName }) {
            return 1
        }
        return 1 + contents.reduce(into: 0) { count, item in
            if isScannableSubdirectory(item) {
                count += countScannableFolders(at: item, depth: depth + 1, visited: &visited, onVisit: onVisit)
            }
        }
    }

    // Recursively builds a FolderNode tree.
    // Folders with a .als file → Ableton project leaf (even if no audio exports yet).
    // Folders without .als    → organizational node; recurse into subdirs.
    private static func buildTree(
        at folder: URL,
        depth: Int,
        reporter: inout ScanReporter,
        cache: ProjectInspectionCache?,
        visited: inout Set<String>,
        state: inout IncrementalBuildState
    ) -> FolderNode? {
        guard depth < 8 else { return nil }
        let canonical = folder.resolvingSymlinksInPath().path
        guard visited.insert(canonical).inserted else { return nil }

        reporter.entering(folder)

        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(trackKeys) + [.tagNamesKey],
            options: .skipsHiddenFiles
        ) else { return nil }

        let alsFiles = contents.filter { $0.pathExtension.lowercased() == "als" }
        let offloadMarker = contents.first { $0.lastPathComponent == ProjectOffloadStore.markerFileName }

        let isProjectFolder = offloadMarker != nil || !alsFiles.isEmpty
        if isProjectFolder {
            let stdPath = folder.standardizedFileURL.path
            if let currentStamp = computeProjectStamp(at: folder, rootContents: contents) {
                state.newStamps[stdPath] = currentStamp
                if let cachedStamp = state.previousStamps[stdPath],
                   cachedStamp == currentStamp,
                   let cachedProject = state.previousProjects[stdPath] {
                    state.reusedCount += 1
                    reporter.foundProject(in: folder)
                    return FolderNode(url: folder, name: cachedProject.name, project: cachedProject, children: [])
                }
            }
        }

        let offloadRecord = offloadMarker != nil ? ProjectOffloadStore.readMarker(in: folder) : nil

        if let record = offloadRecord {
            // This is an offloaded project folder preserved for offline browsing and auditioning
            let originalModDate = record.metadataSnapshot.originalLatestModification ?? record.offloadedDate
            var tracks = audioFilesInProject(folder, rootContents: contents)
            if tracks.isEmpty, let cachedURL = record.cachedExportURL, fm.fileExists(atPath: cachedURL.path) {
                tracks = [Track(url: cachedURL, modificationDate: originalModDate, creationDate: originalModDate, relativeFolder: "")]
            }
            let versions: [AbletonVersion] = !alsFiles.isEmpty
                ? alsVersionsIn(alsFiles)
                : record.metadataSnapshot.versionNames.map { name in
                    AbletonVersion(
                        url: folder.appendingPathComponent("\(name).als"),
                        modificationDate: originalModDate,
                        creationDate: originalModDate
                    )
                }
            let attrs = try? folder.resourceValues(forKeys: [.creationDateKey, .tagNamesKey])
            let project = Project(
                name: record.projectName.isEmpty ? cleanName(folder.lastPathComponent) : record.projectName,
                folderURL: folder,
                tracks: tracks,
                versions: versions,
                creationDate: attrs?.creationDate ?? originalModDate,
                tags: attrs?.tagNames ?? record.metadataSnapshot.tags,
                bpm: record.metadataSnapshot.bpm,
                plugins: record.metadataSnapshot.plugins,
                activity: ProjectActivity(
                    backupCount: record.metadataSnapshot.activityBackupCount,
                    sessionCount: record.metadataSnapshot.activitySessionCount,
                    estimatedWorkTime: record.metadataSnapshot.activityEstimatedWorkTime
                ),
                latestModification: originalModDate,
                key: record.metadataSnapshot.key,
                timeSignature: record.metadataSnapshot.timeSignature,
                liveVersion: record.metadataSnapshot.liveVersion,
                tracksCount: record.metadataSnapshot.tracksCount,
                samplesCount: record.metadataSnapshot.samplesCount,
                isOffloaded: true,
                offloadedFreedBytes: record.freedBytes,
                offloadedArchiveURL: record.archiveURL
            )
            state.rescannedCount += 1
            reporter.foundProject(in: folder)
            return FolderNode(url: folder, name: project.name, project: project, children: [])
        } else if !alsFiles.isEmpty {
            // This is an active Ableton project folder
            let tracks   = audioFilesInProject(folder, rootContents: contents)
            let versions = alsVersionsIn(alsFiles)
            let attrs    = try? folder.resourceValues(forKeys: [.creationDateKey, .tagNamesKey])
            let backupFiles = abletonBackups(in: folder)
            let inspection = inspection(
                projectFiles: alsFiles,
                backupFiles: backupFiles,
                cache: cache
            )

            let project = Project(
                name: cleanName(folder.lastPathComponent),
                folderURL: folder,
                tracks: tracks,
                versions: versions,
                creationDate: attrs?.creationDate,
                tags: attrs?.tagNames ?? [],
                bpm: inspection.bpm,
                plugins: inspection.plugins,
                activity: inspection.activity,
                key: inspection.key,
                timeSignature: inspection.timeSignature,
                liveVersion: inspection.liveVersion,
                tracksCount: inspection.tracksCount,
                samplesCount: inspection.samplesCount
            )
            state.rescannedCount += 1
            reporter.foundProject(in: folder)
            return FolderNode(url: folder, name: project.name, project: project, children: [])
        }

        // Organizational folder — recurse into scannable subdirectories
        var children: [FolderNode] = []
        for item in contents where isScannableSubdirectory(item) {
            if let child = buildTree(
                at: item,
                depth: depth + 1,
                reporter: &reporter,
                cache: cache,
                visited: &visited,
                state: &state
            ) {
                children.append(child)
            }
        }
        guard !children.isEmpty else { return nil }

        let sorted = children.sorted {
            if $0.isProject != $1.isProject { return !$0.isProject }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
        return FolderNode(url: folder, name: folder.lastPathComponent, project: nil, children: sorted)
    }

    /// Reads the project's XML once, then serves the result from the cache for as
    /// long as the `.als` files keep the same paths, sizes, and dates.
    private static func inspection(
        projectFiles: [URL],
        backupFiles: [URL],
        cache: ProjectInspectionCache?
    ) -> AbletonProjectInspector.Result {
        let resume = { (cached: CachedInspection) in
            AbletonProjectInspector.Result(
                bpm: cached.bpm,
                plugins: cached.plugins,
                activity: cached.activity,
                key: cached.key,
                timeSignature: cached.timeSignature,
                liveVersion: cached.liveVersion,
                tracksCount: cached.tracksCount,
                samplesCount: cached.samplesCount
            )
        }
        guard let cache,
              let fingerprint = AbletonProjectInspector.fingerprint(
                projectFiles: projectFiles,
                backupFiles: backupFiles
              ) else {
            return AbletonProjectInspector.inspect(
                projectFiles: projectFiles,
                backupFiles: backupFiles
            )
        }

        if let cached = cache.cached(for: fingerprint),
           cached.schemaVersion == 2 || cached.tracksCount != nil {
            return resume(cached)
        }

        let inspected = AbletonProjectInspector.inspect(
            projectFiles: projectFiles,
            backupFiles: backupFiles
        )
        cache.store(
            CachedInspection(
                bpm: inspected.bpm,
                plugins: inspected.plugins,
                activity: inspected.activity,
                key: inspected.key,
                timeSignature: inspected.timeSignature,
                liveVersion: inspected.liveVersion,
                tracksCount: inspected.tracksCount,
                samplesCount: inspected.samplesCount,
                schemaVersion: 2
            ),
            for: fingerprint
        )
        return inspected
    }

    private static func abletonBackups(in projectFolder: URL) -> [URL] {
        let backupFolder = projectFolder.appendingPathComponent("Backup", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: backupFolder,
            includingPropertiesForKeys: Array(trackKeys),
            options: .skipsHiddenFiles
        ) else { return [] }
        return files.filter { $0.pathExtension.lowercased() == "als" }
    }

    // Root audio is always an export candidate. Nested audio is scanned only inside
    // clearly export-oriented folders, never Ableton's Samples/Recorded/Processed tree.
    private static func audioFilesInProject(_ projectFolder: URL, rootContents: [URL]) -> [Track] {
        var tracks = tracks(in: rootContents, relativeFolder: "")
        for url in rootContents {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true,
                  exportFolderNames.contains(url.lastPathComponent.lowercased()) else { continue }
            tracks += audioFilesRecursively(at: url, relativeTo: projectFolder, depth: 0)
        }
        return tracks.sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
    }

    private static func audioFilesRecursively(at folder: URL, relativeTo projectFolder: URL, depth: Int) -> [Track] {
        guard depth < 5,
              !ignoredAudioFolderNames.contains(folder.lastPathComponent.lowercased()),
              let contents = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: Array(trackKeys),
                options: .skipsHiddenFiles
              ) else { return [] }

        let relative = String(folder.path.dropFirst(projectFolder.path.count + 1))
        var found = tracks(in: contents, relativeFolder: relative)
        for url in contents {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                found += audioFilesRecursively(at: url, relativeTo: projectFolder, depth: depth + 1)
            }
        }
        return found
    }

    private static func tracks(in contents: [URL], relativeFolder: String) -> [Track] {
        contents.compactMap { url in
            let res = try? url.resourceValues(forKeys: trackKeys)
            guard !(res?.isDirectory ?? true),
                  audioExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            return Track(url: url,
                         modificationDate: res?.contentModificationDate,
                         creationDate: res?.creationDate,
                         relativeFolder: relativeFolder)
        }
    }

    // .als files in the project root (the Backup/ subdir is never recursed, so only
    // the current + any manually-saved .als variants appear here).
    private static func alsVersionsIn(_ urls: [URL]) -> [AbletonVersion] {
        urls.compactMap { url in
            let res = try? url.resourceValues(forKeys: trackKeys)
            return AbletonVersion(url: url,
                                  modificationDate: res?.contentModificationDate,
                                  creationDate: res?.creationDate)
        }
        .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
    }

    private static func cleanName(_ folderName: String) -> String {
        folderName.hasSuffix(" Project")
            ? String(folderName.dropLast(" Project".count))
            : folderName
    }

    private struct ScanReporter {
        let rootName: String
        let rootComponents: [String]
        let totalFolders: Int?
        let progress: @Sendable (ProjectScanProgress) -> Void
        var foldersScanned = 0
        var projectsFound = 0

        init(root: URL, totalFolders: Int?, progress: @escaping @Sendable (ProjectScanProgress) -> Void) {
            self.rootName = root.lastPathComponent
            self.rootComponents = root.standardizedFileURL.pathComponents
            self.totalFolders = totalFolders
            self.progress = progress
        }

        mutating func entering(_ folder: URL) {
            foldersScanned += 1
            emit(folder)
        }

        mutating func foundProject(in folder: URL) {
            projectsFound += 1
            emit(folder)
        }

        private func emit(_ folder: URL) {
            let folderComponents = folder.standardizedFileURL.pathComponents
            let relativeComponents = Array(folderComponents.dropFirst(rootComponents.count))
            let displayPath = relativeComponents.isEmpty
                ? rootName
                : relativeComponents.joined(separator: " / ")
            progress(ProjectScanProgress(
                currentFolder: displayPath,
                foldersScanned: foldersScanned,
                projectsFound: projectsFound,
                totalFolders: totalFolders
            ))
        }
    }
}
