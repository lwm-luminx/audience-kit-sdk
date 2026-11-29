package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun soapboxClient(stub: StubTransport): AudienceKitClient = AudienceKitClient(
    AudienceKitConfiguration(baseUrl = StubTransport.BASE_URL, audienceId = "b0f8b66a-e636-495d-9475-0f5317ea08e2"),
    InMemoryTokenStore("session-token"),
    stub,
)

private fun RecordedRequest.document(): String = (jsonBody()["query"] as JsonPrimitive).content
private fun RecordedRequest.operation(): String? = (jsonBody()["operationName"] as? JsonPrimitive)?.content
private fun RecordedRequest.variable(name: String) = jsonBody()["variables"]?.jsonObject?.get(name)

private const val PUBLICATION_JSON =
    """{"id":"pub-1","name":"QSaltLake","photoUrl":null,"trusted":true,"acceptsOpEds":true}"""
private const val ARTICLE_JSON = """
{"id":"a-1","slug":"pride-2027","title":"Pride 2027","summary":"What's on","byline":"QSaltLake","kind":"ARTICLE",
 "publishedAt":"2027-06-01T16:00:00Z","edited":false,"pinned":true,"teaser":false,"canonicalUrl":null,
 "disclosure":"QSaltLake sponsors the festival.","heroPhotoUrl":null,"heroAltText":null,"publication":$PUBLICATION_JSON}
"""

/** Introspection for an audience without the Soapbox module: no `soapbox`, no `articles` anywhere. */
private fun withoutSoapbox(request: RecordedRequest): StubTransport.Reply {
    val entries = Regex("""(t\d+): __type\(name: "(\w+)"\)""").findAll(request.document()).map { match ->
        val (alias, _) = match.destructured
        "\"$alias\":{\"fields\":[{\"name\":\"id\"},{\"name\":\"name\"}]}"
    }
    return StubTransport.json(200, """{"data":{${entries.joinToString(",")}}}""")
}

private val undefinedSoapbox = StubTransport.json(
    200,
    """{"errors":[{"message":"Field 'soapbox' doesn't exist on type 'Audience'","extensions":{"code":"undefinedField"}}]}""",
)

