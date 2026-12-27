import BackgroundTasks
import SwiftUI

@main
struct ListeningApp: App {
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
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background, notificationManager.isEnabled, authClient.isConnected {
                NotificationManager.scheduleBackgroundRefresh()
            } else if newPhase == .active, syncService.shouldResumeOnForeground, authClient.isConnected {
                Task {
                    await syncService.sync {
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
        if notificationManager.isEnabled && authClient.isConnected {
            NotificationManager.scheduleBackgroundRefresh()
            await syncService.sync(isBackground: true) {
                libraryStore.reload()
            }
        }
    }
}
