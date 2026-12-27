import SwiftUI

@main
struct ListeningApp: App {
    @StateObject private var libraryStore: LibraryStore
    @StateObject private var authClient: DropboxAuthClient
    @StateObject private var syncService: DropboxSyncService
    @StateObject private var player = AudioPlayerController()

    init() {
        let library = LibraryStore()
        let auth = DropboxAuthClient()
        let sync = DropboxSyncService(authClient: auth, localRootURL: library.rootURL)
        _libraryStore = StateObject(wrappedValue: library)
        _authClient = StateObject(wrappedValue: auth)
        _syncService = StateObject(wrappedValue: sync)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(libraryStore)
                .environmentObject(authClient)
                .environmentObject(syncService)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .onAppear {
                    player.bind(libraryStore: libraryStore)
                }
        }
    }
}
