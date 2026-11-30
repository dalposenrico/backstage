import Combine
import XCTest
@testable import demos

@MainActor
final class SettingsStoreMenuBarTests: XCTestCase {
    func testAssigningUnchangedMenuBarFlagDoesNotEmitObjectWillChange() throws {
        let suiteName = "SettingsStoreMenuBarTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults, refreshApps: false)
        var changeCount = 0
        let cancellable = settings.objectWillChange.sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        XCTAssertTrue(settings.isMenuBarExtraEnabled)

        // Simulates macOS MenuBarExtra(isInserted:) writing back the same flag on graph ticks.
        settings.isMenuBarExtraEnabled = true
        settings.isMenuBarExtraEnabled = true
        XCTAssertEqual(changeCount, 0)

        settings.isMenuBarExtraEnabled = false
        XCTAssertEqual(changeCount, 1)
        XCTAssertFalse(defaults.bool(forKey: "isMenuBarExtraEnabled"))

        settings.isMenuBarExtraEnabled = false
        XCTAssertEqual(changeCount, 1)
    }
}
