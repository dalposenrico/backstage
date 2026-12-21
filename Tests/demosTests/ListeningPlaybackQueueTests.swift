import XCTest
@testable import demos

final class ListeningPlaybackQueueTests: XCTestCase {

    private func makeTracks(count: Int) -> [Track] {
        (0..<count).map { index in
            Track(
                url: URL(fileURLWithPath: "/tmp/demo-track-\(index).wav"),
                modificationDate: nil,
                creationDate: nil,
                relativeFolder: ""
            )
        }
    }

    func testSequentialPlaylistStartsAtRequestedIndexAndStopsAtEnd() {
        let tracks = makeTracks(count: 4)
        var queue = ListeningPlaybackQueue(isShuffleEnabled: false)

        let first = queue.startPlaylist(tracks: tracks, startAt: 1)
        XCTAssertEqual(first?.id, tracks[1].id)
        XCTAssertEqual(queue.queue.map(\.id), tracks.map(\.id))

        XCTAssertEqual(queue.nextTrack(after: tracks[1], reshuffleAtEnd: false)?.id, tracks[2].id)
        XCTAssertEqual(queue.nextTrack(after: tracks[3], reshuffleAtEnd: true), nil)
        XCTAssertEqual(queue.previousTrack(before: tracks[2])?.id, tracks[1].id)
        XCTAssertNil(queue.previousTrack(before: tracks[0]))
    }

    func testShuffleModeVisitsAllTracksOnceWithoutRepeatingInCycle() {
        let tracks = makeTracks(count: 6)
        var queue = ListeningPlaybackQueue(isShuffleEnabled: true)

        guard let first = queue.startPlaylist(tracks: tracks) else {
            return XCTFail("Expected a starting track")
        }

        var played: [URL] = [first.id]
        var current = first
        while let next = queue.nextTrack(after: current, reshuffleAtEnd: false) {
            played.append(next.id)
            current = next
        }

        XCTAssertEqual(played.count, tracks.count)
        XCTAssertEqual(Set(played), Set(tracks.map(\.id)))
    }

    func testTogglingShuffleOnKeepsCurrentTrackFirstAndIncludesRemainingTracks() {
        let tracks = makeTracks(count: 5)
        var queue = ListeningPlaybackQueue(isShuffleEnabled: false)
        queue.selectTrack(tracks[2], in: tracks)

        queue.setShuffleEnabled(true, currentTrack: tracks[2])

        XCTAssertEqual(queue.queue.first?.id, tracks[2].id)
        XCTAssertEqual(queue.queue.count, tracks.count)
        XCTAssertEqual(Set(queue.queue.map(\.id)), Set(tracks.map(\.id)))

        queue.setShuffleEnabled(false, currentTrack: tracks[2])
        XCTAssertEqual(queue.queue.map(\.id), tracks.map(\.id))
    }

    func testManualNextAtEndOfShuffledCycleReshufflesWithoutImmediateRepeat() {
        let tracks = makeTracks(count: 4)
        var queue = ListeningPlaybackQueue(isShuffleEnabled: true)
        queue.selectTrack(tracks[0], in: tracks)

        let lastTrack = queue.queue.last!
        let nextCycleFirst = queue.nextTrack(after: lastTrack, reshuffleAtEnd: true)

        XCTAssertNotNil(nextCycleFirst)
        XCTAssertNotEqual(nextCycleFirst?.id, lastTrack.id)
        XCTAssertEqual(Set(queue.queue.map(\.id)), Set(tracks.map(\.id)))
    }

    func testSyncPreservesRemainingShuffledOrderAndAppendsNewTracks() {
        let tracks = makeTracks(count: 3)
        var queue = ListeningPlaybackQueue(isShuffleEnabled: true)
        queue.selectTrack(tracks[0], in: tracks)
        let originalOrderAfterRemoval = queue.queue.filter { $0.id != tracks[1].id }.map(\.id)

        let extraTrack = Track(
            url: URL(fileURLWithPath: "/tmp/demo-track-extra.wav"),
            modificationDate: nil,
            creationDate: nil,
            relativeFolder: ""
        )
        queue.sync(with: [tracks[0], tracks[2], extraTrack], currentTrack: tracks[0])

        XCTAssertEqual(Array(queue.queue.prefix(2)).map(\.id), originalOrderAfterRemoval)
        XCTAssertEqual(queue.queue.last?.id, extraTrack.id)
    }

    func testPickRandomTrackAvoidsCurrentTrackWhenPossible() {
        let tracks = makeTracks(count: 2)
        for _ in 0..<15 {
            let pick = ListeningPlaybackQueue.pickRandomTrack(from: tracks, excludingTrackID: tracks[0].id)
            XCTAssertEqual(pick?.id, tracks[1].id)
        }

        let single = makeTracks(count: 1)
        XCTAssertEqual(
            ListeningPlaybackQueue.pickRandomTrack(from: single, excludingTrackID: single[0].id)?.id,
            single[0].id
        )
    }
}
