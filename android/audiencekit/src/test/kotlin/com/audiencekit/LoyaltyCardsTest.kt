package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.IOException
import java.math.BigInteger
import java.time.Instant
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFails
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val vectorKey = BlindRSA.PublicKey.fromBase64(LoyaltyVectors.PUBLIC_KEY)

/** The server's half, for tests: signs a blinded value with the vectors' private key. */
private fun serverSign(blinded: String): String = Base64.getEncoder().encodeToString(
    BlindRSA.bytes(
        BigInteger(1, Base64.getDecoder().decode(blinded))
            .modPow(BigInteger(LoyaltyVectors.PRIVATE_EXPONENT_HEX, 16), vectorKey.modulus),
        256,
    )!!,
)

private const val PROGRAM_ID = "3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d"
private const val PERIOD_ONE = "11111111-1111-4111-8111-111111111111"
private const val PERIOD_TWO = "22222222-2222-4222-8222-222222222222"
private const val SHOW_ONE = "33333333-3333-4333-8333-333333333333"
private const val SHOW_TWO = "44444444-4444-4444-8444-444444444444"
private const val STAMP_KEY = "55555555-5555-4555-8555-555555555555"
private const val ACTIVITY_KEY = "66666666-6666-4666-8666-666666666666"
private const val TIP_KEY = "77777777-7777-4777-8777-777777777777"

private fun key(id: String, kind: LoyaltyTokenKind, issuing: Boolean = true, cents: Int? = null) =
    LoyaltyKey(id, kind, LoyaltyVectors.PUBLIC_KEY, issuing, cents)

/** A discount card program in its first or second period: each period has its own card and pass keys. */
private fun cardProgram(period: Int) = LoyaltyProgram(
    PROGRAM_ID,
    "Stonewall Card",
    LoyaltyKind.DISCOUNT_CARD,
    reward = "10% off drinks",
    keys = listOf(key(PERIOD_ONE, LoyaltyTokenKind.CARD, period == 1), key(SHOW_ONE, LoyaltyTokenKind.SHOW, period == 1)) +
        if (period == 2) listOf(key(PERIOD_TWO, LoyaltyTokenKind.CARD), key(SHOW_TWO, LoyaltyTokenKind.SHOW)) else emptyList(),
    cardUses = 3,
    cardWeeks = 4,
)

private fun punchCard() = LoyaltyProgram(
    PROGRAM_ID,
    "Stonewall Regulars",
    stampsRequired = 2,
    reward = "A free well drink",
    keys = listOf(key(STAMP_KEY, LoyaltyTokenKind.STAMP), key(ACTIVITY_KEY, LoyaltyTokenKind.ACTIVITY)),
    activityDays = 2,
)

private fun tipsProgram() = LoyaltyProgram(
    PROGRAM_ID,
    "Stonewall Tips",
    LoyaltyKind.TIPS,
    keys = listOf(key(TIP_KEY, LoyaltyTokenKind.TIP_100, cents = 100)),
)

private fun RecordedRequest.text(name: String): String? = (jsonBody()[name] as? JsonPrimitive)?.content
private fun RecordedRequest.texts(name: String): List<String> =
    (jsonBody()[name] as? JsonArray).orEmpty().map { (it as JsonPrimitive).content }

