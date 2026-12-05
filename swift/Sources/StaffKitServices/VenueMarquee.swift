import AudienceCore
import StaffKitCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A venue's TV slogan settings: whether its marquee (AirPlay, Chromecast and the web sign) rotates standard posters
/// (slogan slides) in between looks at tonight's lineup, whether it's flagged for adult content, which lets the
/// adult-venue posters in, which of the posters it turned off one by one, and the posters themselves: its audience's
/// own set plus AudienceKit's (`Venue.marqueePosters`), never another audience's. Slides are on unless the venue turns
/// them off, and a new poster shows until the venue turns it off. The venue also picks which of the other slides its
/// screens rotate in (`eventPosters`, `tipPosters`, `socialSlides`), all on until it turns one off.
public struct VenueMarqueeSettings: Decodable, Sendable, Equatable {
    public var marqueeSlogans: Bool
    public var adultVenue: Bool
    /// Its upcoming events' posters (`Venue.marqueeEventPosters`); true from a server from before the choice.
    public var eventPosters: Bool
    /// Tonight's hosts' and performers' tip posters (`Venue.marqueeTipPosters`); true from an older server.
    public var tipPosters: Bool
    /// Its "follow us" slides, one social network at a time (`Venue.marqueeSocialSlides`); true from an older server.
    public var socialSlides: Bool
    /// Whether the server keeps the three choices above; an older one doesn't, and the apps leave them out.
    public var hasSlideChoices: Bool
    /// The standard poster sets offered to the venue (`Venue.marqueePosterSets`: AudienceKit's and its audience's),
    /// each on or off; its screens show every poster of the sets it has on (Rick, 2026-12-05). Empty from a server
    /// from before sets.
    public var posterSets: [MarqueePosterSet]
    /// Whether the server keeps poster sets: then `posters` is already the union of the sets that are on, and the
    /// one-by-one `hiddenSlogans` leaves none out.
    public var hasPosterSets: Bool
    /// The posters (by `MarqueeSlide.id`) the venue turned off (`Venue.marqueeHiddenSlogans`); empty from a server
    /// from before the choice.
    public var hiddenSlogans: [String]
    /// The posters its TV may show, the turned-off ones included (for the picker); empty from a server from before
    /// posters were kept per audience, so a TV then shows none rather than another audience's.
    public var posters: [MarqueeSlide]

    public init(marqueeSlogans: Bool, adultVenue: Bool, hiddenSlogans: [String] = [], posters: [MarqueeSlide] = [],
                eventPosters: Bool = true, tipPosters: Bool = true, socialSlides: Bool = true,
                hasSlideChoices: Bool = false, posterSets: [MarqueePosterSet]? = nil) {
        self.marqueeSlogans = marqueeSlogans; self.adultVenue = adultVenue; self.hiddenSlogans = hiddenSlogans
        self.posters = posters
        self.eventPosters = eventPosters; self.tipPosters = tipPosters; self.socialSlides = socialSlides
        self.hasSlideChoices = hasSlideChoices
        self.posterSets = posterSets ?? []; self.hasPosterSets = posterSets != nil
    }

    private enum CodingKeys: String, CodingKey {
        case marqueeSlogans, adultVenue, marqueeHiddenSlogans, marqueePosters
        case marqueeEventPosters, marqueeTipPosters, marqueeSocialSlides, marqueePosterSets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marqueeSlogans = try container.decode(Bool.self, forKey: .marqueeSlogans)
        adultVenue = try container.decode(Bool.self, forKey: .adultVenue)
        hiddenSlogans = try container.decodeIfPresent([String].self, forKey: .marqueeHiddenSlogans) ?? []
        posters = try container.decodeIfPresent([MarqueeSlide].self, forKey: .marqueePosters) ?? []
        let events = try container.decodeIfPresent(Bool.self, forKey: .marqueeEventPosters)
        eventPosters = events ?? true
        tipPosters = try container.decodeIfPresent(Bool.self, forKey: .marqueeTipPosters) ?? true
        socialSlides = try container.decodeIfPresent(Bool.self, forKey: .marqueeSocialSlides) ?? true
        hasSlideChoices = events != nil
        let sets = try container.decodeIfPresent([MarqueePosterSet].self, forKey: .marqueePosterSets)
        posterSets = sets ?? []
        hasPosterSets = sets != nil
    }

