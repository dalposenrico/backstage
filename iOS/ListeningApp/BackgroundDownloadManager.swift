import Foundation
import UIKit

struct BackgroundDownloadItem: Codable {
    let relativePath: String
    let remoteRev: String
    let expectedSize: Int64
}

struct BackgroundSyncJob: Codable {
    let neededRelativePaths: [String]
    let allTrackIDs: [String]
    let newTracks: [BackgroundNewTrack]
    let totalFiles: Int
    let totalBytes: Int64
    var completedFiles: Int
    var completedBytes: Int64
    let isBackgroundRefresh: Bool
}

struct BackgroundNewTrack: Codable {
    let title: String
    let playlistName: String
}

/// Manages an OS-owned `URLSessionConfiguration.background` session so Dropbox audio downloads
/// continue reliably even when the user locks the screen or switches apps.
final class BackgroundDownloadManager: NSObject, URLSessionDownloadDelegate {
    static let shared = BackgroundDownloadManager()
    static let sessionIdentifier = "com.enricodalpos.goodvibrationshq.listening.bgdownload"

    private let localRootURL: URL
    private let resumeDirectory: URL
    private let jobStateURL: URL
    private let syncStateURL: URL
    private let stateQueue = DispatchQueue(label: "com.enricodalpos.goodvibrationshq.bgdownload.state")

    private var session: URLSession!
    private var backgroundEventsCompletionHandler: (() -> Void)?
    private var inFlightBytes: [Int: Int64] = [:]
    private var activeTaskCount: Int = 0
    private var hadFailureInCurrentBatch = false
    private var lastErrorMessage: String?

    var onProgress: ((_ completedFiles: Int, _ totalFiles: Int, _ downloadedBytes: Int64, _ totalBytes: Int64, _ status: String) -> Void)?
    var onFileCompleted: (() -> Void)?
    var onBatchFinished: ((_ success: Bool, _ downloadedCount: Int, _ errorMessage: String?) -> Void)?

    private override init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.localRootURL = appSupport.appendingPathComponent("goodvibrationsListening", isDirectory: true)
        self.resumeDirectory = localRootURL.appendingPathComponent(".resume", isDirectory: true)
        self.jobStateURL = localRootURL.appendingPathComponent("bg-job.json")
        self.syncStateURL = localRootURL.appendingPathComponent("sync-state.json")
        super.init()

        try? FileManager.default.createDirectory(at: localRootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: resumeDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        stateQueue.async {
            self.backgroundEventsCompletionHandler = handler
        }
    }

    func hasActiveDownloads(completion: @escaping (Bool) -> Void) {
        session.getTasksWithCompletionHandler { _, _, downloadTasks in
            let running = downloadTasks.contains { $0.state == .running || $0.state == .suspended }
            completion(running)
        }
    }

