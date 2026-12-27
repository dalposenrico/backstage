import AVFoundation
import Foundation
import MediaPlayer
import UIKit

enum RepeatMode: String, CaseIterable {
    case off
    case all
    case one
}

@MainActor
final class AudioPlayerController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var currentTrack: ListeningSyncTrack?
    @Published private(set) var currentPlaylist: ListeningSyncPlaylist?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var isShuffleEnabled = false
    @Published var repeatMode: RepeatMode = .all
    @Published private(set) var errorMessage: String?

    private var queue: [ListeningSyncTrack] = []
    private var currentIndex: Int = 0
    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?
    private weak var libraryStore: LibraryStore?

    override init() {
        super.init()
        configureAudioSession()
        configureRemoteCommands()
    }

    func bind(libraryStore: LibraryStore) {
        self.libraryStore = libraryStore
    }

    func play(track: ListeningSyncTrack, in playlist: ListeningSyncPlaylist, queue: [ListeningSyncTrack]) {
        guard let libraryStore else { return }
        let url = libraryStore.audioURL(for: track)
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "Audio file not downloaded yet. Tap Sync to download."
            return
        }

        self.queue = queue
        self.currentPlaylist = playlist
        self.currentTrack = track
        self.currentIndex = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        self.errorMessage = nil

        do {
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            duration = player.duration
            currentTime = 0
            isPlaying = true
            startTimer()
            updateNowPlaying()
        } catch {
            errorMessage = "Could not play audio: \(error.localizedDescription)"
            isPlaying = false
        }
    }

    func togglePlayPause() {
        guard let audioPlayer else { return }
        if audioPlayer.isPlaying {
            audioPlayer.pause()
            isPlaying = false
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            audioPlayer.play()
            isPlaying = true
        }
        updateNowPlaying()
    }

    func seek(to time: TimeInterval) {
        guard let audioPlayer else { return }
        let clamped = max(0, min(time, audioPlayer.duration))
        audioPlayer.currentTime = clamped
        currentTime = clamped
        updateNowPlaying()
    }

    func playNext() {
        guard !queue.isEmpty, let currentPlaylist else { return }
        if repeatMode == .one, let currentTrack {
            play(track: currentTrack, in: currentPlaylist, queue: queue)
            return
        }
        if isShuffleEnabled && queue.count > 1 {
            var next = currentIndex
            while next == currentIndex {
                next = Int.random(in: 0..<queue.count)
            }
            play(track: queue[next], in: currentPlaylist, queue: queue)
            return
        }
        let nextIndex = currentIndex + 1
        if nextIndex < queue.count {
            play(track: queue[nextIndex], in: currentPlaylist, queue: queue)
        } else if repeatMode == .all {
            play(track: queue[0], in: currentPlaylist, queue: queue)
        } else {
            stopPlayback()
        }
    }

    func playPrevious() {
        guard !queue.isEmpty, let currentPlaylist else { return }
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        let prevIndex = currentIndex > 0 ? currentIndex - 1 : (repeatMode == .all ? queue.count - 1 : 0)
        play(track: queue[prevIndex], in: currentPlaylist, queue: queue)
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    private func stopPlayback() {
        audioPlayer?.stop()
        isPlaying = false
        currentTime = 0
        stopTimer()
        updateNowPlaying()
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.playNext()
        }
    }

    // MARK: - Timer & Audio Session

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.audioPlayer else { return }
                self.currentTime = player.currentTime
                self.isPlaying = player.isPlaying
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.isPlaying == false { self?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.isPlaying == true { self?.togglePlayPause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.playPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor [weak self] in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack, let playlist = currentPlaylist else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: playlist.subtitle.isEmpty ? "goodvibrations" : playlist.subtitle,
            MPMediaItemPropertyAlbumTitle: playlist.name,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let image = libraryStore?.artworkImage(for: playlist) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
