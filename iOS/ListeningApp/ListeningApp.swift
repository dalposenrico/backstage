import BackgroundTasks
import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        if identifier == BackgroundDownloadManager.sessionIdentifier {
            BackgroundDownloadManager.shared.setBackgroundCompletionHandler(completionHandler)
        } else {
            completionHandler()
        }
    }
}

@main
struct ListeningApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var libraryStore: LibraryStore
    @StateObject private var authClient: DropboxAuthClient
    @StateObject private var notificationManager: NotificationManager
    @StateObject private var syncService: DropboxSyncService
    @StateObject private var player = AudioPlayerController()

    init() {
        let library = LibraryStore()
        let auth = DropboxAuthClient()
        let notifications = NotificationManager()
        let sync = DropboxSyncService(
            authClient: auth,
            localRootURL: library.rootURL,
            notificationManager: notifications
        )
        _libraryStore = StateObject(wrappedValue: library)
        _authClient = StateObject(wrappedValue: auth)
        _notificationManager = StateObject(wrappedValue: notifications)
        _syncService = StateObject(wrappedValue: sync)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(libraryStore)
                .environmentObject(authClient)
                .environmentObject(notificationManager)
                .environmentObject(syncService)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .onAppear {
                    player.bind(libraryStore: libraryStore)
                    syncService.bind(notificationManager: notificationManager)
                    syncService.bindReloadHandler {
                        libraryStore.reload()
                    }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background, authClient.isConnected {
                NotificationManager.scheduleBackgroundRefresh()
            } else if newPhase == .active, authClient.isConnected {
                NotificationManager.scheduleBackgroundRefresh()
                Task {
                    await syncService.syncIfStale {
                        libraryStore.reload()
                    }
                }
            }
        }
        .backgroundTask(.appRefresh(NotificationManager.refreshTaskIdentifier)) {
            await handleBackgroundRefresh()
        }
    }

    @MainActor
    private func handleBackgroundRefresh() async {
        if authClient.isConnected {
            NotificationManager.scheduleBackgroundRefresh()
            await syncService.sync(isBackground: true) {
                libraryStore.reload()
            }
        }
    }
}
