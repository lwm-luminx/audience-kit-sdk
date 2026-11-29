import AudienceCore
import Foundation

// Soapbox: articles from the audience's publications (a newspaper such as QSaltLake, a candidate), and op-eds readers
// send them from the apps. The API's `soapbox` mixin and each venue's, event's, person's and locale's `articles`;
// audiences without the Soapbox module have neither, so every helper here returns nothing for them.

/// Who wrote an article: the publication, or a reader who sent it as an op-ed.
public enum ArticleKind: String, Codable, Sendable, CaseIterable {
    case article = "ARTICLE"
    case opEd = "OP_ED"
}

/// Where an article stands. Readers only see it on their own op-eds (``AudienceSession/myOpEds()``).
public enum ArticleStatus: String, Codable, Sendable, CaseIterable {
    /// An op-ed waiting for the publication.
    case submitted = "SUBMITTED"
    /// An op-ed the publication won't run; ``Article/reviewNote`` says why.
    case declined = "DECLINED"
    case draft = "DRAFT"
    case inReview = "IN_REVIEW"
    case published = "PUBLISHED"
    case unpublished = "UNPUBLISHED"
}

/// A publication as an article shows it: its name, photo and whether it takes op-eds.
public struct PublicationSummary: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let photoUrl: String?
    public let trusted: Bool
    public let acceptsOpEds: Bool
    /// Whether readers can tip it to read it without ads (``AdFreeTips``). Nil from an API without it.
    public let adFreeOffered: Bool?

    public init(id: String, name: String, photoUrl: String? = nil, trusted: Bool = false, acceptsOpEds: Bool = false,
                adFreeOffered: Bool? = nil)
    {
        self.id = id
        self.name = name
        self.photoUrl = photoUrl
        self.trusted = trusted
        self.acceptsOpEds = acceptsOpEds
        self.adFreeOffered = adFreeOffered
    }
}

/// A venue, event, person or locale an article is about, by name.
public struct ArticleSubject: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String?

    public init(id: String, name: String? = nil) {
        self.id = id
        self.name = name
    }
}

/// A publication: a ``Person`` listing that publishes (a newspaper, a candidate), with its masthead.
public struct Publication: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    /// Its masthead, else its person's name.
    public let name: String
    public let masthead: String?
    public let about: String?
    public let websiteUrl: String?
    public let photoUrl: String?
    /// Whether the audience trusts it to publish without approving each article.
    public let trusted: Bool
    /// Whether readers can send it op-eds (``AudienceSession/submitOpEd(publicationID:title:body:summary:byline:)``).
    public let acceptsOpEds: Bool
    /// What it asks of op-eds: length, topics, how it edits.
    public let opEdGuidelines: String?
    public let locale: ArticleSubject?
    public let person: ArticleSubject?
    /// Tip to read without ads (``AdFreeTips``): whether readers can now, the least tip that does it, in cents, and
    /// for how many days. Nil from an API without it.
    public let adFreeOffered: Bool?
    public let adFreeTipCents: Int?
    public let adFreeDays: Int?
    /// Whether the signed-in reader reads it without ads now, and until when. Nil from an API without it.
    public let viewerAdFree: Bool?
    public let viewerAdFreeUntil: Date?

    public init(id: String, name: String, masthead: String? = nil, about: String? = nil, websiteUrl: String? = nil,
                photoUrl: String? = nil, trusted: Bool = false, acceptsOpEds: Bool = false,
                opEdGuidelines: String? = nil, locale: ArticleSubject? = nil, person: ArticleSubject? = nil,
                adFreeOffered: Bool? = nil, adFreeTipCents: Int? = nil, adFreeDays: Int? = nil,
                viewerAdFree: Bool? = nil, viewerAdFreeUntil: Date? = nil)
    {
        self.id = id
        self.name = name
        self.masthead = masthead
        self.about = about
        self.websiteUrl = websiteUrl
        self.photoUrl = photoUrl
        self.trusted = trusted
        self.acceptsOpEds = acceptsOpEds
        self.opEdGuidelines = opEdGuidelines
        self.locale = locale
        self.person = person
        self.adFreeOffered = adFreeOffered
        self.adFreeTipCents = adFreeTipCents
        self.adFreeDays = adFreeDays
        self.viewerAdFree = viewerAdFree
        self.viewerAdFreeUntil = viewerAdFreeUntil
    }
}

