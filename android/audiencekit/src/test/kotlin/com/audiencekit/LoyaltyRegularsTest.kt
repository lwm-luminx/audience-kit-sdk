package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.IOException
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFails
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun data(base64: String): ByteArray = Base64.getDecoder().decode(base64)
private fun base64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
private fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it) }

private val vectorKey = BlindRSA.PublicKey.fromBase64(LoyaltyVectors.PUBLIC_KEY)

/** The server's half, for tests: signs a blinded value with the vectors' private key. */
private fun serverSign(blinded: String): String = base64(
    BlindRSA.bytes(
        BigInteger(1, data(blinded)).modPow(BigInteger(LoyaltyVectors.PRIVATE_EXPONENT_HEX, 16), vectorKey.modulus),
        256,
    )!!,
)

/** Whether [signature] is the ECDSA signature of [message] by the key whose 65-byte point is [point], as the server checks. */
private fun signedBy(point: ByteArray, message: ByteArray, signature: ByteArray): Boolean {
    val curve = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }
        .getParameterSpec(ECParameterSpec::class.java)
    val w = ECPoint(BigInteger(1, point.copyOfRange(1, 33)), BigInteger(1, point.copyOfRange(33, 65)))
    val key = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(w, curve))
    return Signature.getInstance("SHA256withECDSA").apply { initVerify(key); update(message) }.verify(signature)
}

private const val PROGRAM_ID = "3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d"
private const val WEEK_ONE = "11111111-1111-4111-8111-111111111111"
private const val WEEK_TWO = "22222222-2222-4222-8222-222222222222"
private const val REGULAR_KEY_ID = "7c1d2e3f-4a5b-4c6d-8e7f-90a1b2c3d4e5"

/** The program in its first or second week: each week's visits are signed by that week's key. */
private fun program(week: Int, proof: LoyaltyVisitProof = LoyaltyVisitProof.BEACON) = LoyaltyProgram(
    PROGRAM_ID,
    "Stonewall Regulars",
    stampsRequired = 2,
    reward = "A free well drink",
    keys = listOf(
        LoyaltyKey(WEEK_ONE, LoyaltyTokenKind.VISIT, LoyaltyVectors.PUBLIC_KEY, week == 1),
        LoyaltyKey(WEEK_TWO, LoyaltyTokenKind.VISIT, LoyaltyVectors.PUBLIC_KEY, week == 2),
        LoyaltyKey(REGULAR_KEY_ID, LoyaltyTokenKind.REGULAR, LoyaltyVectors.PUBLIC_KEY, true),
    ),
    regularWeeks = 2,
    regularPerk = "Regulars' price on wells",
    regularProof = proof,
)

private fun RecordedRequest.text(name: String): String? = (jsonBody()[name] as? JsonPrimitive)?.content
private fun RecordedRequest.texts(name: String): List<String> =
    (jsonBody()[name] as? JsonArray).orEmpty().map { (it as JsonPrimitive).content }

/** A server that signs whatever is asked, with whichever key is signing visits that week. */
private class Server(var week: String = WEEK_ONE, private val failFirstTrade: Boolean = false) {
    private var failed = 0
    val stub = StubTransport { request ->
        if (request.path.endsWith("/v1/loyalty/regulars")) {
            if (failFirstTrade && ++failed == 1) {
                StubTransport.failure(IOException("connection lost"))
            } else {
                val signatures = request.texts("blinded").joinToString(",") { "\"${serverSign(it)}\"" }
                StubTransport.json(200, """{"key_id":"$REGULAR_KEY_ID","blind_signatures":[$signatures]}""")
            }
        } else {
            StubTransport.json(200, """{"key_id":"$week","blind_signature":"${serverSign(request.text("blinded")!!)}"}""")
        }
    }

    fun wallet(keys: LoyaltyHolderKeys?, store: LoyaltyTokenStore = InMemoryLoyaltyTokenStore()) =
        LoyaltyWallet(LoyaltyTokenService(StubTransport.BASE_URL, stub), store, keys)
}

private val frame = "a fresh frame".toByteArray()