/** A server that signs whatever is asked, with the keys of the period it is in. */
private class CardServer(var period: Int = 1, private val failFirst: String? = null) {
    private var failed = 0
    val stub = StubTransport { request ->
        fun signatures(name: String) = request.texts(name).joinToString(",") { "\"${serverSign(it)}\"" }
        when {
            failFirst != null && request.path.endsWith(failFirst) && ++failed == 1 ->
                StubTransport.failure(IOException("connection lost"))
            request.path.endsWith("/v1/loyalty/cards") -> {
                val (card, show) = if (period == 1) PERIOD_ONE to SHOW_ONE else PERIOD_TWO to SHOW_TWO
                StubTransport.json(
                    200,
                    """{"card_key_id":"$card","card_signature":"${serverSign(request.text("blinded_card")!!)}",""" +
                        """"key_id":"$show","blind_signatures":[${signatures("blinded")}]}""",
                )
            }
            request.path.endsWith("/v1/loyalty/tips") ->
                if (request.text("grant") == null) {
                    StubTransport.json(200, """{"given":${request.texts("tokens").size},"cents":200}""")
                } else {
                    StubTransport.json(200, """{"key_id":"$TIP_KEY","blind_signatures":[${signatures("blinded")}]}""")
                }
            request.path.endsWith("/v1/loyalty/stamps") -> StubTransport.json(
                200, """{"key_id":"$STAMP_KEY","blind_signature":"${serverSign(request.text("blinded")!!)}"}""",
            )
            else -> {
                // The one signed-in call: an activity token.
                val input = (request.jsonBody()["variables"] as JsonObject)["input"] as JsonObject
                val blinded = (input["blinded"] as JsonPrimitive).content
                StubTransport.json(
                    200,
                    """{"data":{"signLoyaltyActivity":{"keyId":"$ACTIVITY_KEY","blindSignature":"${serverSign(blinded)}"}}}""",
                )
            }
        }
    }

    fun wallet(store: LoyaltyTokenStore = InMemoryLoyaltyTokenStore()) =
        LoyaltyWallet(LoyaltyTokenService(StubTransport.BASE_URL, stub), store)
}

private fun verified(text: String, keyId: String): Boolean {
    val token = LoyaltyToken.parse(text) ?: return false
    val message = LoyaltyToken.message(keyId, token.nonce) ?: return false
    return token.keyId == keyId && BlindRSA.verify(token.signature, message, vectorKey)
}

class LoyaltyCardsTest {
    @Test
    fun aDiscountCardIsACardAndABatchOfPasses() = runTest {
        val server = CardServer()
        val wallet = server.wallet()
        val program = cardProgram(1)
        assertFalse(wallet.discountCard(program).isHeld)

        val card = wallet.claimDiscountCard("AKC1.$PROGRAM_ID.flyer", program)
        assertTrue(card.isHeld && !card.needsRenewal)
        assertEquals(3, card.passes.size)
        assertTrue(verified(card.passes[0], SHOW_ONE))

        val sent = server.stub.requests.first()
        assertEquals(setOf("grant", "blinded_card", "blinded"), sent.jsonBody().keys)
        assertNull(sent.header("Authorization"))

        wallet.removeDiscountPass(card.passes[0], program)
        assertEquals(2, wallet.discountCard(program).passes.size)
        val refused = assertFailsWith<LoyaltyException> { wallet.renewDiscountCard(program) }
        assertEquals(LoyaltyException.Problem.NO_CARD, refused.problem)
    }

    @Test
    fun aNewPeriodTradesTheCardForANewOne() = runTest {
        val server = CardServer()
        val store = InMemoryLoyaltyTokenStore()
        val wallet = server.wallet(store)
        wallet.claimDiscountCard("AKG1.$PROGRAM_ID.door", cardProgram(1))
        val old = assertNotNull(store.holdings(PROGRAM_ID).card)

        server.period = 2
        val program = cardProgram(2)
        assertTrue(wallet.discountCard(program).needsRenewal)
        val renewed = wallet.renewDiscountCard(program)
        assertFalse(renewed.needsRenewal)
        // Last period's three passes are still honored for now, and this period's three are new.
        assertEquals(6, renewed.passes.size)
        assertTrue(verified(renewed.passes[5], SHOW_TWO))
        assertTrue(verified(store.holdings(PROGRAM_ID).card!!, PERIOD_TWO))

        val sent = server.stub.requests.last()
        assertEquals(old, sent.text("card"))
        assertEquals(PROGRAM_ID, sent.text("program_id"))
        assertNull(sent.text("grant"))
    }

