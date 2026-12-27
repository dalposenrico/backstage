import BackgroundTasks
import Foundation
import UserNotifications

@MainActor
final class NotificationManager: ObservableObject {
    static let refreshTaskIdentifier = "com.enricodalpos.goodvibrationshq.listening.refresh"
    private static let enabledDefaultsKey = "newTrackNotificationsEnabled"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            if isEnabled {
                Task { await requestPermissionIfNeeded() }
                Self.scheduleBackgroundRefresh()
            } else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
            }
        }
    }
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        Task { await refreshAuthorizationStatus() }
    }

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestPermissionIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            authorizationStatus = settings.authorizationStatus
            return true
        }
        guard settings.authorizationStatus == .notDetermined else {
            authorizationStatus = settings.authorizationStatus
            return false
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        await refreshAuthorizationStatus()
        return granted
    }

    func notifyNewTracks(_ newTracks: [(title: String, playlistName: String)]) async {
        guard isEnabled, !newTracks.isEmpty else { return }
        let granted = await requestPermissionIfNeeded()
        guard granted else { return }
        await Self.postNewTracksNotification(newTracks)
    }

    static func postNewTracksNotification(_ newTracks: [(title: String, playlistName: String)]) async {
        guard !newTracks.isEmpty else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let content = UNMutableNotificationContent()
        content.sound = .default
        if newTracks.count == 1, let first = newTracks.first {
            content.title = "Nuova traccia in \(first.playlistName)"
            content.body = first.title
        } else {
            content.title = "\(newTracks.count) nuove tracce in Listening"
            let preview = newTracks.prefix(3).map(\.title).joined(separator: ", ")
            content.body = newTracks.count > 3 ? "\(preview)…" : preview
        }

        let request = UNNotificationRequest(
            identifier: "new-tracks-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func postSyncCompletedNotification(downloadedCount: Int) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let content = UNMutableNotificationContent()
        content.sound = .default
        content.title = "Sync completato"
        content.body = downloadedCount == 1
            ? "1 file scaricato e pronto offline."
            : "\(downloadedCount) file scaricati e pronti offline."

        let request = UNNotificationRequest(
            identifier: "sync-complete-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
