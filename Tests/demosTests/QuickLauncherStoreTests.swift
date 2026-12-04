import XCTest
@testable import demos

@MainActor
final class QuickLauncherStoreTests: XCTestCase {
    private func makeIsolatedStore() -> (QuickLauncherStore, String) {
        let suiteName = "QuickLauncherStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (QuickLauncherStore(defaults: defaults), suiteName)
    }

    func testStoreInitializesWithUpdatedDefaultItems() {
        let (store, suiteName) = makeIsolatedStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(store.items.count, 10)
        XCTAssertEqual(store.items.map(\.key), ["1", "2", "3", "4", "5", "6", "8", "9", "(", ")"])
        XCTAssertEqual(store.items.map(\.title), [
            "SSL 4000 E",
            "Saturn 2",
            "Spectre",
            "Utility",
            "Pro-Q 4",
            "StandardCLIP",
            "ValhallaRoom",
            "SideKick",
            "Utility",
            "Life"
        ])
    }

    func testLegacyStoredDefaultsAreMigratedOnceToNewPreset() throws {
        let suiteName = "QuickLauncherStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacy = [QuickLauncherItem(title: "Pro-Q 3", key: "3", category: "EQ")]
        defaults.set(try JSONEncoder().encode(legacy), forKey: "quickLauncherActions")

        let migrated = QuickLauncherStore(defaults: defaults)
        XCTAssertEqual(migrated.items.count, 10)
        XCTAssertEqual(migrated.items[4].title, "Pro-Q 4")

        // Subsequent user customizations after v2 migration are preserved
        migrated.addItem(title: "Custom Synth", key: "0", category: "INST")
        let reloaded = QuickLauncherStore(defaults: defaults)
        XCTAssertEqual(reloaded.items.count, 11)
        XCTAssertEqual(reloaded.items.last?.title, "Custom Synth")
    }

