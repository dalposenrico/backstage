import XCTest
@testable import demos

@MainActor
final class ProjectGenreTests: XCTestCase {
    private func makeProject(name: String, path: String) -> Project {
        Project(
            name: name,
            folderURL: URL(fileURLWithPath: path, isDirectory: true),
            tracks: [],
            versions: [],
            creationDate: Date(),
            tags: [],
            bpm: 120,
            plugins: [],
            activity: ProjectActivity(),
            latestModification: Date()
        )
    }

    func testMetadataStorePersistsMultipleGenresAndDecodesLegacyJSON() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectGenreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("project-metadata.json")
        let rockSong = makeProject(name: "Highway Spark", path: tmp.appendingPathComponent("Highway Spark").path)
        let indieSong = makeProject(name: "Glass Window", path: tmp.appendingPathComponent("Glass Window").path)

        // Legacy metadata without "genres" key should decode cleanly.
        let legacyJSON = """
        {
          "\(rockSong.folderURL.path)": {
            "rating": "A",
            "personalCategory": "2026"
          }
        }
        """
        try legacyJSON.data(using: .utf8)!.write(to: fileURL)

        let store = ProjectMetadataStore(fileURL: fileURL, registerShared: false)
        XCTAssertEqual(store.metadata(for: rockSong).rating, .a)
        XCTAssertEqual(store.genres(for: rockSong), [])

        // Supports multiple comma-separated and deduplicated genres.
        store.addGenre("rock, Indie, ROCK, Alternative", for: rockSong)
        store.addGenre("indie", for: indieSong)

        let reloaded = ProjectMetadataStore(fileURL: fileURL, registerShared: false)
        XCTAssertEqual(reloaded.genres(for: rockSong), ["Rock", "Indie", "Alternative"])
        XCTAssertEqual(reloaded.genres(for: indieSong), ["Indie"])
        XCTAssertEqual(reloaded.metadata(for: rockSong).rating, .a)

        // Matching genre suggestions exclude already-selected tags and sort by frequency.
        let matches = reloaded.matchingUsedGenres(for: "in", among: [rockSong, indieSong])
        XCTAssertEqual(matches.map(\.genre), ["Indie"])
        XCTAssertEqual(matches.first?.count, 2)

        let remainingAfterSelectingIndie = reloaded.matchingUsedGenres(
            for: "",
            among: [rockSong, indieSong],
            excluding: ["Indie"]
        )
        XCTAssertEqual(Set(remainingAfterSelectingIndie.map(\.genre)), ["Rock", "Alternative"])

        reloaded.removeGenre("Alternative", for: rockSong)
        XCTAssertEqual(reloaded.genres(for: rockSong), ["Rock", "Indie"])
    }

    func testGenreFilterMatchingAnyAllAndSearchQuery() {
        let genres = ["Rock", "Indie", "90s"]

        // Selected tag filters: Any vs All
        XCTAssertTrue(ProjectGenreCatalog.matchesSelectedGenres(
            projectGenres: genres,
            selectedGenres: ["rock"],
            matchMode: .any
        ))
        XCTAssertTrue(ProjectGenreCatalog.matchesSelectedGenres(
            projectGenres: genres,
            selectedGenres: ["Electronic", "indie"],
            matchMode: .any
        ))
        XCTAssertFalse(ProjectGenreCatalog.matchesSelectedGenres(
            projectGenres: genres,
            selectedGenres: ["Electronic", "indie"],
            matchMode: .all
        ))
        XCTAssertTrue(ProjectGenreCatalog.matchesSelectedGenres(
            projectGenres: genres,
            selectedGenres: ["rock", "90s"],
            matchMode: .all
        ))

        // Text search query across name and genre tags
        XCTAssertTrue(ProjectGenreCatalog.matchesSearchQuery(
            projectName: "Midnight Echo",
            projectGenres: genres,
            query: "rock"
        ))
        XCTAssertTrue(ProjectGenreCatalog.matchesSearchQuery(
            projectName: "Midnight Echo",
            projectGenres: genres,
            query: "rock midnight"
        ))
        XCTAssertFalse(ProjectGenreCatalog.matchesSearchQuery(
            projectName: "Midnight Echo",
            projectGenres: genres,
            query: "techno"
        ))
    }
}
