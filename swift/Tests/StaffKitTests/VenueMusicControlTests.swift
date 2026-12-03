import Foundation
import Testing
import AudienceCore
import StaffKitCore
@testable import StaffKitServices

// Music control from Velvet and Backstage: tonight's queue, its moves and the venueMusic feed.

private func song(_ n: Int) -> VenueQueueSong { VenueQueueSong(id: "s\(n)", title: "Song \(n)", artist: "Artist") }

@Test func aMovedSongTakesItsNewPlaceAtOnce() {
    let queue = VenueMusicQueue(segmentId: "seg", played: 2, playing: song(0), coming: [song(1), song(2), song(3)])
    #expect(queue.moving("s3", to: 0).coming.map(\.id) == ["s3", "s1", "s2"])
    #expect(queue.moving("s1", to: 99).coming.map(\.id) == ["s2", "s3", "s1"])
    #expect(queue.moving("gone", to: 0) == queue)
}

@Test func theNextSongIsTheQueuesElseThePlayersOwn() {
    let playing = VenueNowPlaying(title: "Vogue", upNext: [UpNextSong(title: "Memory")], playing: false)
    let withQueue = VenueMusicState(nowPlaying: playing, queue: VenueMusicQueue(segmentId: "seg", coming: [song(1)]))
    #expect(withQueue.next?.title == "Song 1")
    #expect(withQueue.paused)
    #expect(withQueue.playerOnline)
    #expect(VenueMusicState(nowPlaying: playing).next?.title == "Memory")
    #expect(!VenueMusicState().playerOnline)
}

@Test func readsTheMusicFeed() throws {
    let skip = Data(#"{"data":{"venueMusic":{"id":"c1","kind":"SKIP","at":"2026-11-22T20:00:00Z","nowPlaying":{"title":"Vogue"},"queue":{"segmentId":"seg","played":1,"playing":null,"coming":[{"id":"s1","title":"Memory","artist":null,"trackUri":"spotify:track:1","lengthSeconds":200}]}}}}"#.utf8)
    guard case .change(let change) = VenueManagementClient.venueMusicEvent(from: skip) else {
        Issue.record("no change")
        return
    }
    #expect(change.kind == .skip)
    #expect(change.kind.command == .skip)
    #expect(change.nowPlaying?.title == "Vogue")
    #expect(change.queue?.coming.first?.trackUri == "spotify:track:1")

    let newer = Data(#"{"data":{"venueMusic":{"id":"c2","kind":"SOMETHING_NEW"}}}"#.utf8)
    guard case .change(let unknown) = VenueManagementClient.venueMusicEvent(from: newer) else {
        Issue.record("no change")
        return
    }
    #expect(unknown.kind == .nowPlaying)
    #expect(unknown.kind.command == nil)
}

@Test func aLicensedServiceShowsOnlyTheButtonsItTakes() {
    let mac = VenueMusicState(nowPlaying: VenueNowPlaying(title: "Vogue", source: "spotify"))
    #expect(mac.service == nil)
    #expect(mac.canGoBack && mac.canPause && !mac.canQueueSongs)

    let soundtrack = VenueMusicState(nowPlaying: VenueNowPlaying(title: "Vogue", source: "soundtrack"))
    #expect(soundtrack.service == .soundtrack)
    #expect(soundtrack.service?.name == "Soundtrack")
    #expect(!soundtrack.canGoBack && soundtrack.canPause && soundtrack.canQueueSongs)

    let rockbot = VenueMusicState(nowPlaying: VenueNowPlaying(title: "Vogue", source: "rockbot"))
    #expect(!rockbot.canGoBack && !rockbot.canPause && !rockbot.canQueueSongs)
}

@Test func readsSoundtrackTracks() throws {
    let json = Data(#"[{"id":"VHJr","title":"Believe","artists":["Cher"],"album":null,"artworkUrl":null},{"id":"x","title":"Untitled","artists":[]}]"#.utf8)
    let tracks = try JSONDecoder().decode([VenueServiceTrack].self, from: json)
    #expect(tracks.map(\.artist) == ["Cher", nil])
}

// MARK: - The venue's song timing and blocking a Soundtrack song

private func musicClient(_ stub: Stub) -> VenueManagementClient {
    VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

@Test func readsWhereTheVenuesSongIs() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"nowPlaying":{"title":"Vogue","artist":"Madonna","positionMs":61500,"playing":true,"reportedAt":"2026-11-24T20:00:00Z","durationMs":316000,"isrc":"USWB19900001"}}}}}}"#) }
    let timing = try #require(try await musicClient(stub).venueTrackTiming(venueID: "v1"))
    #expect(timing.title == "Vogue" && timing.artist == "Madonna" && timing.isrc == "USWB19900001")
    #expect(timing.durationMs == 316000)
    let clock = try #require(timing.clock(trackID: "t1"))
    #expect(clock.trackID == "t1" && clock.position == 61.5 && clock.playing && clock.duration == 316)
    #expect(clock.readAt == ISO8601DateFormatter().date(from: "2026-11-24T20:00:00Z"))
    let body = try #require(stub.requests.first).jsonBody()
    #expect((body["query"] as? String)?.contains("durationMs isrc") == true)
    #expect((body["variables"] as? [String: Any])?["id"] as? String == "v1")
}

