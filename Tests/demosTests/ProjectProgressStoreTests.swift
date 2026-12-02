import XCTest
@testable import demos

@MainActor
final class ProjectProgressStoreTests: XCTestCase {
    private func makeProject(name: String, path: String) -> Project {
        Project(
            name: name,
            folderURL: URL(fileURLWithPath: path, isDirectory: true),
            tracks: [],
            versions: [],
            creationDate: Date(),
            tags: [],
            bpm: 124,
            plugins: [],
            activity: ProjectActivity(),
            latestModification: Date()
        )
    }

    func testCompletionPercentPersistsClampsClearsAndDecodesLegacyJSON() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectProgressStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("project-progress.json")
        let project = makeProject(name: "Solar Drift", path: tmp.appendingPathComponent("Solar Drift").path)

        // Legacy progress entries without completionPercent decode cleanly as nil.
        let legacyJSON = """
        {
          "\(project.folderURL.path)": {
            "stage": 4,
            "nextMove": "Tighten sub bass",
            "sparkRating": 5,
            "isFocused": false,
            "stageChangedAt": 0
          }
        }
        """
        try legacyJSON.data(using: .utf8)!.write(to: fileURL)

        let store = ProjectProgressStore(fileURL: fileURL, registerShared: false)
        XCTAssertEqual(store.progress(for: project).stage, .mix)
        XCTAssertNil(store.progress(for: project).completionPercent)

        store.setCompletionPercent(72, for: project)
        let reloaded = ProjectProgressStore(fileURL: fileURL, registerShared: false)
        XCTAssertEqual(reloaded.progress(for: project).completionPercent, 72)

        reloaded.setCompletionPercent(145, for: project)
        XCTAssertEqual(reloaded.progress(for: project).completionPercent, 100)

        reloaded.setCompletionPercent(-15, for: project)
        XCTAssertEqual(reloaded.progress(for: project).completionPercent, 0)

        reloaded.setCompletionPercent(nil, for: project)
        let clearedReload = ProjectProgressStore(fileURL: fileURL, registerShared: false)
        XCTAssertNil(clearedReload.progress(for: project).completionPercent)
    }

    func testCompletionDragMathMapsAndClampsCoordinates() {
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: 0, width: 100), 0)
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: 50, width: 100), 50)
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: 100, width: 100), 100)
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: -20, width: 100), 0)
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: 160, width: 100), 100)
        XCTAssertEqual(CompletionPercentStyle.percent(forLocationX: 30, width: 0), 0)
    }

    func testGrokInboxApplierAppliesAndClearsCompletionPercent() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("GrokInboxCompletionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("project-progress.json")
        let store = ProjectProgressStore(fileURL: fileURL, registerShared: false)
        let project = makeProject(name: "Night Pulse", path: tmp.appendingPathComponent("Night Pulse").path)

        GrokInboxApplier.applyCompletionPercent(from: ["completionPercent": 65], to: project, progressStore: store)
        XCTAssertEqual(store.progress(for: project).completionPercent, 65)

        // Bool values must be ignored, not treated as 0/1.
        GrokInboxApplier.applyCompletionPercent(from: ["completionPercent": true], to: project, progressStore: store)
        XCTAssertEqual(store.progress(for: project).completionPercent, 65)

        GrokInboxApplier.applyCompletionPercent(from: ["completionPercent": NSNull()], to: project, progressStore: store)
        XCTAssertNil(store.progress(for: project).completionPercent)
    }
}