    func testKeyCodeMappingForNumbersAndLetters() {
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "1"), 18)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "2"), 19)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "3"), 20)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "4"), 21)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "5"), 23)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "6"), 22)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "7"), 26)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "8"), 28)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "9"), 25)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "0"), 29)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "f1"), 122)
        XCTAssertEqual(KeyCodeHelper.keyCode(for: "space"), 49)
    }

    func testAddAndRemoveItem() {
        let (store, suiteName) = makeIsolatedStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let initialCount = store.items.count
        store.addItem(title: "Custom Synth", key: "0", category: "INST")
        XCTAssertEqual(store.items.count, initialCount + 1)
        XCTAssertEqual(store.items.last?.title, "Custom Synth")

        if let lastId = store.items.last?.id {
            store.removeItem(id: lastId)
            XCTAssertEqual(store.items.count, initialCount)
        }
    }

    func testUpdateItem() {
        let (store, suiteName) = makeIsolatedStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        guard var first = store.items.first else {
            XCTFail("Missing first item")
            return
        }
        first.title = "Custom EQ"
        store.updateItem(first)
        XCTAssertEqual(store.items.first?.title, "Custom EQ")

        store.resetToDefaults()
        XCTAssertEqual(store.items.first?.title, "SSL 4000 E")
    }

    func testTrayHeightCalculation() {
        let (store, suiteName) = makeIsolatedStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        XCTAssertGreaterThan(store.trayHeight, 100)
    }

    func testKeyStrokeMappingSupportsParentheses() {
        let openParen = KeyCodeHelper.keyStroke(for: "(")
        let closeParen = KeyCodeHelper.keyStroke(for: ")")
        XCTAssertNotNil(openParen)
        XCTAssertNotNil(closeParen)
        XCTAssertTrue(openParen?.flags.contains(.maskShift) == true)
        XCTAssertTrue(closeParen?.flags.contains(.maskShift) == true)
    }

    func testShouldPresentFloatingPanelOnlyWhenCollapsed() {
        let suiteName = "QuickLauncherStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        defaults.set(false, forKey: "isFloatingWidgetCollapsed")
        let expandedStore = QuickLauncherStore(defaults: defaults)
        XCTAssertFalse(expandedStore.shouldPresentFloatingPanel)

        defaults.set(true, forKey: "isFloatingWidgetCollapsed")
        let collapsedStore = QuickLauncherStore(defaults: defaults)
        XCTAssertTrue(collapsedStore.shouldPresentFloatingPanel)
    }

    func testStandaloneQuickLauncherSettingDefaultsFalseAndPersists() throws {
        let suiteName = "QuickLauncherStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial = SettingsStore(defaults: defaults, refreshApps: false)
        XCTAssertFalse(initial.isStandaloneQuickLauncherActive)

        initial.isStandaloneQuickLauncherActive = true
        let reloaded = SettingsStore(defaults: defaults, refreshApps: false)
        XCTAssertTrue(reloaded.isStandaloneQuickLauncherActive)
        XCTAssertFalse(reloaded.isStandaloneQuickLauncherMinimized)

        reloaded.isStandaloneQuickLauncherMinimized = true
        let reloadedMinimized = SettingsStore(defaults: defaults, refreshApps: false)
        XCTAssertTrue(reloadedMinimized.isStandaloneQuickLauncherMinimized)
    }

    func testStandaloneFrameDefaultsAndClampsSavedOrigin() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)

        let defaultFrame = QuickLauncherPanelPresenter.standaloneFrame(
            panelHeight: 240,
            savedOrigin: nil,
            visibleFrame: visible
        )
        XCTAssertEqual(defaultFrame.width, QuickLauncherPanelPresenter.panelWidth)
        XCTAssertEqual(defaultFrame.height, 240)
        XCTAssertTrue(visible.contains(defaultFrame))

        let offscreen = QuickLauncherPanelPresenter.standaloneFrame(
            panelHeight: 240,
            savedOrigin: CGPoint(x: 5000, y: -200),
            visibleFrame: visible
        )
        XCTAssertLessThanOrEqual(offscreen.maxX, visible.maxX - 8)
        XCTAssertGreaterThanOrEqual(offscreen.minY, visible.minY + 8)

        let restored = QuickLauncherPanelPresenter.standaloneFrame(
            panelHeight: 240,
            savedOrigin: CGPoint(x: 320, y: 400),
            visibleFrame: visible
        )
        XCTAssertEqual(restored.origin, CGPoint(x: 320, y: 400))
    }

    func testResizedStandaloneFrameAnchorsTopAndSideEdge() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)

        // Panel on right half anchors top-right when minimizing and expanding
        let rightExpanded = NSRect(x: 1080, y: 500, width: 330, height: 240)
        let rightMinimized = QuickLauncherPanelPresenter.resizedStandaloneFrame(
            from: rightExpanded,
            to: QuickLauncherPanelPresenter.minimizedSize,
            visibleFrame: visible
        )
        XCTAssertEqual(rightMinimized.maxX, rightExpanded.maxX)
        XCTAssertEqual(rightMinimized.maxY, rightExpanded.maxY)
        XCTAssertEqual(rightMinimized.size, QuickLauncherPanelPresenter.minimizedSize)

        let rightReexpanded = QuickLauncherPanelPresenter.resizedStandaloneFrame(
            from: rightMinimized,
            to: NSSize(width: 330, height: 240),
            visibleFrame: visible
        )
        XCTAssertEqual(rightReexpanded, rightExpanded)

        // Panel on left half anchors top-left when minimizing
        let leftExpanded = NSRect(x: 40, y: 500, width: 330, height: 240)
        let leftMinimized = QuickLauncherPanelPresenter.resizedStandaloneFrame(
            from: leftExpanded,
            to: QuickLauncherPanelPresenter.minimizedSize,
            visibleFrame: visible
        )
        XCTAssertEqual(leftMinimized.minX, leftExpanded.minX)
        XCTAssertEqual(leftMinimized.maxY, leftExpanded.maxY)
    }
}