class LoyaltyRegularsTest {
    @Test
    fun holderBindingMatchesTheServersVectors() {
        val point = byteArrayOf(4) + ByteArray(32) { 0x11 } + ByteArray(32) { 0x22 }
        val nonce = LoyaltyHolder.nonce(point)
        assertEquals("3cb13c30db79965e5b38e2c29e39d4f1467a1d989b57eb5df5a7d07574890720", hex(nonce))
        assertEquals(
            "61756469656e63656b69742d6c6f79616c74792d74726164652d763100" +
                "33623866346331652d376132642d346636302d396331352d306432653661376238633964" + "00" +
                "e510450da73137f0d2229841b67d8f6fd36ba97335fdd8ce52836e5001291a897a89a9ac54f6570eaa6452a6f27144cc",
            hex(
                LoyaltyHolder.tradeMessage(
                    "3B8F4C1E-7a2d-4f60-9c15-0d2e6a7b8c9d", listOf("one".toByteArray(), "two".toByteArray()),
                ),
            ),
        )
        assertEquals(
            "61756469656e63656b69742d6c6f79616c74792d73686f772d763100" + hex(nonce) + "03917e2b",
            hex(LoyaltyHolder.showMessage(nonce, 59_866_667)),
        )
    }

    @Test
    fun visitsInTwoWeeksBecomePassesThatAreShownOnce() = runTest {
        val server = Server()
        val keys = InMemoryLoyaltyHolderKeys()
        val store = InMemoryLoyaltyTokenStore()
        val wallet = server.wallet(keys, store)

        var standing = wallet.collectVisit(program(1), "v1", frame)
        assertEquals(1, standing.weeks)
        assertFalse(standing.canBecomeRegular)
        // The same week again asks the server for nothing.
        wallet.collectVisit(program(1), "v1", frame)
        assertEquals(1, server.stub.requests.size)

        server.week = WEEK_TWO
        standing = wallet.collectVisit(program(2), "v1", frame)
        assertEquals(2, standing.weeks)
        assertTrue(standing.canBecomeRegular)

        // Each visit's nonce is tied to its own key, and verifies as the server's signature.
        for (visit in store.holdings(PROGRAM_ID).visits) {
            val token = assertNotNull(LoyaltyToken.parse(visit.token))
            assertContentEquals(LoyaltyHolder.nonce(data(visit.publicKey)), token.nonce)
            assertTrue(BlindRSA.verify(token.signature, LoyaltyToken.message(token.keyId, token.nonce)!!, vectorKey))
        }

        standing = wallet.becomeRegular(program(2))
        assertEquals(0, standing.weeks)
        assertEquals(8, standing.passes)
        assertEquals(8, keys.names.size)

        // The trade: each visit's key signs the program and the passes asked for.
        val trade = server.stub.requests.last()
        assertEquals(setOf("program_id", "visits", "blinded"), trade.jsonBody().keys)
        val message = LoyaltyHolder.tradeMessage(PROGRAM_ID, trade.texts("blinded").map(::data))
        val visits = (trade.jsonBody()["visits"] as JsonArray).map { it as JsonObject }
        assertEquals(2, visits.size)
        for (visit in visits) {
            assertEquals(setOf("token", "key", "signature"), visit.keys)
            fun field(name: String) = data((visit[name] as JsonPrimitive).content)
            assertTrue(signedBy(field("key"), message, field("signature")))
        }

        val shown = assertNotNull(wallet.passToShow(program(2), 1_796_000_015))
        assertTrue(shown.startsWith("AKP1."))
        val parts = shown.removePrefix("AKP1.").split(".")
        assertEquals(4, parts.size)
        assertEquals("59866667", parts[2])
        val pass = assertNotNull(LoyaltyToken.parse("AKT1." + parts[0]))
        assertEquals(REGULAR_KEY_ID, pass.keyId)
        // What staff's scan checks: the key is the pass's own, and it signed this half-minute.
        val point = Base64.getUrlDecoder().decode(parts[1])
        assertContentEquals(LoyaltyHolder.nonce(point), pass.nonce)
        assertTrue(
            signedBy(point, LoyaltyHolder.showMessage(pass.nonce, 59_866_667), Base64.getUrlDecoder().decode(parts[3])),
        )

        wallet.removePass(shown, program(2))
        assertEquals(7, wallet.regularStanding(program(2)).passes)
        assertEquals(7, keys.names.size)
    }

