import Foundation
import AudienceCore
import StaffKitCore

/// What Backstage needs to share an event or a performer to Instagram and Facebook: the signed link, the words for
/// the poster and caption, and the pictures to draw it from (the API's PosterArt and the performers' approved
/// cut-outs). The poster is drawn on the phone, like the console's Headliner poster; nothing redraws a face.
public struct SharePack: Sendable {
    /// One of its READY posters or backgrounds (PosterArt), newest first.
    public struct Art: Decodable, Sendable, Identifiable {
        public let id: String
        public let kind: String
        public let status: String
        public let orientation: String
        public let url: String?
        public let artistName: String?
        /// Why a background couldn't be made (status FAILED).
        public let error: String?
        public var commissioned: Bool { kind == "COMMISSIONED" }
        /// A generated banner for a venue's or event's page (audience_kit_api doc/BANNERS.md), never poster art.
        public var banner: Bool { kind == "BANNER" }
        /// A generated poster background (not an artist's poster, not a page banner).
        var posterBackground: Bool { !commissioned && !banner }
        public var isReady: Bool { status == "READY" && url != nil }
        public var isGenerating: Bool { status == "GENERATING" }

        public init(id: String, kind: String, status: String, orientation: String, url: String?, artistName: String?,
                    error: String? = nil) {
            self.id = id
            self.kind = kind
            self.status = status
            self.orientation = orientation
            self.url = url
            self.artistName = artistName
            self.error = error
        }
    }
    /// A performer on it, in billing order, with their approved cut-out when they have one.
    public struct Performer: Decodable, Sendable, Identifiable {
        public let id: String
        public let name: String?
        public let posterCutoutUrl: String?
        /// Every approved headshot's cut-out, their picture (``posterCutoutUrl``) first, for the poster studio to cycle
        /// through. The API lists headshots only to whoever may change them, so other performers have just their picture.
        public let cutouts: [String]
        /// The troupe they're on the poster for, when an event's lineup bills the troupe rather than them.
        public let troupe: String?
        /// A troupe's performers, as the lineup lists them (``SharePack/standingAsMembers(_:)`` puts them on the poster).
        public let members: [Performer]

        public init(id: String, name: String?, posterCutoutUrl: String?, cutouts: [String]? = nil, troupe: String? = nil,
                    members: [Performer] = []) {
            self.id = id
            self.name = name
            self.posterCutoutUrl = posterCutoutUrl
            self.cutouts = Self.ordered(posterCutoutUrl, cutouts ?? [])
            self.troupe = troupe
            self.members = members
        }

        /// The name the poster bills them under: their troupe's, else their own.
        public var billedAs: String? { troupe ?? name }

        func billed(as troupe: String?) -> Performer {
            Performer(id: id, name: name, posterCutoutUrl: posterCutoutUrl, cutouts: cutouts, troupe: troupe)
        }

        private enum CodingKeys: String, CodingKey { case id, name, posterCutoutUrl, headshots, members }
        private struct Headshot: Decodable { let usable: Bool?; let cutoutUrl: String? }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let id = try container.decode(String.self, forKey: .id)
            let name = try container.decodeIfPresent(String.self, forKey: .name)
            let picture = try container.decodeIfPresent(String.self, forKey: .posterCutoutUrl)
            let headshots: [Headshot] = (try? container.decodeIfPresent([Headshot].self, forKey: .headshots)) ?? []
            let usable = headshots.filter { $0.usable ?? false }.compactMap(\.cutoutUrl)
            let members = (try? container.decodeIfPresent([Performer].self, forKey: .members)) ?? []
            self.init(id: id, name: name, posterCutoutUrl: picture, cutouts: usable, members: members)
        }

