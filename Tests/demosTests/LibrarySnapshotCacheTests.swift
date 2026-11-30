import XCTest
@testable import demos

final class LibrarySnapshotCacheTests: XCTestCase {
    private var root: URL!
    private var cacheDir: URL!

    override func setUpWithError() throws {
        let id = UUID().uuidString
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gvhq-lib-root-\(id)", isDirectory: true)
        cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gvhq-lib-cache-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: cacheDir)
    }

    private func makeProject(
        relativeFolder: String,
        alsName: String,
        bpm: Double,
        exportName: String? = nil
    ) throws -> URL {
        let folder = root.appendingPathComponent(relativeFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Ableton MajorVersion="5" MinorVersion="12.0_12050" Creator="Ableton Live 12.0">
            <LiveSet>
                <MainTrack>
                    <DeviceChain>
                        <Mixer>
                            <Tempo><Manual Value="\(bpm)"/></Tempo>
                        </Mixer>
                    </DeviceChain>
                </MainTrack>
            </LiveSet>
        </Ableton>
        """
        let alsURL = folder.appendingPathComponent(alsName)
        XCTAssertTrue(Gunzip.writeTextFile(xml, to: alsURL))
        if let exportName {
            let exportDir = folder.appendingPathComponent("Exports", isDirectory: true)
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            try Data([0, 1, 2, 3]).write(to: exportDir.appendingPathComponent(exportName))
        }
        return folder
    }

    func testIncrementalScanReusesUnchangedProjectsAndOnlyRescansChangedOnes() async throws {
        let firstFolder = try makeProject(relativeFolder: "2026/Alpha", alsName: "Alpha.als", bpm: 120)
        _ = try makeProject(relativeFolder: "2026/Beta", alsName: "Beta.als", bpm: 128)

        let inspectionCache = ProjectInspectionCache(fileURL: cacheDir.appendingPathComponent("inspection.json"))
        let snapshotCache = LibrarySnapshotCache(fileURL: cacheDir.appendingPathComponent("snapshot.json"))

        // 1. Initial scan
        let firstScan = await ProjectScanner.scanIncremental(
            root: root,
            existingSnapshot: nil,
            cache: inspectionCache
        )
        XCTAssertTrue(firstScan.hasChanges)
        XCTAssertEqual(firstScan.reusedProjectCount, 0)
        XCTAssertEqual(firstScan.rescannedProjectCount, 2)
        snapshotCache.save(firstScan.snapshot)

        let loadedSnapshot = try XCTUnwrap(snapshotCache.load(forRootURL: root))

        // 2. Unchanged reopen -> reuses all projects with zero rescans
        let secondScan = await ProjectScanner.scanIncremental(
            root: root,
            existingSnapshot: loadedSnapshot,
            cache: inspectionCache
        )
        XCTAssertFalse(secondScan.hasChanges)
        XCTAssertEqual(secondScan.reusedProjectCount, 2)
        XCTAssertEqual(secondScan.rescannedProjectCount, 0)

        // 3. Modify only Alpha (add an export) -> only Alpha rescans, Beta is reused
        let exportDir = firstFolder.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        try Data([1, 2, 3, 4]).write(to: exportDir.appendingPathComponent("Alpha Mix.wav"))

        let thirdScan = await ProjectScanner.scanIncremental(
            root: root,
            existingSnapshot: secondScan.snapshot,
            cache: inspectionCache
        )
        XCTAssertTrue(thirdScan.hasChanges)
        XCTAssertEqual(thirdScan.reusedProjectCount, 1)
        XCTAssertEqual(thirdScan.rescannedProjectCount, 1)

        let alpha = try XCTUnwrap(thirdScan.tree.flatMap { $0.allProjects() }.first { $0.name == "Alpha" })
        XCTAssertEqual(alpha.tracks.first?.displayName, "Alpha Mix")

        // 4. Delete Alpha -> detected cleanly
        try FileManager.default.removeItem(at: firstFolder)
        let fourthScan = await ProjectScanner.scanIncremental(
            root: root,
            existingSnapshot: thirdScan.snapshot,
            cache: inspectionCache
        )
        XCTAssertTrue(fourthScan.hasChanges)
        XCTAssertEqual(fourthScan.tree.flatMap { $0.allProjects() }.map(\.name), ["Beta"])
    }

    func testSnapshotCacheIgnoresDifferentRootFolder() throws {
        let snapshotCache = LibrarySnapshotCache(fileURL: cacheDir.appendingPathComponent("snapshot.json"))
        let snap = LibrarySnapshot(
            rootPath: root.standardizedFileURL.path,
            folderTree: [],
            projectStamps: [:],
            totalFoldersScanned: 1,
            updatedAt: Date()
        )
        snapshotCache.save(snap)

        XCTAssertNotNil(snapshotCache.load(forRootURL: root))
        XCTAssertNil(snapshotCache.load(forRootURL: URL(fileURLWithPath: "/tmp/other-root")))
    }

    func testScannerSkipsPackagesAndChangeRouterIgnoresAbletonTempFiles() async throws {
        _ = try makeProject(relativeFolder: "Originals/Real Song", alsName: "Real Song.als", bpm: 118)

        // Create a .app bundle with a decoy .als inside it — must be ignored
        let decoyBundle = root.appendingPathComponent("Decoy.app/Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: decoyBundle, withIntermediateDirectories: true)
        try Data().write(to: decoyBundle.appendingPathComponent("ShouldIgnore.als"))

        let result = await ProjectScanner.scanIncremental(root: root, existingSnapshot: nil)
        let names = result.tree.flatMap { $0.allProjects() }.map(\.name)
        XCTAssertEqual(names, ["Real Song"])

        let routed = ProjectLibraryChangeRouter.projectFoldersToRefresh(
            changedURLs: [
                root.appendingPathComponent("Originals/Real Song/Real Song.als~"),
                root.appendingPathComponent("Originals/Undo.tmp")
            ],
            projectFolderURLs: [root.appendingPathComponent("Originals/Real Song")],
            rootURL: root
        )
        XCTAssertEqual(routed, [])
    }

    func testScanProgressComputesClampedPercentage() {
        let half = ProjectScanProgress(currentFolder: "2026", foldersScanned: 5, projectsFound: 2, totalFolders: 10)
        XCTAssertEqual(half.percentComplete, 50)

        let over = ProjectScanProgress(currentFolder: "2026", foldersScanned: 12, projectsFound: 2, totalFolders: 10)
        XCTAssertEqual(over.percentComplete, 100)

        let measuring = ProjectScanProgress(currentFolder: "2026", foldersScanned: 3, projectsFound: 0, totalFolders: nil, isMeasuring: true)
        XCTAssertNil(measuring.percentComplete)
        XCTAssertTrue(measuring.isMeasuring)
    }
}