    @Test
    fun visitCallsCarryOnlyTheProofTheProgramAsksFor() = runTest {
        val server = Server()
        val tap = assertNotNull(
            LoyaltyTap.parse("https://audiencekit.com/t?p=EF963FF7828658A599F3041510671E88&c=94EED9EE65337086"),
        )
        assertEquals("ef963ff7828658a599f3041510671e88", tap.picc)
        assertNull(LoyaltyTap.parse("https://audiencekit.com/t?p=nope&c=94EED9EE65337086"))

        val tapOnly = program(1, LoyaltyVisitProof.TAP)
        val noProof = assertFailsWith<LoyaltyException> {
            server.wallet(InMemoryLoyaltyHolderKeys()).collectVisit(tapOnly, "v1", frame)
        }
        assertEquals(LoyaltyException.Problem.NO_PROOF, noProof.problem)
        val noKeys = assertFailsWith<LoyaltyException> { server.wallet(null).collectVisit(tapOnly, "v1", tap = tap) }
        assertEquals(LoyaltyException.Problem.NO_HOLDER_KEYS, noKeys.problem)
        assertTrue(server.stub.requests.isEmpty())

        server.wallet(InMemoryLoyaltyHolderKeys()).collectVisit(tapOnly, "v1", frame, tap)
        val request = server.stub.requests.first()
        assertEquals("/v1/loyalty/visits", request.path)
        assertNull(request.header("Authorization"))
        assertEquals(setOf("program_id", "venue_id", "tap", "blinded"), request.jsonBody().keys)
        assertEquals(
            JsonObject(mapOf("picc" to JsonPrimitive(tap.picc), "cmac" to JsonPrimitive(tap.cmac))),
            request.jsonBody()["tap"],
        )

        server.wallet(InMemoryLoyaltyHolderKeys())
            .collectVisit(program(1, LoyaltyVisitProof.BEACON_AND_TAP), "v1", frame, tap)
        val both = server.stub.requests.last()
        assertEquals(base64(frame), both.text("proof"))
        assertNotNull(both.jsonBody()["tap"])
    }

    @Test
    fun aTradeThatLostItsConnectionIsSentAgainUnchanged() = runTest {
        val server = Server(failFirstTrade = true)
        val store = InMemoryLoyaltyTokenStore()
        val wallet = server.wallet(InMemoryLoyaltyHolderKeys(), store)
        wallet.collectVisit(program(1), "v1", frame)
        server.week = WEEK_TWO
        wallet.collectVisit(program(2), "v1", frame)

        assertFails { wallet.becomeRegular(program(2)) }
        assertNotNull(store.holdings(PROGRAM_ID).pendingRegular)
        assertEquals(2, wallet.regularStanding(program(2)).weeks)

        assertEquals(8, wallet.becomeRegular(program(2)).passes)
        val trades = server.stub.requests.filter { it.path == "/v1/loyalty/regulars" }
        assertEquals(2, trades.size)
        assertEquals(trades[0].texts("blinded"), trades[1].texts("blinded"))
        assertNull(store.holdings(PROGRAM_ID).pendingRegular)
    }

    @Test
    fun tooFewWeeksIsNotARegularAndOldCardsStillRead() = runTest {
        val wallet = Server().wallet(InMemoryLoyaltyHolderKeys())
        wallet.collectVisit(program(1), "v1", frame)
        val tooFew = assertFailsWith<LoyaltyException> { wallet.becomeRegular(program(1)) }
        assertEquals(LoyaltyException.Problem.NOT_ENOUGH_VISITS, tooFew.problem)
        assertNull(wallet.passToShow(program(1)))

        // A card saved before visits existed.
        val old = Json.decodeFromString<LoyaltyHoldings>("""{"stamps":["a"],"rewards":[]}""")
        assertEquals(listOf("a"), old.stamps)
        assertTrue(old.visits.isEmpty())
    }
}
