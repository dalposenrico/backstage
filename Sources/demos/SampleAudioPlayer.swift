import Foundation
import AVFoundation

/// Auditions audio samples directly in the Samples tab with zero latency.
@MainActor
public final class SampleAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    public static let shared = SampleAudioPlayer()

    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentSampleId: String?
    @Published public private(set) var playbackProgress: Double = 0.0

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?

    public override init() {
        super.init()
    }

    public func play(sampleId: String, url: URL) {
        stop()
        MidiClipPlayer.shared.stop()

        guard FileManager.default.fileExists(atPath: url.path) else { return }

        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            self.player = p
            self.isPlaying = true
            self.currentSampleId = sampleId
            self.playbackProgress = 0.0

            let timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let player = self.player, player.isPlaying, player.duration > 0 else { return }
                    self.playbackProgress = min(1.0, max(0.0, player.currentTime / player.duration))
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            progressTimer = timer
        } catch {
            print("Failed to play sample: \(error.localizedDescription)")
            stop()
        }
    }

    public func stop() {
        progressTimer?.invalidate()
        progressTimer = nil
        if let p = player, p.isPlaying {
            p.stop()
        }
        player = nil
        isPlaying = false
        currentSampleId = nil
        playbackProgress = 0.0
    }

    public func toggle(sampleId: String, url: URL) {
        if isPlaying && currentSampleId == sampleId {
            stop()
        } else {
            play(sampleId: sampleId, url: url)
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.stop()
        }
    }
}
