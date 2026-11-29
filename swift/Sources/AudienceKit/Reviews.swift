import AudienceCore
import Foundation

// Reviews: written takes on a venue, event or person (no rating, on purpose). Some are a line quoted from a news
// article (City Weekly's guide to Salt Lake's LGBTQ bars, a line on each bar it names): show those as a quote from the
// article's publication and open the article to read the rest. APIs from before reviews have none, and helpers here
// return nothing for them.

/// A review of a venue, event or person.
public struct Review: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    /// What it says, in Markdown.
    public let body: String
    public let publishedAt: Date?
    /// The news article it's quoted from, when it is a line from one: credit ``Article/publication`` and open the
    /// article (a ``Article/teaser`` opens ``Article/canonicalUrl``).
    public let article: Article?

    public init(id: String, body: String, publishedAt: Date? = nil, article: Article? = nil) {
        self.id = id
        self.body = body
        self.publishedAt = publishedAt
        self.article = article
    }

    /// Whether it's a line quoted from a news article.
    public var isQuote: Bool { article != nil }

    /// Who to credit it to: the article's publication ("City Weekly") when it is a quote.
    public var sourceName: String? { article?.publication.name }
}

extension Queries {
    static let reviewTypes = ["Venue", "Event", "Person", "Review", "Article", "Publication"]

    static func reviews(of topic: ArticleTopic) -> (SchemaShape) -> String {
        let (type, path): (String, (String) -> String) = switch topic {
        case .venue: ("Venue", { "venues { venue(id: $id) { \($0) } }" })
        case .event: ("Event", { "events { event(id: $id) { \($0) } }" })
        case .person: ("Person", { "people { person(id: $id) { \($0) } }" })
        case .locale: ("Locale", { "locale(id: $id) { \($0) }" })
        }
        return { shape in
            guard shape.has(type, "reviews") else { return noSoapbox("Reviews") }
            let article = shape.has("Review", "article") ? " article { \(articleFieldsFor(shape)) }" : ""
            return "query Reviews($id: ID!) { \(path("reviews { id body publishedAt\(article) }")) }"
        }
    }
}

/// A listing's `reviews`, under whichever root field reads the listing.
struct ReviewsResponse: Decodable, Sendable {
    struct Listing: Decodable, Sendable { var reviews: [Review]? }
    struct Venues: Decodable, Sendable { var venue: Listing? }
    struct Events: Decodable, Sendable { var event: Listing? }
    struct People: Decodable, Sendable { var person: Listing? }

    var venues: Venues?
    var events: Events?
    var people: People?
    var locale: Listing?

    var reviews: [Review] { (venues?.venue ?? events?.event ?? people?.person ?? locale)?.reviews ?? [] }
}

extension AudienceSession {
    /// A venue's, event's or person's published reviews, newest first: quotes from news articles among them
    /// (``Review/isQuote``). Empty for a locale, and when the audience's API has no reviews yet.
    public func reviews(of topic: ArticleTopic) async throws -> [Review] {
        let id: String
        switch topic {
        case let .venue(value), let .event(value), let .person(value): id = value
        case .locale: return []
        }
        return try await graphQL(types: Queries.reviewTypes, variables: ["id": .string(id)], operationName: "Reviews",
                                 as: ReviewsResponse.self, document: Queries.reviews(of: topic)).reviews
    }
}

/// One card under a page's "Reviews": a member's review, or the lines an article says about the page together with
/// that article, so a quote and the piece it's from show as one card, not a review here and the article again under
/// "In the news".
public struct ReviewCard: Sendable, Hashable, Identifiable {
    /// The review, or every line quoted from ``article`` about this page, in the order they came (newest first).
    public let reviews: [Review]
    /// The article the lines are quoted from; nil for a member's review.
    public let article: Article?

    public init(reviews: [Review], article: Article? = nil) {
        self.reviews = reviews
        self.article = article
    }

    /// The article's id for a quote card, else the review's.
    public var id: String { article.map { "article-\($0.id)" } ?? reviews.first?.id ?? "" }

    /// Whether it's quoted from an article.
    public var isQuote: Bool { article != nil }
}

/// What's been written about a venue, event or person: "Reviews" as cards, with each article's quotes on one card with
/// the article, and "In the news", the articles about it that nothing on a review card already shows.
public struct Coverage: Sendable, Hashable {
    public let reviews: [ReviewCard]
    public let news: [Article]

    public init(reviews: [ReviewCard] = [], news: [Article] = []) {
        self.reviews = reviews
        self.news = news
    }

    public var isEmpty: Bool { reviews.isEmpty && news.isEmpty }

    /// Puts each article's quotes on one card with the article, where the first of them falls among the reviews, and
    /// leaves that article out of the news. Order is kept otherwise.
    public static func merge(reviews: [Review], articles: [Article], newsLimit: Int? = nil) -> Coverage {
        var cards: [ReviewCard] = []
        var quoteIndex: [String: Int] = [:]
        for review in reviews {
            guard let article = review.article else {
                cards.append(ReviewCard(reviews: [review]))
                continue
            }
            if let index = quoteIndex[article.id] {
                cards[index] = ReviewCard(reviews: cards[index].reviews + [review], article: cards[index].article)
            } else {
                quoteIndex[article.id] = cards.count
                // The page's own copy of the article when it has one: it's the fuller, newer read.
                cards.append(ReviewCard(reviews: [review], article: articles.first { $0.id == article.id } ?? article))
            }
        }
        let news = articles.filter { quoteIndex[$0.id] == nil }
        return Coverage(reviews: cards, news: newsLimit.map { Array(news.prefix($0)) } ?? news)
    }
}

extension AudienceSession {
    /// A venue's, event's or person's "Reviews" and "In the news" together (``Coverage/merge(reviews:articles:newsLimit:)``):
    /// an article it's quoted in is one card with the quote, and isn't repeated in the news. `newsLimit` caps the news
    /// after quoted articles are taken out. Either half is empty when it can't load, or the audience's API doesn't have it.
    public func coverage(of topic: ArticleTopic, newsLimit: Int = 3) async -> Coverage {
        let reviews = (try? await reviews(of: topic)) ?? []
        let quoted = Set(reviews.compactMap(\.article?.id)).count
        let articles = (try? await articles(about: topic, first: newsLimit + quoted)) ?? []
        return Coverage.merge(reviews: reviews, articles: articles, newsLimit: newsLimit)
    }
}
