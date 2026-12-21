import Foundation

/// Manages sequential and shuffled track ordering for Listening playlist playback.
struct ListeningPlaybackQueue {
    private(set) var sourceTracks: [Track] = []
    private(set) var queue: [Track] = []
    var isShuffleEnabled: Bool

    init(isShuffleEnabled: Bool = false) {
        self.isShuffleEnabled = isShuffleEnabled
    }

    /// Starts playback of a playlist and returns the first track to play.
    mutating func startPlaylist(tracks: [Track], startAt index: Int = 0) -> Track? {
        sourceTracks = tracks
        guard !tracks.isEmpty else {
            queue = []
            return nil
        }

        if isShuffleEnabled {
            if index > 0 && index < tracks.count {
                let chosen = tracks[index]
                let remaining = tracksWithoutFirstMatch(chosen.id, in: tracks).shuffled()
                queue = [chosen] + remaining
            } else {
                queue = tracks.shuffled()
            }
            return queue.first
        } else {
            queue = tracks
            let clamped = max(0, min(index, tracks.count - 1))
            return tracks[clamped]
        }
    }

    /// Updates the active queue when a specific track in a playlist is played.
    mutating func selectTrack(_ track: Track, in tracks: [Track]) {
        sourceTracks = tracks
        if isShuffleEnabled {
            let remaining = tracksWithoutFirstMatch(track.id, in: tracks).shuffled()
            queue = [track] + remaining
        } else {
            queue = tracks
        }
    }

    /// Toggles shuffle mode while keeping the currently playing track uninterrupted.
    mutating func setShuffleEnabled(_ enabled: Bool, currentTrack: Track?) {
        isShuffleEnabled = enabled
        guard !sourceTracks.isEmpty else {
            queue = []
            return
        }

        if enabled {
            if let currentTrack, sourceTracks.contains(where: { $0.id == currentTrack.id }) {
                let remaining = tracksWithoutFirstMatch(currentTrack.id, in: sourceTracks).shuffled()
                queue = [currentTrack] + remaining
            } else {
                queue = sourceTracks.shuffled()
            }
        } else {
            queue = sourceTracks
        }
    }

    /// Syncs queue contents after tracks are added, removed, or reordered in the active playlist.
    mutating func sync(with tracks: [Track], currentTrack: Track?) {
        sourceTracks = tracks
        guard !tracks.isEmpty else {
            queue = []
            return
        }

        guard isShuffleEnabled else {
            queue = tracks
            return
        }

        let validIDs = Set(tracks.map(\.id))
        var preserved: [Track] = []
        var seenIDs = Set<URL>()
        for item in queue where validIDs.contains(item.id) && !seenIDs.contains(item.id) {
            if let updated = tracks.first(where: { $0.id == item.id }) {
                preserved.append(updated)
                seenIDs.insert(item.id)
            }
        }
        let newlyAdded = tracks.filter { !seenIDs.contains($0.id) }.shuffled()
        queue = preserved + newlyAdded

        if let currentTrack,
           sourceTracks.contains(where: { $0.id == currentTrack.id }),
           !queue.contains(where: { $0.id == currentTrack.id }) {
            queue.insert(currentTrack, at: 0)
        }
    }

    mutating func clear() {
        sourceTracks = []
        queue = []
    }

    /// Returns the next track after `currentTrack`.
    /// When `reshuffleAtEnd` is true and shuffle is enabled with multiple tracks, reaching the end
    /// starts a fresh shuffled cycle whose first track differs from `currentTrack`.
    mutating func nextTrack(after currentTrack: Track, reshuffleAtEnd: Bool) -> Track? {
        guard !queue.isEmpty else { return nil }
        guard let idx = queue.firstIndex(where: { $0.id == currentTrack.id }) else {
            return queue.first
        }
        if idx + 1 < queue.count {
            return queue[idx + 1]
        }
        guard isShuffleEnabled, reshuffleAtEnd, sourceTracks.count > 1 else {
            return nil
        }

        var nextCycle = sourceTracks.shuffled()
        if nextCycle.first?.id == currentTrack.id,
           let swapIdx = nextCycle.firstIndex(where: { $0.id != currentTrack.id }) {
            nextCycle.swapAt(0, swapIdx)
        }
        queue = nextCycle
        return queue.first
    }

    func previousTrack(before currentTrack: Track) -> Track? {
        guard let idx = queue.firstIndex(where: { $0.id == currentTrack.id }),
              idx > 0 else {
            return nil
        }
        return queue[idx - 1]
    }

    /// Picks a random track from `tracks`, avoiding `excludingTrackID` when multiple tracks exist.
    static func pickRandomTrack(from tracks: [Track], excludingTrackID: URL? = nil) -> Track? {
        guard !tracks.isEmpty else { return nil }
        if let excludingTrackID {
            let candidates = tracks.filter { $0.id != excludingTrackID }
            if let pick = candidates.randomElement() {
                return pick
            }
        }
        return tracks.randomElement()
    }

    private func tracksWithoutFirstMatch(_ id: URL, in tracks: [Track]) -> [Track] {
        var removed = false
        return tracks.filter { track in
            if !removed && track.id == id {
                removed = true
                return false
            }
            return true
        }
    }
}