    func startBatch(
        items: [(relativePath: String, remotePath: String, rev: String, size: Int64)],
        job: BackgroundSyncJob,
        token: String,
        asciiSafeArg: @escaping ([String: String]) -> String
    ) {
        stateQueue.async {
            self.inFlightBytes.removeAll()
            self.hadFailureInCurrentBatch = false
            self.lastErrorMessage = nil
            self.saveJob(job)
            self.activeTaskCount = items.count
        }

        // Cancel stale tasks first, then enqueue the fresh batch cleanly.
        session.getTasksWithCompletionHandler { [weak self] _, _, existing in
            guard let self else { return }
            existing.forEach { $0.cancel() }

            for item in items {
                let meta = BackgroundDownloadItem(
                    relativePath: item.relativePath,
                    remoteRev: item.rev,
                    expectedSize: item.size
                )
                let metaString = (try? JSONEncoder().encode(meta)).flatMap { String(data: $0, encoding: .utf8) }
                let resumeURL = self.resumeFileURL(for: item.relativePath, rev: item.rev)

                let task: URLSessionDownloadTask
                if let resumeData = try? Data(contentsOf: resumeURL), !resumeData.isEmpty {
                    task = self.session.downloadTask(withResumeData: resumeData)
                } else {
                    var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
                    request.httpMethod = "POST"
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    request.setValue(asciiSafeArg(["path": item.remotePath]), forHTTPHeaderField: "Dropbox-API-Arg")
                    task = self.session.downloadTask(with: request)
                }
                task.taskDescription = metaString
                task.countOfBytesClientExpectsToReceive = max(0, item.size)
                task.resume()
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let meta = decodeMeta(from: downloadTask) else { return }
        stateQueue.async {
            self.inFlightBytes[downloadTask.taskIdentifier] = totalBytesWritten
            guard let job = self.loadJob() else { return }
            let inFlightSum = self.inFlightBytes.values.reduce(0, +)
            let downloaded = min(job.totalBytes > 0 ? job.totalBytes : Int64.max, job.completedBytes + inFlightSum)
            let name = (meta.relativePath as NSString).lastPathComponent
            let status = "Downloading \(min(job.completedFiles + 1, job.totalFiles))/\(job.totalFiles): \(name)"
            DispatchQueue.main.async {
                self.onProgress?(job.completedFiles, job.totalFiles, downloaded, job.totalBytes, status)
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let meta = decodeMeta(from: downloadTask) else { return }
        let fm = FileManager.default
        let statusCode = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(statusCode) else {
            let errBody = (try? Data(contentsOf: location)).flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(statusCode)"
            stateQueue.async {
                self.hadFailureInCurrentBatch = true
                self.lastErrorMessage = "Dropbox error (\(statusCode)): \(errBody)"
            }
            return
        }

        let destinationURL = localRootURL.appendingPathComponent(meta.relativePath)
        do {
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: location)
            } else {
                try fm.moveItem(at: location, to: destinationURL)
            }
        } catch {
            stateQueue.async {
                self.hadFailureInCurrentBatch = true
                self.lastErrorMessage = error.localizedDescription
            }
            return
        }

        // Remove any saved resume data for this completed file
        try? fm.removeItem(at: resumeFileURL(for: meta.relativePath, rev: meta.remoteRev))

        stateQueue.async {
            self.inFlightBytes.removeValue(forKey: downloadTask.taskIdentifier)

            // Persist finished revision into sync-state.json immediately
            var syncState = self.loadSyncState()
            syncState.revisions[meta.relativePath] = meta.remoteRev
            self.saveSyncState(syncState)

            if var job = self.loadJob() {
                job.completedFiles += 1
                job.completedBytes += max(0, meta.expectedSize)
                self.saveJob(job)

                let inFlightSum = self.inFlightBytes.values.reduce(0, +)
                let downloaded = min(job.totalBytes > 0 ? job.totalBytes : Int64.max, job.completedBytes + inFlightSum)
                let name = (meta.relativePath as NSString).lastPathComponent
                DispatchQueue.main.async {
                    self.onFileCompleted?()
                    self.onProgress?(job.completedFiles, job.totalFiles, downloaded, job.totalBytes, "Saved \(name)")
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let downloadTask = task as? URLSessionDownloadTask
        let meta = downloadTask.flatMap(decodeMeta(from:))

        if let error = error as NSError? {
            if error.code != NSURLErrorCancelled {
                // Save resume data so the next sync continues from where iOS stopped
                if let meta, let resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    try? resumeData.write(to: resumeFileURL(for: meta.relativePath, rev: meta.remoteRev), options: .atomic)
                }
                stateQueue.async {
                    self.hadFailureInCurrentBatch = true
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }

        stateQueue.async {
            self.inFlightBytes.removeValue(forKey: task.taskIdentifier)
            self.session.getTasksWithCompletionHandler { [weak self] _, _, remaining in
                guard let self else { return }
                let stillActive = remaining.filter { $0.state == .running || $0.state == .suspended }
                guard stillActive.isEmpty else { return }

                self.stateQueue.async {
                    guard let job = self.loadJob() else { return }
                    let success = !self.hadFailureInCurrentBatch && job.completedFiles >= job.totalFiles
                    let errorMsg = self.lastErrorMessage

                    if success {
                        self.pruneUnusedFiles(keeping: Set(job.neededRelativePaths))
                        var syncState = self.loadSyncState()
                        syncState.knownTrackIDs = job.allTrackIDs
                        syncState.lastSyncAt = Date()
                        self.saveSyncState(syncState)
                        try? FileManager.default.removeItem(at: self.jobStateURL)

                        let downloadedCount = job.totalFiles
                        let newTracks = job.newTracks.map { (title: $0.title, playlistName: $0.playlistName) }
                        Task {
                            if !newTracks.isEmpty {
                                await NotificationManager.postNewTracksNotification(newTracks)
                            } else {
                                await NotificationManager.postSyncCompletedNotification(downloadedCount: downloadedCount)
                            }
                        }
                    }

                    DispatchQueue.main.async {
                        self.onBatchFinished?(success, job.completedFiles, errorMsg)
                    }
                }
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        stateQueue.async {
            let handler = self.backgroundEventsCompletionHandler
            self.backgroundEventsCompletionHandler = nil
            DispatchQueue.main.async {
                handler?()
            }
        }
    }

    // MARK: - Helpers

    private func decodeMeta(from task: URLSessionDownloadTask) -> BackgroundDownloadItem? {
        guard let str = task.taskDescription, let data = str.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(BackgroundDownloadItem.self, from: data)
    }

    private func resumeFileURL(for relativePath: String, rev: String) -> URL {
        let safe = (relativePath + "_" + rev)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return resumeDirectory.appendingPathComponent(safe + ".resume")
    }

    private func pruneUnusedFiles(keeping: Set<String>) {
        let fm = FileManager.default
        let keepingLower = Set(keeping.map { $0.lowercased() })
        for folder in ["audio", "artwork"] {
            let dir = localRootURL.appendingPathComponent(folder, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                let rel = "\(folder)/\(item.lastPathComponent)".lowercased()
                if !keepingLower.contains(rel) {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    private func loadJob() -> BackgroundSyncJob? {
        guard let data = try? Data(contentsOf: jobStateURL) else { return nil }
        return try? JSONDecoder().decode(BackgroundSyncJob.self, from: data)
    }

    private func saveJob(_ job: BackgroundSyncJob) {
        if let data = try? JSONEncoder().encode(job) {
            try? data.write(to: jobStateURL, options: .atomic)
        }
    }

    private struct DiskSyncState: Codable {
        var revisions: [String: String] = [:]
        var knownTrackIDs: [String]?
        var lastSyncAt: Date?
    }

    private func loadSyncState() -> DiskSyncState {
        guard let data = try? Data(contentsOf: syncStateURL),
              let state = try? JSONDecoder().decode(DiskSyncState.self, from: data) else {
            return DiskSyncState()
        }
        return state
    }

    private func saveSyncState(_ state: DiskSyncState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: syncStateURL, options: .atomic)
        }
    }
}