    /// The sets the venue turned off, by ID (`Venue.marqueePosterSetsOff`).
    public var posterSetsOff: [String] { posterSets.filter { !$0.on }.map(\.id) }

    /// The posters its TV shows now (`MarqueeSlide.showing`).
    public var showing: [MarqueeSlide] { MarqueeSlide.showing(posters, for: self) }
}

/// A set of standard posters a venue's screens show or leave out as a whole (`MarqueePosterSet` in the API):
/// AudienceKit's own, offered in every audience, or one of the venue's audience's ("Hot Mess posters").
public struct MarqueePosterSet: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// True for AudienceKit's own set.
    public let shared: Bool
    /// Whether the venue's screens show it.
    public var on: Bool
    /// Its approved posters, the adult ones only where the venue is flagged.
    public let posters: [MarqueeSlide]

    public init(id: String, name: String, shared: Bool = false, on: Bool = true, posters: [MarqueeSlide] = []) {
        self.id = id; self.name = name; self.shared = shared; self.on = on; self.posters = posters
    }
}

/// One standard poster (slogan slide): a 16:9 picture with its own code, from the venue's audience's set or
/// AudienceKit's (`Venue.marqueePosters`, MarqueePoster in the API).
public struct MarqueeSlide: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    /// An adult-venue line: shown only where the venue is flagged for adult content.
    public let adult: Bool
    /// Its picture's path on hotmess.social.
    public let image: String

    public init(id: String, adult: Bool, image: String) {
        self.id = id; self.adult = adult; self.image = image
    }

    /// Its picture's address (the API gives it whole; a path is read on hotmess.social, as older slides had).
    public var url: URL? { URL(string: image, relativeTo: MarqueeSlide.site)?.absoluteURL }

    static let site = URL(string: "https://hotmess.social/")!
    /// How long the TV shows the lineup before a slide, and how long the slide stays up, as the web sign does.
    public static let boardSeconds: Double = 45
    public static let slideSeconds: Double = 12

    /// The slides a venue's TV shows: none with them off, the adult-venue ones only where the venue is flagged, and
    /// none it turned off.
    public static func showing(_ slides: [MarqueeSlide], for settings: VenueMarqueeSettings?) -> [MarqueeSlide] {
        guard let settings, settings.marqueeSlogans else { return [] }
        // With sets, the server's list is already the union of the sets that are on.
        let hidden = settings.hasPosterSets ? [] : Set(settings.hiddenSlogans)
        return choices(slides, adultVenue: settings.adultVenue).filter { !hidden.contains($0.id) }
    }

    /// The slides a venue picks from: every one, the adult-venue ones only where the venue is flagged.
    public static func choices(_ slides: [MarqueeSlide], adultVenue: Bool) -> [MarqueeSlide] {
        slides.filter { adultVenue || !$0.adult }
    }
}

