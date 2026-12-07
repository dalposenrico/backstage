import AppKit
import Foundation

/// Brings Finder and the target Finder window or tab reliably to the front when
/// revealing items or opening folders, including from non-activating surfaces
/// like Spotlight, the menu bar extra, and the floating HUD.
@MainActor
enum FinderPresenter {
    static let finderBundleIdentifier = "com.apple.finder"

    struct Environment {
        var isAppActive: @MainActor () -> Bool
        var yieldActivationToFinder: @MainActor () -> Void
        var finderApplicationURL: @MainActor () -> URL?
        var openApplication: @MainActor (_ appURL: URL, _ activates: Bool, _ completion: @escaping @MainActor (NSRunningApplication?, Error?) -> Void) -> Void
        var openURLsWithApplication: @MainActor (_ urls: [URL], _ appURL: URL, _ activates: Bool, _ completion: @escaping @MainActor (NSRunningApplication?, Error?) -> Void) -> Void
        var activateFileViewerSelecting: @MainActor (_ urls: [URL]) -> Void
        var fallbackOpenURL: @MainActor (_ url: URL) -> Void
        var fallbackActivateRunningFinder: @MainActor () -> Void

        static let live = Environment(
            isAppActive: { NSApp?.isActive ?? false },
            yieldActivationToFinder: {
                if #available(macOS 14.0, *) {
                    NSApp?.yieldActivation(toApplicationWithBundleIdentifier: FinderPresenter.finderBundleIdentifier)
                }
            },
            finderApplicationURL: {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: FinderPresenter.finderBundleIdentifier)
            },
            openApplication: { appURL, activates, completion in
                let config = NSWorkspace.OpenConfiguration()
                config.activates = activates
                NSWorkspace.shared.openApplication(at: appURL, configuration: config) { app, error in
                    Task { @MainActor in
                        completion(app, error)
                    }
                }
            },
            openURLsWithApplication: { urls, appURL, activates, completion in
                let config = NSWorkspace.OpenConfiguration()
                config.activates = activates
                NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config) { app, error in
                    Task { @MainActor in
                        completion(app, error)
                    }
                }
            },
            activateFileViewerSelecting: { urls in
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            },
            fallbackOpenURL: { url in
                NSWorkspace.shared.open(url)
            },
            fallbackActivateRunningFinder: {
                if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: FinderPresenter.finderBundleIdentifier).first {
                    finder.activate()
                }
            }
        )
    }

    static func reveal(_ url: URL, environment: Environment = .live) {
        if environment.isAppActive() {
            environment.yieldActivationToFinder()
        }

        guard let finderURL = environment.finderApplicationURL() else {
            environment.activateFileViewerSelecting([url])
            environment.fallbackActivateRunningFinder()
            return
        }

        // Activate Finder via LaunchServices before revealing so macOS cooperative
        // activation works from non-activating panels and Finder raises the target window/tab.
        environment.openApplication(finderURL, true) { app, error in
            if error != nil {
                environment.fallbackActivateRunningFinder()
            } else if let app, !app.isActive {
                app.activate()
            }
            environment.activateFileViewerSelecting([url])
        }
    }

    static func openFolder(_ url: URL, environment: Environment = .live) {
        if environment.isAppActive() {
            environment.yieldActivationToFinder()
        }

        guard let finderURL = environment.finderApplicationURL() else {
            environment.fallbackOpenURL(url)
            environment.fallbackActivateRunningFinder()
            return
        }

        // Activate Finder first, then open the folder so Finder switches to any
        // matching tab/window and brings that window to the front.
        environment.openApplication(finderURL, true) { app, error in
            if error != nil {
                environment.fallbackOpenURL(url)
                environment.fallbackActivateRunningFinder()
                return
            }
            if let app, !app.isActive {
                app.activate()
            }
            environment.openURLsWithApplication([url], finderURL, true) { _, openError in
                if openError != nil {
                    environment.fallbackOpenURL(url)
                }
            }
        }
    }
}
