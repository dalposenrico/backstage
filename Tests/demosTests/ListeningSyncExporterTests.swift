import XCTest
@testable import demos

final class ListeningSyncExporterTests: XCTestCase {
    var tempDir: URL!
    var sourceDir: URL!
    var syncDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        sourceDir = tempDir.appendingPathComponent("sources", isDirectory: true)
        syncDir = tempDir.appendingPathComponent("dropbox-sync", isDirectory: true)
        try? FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    func testExportsPortableManifestDeduplicatesAudioAndSkipsUnchangedFiles() throws {
        let wavURL = sourceDir.appendingPathComponent("My Sketch (v2).wav")
        try Data("RIFF-audio-1".utf8).write(to: wavURL)
        let artURL = sourceDir.appendingPathComponent("cover.jpg")
        try Data("jpeg-bytes".utf8).write(to: artURL)

        let folder = ListeningFolder(name: "SKETCHES")
        let trackA = ListeningTrack(
            filePath: wavURL.path,
            customTitle: "Sketch Two",
            notes: "Bring up sub",
            customBpm: 128,
            customKey: "Fm",
            cachedDuration: 42.5,
            isFavorite: true
        )
        let trackB = ListeningTrack(filePath: wavURL.path, isFavorite: false)
        let playlist1 = ListeningPlaylist(
            name: "NOVEMBER",
            subtitle: "WIPs",
            folderID: folder.id,
            cover: ListeningCoverStyle(imageFilename: "cover.jpg", gradientID: "acid", cropPosition: .top),
            tracks: [trackA]
        )
        let playlist2 = ListeningPlaylist(
            name: "FAVORITES",
            cover: ListeningCoverStyle(gradientID: "obsidian"),
            tracks: [trackB]
        )

        let inputs = [
            ListeningSyncPlaylistInput(
                playlist: playlist1,
                artworkSourceURL: artURL,
                resolvedTrackMeta: [trackA.id: (bpm: 130, key: "Gm")],
                resolvedMarkers: [trackA.id: [
                    ListeningSyncMarker(id: "m1", fraction: 0.25, endFraction: 0.5, title: "Drop", note: "Big hit", isAbletonLocator: true)
                ]]
            ),
            ListeningSyncPlaylistInput(
                playlist: playlist2,
                artworkSourceURL: nil,
                resolvedTrackMeta: [:]
            )
        ]

        // First export copies unique audio once and artwork once
        let first = try ListeningSyncExporter.export(folders: [folder], playlists: inputs, to: syncDir)
        XCTAssertEqual(first.folderCount, 1)
        XCTAssertEqual(first.playlistCount, 2)
        XCTAssertEqual(first.trackCount, 2)
        XCTAssertEqual(first.copiedAudioCount, 1)
        XCTAssertEqual(first.skippedAudioCount, 0)
        XCTAssertEqual(first.copiedArtworkCount, 1)
        XCTAssertTrue(first.missingTrackTitles.isEmpty)

        // Verify manifest JSON uses relative paths with zero absolute Mac paths
        let manifestURL = syncDir.appendingPathComponent(ListeningSyncManifest.manifestFilename)
        let rawJSON = try String(contentsOf: manifestURL, encoding: .utf8)
        XCTAssertFalse(rawJSON.contains(sourceDir.path))

        let decoded = try ListeningSyncExporter.makeDecoder().decode(ListeningSyncManifest.self, from: Data(rawJSON.utf8))
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.playlists[0].tracks[0].bpm, 130)
        XCTAssertEqual(decoded.playlists[0].tracks[0].key, "Gm")
        XCTAssertEqual(decoded.playlists[0].tracks[0].isFavorite, true)
        XCTAssertEqual(decoded.playlists[0].tracks[0].notes, "Bring up sub")
        XCTAssertEqual(decoded.playlists[0].tracks[0].markers?.first?.title, "Drop")
        XCTAssertEqual(decoded.playlists[0].tracks[0].markers?.first?.endFraction, 0.5)
        XCTAssertEqual(decoded.playlists[0].cover.imageRelativePath, "artwork/cover.jpg")