extension VenueManagementClient {
    /// The venue's TV slogan settings, with its audience's posters, the ones it turned off and which other slides it
    /// shows where the server keeps them (an older one answers without: the TV then shows no posters, and the other
    /// slides as before).
    public func marqueeSettings(venueID: String) async throws -> VenueMarqueeSettings {
        struct Venues: Decodable, Sendable { let venue: VenueMarqueeSettings? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let variables: [String: GraphQLValue] = ["id": .string(venueID)]
        let response: Response
        do {
            response = try await session.graphQL("""
                query VelvetMarqueePosterSets($id: ID!) { venues { venue(id: $id) { marqueeSlogans adultVenue marqueeHiddenSlogans marqueePosters { id image adult } marqueeEventPosters marqueeTipPosters marqueeSocialSlides marqueePosterSets { id name shared on posters { id image adult } } } } }
                """, variables: variables, as: Response.self)
        } catch {
            response = try await slidesMarqueeSettings(variables: variables, as: Response.self)
        }
        guard let settings = response.venues.venue else { throw AudienceKitError.notFound }
        return settings
    }

    /// The read from before poster sets.
    private func slidesMarqueeSettings<Response: Decodable & Sendable>(variables: [String: GraphQLValue],
                                                                       as type: Response.Type) async throws -> Response {
        let response: Response
        do {
            response = try await session.graphQL("""
                query VelvetMarqueeSlides($id: ID!) { venues { venue(id: $id) { marqueeSlogans adultVenue marqueeHiddenSlogans marqueePosters { id image adult } marqueeEventPosters marqueeTipPosters marqueeSocialSlides } } }
                """, variables: variables, as: type)
        } catch {
            response = try await legacyMarqueeSettings(variables: variables, as: type)
        }
        return response
    }

    /// The read from before the slide choices, and before posters per audience.
    private func legacyMarqueeSettings<Response: Decodable & Sendable>(variables: [String: GraphQLValue],
                                                                       as type: Response.Type) async throws -> Response {
        do {
            return try await session.graphQL("""
                query VelvetMarqueePosters($id: ID!) { venues { venue(id: $id) { marqueeSlogans adultVenue marqueeHiddenSlogans marqueePosters { id image adult } } } }
                """, variables: variables, as: type)
        } catch {
            return try await session.graphQL("""
                query VelvetMarqueeSettings($id: ID!) { venues { venue(id: $id) { marqueeSlogans adultVenue } } }
                """, variables: variables, as: type)
        }
    }

    /// The venue's safety poster link (`<web app>/help/<code>`), which lets anyone there tell its staff on shift they
    /// feel unsafe, with or without the app; nil until a manager prints the poster, which is how a venue opts in. Its
    /// managers and every Velvet device of the venue may read it.
    public func safetyPosterLink(venueID: String) async throws -> URL? {
        struct Poster: Decodable, Sendable { let url: String }
        struct Venue: Decodable, Sendable { let safetyPoster: Poster? }
        struct Venues: Decodable, Sendable { let venue: Venue? }
        struct Response: Decodable, Sendable { let venues: Venues }
        let response = try await session.graphQL("""
            query VelvetSafetyPoster($id: ID!) { venues { venue(id: $id) { safetyPoster { url } } } }
            """, variables: ["id": .string(venueID)], as: Response.self)
        return response.venues.venue?.safetyPoster.flatMap { URL(string: $0.url) }
    }

    /// Changes the venue's TV slogan settings; nil leaves one as it is. `hiddenSlogans` replaces the slides the venue
    /// turned off (empty shows them all); `eventPosters`, `tipPosters` and `socialSlides` turn those slides on or off
    /// (a server from before them refuses, so send them only where `hasSlideChoices`); `posterSetsOff` replaces the
    /// poster sets the venue turned off (only where `hasPosterSets`). Venue managers may.
    public func setMarqueeSettings(venueID: String, marqueeSlogans: Bool? = nil, adultVenue: Bool? = nil,
                                   hiddenSlogans: [String]? = nil, eventPosters: Bool? = nil, tipPosters: Bool? = nil,
                                   socialSlides: Bool? = nil, posterSetsOff: [String]? = nil) async throws -> VenueMarqueeSettings {
        struct Payload: Decodable, Sendable { let venue: VenueMarqueeSettings }
        struct Response: Decodable, Sendable { let updateVenue: Payload }
        var fields: [String: GraphQLValue] = [:]
        if let marqueeSlogans { fields["marqueeSlogans"] = .bool(marqueeSlogans) }
        if let adultVenue { fields["adultVenue"] = .bool(adultVenue) }
        if let hiddenSlogans { fields["marqueeHiddenSlogans"] = .array(hiddenSlogans.map { .string($0) }) }
        if let eventPosters { fields["marqueeEventPosters"] = .bool(eventPosters) }
        if let tipPosters { fields["marqueeTipPosters"] = .bool(tipPosters) }
        if let socialSlides { fields["marqueeSocialSlides"] = .bool(socialSlides) }
        if let posterSetsOff { fields["marqueePosterSetsOff"] = .array(posterSetsOff.map { .string($0) }) }
        let variables: [String: GraphQLValue] = ["input": .object(["id": .string(venueID), "venue": .object(fields)])]
        // Newer fields only when changing them, so a server from before them still takes the rest.
        if posterSetsOff != nil {
            return try await session.graphQL("""
                mutation VelvetMarqueePosterSetsOff($input: VenueUpdateInput!) {
                  updateVenue(input: $input) { venue { marqueeSlogans adultVenue marqueePosterSets { id name shared on posters { id image adult } } } }
                }
                """, variables: variables, as: Response.self).updateVenue.venue
        }
        if eventPosters != nil || tipPosters != nil || socialSlides != nil {
            return try await session.graphQL("""
                mutation VelvetMarqueeSlideChoices($input: VenueUpdateInput!) {
                  updateVenue(input: $input) { venue { marqueeSlogans adultVenue marqueeEventPosters marqueeTipPosters marqueeSocialSlides } }
                }
                """, variables: variables, as: Response.self).updateVenue.venue
        }
        guard hiddenSlogans != nil else {
            return try await session.graphQL("""
                mutation VelvetMarqueeSettings($input: VenueUpdateInput!) {
                  updateVenue(input: $input) { venue { marqueeSlogans adultVenue } }
                }
                """, variables: variables, as: Response.self).updateVenue.venue
        }
        return try await session.graphQL("""
            mutation VelvetMarqueeChoices($input: VenueUpdateInput!) {
              updateVenue(input: $input) { venue { marqueeSlogans adultVenue marqueeHiddenSlogans } }
            }
            """, variables: variables, as: Response.self).updateVenue.venue
    }
}

/// The song playing at a venue, as the API keeps it (`Venue.music.nowPlaying`): reported by a Velvet device whose code
/// has the music permission (Velvet Display reading Spotify on the Mac) or by music equipment, for a couple of minutes
/// per report.
public struct VenueNowPlaying: Decodable, Sendable, Equatable {
    public let title: String
    public let artist: String?
    public let album: String?
    public let artworkUrl: String?
    public let source: String?
    /// The songs coming next, when the player knows them (Velvet Display shuffling a night itself).
    public let upNext: [UpNextSong]?
    /// The song's Spotify URI (`spotify:track:…`), so the lineup and the sing-along know exactly which song it is.
    public var trackUri: String?
    /// How far into the song the player is, in milliseconds, and whether it's playing (false: paused there): the
    /// venue's other screens run the sing-along's lyrics from it.
    public var positionMs: Int?
    public var playing: Bool?
    /// The content hash of the song file this venue uploaded (`VenueSongAsset`), so other screens fetch that exact
    /// recording once and cache it. Sent only with positionMs, and only once uploaded (the API refuses an unknown hash).
    public var songAssetHash: String?

