import XCTest
@testable import demos

@MainActor
final class ListeningStoreTests: XCTestCase {

    var tempDir: URL!
    var storageURL: URL!
    var artworkDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storageURL = tempDir.appendingPathComponent("listening-library.json")
        artworkDir = tempDir.appendingPathComponent("Listening Artwork", isDirectory: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    private func makeStore() -> ListeningStore {
        ListeningStore(storageURL: storageURL, artworkDirectory: artworkDir)
    }

    private func makeProject(name: String, folderName: String? = nil, bpm: Double? = 128) throws -> Project {
        let folder = tempDir.appendingPathComponent(folderName ?? name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Project(
            name: name,
            folderURL: folder,
            tracks: [],
            versions: [],
            creationDate: nil,
            tags: [],
            bpm: bpm,
            plugins: [],
            activity: ProjectActivity()
        )
    }

    func testStartsEmptyByDefault() {
        let store = makeStore()
        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertTrue(store.playlists.isEmpty)
        XCTAssertTrue(store.folders(in: nil).isEmpty)
        XCTAssertTrue(store.playlists(in: nil).isEmpty)
    }

    func testFolderAndPlaylistCRUDAndPersistence() {
        let store = makeStore()
        let folder = store.createFolder(name: "goodvibrations")
        let subFolder = store.createFolder(name: "2026 Ideas", parentFolderID: folder.id)
        let playlist = store.createPlaylist(name: "NOVEMBER SKETCHES", subtitle: "goodvibrations", folderID: subFolder.id)

        XCTAssertEqual(store.folders(in: nil).map(\.id), [folder.id])
        XCTAssertEqual(store.folders(in: folder.id).map(\.id), [subFolder.id])
        XCTAssertEqual(store.playlists(in: subFolder.id).map(\.id), [playlist.id])
        XCTAssertEqual(store.itemCount(in: folder.id), 1)
        XCTAssertEqual(store.coverPreviews(in: folder.id).map(\.id), [playlist.id])
        XCTAssertEqual(store.breadcrumbFolders(for: subFolder.id).map(\.name), ["goodvibrations", "2026 Ideas"])

        // Reload from disk
        let reloaded = makeStore()
        XCTAssertEqual(reloaded.folders.count, 2)
        XCTAssertEqual(reloaded.playlists.count, 1)
        XCTAssertEqual(reloaded.playlists.first?.name, "NOVEMBER SKETCHES")
        XCTAssertEqual(reloaded.playlists.first?.subtitle, "goodvibrations")
    }

    func testFolderMovePreventsCycles() {
        let store = makeStore()
        let parent = store.createFolder(name: "Parent")
        let child = store.createFolder(name: "Child", parentFolderID: parent.id)
        let grandchild = store.createFolder(name: "Grandchild", parentFolderID: child.id)

        XCTAssertFalse(store.canMoveFolder(parent.id, toParent: parent.id))
        XCTAssertFalse(store.canMoveFolder(parent.id, toParent: child.id))
        XCTAssertFalse(store.canMoveFolder(parent.id, toParent: grandchild.id))
        XCTAssertTrue(store.canMoveFolder(grandchild.id, toParent: nil))

        store.moveFolder(parent.id, toParent: grandchild.id)
        XCTAssertNil(store.folder(for: parent.id)?.parentFolderID)
    }

    func testDeleteFolderMovesContentsUpWhenPreservingContents() {
        let store = makeStore()
        let folder = store.createFolder(name: "Temp Folder")
        let playlist = store.createPlaylist(name: "Demo Pack", folderID: folder.id)

        store.deleteFolder(folder.id, deleteContents: false)

        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertEqual(store.playlists.count, 1)
        XCTAssertNil(store.playlist(for: playlist.id)?.folderID)
    }

    func testAddProjectExportAndResolveOriginalProject() throws {
        let store = makeStore()
        let project = try makeProject(name: "Cinema Remix", bpm: 132)
        let exportURL = project.folderURL.appendingPathComponent("Cinema Remix v4.wav")
        try Data("RIFF".utf8).write(to: exportURL)

        let track = Track(url: exportURL, modificationDate: Date(), creationDate: Date(), relativeFolder: "")
        let playlist = store.createPlaylist(name: "CINEMA")

        let added = store.addProjectTrack(track, from: project, to: playlist.id)
        XCTAssertNotNil(added)
        XCTAssertEqual(added?.linkedProjectPath, project.folderURL.path)

        let resolved = store.linkedProject(for: added!, in: [project])
        XCTAssertEqual(resolved?.folderURL, project.folderURL)
        XCTAssertEqual(store.linkedProject(forTrackURL: exportURL, in: [project])?.name, "Cinema Remix")
    }

    func testAddStandaloneAudioFilesAutoLinksMatchingProjectWithoutFalsePrefixMatch() throws {
        let store = makeStore()
        let projectA = try makeProject(name: "Track", folderName: "Track")
        let projectB = try makeProject(name: "Track 2", folderName: "Track 2")

        let insideTrack2 = projectB.folderURL.appendingPathComponent("Exports/bounce.wav")
        try FileManager.default.createDirectory(at: insideTrack2.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("wav".utf8).write(to: insideTrack2)

        let externalAudio = tempDir.appendingPathComponent("VoiceMemo.m4a")
        try Data("m4a".utf8).write(to: externalAudio)

        let ignoredText = tempDir.appendingPathComponent("notes.txt")
        try Data("txt".utf8).write(to: ignoredText)

        let playlist = store.createPlaylist(name: "Inbox")
        let added = store.addAudioFiles([insideTrack2, externalAudio, ignoredText], projects: [projectA, projectB], to: playlist.id)

        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added[0].linkedProjectPath, projectB.folderURL.path)
        XCTAssertNil(added[1].linkedProjectPath)
    }

    func testTrackReorderUpdateAndRemovePreservesOriginalFiles() throws {
        let store = makeStore()
        let file1 = tempDir.appendingPathComponent("first.wav")
        let file2 = tempDir.appendingPathComponent("second.mp3")
        try Data("a".utf8).write(to: file1)
        try Data("b".utf8).write(to: file2)

        let playlist = store.createPlaylist(name: "Sequencing")
        let added = store.addAudioFiles([file1, file2], projects: [], to: playlist.id)
        XCTAssertEqual(added.count, 2)

        store.moveTrack(in: playlist.id, from: 1, to: 0)
        let reordered = store.playlist(for: playlist.id)?.tracks ?? []
        XCTAssertEqual(reordered.map(\.filePath), [file2.path, file1.path])

        store.updateTrack(
            added[0].id,
            in: playlist.id,
            customTitle: .some("Custom Mix Name"),
            notes: "Bring vocal up 1 dB",
            customBpm: .some(140),
            customKey: .some("Bb Maj")
        )

        let updatedTrack = store.playlist(for: playlist.id)?.tracks.first { $0.id == added[0].id }
        XCTAssertEqual(updatedTrack?.title, "Custom Mix Name")
        XCTAssertEqual(updatedTrack?.notes, "Bring vocal up 1 dB")
        XCTAssertEqual(updatedTrack?.customBpm, 140)
        XCTAssertEqual(updatedTrack?.customKey, "Bb Maj")

        store.removeTrack(added[0].id, from: playlist.id)
        XCTAssertEqual(store.playlist(for: playlist.id)?.tracks.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file1.path), "Original audio file must never be deleted")
    }

    func testRandomTrackCandidatePrefersPlaylistThenFolderThenAll() throws {
        let store = makeStore()
        let folderA = store.createFolder(name: "Folder A")
        let folderB = store.createFolder(name: "Folder B")

        let fileA1 = tempDir.appendingPathComponent("a1.wav")
        let fileA2 = tempDir.appendingPathComponent("a2.wav")
        let fileB1 = tempDir.appendingPathComponent("b1.wav")
        try Data("a1".utf8).write(to: fileA1)
        try Data("a2".utf8).write(to: fileA2)
        try Data("b1".utf8).write(to: fileB1)

        let playlistA = store.createPlaylist(name: "Playlist A", folderID: folderA.id)
        let playlistB = store.createPlaylist(name: "Playlist B", folderID: folderB.id)
        store.addAudioFiles([fileA1, fileA2], projects: [], to: playlistA.id)
        store.addAudioFiles([fileB1], projects: [], to: playlistB.id)

        let playlistPick = store.randomTrackCandidate(
            preferredPlaylistID: playlistA.id,
            fallbackPlaylistID: nil,
            folderID: folderB.id,
            excludingTrackID: fileA1
        )
        XCTAssertEqual(playlistPick?.playlist.id, playlistA.id)
        XCTAssertEqual(playlistPick?.track.id, fileA2)

        let folderPick = store.randomTrackCandidate(
            preferredPlaylistID: nil,
            fallbackPlaylistID: nil,
            folderID: folderB.id,
            excludingTrackID: nil
        )
        XCTAssertEqual(folderPick?.playlist.id, playlistB.id)
        XCTAssertEqual(folderPick?.track.id, fileB1)
    }

    func testFavoriteTogglePersistsAndReordersFavoritesFirst() throws {
        let store = makeStore()
        let file1 = tempDir.appendingPathComponent("one.wav")
        let file2 = tempDir.appendingPathComponent("two.wav")
        let file3 = tempDir.appendingPathComponent("three.wav")
        let file4 = tempDir.appendingPathComponent("four.wav")
        try Data("1".utf8).write(to: file1)
        try Data("2".utf8).write(to: file2)
        try Data("3".utf8).write(to: file3)
        try Data("4".utf8).write(to: file4)

        let playlist = store.createPlaylist(name: "Fav Test")
        let added = store.addAudioFiles([file1, file2, file3, file4], projects: [], to: playlist.id)
        XCTAssertEqual(added.count, 4)

        store.toggleFavoriteTrack(added[1].id, in: playlist.id)
        store.toggleFavoriteTrack(added[3].id, in: playlist.id)

        let reloaded = makeStore()
        let updatedPlaylist = try XCTUnwrap(reloaded.playlist(for: playlist.id))
        XCTAssertEqual(updatedPlaylist.favoriteCount, 2)
        XCTAssertEqual(
            updatedPlaylist.orderedTracks(prioritizingFavorites: false).map(\.id),
            [added[0].id, added[1].id, added[2].id, added[3].id]
        )
        XCTAssertEqual(
            updatedPlaylist.orderedTracks(prioritizingFavorites: true).map(\.id),
            [added[1].id, added[3].id, added[0].id, added[2].id]
        )

        let match = reloaded.trackMatch(forURL: file2, preferredPlaylistID: playlist.id)
        XCTAssertEqual(match?.track.id, added[1].id)
        XCTAssertEqual(match?.track.isFavorite, true)
    }

    func testLegacyTrackJSONDecodesWithoutIsFavoriteField() throws {
        let legacyJSON = """
        {
          "folders": [],
          "playlists": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Legacy",
              "subtitle": "",
              "isPinned": false,
              "cover": { "gradientID": "obsidian", "cropPosition": "center" },
              "tracks": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "filePath": "/tmp/legacy.wav",
                  "notes": "Old note"
                }
              ],
              "createdAt": 0,
              "updatedAt": 0
            }
          ]
        }
        """
        try Data(legacyJSON.utf8).write(to: storageURL)

        let store = makeStore()
        let track = try XCTUnwrap(store.playlists.first?.tracks.first)
        XCTAssertFalse(track.isFavorite)
        XCTAssertEqual(track.notes, "Old note")
    }

    func testMoveFavoriteTrackReordersFavoritesWithoutMovingNonFavorites() throws {
        let store = makeStore()
        let files = (0..<5).map { tempDir.appendingPathComponent("t\($0).wav") }
        for (i, url) in files.enumerated() {
            try Data("track-\(i)".utf8).write(to: url)
        }

        let playlist = store.createPlaylist(name: "Reorder Favs")
        let added = store.addAudioFiles(files, projects: [], to: playlist.id)
        // Mark tracks 1, 3, 4 as favorites; 0 and 2 remain non-favorites
        store.toggleFavoriteTrack(added[1].id, in: playlist.id)
        store.toggleFavoriteTrack(added[3].id, in: playlist.id)
        store.toggleFavoriteTrack(added[4].id, in: playlist.id)

        // Move favorite #4 before favorite #1
        store.moveFavoriteTrack(in: playlist.id, sourceTrackID: added[4].id, targetTrackID: added[1].id)
        let afterMoveUp = try XCTUnwrap(store.playlist(for: playlist.id))
        XCTAssertEqual(
            afterMoveUp.tracks.map(\.id),
            [added[0].id, added[4].id, added[2].id, added[1].id, added[3].id]
        )
        XCTAssertEqual(
            afterMoveUp.orderedTracks(prioritizingFavorites: true).map(\.id),
            [added[4].id, added[1].id, added[3].id, added[0].id, added[2].id]
        )

        // Move favorite #4 after favorite #3
        store.moveFavoriteTrack(in: playlist.id, sourceTrackID: added[4].id, targetTrackID: added[3].id)
        let afterMoveDown = try XCTUnwrap(store.playlist(for: playlist.id))
        XCTAssertEqual(
            afterMoveDown.orderedTracks(prioritizingFavorites: true).map(\.id),
            [added[1].id, added[3].id, added[4].id, added[0].id, added[2].id]
        )
    }

    func testLegacyPlaylistJSONDecodesWithoutDefaultProjectFields() throws {
        let legacyJSON = """
        {
          "folders": [],
          "playlists": [
            {
              "id": "\(UUID().uuidString)",
              "name": "Legacy Playlist",
              "subtitle": "",
              "isPinned": false,
              "cover": { "gradientID": "obsidian", "cropPosition": "center" },
              "tracks": [],
              "createdAt": 0,
              "updatedAt": 0
            }
          ]
        }
        """
        try Data(legacyJSON.utf8).write(to: storageURL)

        let store = makeStore()
        let playlist = try XCTUnwrap(store.playlists.first)
        XCTAssertNil(playlist.defaultProjectPath)
        XCTAssertTrue(playlist.ignoredAutoAddPaths.isEmpty)
    }

    func testDefaultProjectAutoAddRespectsDuplicatesAndManualRemoval() throws {
        let store = makeStore()
        let projectA = try makeProject(name: "Sketches A")
        let export1 = projectA.folderURL.appendingPathComponent("sketch_1.wav")
        let export2 = projectA.folderURL.appendingPathComponent("sketch_2.wav")
        try Data("RIFF1111".utf8).write(to: export1)
        try Data("RIFF2222".utf8).write(to: export2)

        let t1 = Track(url: export1, modificationDate: Date(timeIntervalSince1970: 100), creationDate: Date(timeIntervalSince1970: 100), relativeFolder: "")
        let t2 = Track(url: export2, modificationDate: Date(timeIntervalSince1970: 200), creationDate: Date(timeIntervalSince1970: 200), relativeFolder: "")
        let projectWithTracks = Project(
            name: projectA.name,
            folderURL: projectA.folderURL,
            tracks: [t2, t1],
            versions: [],
            creationDate: nil,
            tags: [],
            bpm: 130,
            plugins: [],
            activity: ProjectActivity()
        )

        var persistCount = 0
        store.onLibraryPersisted = { persistCount += 1 }

        let playlist = store.createPlaylist(name: "Phone Sync", defaultProjectPath: projectA.folderURL.path)
        let addedCount = store.syncDefaultProjectExports(for: [projectWithTracks])
        XCTAssertEqual(addedCount, 2)
        // Sorted chronologically (oldest first)
        XCTAssertEqual(store.playlist(for: playlist.id)?.tracks.map(\.title), ["sketch_1", "sketch_2"])
        let persistCountAfterFirstSync = persistCount

        // Second sync is a no-op (no duplicates, no extra persist/sync)
        XCTAssertEqual(store.syncDefaultProjectExports(for: [projectWithTracks]), 0)
        XCTAssertEqual(persistCount, persistCountAfterFirstSync)

        // Removing a track ignores it so the watcher does not re-add it
        let firstTrack = try XCTUnwrap(store.playlist(for: playlist.id)?.tracks.first)
        store.removeTrack(firstTrack.id, from: playlist.id)
        XCTAssertEqual(store.syncDefaultProjectExports(for: [projectWithTracks]), 0)
        XCTAssertEqual(store.playlist(for: playlist.id)?.tracks.map(\.title), ["sketch_2"])

        // Adding a new export triggers auto-add
        let export3 = projectA.folderURL.appendingPathComponent("sketch_3.wav")
        try Data("RIFF3333".utf8).write(to: export3)
        let t3 = Track(url: export3, modificationDate: Date(timeIntervalSince1970: 300), creationDate: Date(timeIntervalSince1970: 300), relativeFolder: "")
        let updatedProject = Project(
            name: projectA.name,
            folderURL: projectA.folderURL,
            tracks: [t1, t2, t3],
            versions: [],
            creationDate: nil,
            tags: [],
            bpm: 130,
            plugins: [],
            activity: ProjectActivity()
        )
        XCTAssertEqual(store.syncDefaultProjectExports(for: [updatedProject]), 1)
        XCTAssertEqual(store.playlist(for: playlist.id)?.tracks.map(\.title), ["sketch_2", "sketch_3"])

        // Changing default project clears ignored paths and syncs the new project
        let projectB = try makeProject(name: "Originals B")
        let exportB = projectB.folderURL.appendingPathComponent("b_1.wav")
        try Data("RIFFBBBB".utf8).write(to: exportB)
        let tB = Track(url: exportB, modificationDate: Date(timeIntervalSince1970: 400), creationDate: Date(timeIntervalSince1970: 400), relativeFolder: "")
        let projectBWithTracks = Project(
            name: projectB.name,
            folderURL: projectB.folderURL,
            tracks: [tB],
            versions: [],
            creationDate: nil,
            tags: [],
            bpm: 140,
            plugins: [],
            activity: ProjectActivity()
        )
        store.setDefaultProject(projectB.folderURL.path, for: playlist.id, existingProjects: [projectBWithTracks], syncExisting: true)
        XCTAssertTrue(store.playlist(for: playlist.id)?.ignoredAutoAddPaths.isEmpty == true)
        XCTAssertEqual(store.playlist(for: playlist.id)?.tracks.map(\.title), ["sketch_2", "sketch_3", "b_1"])
    }
}