/// An article or op-ed. Lists leave out ``body``; ``AudienceSession/article(id:)`` reads it.
public struct Article: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let slug: String
    public let title: String
    public let summary: String?
    /// What it says, in Markdown; nil in lists.
    public let body: String?
    /// Who it shows as written by: its byline, else the publication's name.
    public let byline: String
    public let kind: ArticleKind
    public let publishedAt: Date?
    /// Whether it changed after it was published.
    public let edited: Bool
    public let pinned: Bool
    /// A summary that links to ``canonicalUrl`` instead of a body.
    public let teaser: Bool
    public let canonicalUrl: String?
    /// What ties the publication to what it covers (its own gala, a sponsor): show it above the article.
    public let disclosure: String?
    public let heroPhotoUrl: String?
    public let heroAltText: String?
    public let publication: PublicationSummary
    public let venues: [ArticleSubject]?
    public let events: [ArticleSubject]?
    public let people: [ArticleSubject]?
    public let locales: [ArticleSubject]?
    /// The signed-in writer's own op-eds only: where it stands, and why it was declined.
    public let status: ArticleStatus?
    public let reviewNote: String?
    public let submittedAt: Date?
    /// Whether the signed-in reader tipped its publication to read it without ads: show no ads or sponsored spots
    /// with it. Nil from an API without it.
    public let viewerAdFree: Bool?

    public init(id: String, slug: String = "", title: String, summary: String? = nil, body: String? = nil,
                byline: String = "", kind: ArticleKind = .article, publishedAt: Date? = nil, edited: Bool = false,
                pinned: Bool = false, teaser: Bool = false, canonicalUrl: String? = nil, disclosure: String? = nil,
                heroPhotoUrl: String? = nil, heroAltText: String? = nil, publication: PublicationSummary,
                venues: [ArticleSubject]? = nil, events: [ArticleSubject]? = nil, people: [ArticleSubject]? = nil,
                locales: [ArticleSubject]? = nil, status: ArticleStatus? = nil, reviewNote: String? = nil,
                submittedAt: Date? = nil, viewerAdFree: Bool? = nil)
    {
        self.id = id
        self.slug = slug
        self.title = title
        self.summary = summary
        self.body = body
        self.byline = byline
        self.kind = kind
        self.publishedAt = publishedAt
        self.edited = edited
        self.pinned = pinned
        self.teaser = teaser
        self.canonicalUrl = canonicalUrl
        self.disclosure = disclosure
        self.heroPhotoUrl = heroPhotoUrl
        self.heroAltText = heroAltText
        self.publication = publication
        self.venues = venues
        self.events = events
        self.people = people
        self.locales = locales
        self.status = status
        self.reviewNote = reviewNote
        self.submittedAt = submittedAt
        self.viewerAdFree = viewerAdFree
    }

    /// Whether to leave ads and sponsored spots out around it: the reader tipped its publication.
    public var showsWithoutAds: Bool { viewerAdFree == true }

    /// Whether to show it as an op-ed ("Op-ed" label, the writer's byline).
    public var isOpEd: Bool { kind == .opEd }
}

/// One page of a longer list of articles ("Show more" on a locale's news), and where the next page starts.
public struct ArticlesPage: Sendable, Hashable {
    public let articles: [Article]
    /// Pass it as `after` for the next page; nil when there is none.
    public let endCursor: String?
    public let hasNextPage: Bool

    public init(articles: [Article], endCursor: String? = nil, hasNextPage: Bool = false) {
        self.articles = articles
        self.endCursor = endCursor
        self.hasNextPage = hasNextPage
    }

    /// Nothing, and nothing more: an audience without Soapbox.
    public static let empty = ArticlesPage(articles: [])
}

/// What ``AudienceSession/articles(about:first:)`` lists articles about.
public enum ArticleTopic: Sendable, Hashable {
    case venue(String)
    case event(String)
    case person(String)
    /// A locale's news: about it or anything in it, or by a publication covering it, from the last 30 days.
    case locale(String)
}

extension Queries {
    /// The types the Soapbox documents depend on: the root's `soapbox` and each listing's `articles`.
    static let soapboxTypes = ["Audience", "Venue", "Event", "Person", "Locale", "Article", "Publication"]

    static let publicationSummaryFields = "id name photoUrl trusted acceptsOpEds"
    static let articleFields = """
    id slug title summary byline kind publishedAt edited pinned teaser canonicalUrl disclosure heroPhotoUrl \
    heroAltText publication { \(publicationSummaryFields) }
    """
    static let articleSubjectFields = "venues { id name } events { id name } people { id name } locales { id name }"
    static let publicationFields = """
    id name masthead about websiteUrl photoUrl trusted acceptsOpEds opEdGuidelines locale { id name } \
    person { id name }
    """

