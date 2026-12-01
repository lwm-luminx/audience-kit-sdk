package com.audiencekit

import kotlinx.serialization.Serializable

// Reviews: written takes on a venue, event or person (no rating, on purpose). Some are a line quoted from a news
// article (City Weekly's guide to Salt Lake's LGBTQ bars, a line on each bar it names): show those as a quote from the
// article's publication and open the article to read the rest. APIs from before reviews have none, and helpers here
// return nothing for them.

/** A review of a venue, event or person. */
@Serializable
public data class Review(
    val id: String,
    /** What it says, in Markdown. */
    val body: String,
    val publishedAt: String? = null,
    /**
     * The news article it's quoted from, when it is a line from one: credit [Article.publication] and open the article
     * (a teaser opens [Article.canonicalUrl]).
     */
    val article: Article? = null,
) {
    /** Whether it's a line quoted from a news article. */
    val isQuote: Boolean get() = article != null

    /** Who to credit it to: the article's publication ("City Weekly") when it is a quote. */
    val sourceName: String? get() = article?.publication?.name
}

/**
 * A venue's, event's or person's published reviews, newest first: quotes from news articles among them
 * ([Review.isQuote]). Empty for a locale, and when the audience's API has no reviews yet.
 */
public suspend fun AudienceKitClient.reviews(topic: ArticleTopic): List<Review> {
    if (topic is ArticleTopic.Locale) return emptyList()
    return graphQL(
        ReviewQueries.TYPES,
        ReviewsResponse.serializer(),
        graphQLVariables("id" to topic.id),
        "Reviews",
    ) { shape -> ReviewQueries.reviews(topic, shape) }.reviews
}

internal object ReviewQueries {
    val TYPES: List<String> = listOf("Venue", "Event", "Person", "Review", "Article", "Publication")

    fun reviews(topic: ArticleTopic, shape: SchemaShape): String {
        val type = when (topic) {
            is ArticleTopic.Venue -> "Venue"
            is ArticleTopic.Event -> "Event"
            is ArticleTopic.Person -> "Person"
            is ArticleTopic.Locale -> "Locale"
        }
        if (!shape.has(type, "reviews")) return SoapboxQueries.noSoapbox("Reviews")
        val article = if (shape.has("Review", "article")) " article { ${SoapboxQueries.articleFields(shape)} }" else ""
        val reviews = "reviews { id body publishedAt$article }"
        val listing = when (topic) {
            is ArticleTopic.Venue -> "venues { venue(id: ${'$'}id) { $reviews } }"
            is ArticleTopic.Event -> "events { event(id: ${'$'}id) { $reviews } }"
            is ArticleTopic.Person -> "people { person(id: ${'$'}id) { $reviews } }"
            is ArticleTopic.Locale -> "locale(id: ${'$'}id) { $reviews }"
        }
        return "query Reviews(${'$'}id: ID!) { $listing }"
    }
}

@Serializable
internal data class ReviewsResponse(
    val venues: Venues? = null,
    val events: Events? = null,
    val people: People? = null,
    val locale: Listing? = null,
) {
    @Serializable
    data class Listing(val reviews: List<Review>? = null)

    @Serializable
    data class Venues(val venue: Listing? = null)

    @Serializable
    data class Events(val event: Listing? = null)

    @Serializable
    data class People(val person: Listing? = null)

    val reviews: List<Review>
        get() = (venues?.venue ?: events?.event ?: people?.person ?: locale)?.reviews.orEmpty()
}

/**
 * One card under a page's "Reviews": a member's review, or the lines an article says about the page together with
 * that article, so a quote and the piece it's from show as one card, not a review here and the article again under
 * "In the news".
 */
public data class ReviewCard(
    /** The review, or every line quoted from [article] about this page, in the order they came (newest first). */
    val reviews: List<Review>,
    /** The article the lines are quoted from; null for a member's review. */
    val article: Article? = null,
) {
    /** The article's id for a quote card, else the review's. */
    val id: String get() = article?.let { "article-${it.id}" } ?: reviews.firstOrNull()?.id.orEmpty()

    /** Whether it's quoted from an article. */
    val isQuote: Boolean get() = article != null
}

/**
 * What's been written about a venue, event or person: "Reviews" as cards, with each article's quotes on one card with
 * the article, and "In the news", the articles about it that nothing on a review card already shows.
 */
public data class Coverage(
    val reviews: List<ReviewCard> = emptyList(),
    val news: List<Article> = emptyList(),
) {
    val isEmpty: Boolean get() = reviews.isEmpty() && news.isEmpty()

    public companion object {
        /**
         * Puts each article's quotes on one card with the article, where the first of them falls among the reviews,
         * and leaves that article out of the news. Order is kept otherwise.
         */
        public fun merge(reviews: List<Review>, articles: List<Article>, newsLimit: Int? = null): Coverage {
            val cards = mutableListOf<ReviewCard>()
            val quoteIndex = mutableMapOf<String, Int>()
            for (review in reviews) {
                val article = review.article
                if (article == null) {
                    cards += ReviewCard(listOf(review))
                    continue
                }
                val index = quoteIndex[article.id]
                if (index != null) {
                    cards[index] = cards[index].copy(reviews = cards[index].reviews + review)
                } else {
                    quoteIndex[article.id] = cards.size
                    // The page's own copy of the article when it has one: it's the fuller, newer read.
                    cards += ReviewCard(listOf(review), articles.firstOrNull { it.id == article.id } ?: article)
                }
            }
            val news = articles.filter { it.id !in quoteIndex }
            return Coverage(cards, if (newsLimit != null) news.take(newsLimit) else news)
        }
    }
}

/**
 * A venue's, event's or person's "Reviews" and "In the news" together ([Coverage.merge]): an article it's quoted in is
 * one card with the quote, and isn't repeated in the news. [newsLimit] caps the news after quoted articles are taken
 * out. Either half is empty when it can't load, or the audience's API doesn't have it.
 */
public suspend fun AudienceKitClient.coverage(topic: ArticleTopic, newsLimit: Int = 3): Coverage {
    val reviews = runCatching { reviews(topic) }.getOrDefault(emptyList())
    val quoted = reviews.mapNotNull { it.article?.id }.toSet().size
    val articles = runCatching { articlesAbout(topic, newsLimit + quoted) }.getOrDefault(emptyList())
    return Coverage.merge(reviews, articles, newsLimit)
}
