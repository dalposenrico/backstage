import XCTest
@testable import demos

@MainActor
final class FinderPresenterTests: XCTestCase {
    func testRevealActivatesFinderBeforeSelectingURLWhenAppIsInactive() {
        let targetURL = URL(fileURLWithPath: "/Music/Ableton/2026/Solar Drift/Solar Drift.wav")
        let finderAppURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

        var events: [String] = []
        var revealedURLs: [URL] = []

        let env = FinderPresenter.Environment(
            isAppActive: { false },
            yieldActivationToFinder: {
                events.append("yield")
            },
            finderApplicationURL: { finderAppURL },
            openApplication: { appURL, activates, completion in
                events.append("openApp:\(appURL.path):\(activates)")
                completion(nil, nil)
            },
            openURLsWithApplication: { _, _, _, _ in
                XCTFail("reveal should not call openURLsWithApplication")
            },
            activateFileViewerSelecting: { urls in
                events.append("reveal")
                revealedURLs = urls
            },
            fallbackOpenURL: { _ in
                XCTFail("reveal should not call fallbackOpenURL")
            },
            fallbackActivateRunningFinder: {
                events.append("fallbackActivate")
            }
        )

        FinderPresenter.reveal(targetURL, environment: env)

        XCTAssertEqual(events, [
            "openApp:/System/Library/CoreServices/Finder.app:true",
            "reveal"
        ])
        XCTAssertEqual(revealedURLs, [targetURL])
    }

    func testRevealYieldsActivationWhenAppIsActive() {
        let targetURL = URL(fileURLWithPath: "/Music/Ableton/2026/Solar Drift")
        let finderAppURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

        var events: [String] = []

        let env = FinderPresenter.Environment(
            isAppActive: { true },
            yieldActivationToFinder: {
                events.append("yield")
            },
            finderApplicationURL: { finderAppURL },
            openApplication: { _, activates, completion in
                events.append("openApp:\(activates)")
                completion(nil, nil)
            },
            openURLsWithApplication: { _, _, _, _ in },
            activateFileViewerSelecting: { _ in
                events.append("reveal")
            },
            fallbackOpenURL: { _ in },
            fallbackActivateRunningFinder: {
                events.append("fallbackActivate")
            }
        )

        FinderPresenter.reveal(targetURL, environment: env)

        XCTAssertEqual(events, ["yield", "openApp:true", "reveal"])
    }

    func testRevealFallsBackToSelectingAndActivatingRunningFinderWhenAppLookupFails() {
        let targetURL = URL(fileURLWithPath: "/Music/Ableton/2026/Solar Drift")
        var events: [String] = []

        let env = FinderPresenter.Environment(
            isAppActive: { false },
            yieldActivationToFinder: { events.append("yield") },
            finderApplicationURL: { nil },
            openApplication: { _, _, _ in XCTFail("should not call openApplication") },
            openURLsWithApplication: { _, _, _, _ in },
            activateFileViewerSelecting: { urls in
                events.append("reveal:\(urls.map(\.path).joined())")
            },
            fallbackOpenURL: { _ in },
            fallbackActivateRunningFinder: {
                events.append("fallbackActivate")
            }
        )

        FinderPresenter.reveal(targetURL, environment: env)

        XCTAssertEqual(events, [
            "reveal:/Music/Ableton/2026/Solar Drift",
            "fallbackActivate"
        ])
    }

    func testOpenFolderActivatesFinderThenOpensFolderWithFinder() {
        let folderURL = URL(fileURLWithPath: "/Music/Ableton/2026/Solar Drift", isDirectory: true)
        let finderAppURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

        var events: [String] = []
        var openedURLs: [URL] = []

        let env = FinderPresenter.Environment(
            isAppActive: { true },
            yieldActivationToFinder: {
                events.append("yield")
            },
            finderApplicationURL: { finderAppURL },
            openApplication: { _, activates, completion in
                events.append("openApp:\(activates)")
                completion(nil, nil)
            },
            openURLsWithApplication: { urls, appURL, activates, completion in
                events.append("openWithApp:\(appURL.lastPathComponent):\(activates)")
                openedURLs = urls
                completion(nil, nil)
            },
            activateFileViewerSelecting: { _ in
                XCTFail("openFolder should not call activateFileViewerSelecting")
            },
            fallbackOpenURL: { _ in
                XCTFail("should not fallback when openURLsWithApplication succeeds")
            },
            fallbackActivateRunningFinder: {
                events.append("fallbackActivate")
            }
        )

        FinderPresenter.openFolder(folderURL, environment: env)

        XCTAssertEqual(events, [
            "yield",
            "openApp:true",
            "openWithApp:Finder.app:true"
        ])
        XCTAssertEqual(openedURLs, [folderURL])
    }

    func testOpenFolderFallsBackWhenOpenApplicationFails() {
        let folderURL = URL(fileURLWithPath: "/Music/Ableton/2026/Solar Drift", isDirectory: true)
        let finderAppURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

        var events: [String] = []

        let env = FinderPresenter.Environment(
            isAppActive: { false },
            yieldActivationToFinder: { events.append("yield") },
            finderApplicationURL: { finderAppURL },
            openApplication: { _, _, completion in
                events.append("openApp")
                completion(nil, NSError(domain: "Test", code: 1))
            },
            openURLsWithApplication: { _, _, _, _ in
                XCTFail("should not open URLs with app after openApplication fails")
            },
            activateFileViewerSelecting: { _ in },
            fallbackOpenURL: { url in
                events.append("fallbackOpen:\(url.path)")
            },
            fallbackActivateRunningFinder: {
                events.append("fallbackActivate")
            }
        )

        FinderPresenter.openFolder(folderURL, environment: env)

        XCTAssertEqual(events, [
            "openApp",
            "fallbackOpen:/Music/Ableton/2026/Solar Drift",
            "fallbackActivate"
        ])
    }
}