    /// The article fields this audience's API has: tip to read without ads came later (``AdFreeTips``).
    static func articleFieldsFor(_ shape: SchemaShape) -> String {
        guard shape.has("Article", "viewerAdFree"), shape.has("Publication", "adFreeOffered") else {
            return articleFields
        }
        return articleFields.replacingOccurrences(of: publicationSummaryFields,
                                                  with: publicationSummaryFields + " adFreeOffered") + " viewerAdFree"
    }

    static func publicationFieldsFor(_ shape: SchemaShape) -> String {
        guard shape.has("Publication", "adFreeOffered") else { return publicationFields }
        return publicationFields + " adFreeOffered adFreeTipCents adFreeDays viewerAdFree viewerAdFreeUntil"
    }

    /// The document when the audience has no Soapbox: asks for nothing the helpers decode, under the operation's name.
    static func noSoapbox(_ name: String) -> String { "query \(name) { id }" }

    static func articles(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("Articles") }
        return """
        query Articles($localeId: ID, $publicationId: ID, $first: Int) {
          soapbox {
            articles(localeId: $localeId, publicationId: $publicationId, first: $first) {
              nodes { \(articleFieldsFor(shape)) }
            }
          }
        }
        """
    }

    /// A page of the audience's live articles (pinned first, then newest), for lists that load more as they scroll.
    static func articlesPage(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("ArticlesPage") }
        return """
        query ArticlesPage($localeId: ID, $publicationId: ID, $first: Int, $after: String) {
          soapbox {
            articles(localeId: $localeId, publicationId: $publicationId, first: $first, after: $after) {
              nodes { \(articleFieldsFor(shape)) }
              pageInfo { endCursor hasNextPage }
            }
          }
        }
        """
    }

    /// The audience's national news: the articles its admins featured nationally (Arbiter recommends them, a person
    /// decides). An API from before national news has no `Article.featuredNationally`, and nothing comes back.
    static func nationalArticles(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox"), shape.has("Article", "featuredNationally") else {
            return noSoapbox("NationalArticles")
        }
        return """
        query NationalArticles($localeId: ID, $first: Int) {
          soapbox {
            articles(national: true, localeId: $localeId, first: $first) {
              nodes { \(articleFieldsFor(shape)) featuredNationally }
            }
          }
        }
        """
    }

    static func article(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("Article") }
        return """
        query Article($id: ID!) {
          soapbox { article(id: $id) { \(articleFieldsFor(shape)) body \(articleSubjectFields) } }
        }
        """
    }

    static func publications(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("Publications") }
        return "query Publications { soapbox { publications { \(publicationFieldsFor(shape)) } } }"
    }

    /// The API picks the publications covering the locale: its own and every locale above it (a statewide one is
    /// local to each city below it), only the community ones.
    static func localPublications(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("LocalPublications") }
        return "query LocalPublications($l: ID) { soapbox { publications(localeId: $l) { \(publicationFieldsFor(shape)) } } }"
    }

    static func publication(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("Publication") }
        return "query Publication($id: ID!) { soapbox { publication(id: $id) { \(publicationFieldsFor(shape)) } } }"
    }

    static func myOpEds(_ shape: SchemaShape) -> String {
        guard shape.has("Audience", "soapbox") else { return noSoapbox("MyOpEds") }
        return """
        query MyOpEds {
          soapbox { myOpEds { \(articleFields) status reviewNote submittedAt } }
        }
        """
    }

    static func articles(about topic: ArticleTopic) -> (type: String, document: (SchemaShape) -> String) {
        let (type, path): (String, (String) -> String) = switch topic {
        case .venue: ("Venue", { "venues { venue(id: $id) { \($0) } }" })
        case .event: ("Event", { "events { event(id: $id) { \($0) } }" })
        case .person: ("Person", { "people { person(id: $id) { \($0) } }" })
        case .locale: ("Locale", { "locale(id: $id) { \($0) }" })
        }
        return (type, { shape in
            guard shape.has(type, "articles") else { return noSoapbox("ArticlesAbout") }
            return """
            query ArticlesAbout($id: ID!, $first: Int) {
              \(path("articles { list(first: $first) { nodes { \(articleFieldsFor(shape)) } } }"))
            }
            """
        })
    }

    static let submitOpEd = """
    mutation SubmitOpEd($publicationId: ID!, $title: String!, $body: String!, $summary: String, $byline: String) {
      submitOpEd(input: { publicationId: $publicationId, title: $title, body: $body, summary: $summary,
                          byline: $byline }) {
        article { \(articleFields) status reviewNote submittedAt }
      }
    }
    """
}

