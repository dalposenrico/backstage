import SwiftUI

struct MiniPlayerBar: View {
    var onExpand: () -> Void

    @EnvironmentObject private var player: AudioPlayerController

    var body: some View {
        if let track = player.currentTrack, let playlist = player.currentPlaylist {
            Button(action: onExpand) {
                HStack(spacing: 12) {
                    CoverArtworkView(playlist: playlist, cornerRadius: 8)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(playlist.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.playNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 36)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.gvBorder, lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
        }
    }
}

struct NowPlayingSheet: View {
    @EnvironmentObject private var player: AudioPlayerController
    @Environment(\.dismiss) private var dismiss

    @State private var isDraggingScrubber = false
    @State private var dragTime: TimeInterval = 0

    var body: some View {
        if let track = player.currentTrack, let playlist = player.currentPlaylist {
            VStack(spacing: 24) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)

                Spacer(minLength: 8)

                CoverArtworkView(playlist: playlist, cornerRadius: 22)
                    .frame(maxWidth: 310)
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 14)

                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        if track.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(Color.gvAccent)
                        }
                    }

                    Text(playlist.subtitle.isEmpty ? playlist.name : "\(playlist.name) · \(playlist.subtitle)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 10) {
                        if let bpm = track.bpmLabel {
                            Text("\(bpm) BPM")
                        }
                        if let key = track.key, !key.isEmpty {
                            Text(key)
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.gvAccent.opacity(0.9))
                }
                .padding(.horizontal, 24)

                VStack(spacing: 6) {
                    Slider(
                        value: Binding(
                            get: { isDraggingScrubber ? dragTime : player.currentTime },
                            set: { newValue in
                                dragTime = newValue
                                isDraggingScrubber = true
                            }
                        ),
                        in: 0...max(0.1, player.duration),
                        onEditingChanged: { editing in
                            if !editing {
                                player.seek(to: dragTime)
                                isDraggingScrubber = false
                            }
                        }
                    )
                    .tint(Color.gvAccent)

                    HStack {
                        Text((isDraggingScrubber ? dragTime : player.currentTime).mmss)
                        Spacer()
                        Text(player.duration.mmss)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)

                HStack(spacing: 30) {
                    Button {
                        player.isShuffleEnabled.toggle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.title3)
                            .foregroundStyle(player.isShuffleEnabled ? Color.gvAccent : .secondary)
                    }

                    Button {
                        player.playPrevious()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                    }

                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 68))
                            .foregroundStyle(Color.gvAccent)
                    }

                    Button {
                        player.playNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                    }

                    Button {
                        player.cycleRepeatMode()
                    } label: {
                        let icon = player.repeatMode == .one ? "repeat.1" : "repeat"
                        Image(systemName: icon)
                            .font(.title3)
                            .foregroundStyle(player.repeatMode == .off ? .secondary : Color.gvAccent)
                    }
                }

                if !track.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(track.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 28)
                }

                if let error = player.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 24)
                }

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.gvBg.ignoresSafeArea())
            .presentationDragIndicator(.hidden)
        } else {
            Color.gvBg.onAppear { dismiss() }
        }
    }
}