class SoapboxTest {
    @Test
    fun aLocalesNewsDecodes() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"soapbox":{"articles":{"nodes":[$ARTICLE_JSON]}}}}""")
        }

        val articles = soapboxClient(stub).articles(localeId = "l-1", first = 10)

        val article = articles.single()
        assertEquals("Pride 2027", article.title)
        assertEquals("QSaltLake", article.publication.name)
        assertTrue(article.pinned)
        assertFalse(article.isOpEd)
        assertEquals("QSaltLake sponsors the festival.", article.disclosure)
        assertNull(article.body)
        val request = stub.requests.single()
        assertEquals("Articles", request.operation())
        assertEquals("l-1", request.variable("localeId")!!.jsonPrimitive.content)
        assertEquals(JsonNull, request.variable("publicationId"))
    }

    @Test
    fun aPageOfALocalesNewsSaysWhereTheNextStarts() = runTest {
        val stub = StubTransport { request ->
            val pageInfo = if (request.variable("after") == JsonNull) {
                """{"endCursor":"c-1","hasNextPage":true}"""
            } else {
                """{"endCursor":"c-2","hasNextPage":false}"""
            }
            StubTransport.json(200, """{"data":{"soapbox":{"articles":{"nodes":[$ARTICLE_JSON,null],"pageInfo":$pageInfo}}}}""")
        }
        val client = soapboxClient(stub)

        val first = client.articlesPage(localeId = "l-1", first = 2)
        assertEquals(listOf("Pride 2027"), first.articles.map { it.title })
        assertTrue(first.hasNextPage)
        assertEquals("c-1", first.endCursor)
        val request = stub.requests.single()
        assertEquals("ArticlesPage", request.operation())
        assertTrue("pageInfo { endCursor hasNextPage }" in request.document())
        assertEquals("l-1", request.variable("localeId")!!.jsonPrimitive.content)
        assertEquals("2", request.variable("first")!!.jsonPrimitive.content)

        val last = client.articlesPage(localeId = "l-1", first = 2, after = first.endCursor)
        assertFalse(last.hasNextPage)
        assertNull(last.endCursor)
        assertEquals("c-1", stub.requests.last().variable("after")!!.jsonPrimitive.content)
    }

    @Test
    fun localPublicationsAskTheAPIForTheOnesCoveringTheLocale() = runTest {
        val stub = StubTransport {
            StubTransport.json(
                200,
                """{"data":{"soapbox":{"publications":[
                {"id":"pub-1","name":"QSaltLake","trusted":true,"acceptsOpEds":true,"locale":{"id":"l-1","name":"Salt Lake"}},
                {"id":"pub-2","name":"The Utah Review","trusted":true,"acceptsOpEds":false,"locale":{"id":"l-ut","name":"Utah"}}]}}}""",
            )
        }

        val local = soapboxClient(stub).localPublications("l-1")

        // A statewide publication is local to each city below it: the API answers with both.
        assertEquals(listOf("QSaltLake", "The Utah Review"), local.map { it.name })
        val body = stub.requests.single().jsonBody()
        assertEquals("LocalPublications", (body["operationName"] as JsonPrimitive).content)
        assertTrue((body["query"] as JsonPrimitive).content.contains("publications(localeId: \$l)"))
        assertEquals("l-1", body["variables"]?.jsonObject?.get("l")?.jsonPrimitive?.content)
    }

    @Test
    fun nationalNewsAsksForTheFeaturedArticles() = runTest {
        val stub = StubTransport {
            StubTransport.json(200, """{"data":{"soapbox":{"articles":{"nodes":[$ARTICLE_JSON]}}}}""")
        }

        val articles = soapboxClient(stub).nationalArticles(first = 5)

        assertEquals(listOf("Pride 2027"), articles.map { it.title })
        val request = stub.requests.single()
        assertEquals("NationalArticles", request.operation())
        assertTrue("articles(national: true" in request.document())
        assertEquals("5", request.variable("first")!!.jsonPrimitive.content)
    }

    @Test
    fun anAPIBeforeNationalNewsGetsNothing() = runTest {
        val stub = StubTransport { request ->
            when {
                request.operation() == "SchemaFields" -> withoutSoapbox(request)
                "national" in request.document() -> StubTransport.json(
                    200,
                    """{"errors":[{"message":"Field 'articles' doesn't accept argument 'national'","extensions":{"code":"argumentNotAccepted"}},{"message":"Field 'featuredNationally' doesn't exist on type 'Article'","extensions":{"code":"undefinedField"}}]}""",
                )
                else -> StubTransport.json(200, """{"data":{"id":"b0f8b66a-e636-495d-9475-0f5317ea08e2"}}""")
            }
        }

        assertTrue(soapboxClient(stub).nationalArticles().isEmpty())
        assertEquals("query NationalArticles { id }", stub.requests.last().document())
    }

    @Test
    fun anArticleReadsItsBodyAndSubjects() = runTest {
        val json = ARTICLE_JSON.trim().removeSuffix("}") +
            ""","body":"# Pride","venues":[{"id":"v-1","name":"Club Try-Angles"}],"events":[],"people":[],"locales":[]}"""
        val stub = StubTransport { StubTransport.json(200, """{"data":{"soapbox":{"article":$json}}}""") }

        val article = soapboxClient(stub).article("a-1")

        assertEquals("# Pride", article?.body)
        assertEquals(listOf(ArticleSubject("v-1", "Club Try-Angles")), article?.venues)
        assertTrue("body" in stub.requests.single().document())
    }

    @Test
    fun articlesAboutEachKindOfListingReadTheirMixin() = runTest {
        val list = """{"articles":{"list":{"nodes":[$ARTICLE_JSON]}}}"""
        val stub = StubTransport { request ->
            val document = request.document()
            val data = when {
                "venues {" in document -> """{"venues":{"venue":$list}}"""
                "events {" in document -> """{"events":{"event":$list}}"""
                "people {" in document -> """{"people":{"person":$list}}"""
                else -> """{"locale":$list}"""
            }
            StubTransport.json(200, """{"data":$data}""")
        }
        val client = soapboxClient(stub)

        for (topic in listOf(
            ArticleTopic.Venue("v-1"), ArticleTopic.Event("e-1"), ArticleTopic.Person("p-1"), ArticleTopic.Locale("l-1"),
        )) {
            assertEquals(listOf("a-1"), client.articlesAbout(topic, first = 3).map { it.id })
        }
        assertEquals(List(4) { "ArticlesAbout" }, stub.requests.map { it.operation() })
        assertEquals("p-1", stub.requests[2].variable("id")!!.jsonPrimitive.content)
    }

    @Test
    fun anAudienceWithoutSoapboxGetsNothing() = runTest {
        val stub = StubTransport { request ->
            when {
                request.operation() == "SchemaFields" -> withoutSoapbox(request)
                "soapbox" in request.document() || "articles" in request.document() -> undefinedSoapbox
                else -> StubTransport.json(200, """{"data":{"id":"b0f8b66a-e636-495d-9475-0f5317ea08e2"}}""")
            }
        }
        val client = soapboxClient(stub)

        assertEquals(emptyList(), client.articles())
        assertNull(client.article("a-1"))
        assertEquals(emptyList(), client.publications())
        assertEquals(ArticlesPage.EMPTY, client.articlesPage(localeId = "l-1"))
        assertNull(client.publication("pub-1"))
        assertEquals(emptyList(), client.myOpEds())
        assertEquals(emptyList(), client.articlesAbout(ArticleTopic.Venue("v-1")))
        assertEquals(
            listOf(
                "Articles", "SchemaFields", "Articles", "Article", "Publications", "ArticlesPage", "Publication", "MyOpEds",
                "ArticlesAbout",
            ),
            stub.requests.map { it.operation() },
        )
        assertEquals("query ArticlesAbout { id }", stub.requests.last().document())
    }

    @Test
    fun publicationsAndMyOpEdsDecode() = runTest {
        val stub = StubTransport { request ->
            when (request.operation()) {
                "Publications" -> StubTransport.json(
                    200,
                    """{"data":{"soapbox":{"publications":[{"id":"pub-1","name":"QSaltLake","masthead":"QSaltLake",
                    "trusted":true,"acceptsOpEds":true,"opEdGuidelines":"800 words.","locale":{"id":"l-1","name":"Salt Lake City"},
                    "person":{"id":"p-9","name":"QSaltLake"}}]}}}""",
                )
                "Publication" -> StubTransport.json(200, """{"data":{"soapbox":{"publication":null}}}""")
                else -> StubTransport.json(
                    200,
                    """{"data":{"soapbox":{"myOpEds":[{"id":"a-2","title":"Fund the center","kind":"OP_ED",
                    "status":"DECLINED","reviewNote":"Ran a similar piece","submittedAt":"2027-05-01T00:00:00Z",
                    "publication":$PUBLICATION_JSON}]}}}""",
                )
            }
        }
        val client = soapboxClient(stub)

        val publication = client.publications().single()
        assertEquals("800 words.", publication.opEdGuidelines)
        assertEquals("Salt Lake City", publication.locale?.name)
        assertNull(client.publication("pub-2"))
        val opEd = client.myOpEds().single()
        assertTrue(opEd.isOpEd)
        assertEquals(ArticleStatus.DECLINED, opEd.status)
        assertEquals("Not running", SoapboxCopy.status(opEd.status!!))
    }

    @Test
    fun submittingAnOpEdSendsItsFields() = runTest {
        val stub = StubTransport {
            StubTransport.json(
                200,
                """{"data":{"submitOpEd":{"article":{"id":"a-3","title":"Fund the center","kind":"OP_ED",
                "status":"SUBMITTED","publication":$PUBLICATION_JSON}}}}""",
            )
        }

        val article = soapboxClient(stub).submitOpEd("pub-1", "Fund the center", "It matters.")

        assertEquals(ArticleStatus.SUBMITTED, article.status)
        val request = stub.requests.single()
        assertEquals("SubmitOpEd", request.operation())
        assertEquals("It matters.", request.variable("body")!!.jsonPrimitive.content)
        assertEquals(JsonNull, request.variable("byline"))
    }

    @Test
    fun aRefusedOpEdThrows() = runTest {
        val stub = StubTransport { StubTransport.json(200, """{"data":{"submitOpEd":{"article":null}}}""") }

        assertFailsWith<OpEdNotSubmittedException> { soapboxClient(stub).submitOpEd("pub-1", "T", "B", byline = "Me") }
        assertEquals("Me", stub.requests.single().variable("byline")!!.jsonPrimitive.content)
    }

    @Test
    fun theCopyCoversEveryStatus() {
        for (status in ArticleStatus.entries) assertTrue(SoapboxCopy.status(status).isNotEmpty())
        assertEquals("Write an op-ed", SoapboxCopy.WRITE_OP_ED)
    }
    @Test
    fun aVenuesReviewsDecodeWithTheArticleTheyQuote() = runTest {
        val reviews = """{"reviews":[{"id":"r-1","body":"The oldest gay bar in Utah.","publishedAt":null,""" +
            """"article":$ARTICLE_JSON},{"id":"r-2","body":"Great patio.","article":null}]}"""
        val stub = StubTransport { request ->
            val data = if ("events {" in request.document()) """{"events":{"event":$reviews}}"""
            else """{"venues":{"venue":$reviews}}"""
            StubTransport.json(200, """{"data":$data}""")
        }
        val client = soapboxClient(stub)

        val found = client.reviews(ArticleTopic.Venue("v-1"))
        assertEquals(listOf("r-1", "r-2"), found.map { it.id })
        assertTrue(found[0].isQuote)
        assertEquals("QSaltLake", found[0].sourceName)
        assertNull(found[1].sourceName)
        assertEquals(2, client.reviews(ArticleTopic.Event("e-1")).size)
        assertEquals(emptyList(), client.reviews(ArticleTopic.Locale("l-1")))
        assertEquals(listOf("Reviews", "Reviews"), stub.requests.map { it.operation() })
        assertTrue("venues { venue(id: \$id) { reviews { id body publishedAt article {" in stub.requests[0].document())
        assertEquals("v-1", stub.requests[0].variable("id")!!.jsonPrimitive.content)
    }

    @Test
    fun anApiWithoutReviewsGetsNone() = runTest {
        val stub = StubTransport { request ->
            when {
                request.operation() == "SchemaFields" -> withoutSoapbox(request)
                "reviews" in request.document() -> StubTransport.json(
                    200,
                    """{"errors":[{"message":"Field 'reviews' doesn't exist on type 'Venue'",""" +
                        """"extensions":{"code":"undefinedField"}}]}""",
                )
                else -> StubTransport.json(200, """{"data":{"id":"b0f8b66a-e636-495d-9475-0f5317ea08e2"}}""")
            }
        }

        assertEquals(emptyList(), soapboxClient(stub).reviews(ArticleTopic.Venue("v-1")))
        assertEquals("query Reviews { id }", stub.requests.last().document())
    }

    private fun article(id: String, title: String = "A piece") =
        Article(id = id, title = title, publication = PublicationSummary(id = "pub-1", name = "City Weekly"))

    @Test
    fun aQuoteAndItsArticleAreOneCard() {
        val guide = article("a-guide", "Salt Lake's gay bars")
        val reviews = listOf(
            Review("r-1", "The oldest gay bar in Utah.", article = guide),
            Review("r-2", "Great patio."),
            Review("r-3", "Drag on Sundays.", article = guide),
        )
        val articles = listOf(article("a-pride"), article("a-guide", "Salt Lake's gay bars (updated)"), article("a-x"))

        val coverage = Coverage.merge(reviews, articles, newsLimit = 1)

        assertEquals(listOf("article-a-guide", "r-2"), coverage.reviews.map { it.id })
        assertTrue(coverage.reviews[0].isQuote)
        assertEquals(listOf("r-1", "r-3"), coverage.reviews[0].reviews.map { it.id })
        assertEquals("Salt Lake's gay bars (updated)", coverage.reviews[0].article?.title)
        assertFalse(coverage.reviews[1].isQuote)
        assertEquals(listOf("a-pride"), coverage.news.map { it.id })
    }

    @Test
    fun aQuoteFromAnArticleNotInTheNewsStillCarriesIt() {
        val coverage = Coverage.merge(listOf(Review("r-1", "Cozy.", article = article("a-old"))), emptyList())
        assertEquals("a-old", coverage.reviews.single().article?.id)
        assertTrue(coverage.news.isEmpty())
        assertFalse(coverage.isEmpty)
        assertTrue(Coverage.merge(emptyList(), emptyList()).isEmpty)
    }

    @Test
    fun aVenuesCoverageAsksForEnoughNewsToFillAfterQuotes() = runTest {
        val reviews = """{"venues":{"venue":{"reviews":[{"id":"r-1","body":"The oldest gay bar in Utah.",""" +
            """"publishedAt":null,"article":$ARTICLE_JSON}]}}}"""
        val news = """{"venues":{"venue":{"articles":{"list":{"nodes":[$ARTICLE_JSON]}}}}}"""
        val stub = StubTransport { request ->
            StubTransport.json(200, """{"data":${if (request.operation() == "Reviews") reviews else news}}""")
        }

        val coverage = soapboxClient(stub).coverage(ArticleTopic.Venue("v-1"))

        assertEquals(1, coverage.reviews.size)
        assertEquals(listOf("The oldest gay bar in Utah."), coverage.reviews.single().reviews.map { it.body })
        assertTrue(coverage.news.isEmpty())
        assertEquals(listOf("Reviews", "ArticlesAbout"), stub.requests.map { it.operation() })
        assertEquals(4, stub.requests.last().variable("first")!!.jsonPrimitive.content.toInt())
    }
}