/// `soapbox { … }` on the root, the audience; nil when the audience has no Soapbox.
struct SoapboxResponse: Decodable, Sendable {
    struct Mixin: Decodable, Sendable {
        var articles: Nodes<Article>?
        var article: Article?
        var publications: [Publication]?
        var publication: Publication?
        var myOpEds: [Article]?
    }

    var soapbox: Mixin?
}

/// `soapbox { articles { nodes pageInfo } }`: one page of `articlesPage(localeID:publicationID:first:after:)`.
struct ArticlesPageResponse: Decodable, Sendable {
    struct PageInfo: Decodable, Sendable {
        var endCursor: String?
        var hasNextPage: Bool
    }

    struct Connection: Decodable, Sendable {
        var nodes: [Article?]
        var pageInfo: PageInfo?
    }

    struct Mixin: Decodable, Sendable { var articles: Connection? }

    var soapbox: Mixin?

    var page: ArticlesPage {
        guard let connection = soapbox?.articles else { return .empty }
        let hasNextPage = connection.pageInfo?.hasNextPage ?? false
        return ArticlesPage(articles: connection.nodes.compactMap { $0 },
                            endCursor: hasNextPage ? connection.pageInfo?.endCursor : nil,
                            hasNextPage: hasNextPage && connection.pageInfo?.endCursor != nil)
    }
}

/// A listing's `articles { list { nodes } }`, under whichever root field reads the listing.
struct ArticlesAboutResponse: Decodable, Sendable {
    struct Listing: Decodable, Sendable {
        struct Mixin: Decodable, Sendable { var list: Nodes<Article>? }
        var articles: Mixin?
    }

    struct Venues: Decodable, Sendable { var venue: Listing? }
    struct Events: Decodable, Sendable { var event: Listing? }
    struct People: Decodable, Sendable { var person: Listing? }

    var venues: Venues?
    var events: Events?
    var people: People?
    var locale: Listing?

    var articles: [Article] {
        (venues?.venue ?? events?.event ?? people?.person ?? locale)?.articles?.list?.nodes ?? []
    }
}

struct SubmitOpEdResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable { var article: Article? }
    var submitOpEd: Payload?
}

/// The API's answer to ``AudienceSession/submitOpEd(publicationID:title:body:summary:byline:)`` had no article.
public struct OpEdNotSubmitted: Error, Sendable {}

extension AudienceSession {
    /// The audience's live articles, pinned first, then newest: a locale's news, or one publication's, when given.
    /// Empty when the audience doesn't have Soapbox.
    public func articles(localeID: String? = nil, publicationID: String? = nil, first: Int? = nil) async throws
        -> [Article]
    {
        var variables: [String: GraphQLValue] = [:]
        if let localeID { variables["localeId"] = .string(localeID) }
        if let publicationID { variables["publicationId"] = .string(publicationID) }
        if let first { variables["first"] = .int(first) }
        return try await graphQL(types: Queries.soapboxTypes, variables: variables, operationName: "Articles",
                                 as: SoapboxResponse.self, document: Queries.articles).soapbox?.articles?.nodes ?? []
    }

    /// A page of the audience's live articles, pinned first, then newest: a locale's news ("Show more" under "News in
    /// Salt Lake"), or one publication's, when given. Pass the last page's ``ArticlesPage/endCursor`` as `after` for
    /// the next. Empty when the audience doesn't have Soapbox.
    public func articlesPage(localeID: String? = nil, publicationID: String? = nil, first: Int = 20,
                             after: String? = nil) async throws -> ArticlesPage
    {
        var variables: [String: GraphQLValue] = ["first": .int(first)]
        if let localeID { variables["localeId"] = .string(localeID) }
        if let publicationID { variables["publicationId"] = .string(publicationID) }
        if let after { variables["after"] = .string(after) }
        return try await graphQL(types: Queries.soapboxTypes, variables: variables, operationName: "ArticlesPage",
                                 as: ArticlesPageResponse.self, document: Queries.articlesPage).page
    }

    /// The audience's national news: articles from any locale its admins featured nationally in the last 14 days,
    /// most recently featured first (a locale's share of it, when given). Arbiter recommends which, and a person
    /// decides. Empty when the audience doesn't have Soapbox, or its API has no national news yet.
    public func nationalArticles(localeID: String? = nil, first: Int? = nil) async throws -> [Article] {
        var variables: [String: GraphQLValue] = [:]
        if let localeID { variables["localeId"] = .string(localeID) }
        if let first { variables["first"] = .int(first) }
        return try await graphQL(types: Queries.soapboxTypes, variables: variables, operationName: "NationalArticles",
                                 as: SoapboxResponse.self, document: Queries.nationalArticles).soapbox?.articles?
            .nodes ?? []
    }