        static func ordered(_ picture: String?, _ others: [String]) -> [String] {
            var seen = Set<String>()
            return ([picture].compactMap { $0 } + others).filter { seen.insert($0).inserted }
        }
    }


    /// The signed link (30 days): it opens the event or performer in the app, or on the web without it.
    public let link: URL?
    public let title: String
    /// "Fri, Oct 30 · 9 PM", in the venue's zone.
    public let when: String
    public let place: String
    public let performers: [Performer]
    public let art: [Art]
    /// The event photo or performer banner: shared as it is when there's nothing to make a poster from.
    public let bannerUrl: String?
    /// What the poster is of, for asking for more art and saving one: VENUE, EVENT or PERSON (the API's
    /// PosterSubjectType), and its ID.
    public let subjectType: String
    public let subjectID: String
    /// The venue's own photos a poster can stand on instead of generated art (an event's venue, a performer's home
    /// venue): its screen backdrops without the mostly-text ones, at most 12, in the API's order, with their faces.
    public let venuePhotos: [ScreenBackdrop]
    /// Backgrounds still being made (GENERATING), newest first: the studio waits for them.
    public let pending: [Art]
    /// A performer's ways to tip by link (Cash App, Venmo, PayPal), at most three, for their Tip poster; empty for an
    /// event or where the tipping module is off.
    public let tips: [Tip]
    /// A performer's picture (avatar), for the Tip poster's round photo.
    public let photoUrl: String?
    /// A performer's home venue's name, printed at the foot of the Tip poster.
    public let homeVenueName: String?

    /// One way to tip, as the Tip poster prints it (audience_kit_api `components/Poster/tip.ts` posterTip).
    public struct Tip: Sendable, Equatable {
        /// "Cash App", "Venmo", "PayPal".
        public let provider: String
        /// The handle as fans type it: "$aurora", "@aurora".
        public let handle: String
        /// What the code opens: their tip link.
        public let url: String
        public init(provider: String, handle: String, url: String) {
            self.provider = provider
            self.handle = handle
            self.url = url
        }

        /// From the API's tipping option (`provider` like "cashapp"), or nil without a link.
        static func from(provider: String, handle: String?, url: String?) -> Tip? {
            guard let url = url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else { return nil }
            let lower = provider.lowercased()
            let name = lower.contains("cash") ? "Cash App" : lower.contains("venmo") ? "Venmo"
                : lower.contains("paypal") ? "PayPal" : provider.capitalized
            var bare = (handle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            while bare.hasPrefix("$") || bare.hasPrefix("@") { bare.removeFirst() }
            let shown = bare.isEmpty ? "" : name == "Cash App" ? "$\(bare)" : name == "Venmo" ? "@\(bare)"
                : name == "PayPal" ? "paypal.me/\(bare)" : bare
            return Tip(provider: name, handle: shown, url: url)
        }
    }

    /// The Tip poster's band across the top: the newest painted background, else the venue's first photo, else none.
    /// Never the performer's own banner, which has them composited in (audience_kit_api #1129).
    public var tipBannerUrl: String? { backgrounds.first?.url ?? venuePhotos.first?.url }

    public init(link: URL?, title: String, when: String, place: String, performers: [Performer], art: [Art], bannerUrl: String?,
                subjectType: String = "EVENT", subjectID: String = "", venuePhotos: [ScreenBackdrop] = [], pending: [Art] = [],
                tips: [Tip] = [], photoUrl: String? = nil, homeVenueName: String? = nil) {
        self.link = link
        self.title = title
        self.when = when
        self.place = place
        self.performers = performers
        self.art = art
        self.bannerUrl = bannerUrl
        self.subjectType = subjectType
        self.subjectID = subjectID
        self.venuePhotos = Array(venuePhotos.filter { $0.hasText != true }.prefix(12))
        self.pending = pending
        self.tips = Array(tips.prefix(3))
        self.photoUrl = photoUrl
        self.homeVenueName = homeVenueName
    }

    /// The same poster with its art read again (``TalentManagementClient/posterArt(subjectType:id:)``).
    public func with(art fetched: [Art]) -> SharePack {
        let all = fetched.filter { !$0.banner }
        return SharePack(link: link, title: title, when: when, place: place, performers: performers,
                  art: all.filter(\.isReady), bannerUrl: bannerUrl, subjectType: subjectType, subjectID: subjectID,
                  venuePhotos: venuePhotos, pending: all.filter(\.isGenerating), tips: tips, photoUrl: photoUrl,
                  homeVenueName: homeVenueName)
    }

    /// The generated backgrounds, newest first.
    public var backgrounds: [Art] { art.filter { $0.posterBackground && $0.url != nil } }

    /// "with Anya · Darcy", or "" with nobody billed: a troupe's name once for all of its members.
    public var billing: String {
        var seen = Set<String>()
        let names = performers.compactMap(\.billedAs).filter { !$0.isEmpty && seen.insert($0).inserted }
        return names.isEmpty ? "" : "with " + names.joined(separator: " · ")
    }

    /// A lineup's people as the poster shows them, each once: a troupe stands as its members (billed as the troupe), so
    /// their faces are on it, unless none of them has a cut-out and the troupe has one of its own (a group shot).
    public static func standingAsMembers(_ lineup: [Performer]) -> [Performer] {
        var seen = Set<String>()
        return lineup.flatMap { person -> [Performer] in
            let asMembers = !person.members.isEmpty
                && (person.members.contains { !$0.cutouts.isEmpty } || person.cutouts.isEmpty)
            let shown = asMembers ? person.members.map { $0.billed(as: person.name) } : [person.billed(as: nil)]
            return shown.filter { seen.insert($0.id).inserted }
        }
    }

    /// The newest artist's poster: it takes over from the drawn one, as in the console.
    public var artistPoster: Art? { art.first { $0.commissioned && $0.url != nil } }

    /// The newest background for a poster of `orientation` (PORTRAIT, LANDSCAPE or SQUARE), else any background.
    public func background(for orientation: String) -> Art? {
        let backgrounds = art.filter { $0.posterBackground && $0.url != nil }
        return backgrounds.first { $0.orientation == orientation } ?? backgrounds.first
    }

    /// The caption to post with it: what, when, where, and the link (Facebook and the share sheet keep it; Instagram
    /// takes the link from a story's link sticker).
    public func caption(includeLink: Bool = true) -> String {
        var lines = [title]
        let detail = [when, place].filter { !$0.isEmpty }.joined(separator: " · ")
        if !detail.isEmpty { lines.append(detail) }
        if !billing.isEmpty { lines.append(billing) }
        if includeLink, let link { lines.append(link.absoluteString) }
        return lines.joined(separator: "\n")
    }
}