        // Second export with no changes skips audio copy
        let second = try ListeningSyncExporter.export(folders: [folder], playlists: inputs, to: syncDir)
        XCTAssertEqual(second.copiedAudioCount, 0)
        XCTAssertEqual(second.skippedAudioCount, 1)
    }

    func testPrunesStaleSyncFilesAndReportsMissingSourcesWithoutTouchingOriginals() throws {
        let wavURL = sourceDir.appendingPathComponent("keep.wav")
        try Data("keep-data".utf8).write(to: wavURL)
        let missingURL = sourceDir.appendingPathComponent("gone.wav")

        let staleDir = syncDir.appendingPathComponent("audio", isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        let staleFile = staleDir.appendingPathComponent("old-track.wav")
        try Data("old".utf8).write(to: staleFile)

        let playlist = ListeningPlaylist(
            name: "TEST",
            tracks: [
                ListeningTrack(filePath: wavURL.path),
                ListeningTrack(filePath: missingURL.path, customTitle: "Missing Track")
            ]
        )

        let summary = try ListeningSyncExporter.export(
            folders: [],
            playlists: [ListeningSyncPlaylistInput(playlist: playlist, artworkSourceURL: nil, resolvedTrackMeta: [:])],
            to: syncDir
        )

        XCTAssertEqual(summary.trackCount, 1)
        XCTAssertEqual(summary.prunedFileCount, 1)
        XCTAssertEqual(summary.missingTrackTitles, ["Missing Track"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleFile.path))
        // Original source file untouched
        XCTAssertEqual(try Data(contentsOf: wavURL), Data("keep-data".utf8))
    }

    func testAudioRelativePathIsDeterministicAndSanitized() {
        let p1 = ListeningSyncExporter.audioRelativePath(forSourcePath: "/Users/me/Music/My Song: Draft #2?.WAV")
        let p2 = ListeningSyncExporter.audioRelativePath(forSourcePath: "/Users/me/Music/My Song: Draft #2?.WAV")
        XCTAssertEqual(p1, p2)
        XCTAssertTrue(p1.hasPrefix("audio/"))
        XCTAssertTrue(p1.hasSuffix(".wav"))
        XCTAssertFalse(p1.contains(":"))
        XCTAssertFalse(p1.contains("?"))
    }

    @MainActor
    func testDefaultDropboxAppFolderPrefersExistingLocaleContainer() throws {
        let fakeDropbox = tempDir.appendingPathComponent("Dropbox", isDirectory: true)
        try FileManager.default.createDirectory(
            at: fakeDropbox.appendingPathComponent("Applicazioni", isDirectory: true),
            withIntermediateDirectories: true
        )
        let resolved = ListeningSyncStore.defaultDropboxAppFolderURL(dropboxRoot: fakeDropbox)
        XCTAssertEqual(resolved.path, fakeDropbox.appendingPathComponent("Applicazioni/Goodvibrations App").path)
    }

    func testExportProgressCallbackReportsCompletion() throws {
        let wavURL = sourceDir.appendingPathComponent("progress.wav")
        try Data(repeating: 0x41, count: 1024).write(to: wavURL)
        let playlist = ListeningPlaylist(name: "P", tracks: [ListeningTrack(filePath: wavURL.path)])

        let recorder = ProgressRecorder()
        _ = try ListeningSyncExporter.export(
            folders: [],
            playlists: [ListeningSyncPlaylistInput(playlist: playlist, artworkSourceURL: nil, resolvedTrackMeta: [:])],
            to: syncDir,
            onProgress: { recorder.record($0) }
        )

        let last = recorder.last
        XCTAssertEqual(last?.percent, 100)
        XCTAssertEqual(last?.completedFiles, 1)
        XCTAssertEqual(last?.totalFiles, 1)
    }

    func testInspectCloudUploadStatusReturnsNilForLocalDirectory() throws {
        try Data("{}".utf8).write(to: sourceDir.appendingPathComponent(ListeningSyncManifest.manifestFilename))
        XCTAssertNil(ListeningSyncExporter.inspectCloudUploadStatus(in: sourceDir))
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ListeningExportProgress] = []

    func record(_ progress: ListeningExportProgress) {
        lock.lock()
        items.append(progress)
        lock.unlock()
    }

    var last: ListeningExportProgress? {
        lock.lock()
        defer { lock.unlock() }
        return items.last
    }
}