    /// One article with its body and what it's about: a live one, or one the signed-in person may see before it is
    /// (their own op-ed). Nil when there's no such article, or the audience doesn't have Soapbox.
    public func article(id: String) async throws -> Article? {
        try await graphQL(types: Queries.soapboxTypes, variables: ["id": .string(id)], operationName: "Article",
                          as: SoapboxResponse.self, document: Queries.article).soapbox?.article
    }

    /// Live articles about a venue, event or person, newest first, or a locale's news ("In the news").
    public func articles(about topic: ArticleTopic, first: Int? = nil) async throws -> [Article] {
        let id: String = switch topic {
        case let .venue(id), let .event(id), let .person(id), let .locale(id): id
        }
        var variables: [String: GraphQLValue] = ["id": .string(id)]
        if let first { variables["first"] = .int(first) }
        let query = Queries.articles(about: topic)
        return try await graphQL(types: Queries.soapboxTypes, variables: variables, operationName: "ArticlesAbout",
                                 as: ArticlesAboutResponse.self, document: query.document).articles
    }

    /// The audience's publications (its admins can ask for other trusts on the staff endpoint).
    public func publications() async throws -> [Publication] {
        try await graphQL(types: Queries.soapboxTypes, operationName: "Publications", as: SoapboxResponse.self,
                          document: Queries.publications).soapbox?.publications ?? []
    }

    /// The publications covering a locale, by name: the "local publishers" at the top of a locale's news. That's the
    /// locale's own (QSaltLake for Salt Lake) and those of every locale it's in (The Utah Review, statewide, for Salt
    /// Lake too). Empty when it has none, or the audience doesn't have Soapbox.
    public func localPublications(localeID: String) async throws -> [Publication] {
        try await graphQL(types: Queries.soapboxTypes, variables: ["l": .string(localeID)],
                          operationName: "LocalPublications", as: SoapboxResponse.self,
                          document: Queries.localPublications).soapbox?.publications ?? []
    }

    /// One publication, for its page and its "Write an op-ed" button.
    public func publication(id: String) async throws -> Publication? {
        try await graphQL(types: Queries.soapboxTypes, variables: ["id": .string(id)], operationName: "Publication",
                          as: SoapboxResponse.self, document: Queries.publication).soapbox?.publication
    }

    /// The op-eds the signed-in person sent, newest first, with ``Article/status`` and ``Article/reviewNote``.
    public func myOpEds() async throws -> [Article] {
        try await graphQL(types: Queries.soapboxTypes, operationName: "MyOpEds", as: SoapboxResponse.self,
                          document: Queries.myOpEds).soapbox?.myOpEds ?? []
    }

    /// Sends a publication an op-ed under the signed-in person's name (`byline` overrides it). The publication runs
    /// it (edited, bylined to the writer) or declines it with a note; ``myOpEds()`` shows which. A writer can have three
    /// waiting at once, and only a publication with ``Publication/acceptsOpEds`` takes them.
    @discardableResult
    public func submitOpEd(publicationID: String, title: String, body: String, summary: String? = nil,
                           byline: String? = nil) async throws -> Article
    {
        let variables: [String: GraphQLValue] = [
            "publicationId": .string(publicationID), "title": .string(title), "body": .string(body),
            "summary": summary.map { .string($0) } ?? .null, "byline": byline.map { .string($0) } ?? .null,
        ]
        let response = try await graphQL(Queries.submitOpEd, variables: variables, operationName: "SubmitOpEd",
                                         as: SubmitOpEdResponse.self)
        guard let article = response.submitOpEd?.article else { throw OpEdNotSubmitted() }
        return article
    }
}

/// The words around Soapbox, shared with Android so both apps say the same thing.
public enum SoapboxCopy {
    public static let news = "News"
    public static let inTheNews = "In the news"
    public static let opEd = "Op-ed"
    public static let writeOpEd = "Write an op-ed"
    public static let opEdSent = "Sent. The publication will let you know if it runs it."
    public static let edited = "Updated"
    public static let readMore = "Read on the publication's site"
    public static func status(_ status: ArticleStatus) -> String {
        switch status {
        case .submitted: "Waiting for the publication"
        case .declined: "Not running"
        case .draft, .inReview: "Being edited"
        case .published: "Published"
        case .unpublished: "Taken down"
        }
    }
}
