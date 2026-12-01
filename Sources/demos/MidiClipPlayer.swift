import Foundation
import AVFoundation

/// Auditions MIDI clips in-app using macOS native CoreAudio General MIDI sound bank with zero latency.
@MainActor
public final class MidiClipPlayer: ObservableObject {
    public static let shared = MidiClipPlayer()

    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentClipId: String?
    @Published public private(set) var playbackProgress: Double = 0.0

    private var midiPlayer: AVMIDIPlayer?
    private var progressTimer: Timer?
    private var playbackToken = UUID()

    public init() {}

    public func play(clip: AbletonClip, tempo: Double = 120.0) {
        stop()
        SampleAudioPlayer.shared.stop()

        guard !clip.notes.isEmpty else { return }
        let data = StandardMidiWriter.generateMidiData(
            notes: clip.notes,
            tempo: tempo,
            trackName: clip.name
        )

        do {
            let player = try AVMIDIPlayer(data: data, soundBankURL: nil)
            player.prepareToPlay()
            let token = UUID()
            playbackToken = token
            midiPlayer = player
            isPlaying = true
            currentClipId = clip.id
            playbackProgress = 0.0

            player.play { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.playbackToken == token else { return }
                    self.stop()
                }
            }

            if player.duration > 0 {
                let timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.playbackToken == token,
                              let activePlayer = self.midiPlayer,
                              activePlayer.isPlaying,
                              activePlayer.duration > 0 else { return }
                        self.playbackProgress = min(1.0, max(0.0, activePlayer.currentPosition / activePlayer.duration))
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                progressTimer = timer
            }
        } catch {
            print("Failed to start MIDI playback: \(error.localizedDescription)")
            stop()
        }
    }

    public func stop() {
        playbackToken = UUID()
        progressTimer?.invalidate()
        progressTimer = nil
        if let player = midiPlayer, player.isPlaying {
            player.stop()
        }
        midiPlayer = nil
        isPlaying = false
        currentClipId = nil
        playbackProgress = 0.0
    }

    public func toggle(clip: AbletonClip, tempo: Double = 120.0) {
        if isPlaying && currentClipId == clip.id {
            stop()
        } else {
            play(clip: clip, tempo: tempo)
        }
    }
}