    @Test
    fun aRenewalThatLostItsConnectionIsSentAgainUnchanged() = runTest {
        val store = InMemoryLoyaltyTokenStore()
        CardServer().wallet(store).claimDiscountCard("AKG1.$PROGRAM_ID.door", cardProgram(1))

        val flaky = CardServer(period = 2, failFirst = "/v1/loyalty/cards")
        val wallet = flaky.wallet(store)
        assertFails { wallet.renewDiscountCard(cardProgram(2)) }
        assertNotNull(store.holdings(PROGRAM_ID).pendingCard)
        wallet.renewDiscountCard(cardProgram(2))
        assertNull(store.holdings(PROGRAM_ID).pendingCard)
        assertEquals(flaky.stub.requests[0].text("blinded_card"), flaky.stub.requests[1].text("blinded_card"))
    }

    @Test
    fun daysInTheAppTradeForAStampWithNoSession() = runTest {
        val server = CardServer()
        val wallet = server.wallet()
        val program = punchCard()
        val client = AudienceKitClient(
            AudienceKitConfiguration(baseUrl = StubTransport.BASE_URL, audienceId = "00000000-0000-4000-8000-000000000082"),
            InMemoryTokenStore("session-token"),
            server.stub,
        )
        val monday = Instant.ofEpochSecond(1_796_000_000)

        assertEquals(1, wallet.collectActivity(program, client, monday))
        // The same day again asks for nothing.
        assertEquals(1, wallet.collectActivity(program, client, monday.plusSeconds(60)))
        assertEquals(1, server.stub.requests.size)
        val early = assertFailsWith<LoyaltyException> { wallet.tradeActivity(program) }
        assertEquals(LoyaltyException.Problem.NOT_ENOUGH_DAYS, early.problem)
        assertEquals(2, wallet.collectActivity(program, client, monday.plusSeconds(86_400)))

        assertEquals(1, wallet.tradeActivity(program).stamps)
        assertEquals(0, wallet.activityDays(program))
        val trade = server.stub.requests.last()
        assertTrue(trade.path.endsWith("/v1/loyalty/stamps"))
        assertNull(trade.header("Authorization"))
        assertEquals(setOf("program_id", "activity", "blinded"), trade.jsonBody().keys)
    }

    @Test
    fun tipsAreBoughtWithACodeAndGivenToAPerformer() = runTest {
        val server = CardServer()
        val wallet = server.wallet()
        val program = tipsProgram()
        val plain = assertFailsWith<LoyaltyException> { wallet.collectTips("AKG1.$PROGRAM_ID.plain", program) }
        assertEquals(LoyaltyException.Problem.NOT_A_TIP_CODE, plain.problem)

        val tips = wallet.collectTips("AKG1.$PROGRAM_ID.s3cret.3x100", program)
        assertEquals(listOf(100, 100, 100), tips.map { it.cents })
        assertTrue(verified(tips[0].token, TIP_KEY))

        assertEquals(200, wallet.giveTips(tips.take(2), "person", "venue", program))
        assertEquals(1, wallet.tips(program).size)
        val gift = server.stub.requests.last()
        assertNull(gift.header("Authorization"))
        assertEquals(setOf("program_id", "venue_id", "person_id", "tokens"), gift.jsonBody().keys)
        assertEquals("person", gift.text("person_id"))
    }

    @Test
    fun codesSayWhatTheyAre() {
        assertEquals(false, LoyaltyStampCode.parse("AKG1.$PROGRAM_ID.s3cret")?.isClaimCode)
        assertEquals(true, LoyaltyStampCode.parse("AKC1.$PROGRAM_ID.flyer")?.isClaimCode)
        val tips = LoyaltyStampCode.parse("AKG1.$PROGRAM_ID.s3cret.5x500")
        assertEquals(5, tips?.tipCount)
        assertEquals(500, tips?.tipCents)
        assertNull(LoyaltyStampCode.parse("AKX1.$PROGRAM_ID.s3cret"))
        assertEquals(LoyaltyTokenKind.TIP_2000, LoyaltyTokenKind.tip(2000))
        assertNull(LoyaltyTokenKind.tip(250))
    }
}