@Test func anOlderAPIGivesThePositionAlone() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody())?["query"] as? String ?? ""
        if query.contains("isrc") {
            return .json(status: 200, body: #"{"errors":[{"message":"Field 'isrc' doesn't exist on type 'NowPlaying'"}]}"#)
        }
        return .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"nowPlaying":{"title":"Vogue","artist":null,"positionMs":1000,"playing":false,"reportedAt":"2026-11-24T20:00:00Z"}}}}}}"#)
    }
    let timing = try #require(try await musicClient(stub).venueTrackTiming(venueID: "v1"))
    // The client tries millisecond timing, then duration/ISRC, then the legacy position-only fields.
    #expect(stub.requests.count == 3)
    #expect(timing.durationMs == nil && timing.isrc == nil)
    #expect(timing.clock()?.playing == false)
}

@Test func serviceLyricsFollowTheAPI() async throws {
    let on = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"serviceLyrics":true}}}}}"#) }
    #expect(await musicClient(on).venueServiceLyrics(venueID: "v1"))
    let body = try #require(on.requests.first).jsonBody()
    #expect((body["query"] as? String)?.contains("serviceLyrics") == true)
    let off = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"serviceLyrics":false}}}}}"#) }
    #expect(await musicClient(off).venueServiceLyrics(venueID: "v1") == false)
}

@Test func serviceLyricsStayOffOnAnOlderAPI() async {
    let stub = Stub { _ in
        .json(status: 200, body: #"{"errors":[{"message":"Field 'serviceLyrics' doesn't exist on type 'IVenueMusic'"}]}"#)
    }
    #expect(await musicClient(stub).venueServiceLyrics(venueID: "v1") == false)
}

@Test func theServicesStartTimesTheLyricsToTheMillisecond() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"nowPlaying":{"title":"Vogue","artist":"Madonna","positionMs":61000,"playing":true,"reportedAt":"2026-11-24T20:00:00Z","durationMs":316000,"isrc":"USWB19900001","startedAtMs":1795982338250,"reportedAtMs":1795982400123}}}}}}"#) }
    let timing = try #require(try await musicClient(stub).venueTrackTiming(venueID: "v1"))
    #expect(timing.startedAtMs == 1_795_982_338_250 && timing.reportedAtMs == 1_795_982_400_123)
    let clock = try #require(timing.clock(trackID: "t1", serverOffset: 0.5))
    #expect(clock.position == 0 && clock.playing && clock.duration == 316)
    #expect(abs(clock.readAt.timeIntervalSince1970 - (1_795_982_338.25 - 0.5)) < 0.0005)
    let body = try #require(stub.requests.first).jsonBody()
    #expect((body["query"] as? String)?.contains("startedAtMs reportedAtMs") == true)
}

@Test func pausedRunsFromTheReadToTheMillisecond() throws {
    let timing = VenueTrackTiming(title: "Vogue", positionMs: 5000, playing: false,
                                  reportedAt: Date(timeIntervalSince1970: 100), startedAtMs: 1000, reportedAtMs: 100_250)
    let clock = try #require(timing.clock(serverOffset: -1))
    #expect(clock.position == 5 && !clock.playing)
    #expect(abs(clock.readAt.timeIntervalSince1970 - 101.25) < 0.0005)
}

@Test func theServerClockOffsetKeepsTheShortestRoundTrip() async throws {
    let stub = Stub { _ in
        let now = Date().timeIntervalSince1970 * 1000 + 2000
        return .json(status: 200, body: "{\"data\":{\"venues\":{\"venue\":{\"music\":{\"serverTimeMs\":\(now)}}}}}")
    }
    let offset = try #require(await musicClient(stub).venueServerClockOffset(venueID: "v1", samples: 3))
    #expect(abs(offset - 2) < 0.5)
    #expect(stub.requests.count == 3)
}

@Test func noServerClockOnAnOlderAPI() async {
    let stub = Stub { _ in .json(status: 200, body: #"{"errors":[{"message":"Field 'serverTimeMs' doesn't exist"}]}"#) }
    #expect(await musicClient(stub).venueServerClockOffset(venueID: "v1") == nil)
}

@Test func nothingPlayingHasNoTiming() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"venues":{"venue":{"music":{"nowPlaying":null}}}}}"#) }
    #expect(try await musicClient(stub).venueTrackTiming(venueID: "v1") == nil)
    #expect(VenueTrackTiming(title: "Vogue").clock() == nil)
    #expect(VenueTrackTiming(title: "Vogue", positionMs: 5000).clock() == nil)
}

@Test func blockingTheSongAsksSoundtrackToBlockIt() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"{"data":{"controlVenueMusicService":{"nowPlaying":[{"song":{"title":"Next"}}]}}}"#) }
    try await musicClient(stub).blockVenueServiceSong(venueID: "v1")
    let body = try #require(stub.requests.first).jsonBody()
    let query = body["query"] as? String ?? ""
    #expect(query.contains("controlVenueMusicService") && query.contains(#"action: "block""#) && query.contains(#"provider: "soundtrack""#))
    #expect((body["variables"] as? [String: Any])?["venueId"] as? String == "v1")
}