    public init(title: String, artist: String? = nil, album: String? = nil, artworkUrl: String? = nil,
                source: String? = nil, upNext: [UpNextSong]? = nil, trackUri: String? = nil, positionMs: Int? = nil,
                playing: Bool? = nil) {
        self.title = title; self.artist = artist; self.album = album; self.artworkUrl = artworkUrl; self.source = source
        self.upNext = upNext; self.trackUri = trackUri; self.positionMs = positionMs; self.playing = playing
    }
}

extension VenueManagementClient {
    /// Uploads a song asset (lyrics, syllables and analysis as versioned JSON) for this device's venue
    /// (`reportSongAsset`), once per content hash: the API keeps the first upload of a hash and returns it again.
    /// `hash` is the SHA-256 of `body`'s exact UTF-8 bytes. Only a venue device with the music permission may.
    public func ensureSongAsset(venueID: String, hash: String, body: String) async throws {
        struct Asset: Decodable, Sendable { let contentHash: String }
        struct Payload: Decodable, Sendable { let asset: Asset }
        struct Response: Decodable, Sendable { let reportSongAsset: Payload }
        _ = venueID // The API takes the venue from the device's sign-in; kept so callers name the venue they mean.
        _ = try await session.graphQL("""
            mutation VelvetSongAsset($hash: String!, $body: String!) {
              reportSongAsset(input: { contentHash: $hash, body: $body }) { asset { contentHash } }
            }
            """, variables: ["hash": .string(hash), "body": .string(body)], as: Response.self)
    }
}

extension VenueManagementClient {
    /// How often a device reports the same song again while it plays: well inside the two minutes a report lasts.
    public static let nowPlayingInterval: Double = 60