extension TalentManagementClient {
    static let shareArtFields = "posterArt { id kind status orientation url artistName error }"
    static let performerFields = "id name posterCutoutUrl headshots { usable cutoutUrl }"
    static let backdropFields = "screenBackdrops { url source hasText focalPoint { x y } faces { x y width height } }"

    /// The event, its art and lineup's cut-outs (a troupe's members' too), and a signed link to it.
    static let eventShareQuery = """
        query BackstageEventShare($id: ID!, $path: String!) {
          shareLink(path: $path, lifetime: MONTH) { url }
          events { event(id: $id) {
            id name startAt bannerUrl venue { name venue { id tickets { cover { timeZone } } \(backdropFields) } }
            people { lineup { nodes { \(performerFields) members { \(performerFields) } } } }
            \(shareArtFields)
          } }
        }
        """

    /// The performer (or troupe, with its members), their art and cut-out, and a signed link to their page.
    static let personShareQuery = """
        query BackstagePersonShare($id: ID!, $path: String!) {
          shareLink(path: $path, lifetime: MONTH) { url }
          people { person(id: $id) {
            \(performerFields) bannerUrl
            members { \(performerFields) }
            \(shareArtFields)
          } }
        }
        """

    public func eventShare(id: String) async throws -> SharePack? {
        struct Response: Decodable, Sendable {
            struct Link: Decodable, Sendable { let url: String }
            struct Event: Decodable, Sendable {
                struct People: Decodable, Sendable { let lineup: GraphQLNodes<SharePack.Performer> }
                struct Place: Decodable, Sendable {
                    struct Listing: Decodable, Sendable { let screenBackdrops: [ScreenBackdrop]? }
                    let venue: Listing?
                }
                let name: String?
                let startAt: String?
                let bannerUrl: String?
                let venue: EventPlace?
                let people: People?
                let posterArt: [SharePack.Art]
                let photos: [ScreenBackdrop]

                private enum CodingKeys: String, CodingKey { case name, startAt, bannerUrl, venue, people, posterArt }
                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    name = try container.decodeIfPresent(String.self, forKey: .name)
                    startAt = try container.decodeIfPresent(String.self, forKey: .startAt)
                    bannerUrl = try container.decodeIfPresent(String.self, forKey: .bannerUrl)
                    venue = try container.decodeIfPresent(EventPlace.self, forKey: .venue)
                    people = try container.decodeIfPresent(People.self, forKey: .people)
                    posterArt = try container.decode([SharePack.Art].self, forKey: .posterArt)
                    photos = (try? container.decodeIfPresent(Place.self, forKey: .venue))?.venue?.screenBackdrops ?? []
                }
            }
            struct Events: Decodable, Sendable { let event: Event? }
            let shareLink: Link?
            let events: Events
        }
        let response = try await session.graphQL(Self.eventShareQuery, variables: ["id": .string(id), "path": .string("/events/\(id)")],
                                                as: Response.self)
        guard let event = response.events.event else { return nil }
        let zone = event.venue?.coverTimeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return SharePack(link: response.shareLink.flatMap { URL(string: $0.url) }, title: event.name ?? "Tonight",
                         when: Self.posterDate(event.startAt, zone: zone), place: event.venue?.name ?? "",
                         performers: SharePack.standingAsMembers(event.people?.lineup.nodes ?? []), art: Self.ready(event.posterArt), bannerUrl: event.bannerUrl,
                         subjectType: "EVENT", subjectID: id, venuePhotos: event.photos,
                         pending: event.posterArt.filter { $0.isGenerating && !$0.banner })
    }

    /// The venue itself, its art and own photos, and a signed link to its page.
    static let venueShareQuery = """
        query VelvetVenueShare($id: ID!, $path: String!) {
          shareLink(path: $path, lifetime: MONTH) { url }
          venues { venue(id: $id) {
            id name bannerUrl locale { name } \(backdropFields)
            \(shareArtFields)
          } }
        }
        """

    /// A venue's own poster (no lineup): its name, its city, its photos and art, and a signed link to its page.
    public func venueShare(id: String) async throws -> SharePack? {
        struct Response: Decodable, Sendable {
            struct Link: Decodable, Sendable { let url: String }
            struct Venue: Decodable, Sendable {
                struct Locale: Decodable, Sendable { let name: String? }
                let name: String?
                let bannerUrl: String?
                let locale: Locale?
                let screenBackdrops: [ScreenBackdrop]?
                let posterArt: [SharePack.Art]
            }
            struct Venues: Decodable, Sendable { let venue: Venue? }
            let shareLink: Link?
            let venues: Venues
        }
        let response = try await session.graphQL(Self.venueShareQuery, variables: ["id": .string(id), "path": .string("/venues/\(id)")],
                                                as: Response.self)
        guard let venue = response.venues.venue else { return nil }
        return SharePack(link: response.shareLink.flatMap { URL(string: $0.url) }, title: venue.name ?? "", when: "",
                         place: venue.locale?.name ?? "", performers: [], art: Self.ready(venue.posterArt), bannerUrl: venue.bannerUrl,
                         subjectType: "VENUE", subjectID: id, venuePhotos: venue.screenBackdrops ?? [],
                         pending: venue.posterArt.filter { $0.isGenerating && !$0.banner })
    }

    public func personShare(id: String) async throws -> SharePack? {
        struct Response: Decodable, Sendable {
            struct Link: Decodable, Sendable { let url: String }
            struct Person: Decodable, Sendable {
                let id: String
                let name: String?
                let posterCutoutUrl: String?
                let cutouts: [String]
                let bannerUrl: String?
                let members: [SharePack.Performer]
                let posterArt: [SharePack.Art]

                private enum CodingKeys: String, CodingKey { case bannerUrl, members, posterArt }
                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    let me = try SharePack.Performer(from: decoder)
                    id = me.id
                    name = me.name
                    posterCutoutUrl = me.posterCutoutUrl
                    cutouts = me.cutouts
                    bannerUrl = try container.decodeIfPresent(String.self, forKey: .bannerUrl)
                    members = try container.decodeIfPresent([SharePack.Performer].self, forKey: .members) ?? []
                    posterArt = try container.decode([SharePack.Art].self, forKey: .posterArt)
                }
            }
            struct People: Decodable, Sendable { let person: Person? }
            let shareLink: Link?
            let people: People
        }
        let response = try await session.graphQL(Self.personShareQuery, variables: ["id": .string(id), "path": .string("/people/\(id)")],
                                                as: Response.self)
        guard let person = response.people.person else { return nil }
        // Their home venue's photos: its own query, since `venues` is an audience mixin a server may not have.
        let home = try? await homeVenue(personID: id)
        // Their tip links and picture: their own query too, since `tipping` is a module an audience may turn off.
        let tipping = try? await tipLinks(personID: id)
        // A troupe stands as its members; a performer as themselves.
        let performers = person.members.isEmpty
            ? [SharePack.Performer(id: person.id, name: person.name, posterCutoutUrl: person.posterCutoutUrl, cutouts: person.cutouts)]
            : person.members
        return SharePack(link: response.shareLink.flatMap { URL(string: $0.url) }, title: person.name ?? "", when: "", place: "",
                         performers: performers, art: Self.ready(person.posterArt), bannerUrl: person.bannerUrl,
                         subjectType: "PERSON", subjectID: id, venuePhotos: home?.photos ?? [], pending: person.posterArt.filter(\.isGenerating),
                         tips: tipping?.tips ?? [], photoUrl: tipping?.photo, homeVenueName: home?.name)
    }

    /// The READY poster art, without page banners (generateBanner), which posters never use.
    private static func ready(_ art: [SharePack.Art]) -> [SharePack.Art] { art.filter { $0.status == "READY" && !$0.banner } }

    // MARK: Poster studio

    /// The performer's home venue's name and screen backdrops (`Person.venues.home`), or nil without one.
    func homeVenue(personID: String) async throws -> (name: String?, photos: [ScreenBackdrop])? {
        struct Response: Decodable, Sendable {
            struct Home: Decodable, Sendable { let name: String?; let screenBackdrops: [ScreenBackdrop] }
            struct Venues: Decodable, Sendable { let home: Home? }
            struct Person: Decodable, Sendable { let venues: Venues? }
            struct People: Decodable, Sendable { let person: Person? }
            let people: People
        }
        let query = "query BackstageHomeVenuePhotos($id: ID!) { people { person(id: $id) { id venues { home { id name \(Self.backdropFields) } } } } }"
        guard let home = try await session.graphQL(query, variables: ["id": .string(personID)], as: Response.self)
            .people.person?.venues?.home else { return nil }
        return (home.name, home.screenBackdrops)
    }

    /// The performer's tip links (`tipping { options }`) and picture.
    func tipLinks(personID: String) async throws -> (tips: [SharePack.Tip], photo: String?) {
        struct Response: Decodable, Sendable {
            struct Option: Decodable, Sendable { let provider: String; let handle: String?; let url: String? }
            struct Tipping: Decodable, Sendable { let options: [Option] }
            struct Person: Decodable, Sendable { let avatarUrl: String?; let tipping: Tipping? }
            struct People: Decodable, Sendable { let person: Person? }
            let people: People
        }
        let query = "query BackstageTipLinks($id: ID!) { people { person(id: $id) { id avatarUrl tipping { options { provider handle url } } } } }"
        let person = try await session.graphQL(query, variables: ["id": .string(personID)], as: Response.self).people.person
        let tips = (person?.tipping?.options ?? []).compactMap { SharePack.Tip.from(provider: $0.provider, handle: $0.handle, url: $0.url) }
        return (tips, person?.avatarUrl)
    }

    static let generateBackgroundMutation = """
        mutation BackstageGeneratePosterBackground($type: PosterSubjectType!, $id: ID!, $orientation: PosterOrientation, $hint: String) {
          generatePosterBackground(input: { subjectType: $type, subjectId: $id, orientation: $orientation, hint: $hint }) {
            posterArt { id kind status orientation url artistName error }
          }
        }
        """

    static let addArtworkMutation = """
        mutation BackstageAddPosterArtwork($type: PosterSubjectType!, $id: ID!, $photo: String!, $artistName: String, $width: Int, $height: Int) {
          addPosterArtwork(input: { subjectType: $type, subjectId: $id, photo: $photo, artistName: $artistName, width: $width, height: $height }) {
            posterArt { id kind status orientation url artistName error }
          }
        }
        """

    /// Asks the image model for a new text-free background for the venue, event or performer (`subjectType` VENUE,
    /// EVENT or PERSON), in `orientation` (PORTRAIT, LANDSCAPE or SQUARE). It answers GENERATING at once: poll
    /// ``posterArt(subjectType:id:)`` until it's READY or FAILED (up to a minute). Only whoever may change the listing
    /// may ask; the API refuses with a message when the audience hasn't linked an image model.
    public func generatePosterBackground(subjectType: String, id: String, orientation: String = "PORTRAIT",
                                         hint: String? = nil) async throws -> SharePack.Art? {
        struct Response: Decodable, Sendable {
            struct Payload: Decodable, Sendable { let posterArt: SharePack.Art? }
            let generatePosterBackground: Payload?
        }
        var variables: [String: GraphQLValue] = ["type": .string(subjectType), "id": .string(id), "orientation": .string(orientation)]
        if let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty { variables["hint"] = .string(hint) }
        return try await session.graphQL(Self.generateBackgroundMutation, variables: variables, as: Response.self)
            .generatePosterBackground?.posterArt
    }

    /// Adds a finished poster (an artist's, their own flyer, or one the studio generated) as the venue's, event's or
    /// performer's commissioned poster: it takes over from the drawn one wherever it shows. `photo` is an https URL or a `data:` URI.
    public func addPosterArtwork(subjectType: String, id: String, photo: String, artistName: String? = nil,
                                 width: Int? = nil, height: Int? = nil) async throws -> SharePack.Art? {
        struct Response: Decodable, Sendable {
            struct Payload: Decodable, Sendable { let posterArt: SharePack.Art? }
            let addPosterArtwork: Payload?
        }
        var variables: [String: GraphQLValue] = ["type": .string(subjectType), "id": .string(id), "photo": .string(photo)]
        if let artistName = artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !artistName.isEmpty {
            variables["artistName"] = .string(artistName)
        }
        if let width { variables["width"] = .int(width) }
        if let height { variables["height"] = .int(height) }
        return try await session.graphQL(Self.addArtworkMutation, variables: variables, as: Response.self).addPosterArtwork?.posterArt
    }

    /// All of the venue's, event's or performer's poster art, newest first, generating and failed ones too: what the studio
    /// polls while a background is being made.
    public func posterArt(subjectType: String, id: String) async throws -> [SharePack.Art] {
        if subjectType == "PERSON" {
            struct Response: Decodable, Sendable {
                struct Person: Decodable, Sendable { let posterArt: [SharePack.Art] }
                struct People: Decodable, Sendable { let person: Person? }
                let people: People
            }
            let query = "query BackstagePersonPosterArt($id: ID!) { people { person(id: $id) { id \(Self.shareArtFields) } } }"
            return try await session.graphQL(query, variables: ["id": .string(id)], as: Response.self).people.person?.posterArt ?? []
        }
        if subjectType == "VENUE" {
            struct Response: Decodable, Sendable {
                struct Venue: Decodable, Sendable { let posterArt: [SharePack.Art] }
                struct Venues: Decodable, Sendable { let venue: Venue? }
                let venues: Venues
            }
            let query = "query VelvetVenuePosterArt($id: ID!) { venues { venue(id: $id) { id \(Self.shareArtFields) } } }"
            return try await session.graphQL(query, variables: ["id": .string(id)], as: Response.self).venues.venue?.posterArt ?? []
        }
        struct Response: Decodable, Sendable {
            struct Event: Decodable, Sendable { let posterArt: [SharePack.Art] }
            struct Events: Decodable, Sendable { let event: Event? }
            let events: Events
        }
        let query = "query BackstageEventPosterArt($id: ID!) { events { event(id: $id) { id \(Self.shareArtFields) } } }"
        return try await session.graphQL(query, variables: ["id": .string(id)], as: Response.self).events.event?.posterArt ?? []
    }

    /// "Fri, Oct 30 · 9 PM" (or "9:30 PM") in `zone`.
    static func posterDate(_ iso: String?, zone: TimeZone) -> String {
        guard let date = parseInstant(iso) else { return "" }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = zone
        day.dateFormat = "EEE, MMM d"
        let time = DateFormatter()
        time.locale = day.locale
        time.timeZone = zone
        time.dateFormat = venueCalendar(zone).component(.minute, from: date) == 0 ? "h a" : "h:mm a"
        return "\(day.string(from: date)) · \(time.string(from: date))"
    }
}