    /// Reports the song playing at this device's venue (`reportNowPlaying`), or nil for nothing playing. Only a venue
    /// device whose code has the music permission may; the report lasts two minutes, so send it again while the song
    /// plays (`nowPlayingInterval`).
    @discardableResult
    public func reportNowPlaying(_ song: VenueNowPlaying?) async throws -> VenueNowPlaying? {
        struct Payload: Decodable, Sendable { let nowPlaying: VenueNowPlaying? }
        struct Response: Decodable, Sendable { let reportNowPlaying: Payload }
        // With where the song is, on an API that takes it; an API from before positionMs refuses the whole report, so
        // it goes again without.
        if let song, let positionMs = song.positionMs {
            var variables: [String: GraphQLValue] = [
                "title": .string(song.title), "positionMs": .int(positionMs), "playing": .bool(song.playing ?? true),
                "upNext": .array((song.upNext ?? []).prefix(10).map { next in
                    var fields: [String: GraphQLValue] = ["title": .string(next.title)]
                    if let artist = next.artist { fields["artist"] = .string(artist) }
                    return .object(fields)
                }),
            ]
            if let artist = song.artist { variables["artist"] = .string(artist) }
            if let album = song.album { variables["album"] = .string(album) }
            if let artwork = song.artworkUrl { variables["artworkUrl"] = .string(artwork) }
            if let source = song.source { variables["source"] = .string(source) }
            if let uri = song.trackUri { variables["trackUri"] = .string(uri) }
            // The hash only when there is one, so an API from before songAssetHash still takes the rest.
            let hash = song.songAssetHash.flatMap { $0.isEmpty ? nil : $0 }
            if let hash { variables["songAssetHash"] = .string(hash) }
            let hashVariable = hash == nil ? "" : ", $songAssetHash: String"
            let hashArgument = hash == nil ? "" : ", songAssetHash: $songAssetHash"
            if let reply = try? await session.graphQL("""
                mutation VelvetNowPlayingAt($title: String, $artist: String, $album: String, $artworkUrl: String, \
                $source: String, $upNext: [UpNextTrackInput!], $trackUri: String, $positionMs: Int, $playing: Boolean\(hashVariable)) {
                  reportNowPlaying(input: { title: $title, artist: $artist, album: $album, artworkUrl: $artworkUrl, \
                source: $source, upNext: $upNext, trackUri: $trackUri, positionMs: $positionMs, playing: $playing\(hashArgument) }) { \
                nowPlaying { title artist album artworkUrl source } }
                }
                """, variables: variables, as: Response.self) {
                return reply.reportNowPlaying.nowPlaying
            }
        }
        var variables: [String: GraphQLValue] = ["stopped": .bool(song == nil)]
        if let song {
            variables["title"] = .string(song.title)
            if let artist = song.artist { variables["artist"] = .string(artist) }
            if let album = song.album { variables["album"] = .string(album) }
            if let artwork = song.artworkUrl { variables["artworkUrl"] = .string(artwork) }
            if let source = song.source { variables["source"] = .string(source) }
        }
        // Up next only when there is some, so an API from before upNext still takes the report.
        if let upNext = song?.upNext, !upNext.isEmpty {
            variables["upNext"] = .array(upNext.prefix(10).map { next in
                var fields: [String: GraphQLValue] = ["title": .string(next.title)]
                if let artist = next.artist { fields["artist"] = .string(artist) }
                return .object(fields)
            })
            return try await session.graphQL("""
                mutation VelvetNowPlayingNext($title: String, $artist: String, $album: String, $artworkUrl: String, \
                $source: String, $stopped: Boolean, $upNext: [UpNextTrackInput!]) {
                  reportNowPlaying(input: { title: $title, artist: $artist, album: $album, artworkUrl: $artworkUrl, \
                source: $source, stopped: $stopped, upNext: $upNext }) { nowPlaying { title artist album artworkUrl source } }
                }
                """, variables: variables, as: Response.self).reportNowPlaying.nowPlaying
        }
        return try await session.graphQL("""
            mutation VelvetNowPlaying($title: String, $artist: String, $album: String, $artworkUrl: String, \
            $source: String, $stopped: Boolean) {
              reportNowPlaying(input: { title: $title, artist: $artist, album: $album, artworkUrl: $artworkUrl, \
            source: $source, stopped: $stopped }) { nowPlaying { title artist album artworkUrl source } }
            }
            """, variables: variables, as: Response.self).reportNowPlaying.nowPlaying
    }
}
