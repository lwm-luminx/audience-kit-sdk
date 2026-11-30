package com.audiencekit

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import java.io.IOException
import java.math.BigInteger
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun data(base64: String): ByteArray = Base64.getDecoder().decode(base64)
private fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it) }

private val vectorKey = BlindRSA.PublicKey.fromBase64(LoyaltyVectors.PUBLIC_KEY)

/** The server's half, for tests: signs a blinded value with the vectors' private key. */
private fun serverSign(blinded: ByteArray): ByteArray = BlindRSA.bytes(
    BigInteger(1, blinded).modPow(BigInteger(LoyaltyVectors.PRIVATE_EXPONENT_HEX, 16), vectorKey.modulus),
    256,
)!!

private const val PROGRAM_ID = "3b8f4c1e-7a2d-4f60-9c15-0d2e6a7b8c9d"
private const val REWARD_KEY_ID = "7c1d2e3f-4a5b-4c6d-8e7f-90a1b2c3d4e5"

private fun program(stamps: Int = 2) = LoyaltyProgram(
    PROGRAM_ID,
    "Stonewall Regulars",
    stampsRequired = stamps,
    reward = "A free well drink",
    keys = listOf(
        LoyaltyKey(LoyaltyVectors.KEY_ID, LoyaltyTokenKind.STAMP, LoyaltyVectors.PUBLIC_KEY, true),
        LoyaltyKey(REWARD_KEY_ID, LoyaltyTokenKind.REWARD, LoyaltyVectors.PUBLIC_KEY, true),
    ),
)

private fun RecordedRequest.text(name: String): String? = (jsonBody()[name] as? JsonPrimitive)?.content

/** A server that signs whatever is asked, as the API does for a good grant or a full card. */
private fun signingStub(failFirstReward: Boolean = false): StubTransport {
    var failed = 0
    return StubTransport { request ->
        val isReward = request.path.endsWith("/v1/loyalty/rewards")
        if (isReward && failFirstReward && ++failed == 1) {
            StubTransport.failure(IOException("connection lost"))
        } else {
            val keyId = if (isReward) REWARD_KEY_ID else LoyaltyVectors.KEY_ID
            val signature = Base64.getEncoder().encodeToString(serverSign(data(request.text("blinded")!!)))
            StubTransport.json(200, """{"key_id":"$keyId","blind_signature":"$signature"}""")
        }
    }
}

private fun wallet(stub: StubTransport, store: LoyaltyTokenStore = InMemoryLoyaltyTokenStore()) =
    LoyaltyWallet(LoyaltyTokenService(StubTransport.BASE_URL, stub), store)

private fun loyaltyClient(stub: StubTransport): AudienceKitClient = AudienceKitClient(
    AudienceKitConfiguration(baseUrl = StubTransport.BASE_URL, audienceId = "00000000-0000-4000-8000-000000000081"),
    InMemoryTokenStore("session-token"),
    stub,
)

class LoyaltyTest {
    @Test
    fun sha384AndItsHmacMatchTheServers() {
        assertEquals(LoyaltyVectors.SHA384_ABC, hex(BlindRSA.sha384("abc".toByteArray())))
        assertEquals(LoyaltyVectors.SHA384_LONG, hex(BlindRSA.sha384("a".repeat(300).toByteArray())))
        val message = "loyalty:program-1".toByteArray()
        assertEquals(LoyaltyVectors.HMAC, hex(PairwisePseudonym.hmac("k".repeat(32).toByteArray(), message)))
        assertEquals(LoyaltyVectors.HMAC_LONG_KEY, hex(PairwisePseudonym.hmac("k".repeat(200).toByteArray(), message)))
    }

    @Test
    fun blindsUnblindsAndVerifiesExactlyAsTheServerDoes() {
        val message = data(LoyaltyVectors.MESSAGE)
        val pending = assertNotNull(
            BlindRSA.blind(message, vectorKey, BigInteger(1, data(LoyaltyVectors.RANDOM)), data(LoyaltyVectors.SALT)),
        )
        assertContentEquals(data(LoyaltyVectors.BLINDED), pending.blinded)
        assertContentEquals(data(LoyaltyVectors.INVERSE), BlindRSA.bytes(pending.inverse, 256))

        val signature = BlindRSA.finalize(pending, data(LoyaltyVectors.BLIND_SIGNATURE))
        assertContentEquals(data(LoyaltyVectors.SIGNATURE), signature)
        assertTrue(BlindRSA.verify(signature, message, vectorKey))
        assertFalse(BlindRSA.verify(signature, message + byteArrayOf(0), vectorKey))
        val forged = signature.copyOf().also { it[10] = (it[10].toInt() xor 1).toByte() }
        assertFalse(BlindRSA.verify(forged, message, vectorKey))
        assertFailsWith<BlindRSA.BadSignatureException> { BlindRSA.finalize(pending, data(LoyaltyVectors.SIGNATURE)) }
    }

    @Test
    fun freshBlindingHidesTheMessageAndStillFinishes() {
        val message = "a token only this phone knows".toByteArray()
        val first = BlindRSA.blind(message, vectorKey)
        val second = BlindRSA.blind(message, vectorKey)
        assertFalse(first.blinded.contentEquals(second.blinded))
        assertEquals(256, first.blinded.size)

        val signature = BlindRSA.finalize(first, serverSign(first.blinded))
        assertTrue(BlindRSA.verify(signature, message, vectorKey))
    }

    @Test
    fun refusesKeysThatAreNotRsa2048() {
        assertFailsWith<BlindRSA.BadKeyException> { BlindRSA.PublicKey.fromBase64("bm90IGEga2V5") }
        assertFailsWith<BlindRSA.BadKeyException> { BlindRSA.PublicKey.fromBase64("not base64") }
        assertEquals(256, vectorKey.size)
    }

    @Test
    fun tokensReadAndWriteTheServersText() {
        val token = assertNotNull(LoyaltyToken.parse(LoyaltyVectors.TOKEN))
        assertEquals(LoyaltyVectors.KEY_ID, token.keyId)
        assertContentEquals(data(LoyaltyVectors.NONCE), token.nonce)
        assertContentEquals(data(LoyaltyVectors.SIGNATURE), token.signature)
        assertEquals(LoyaltyVectors.TOKEN, token.text)
        assertContentEquals(data(LoyaltyVectors.MESSAGE), LoyaltyToken.message(token.keyId, token.nonce))
        assertNull(LoyaltyToken.parse("AKT1.short"))
        assertNull(LoyaltyToken.parse("HMC1.something"))
        assertEquals(PROGRAM_ID, LoyaltyStampCode.parse("AKG1.$PROGRAM_ID.s3cret")?.programId)
        assertNull(LoyaltyStampCode.parse("AKG1.not-a-program.s3cret"))
    }

    @Test
    fun aWholeCardStampsThenARewardToShow() = runTest {
        val wallet = wallet(signingStub())
        val program = program()

        assertEquals(0, wallet.card(program).stamps)
        wallet.collectStamp("AKG1.$PROGRAM_ID.one", program)
        var card = wallet.collectStamp("AKG1.$PROGRAM_ID.two", program)
        assertEquals(2, card.stamps)
        assertTrue(card.canClaimReward)

        card = wallet.claimReward(program)
        assertEquals(0, card.stamps)
        val reward = assertNotNull(LoyaltyToken.parse(card.rewards.single()))
        assertEquals(REWARD_KEY_ID, reward.keyId)
        val message = assertNotNull(LoyaltyToken.message(REWARD_KEY_ID, reward.nonce))
        assertTrue(BlindRSA.verify(reward.signature, message, vectorKey))

        wallet.removeReward(card.rewards[0], program)
        assertTrue(wallet.card(program).rewards.isEmpty())
    }

    @Test
    fun tokenCallsCarryNothingAboutThePhoneOrTheSession() = runTest {
        val stub = signingStub()
        wallet(stub).collectStamp("AKG1.$PROGRAM_ID.one", program())

        val request = stub.requests.first()
        assertEquals("POST", request.method)
        assertEquals("/v1/loyalty/stamps", request.path)
        assertNull(request.header("Authorization"))
        assertNull(request.header("Cookie"))
        assertEquals("AudienceKit-Loyalty", request.header("User-Agent"))
        assertNull(request.header("X-AudienceKit-SDK"))
        assertEquals(setOf("grant", "blinded"), request.jsonBody().keys)
        assertEquals("AKG1.$PROGRAM_ID.one", request.text("grant"))
        assertEquals(256, data(request.text("blinded")!!).size)
    }

    @Test
    fun aClaimThatLostItsConnectionIsSentAgainUnchanged() = runTest {
        val stub = signingStub(failFirstReward = true)
        val store = InMemoryLoyaltyTokenStore()
        val wallet = wallet(stub, store)
        val program = program()
        wallet.collectStamp("AKG1.$PROGRAM_ID.one", program)
        wallet.collectStamp("AKG1.$PROGRAM_ID.two", program)

        assertFailsWith<AudienceKitException.Network> { wallet.claimReward(program) }
        assertNotNull(store.holdings(PROGRAM_ID).pendingReward)
        assertEquals(2, wallet.card(program).stamps)

        val card = wallet.claimReward(program)
        assertEquals(1, card.rewards.size)
        assertNull(store.holdings(PROGRAM_ID).pendingReward)
        val rewards = stub.requests.filter { it.path == "/v1/loyalty/rewards" }
        assertEquals(2, rewards.size)
        assertEquals(rewards[0].text("blinded"), rewards[1].text("blinded"))
        assertEquals(rewards[0].jsonBody()["tokens"] as JsonArray, rewards[1].jsonBody()["tokens"] as JsonArray)
    }

    @Test
    fun refusalsComeBackAsTheServersWords() = runTest {
        val stub = StubTransport { request ->
            if (request.path.endsWith("/rewards")) {
                StubTransport.json(422, """{"error":"spent","message":"That stamp was already used"}""")
            } else {
                StubTransport.json(422, """{"error":"used_grant","message":"That stamp was already collected"}""")
            }
        }
        val store = InMemoryLoyaltyTokenStore()
        val wallet = wallet(stub, store)
        val program = program(stamps = 1)

        val refusal = assertFailsWith<LoyaltyRefusedException> { wallet.collectStamp("AKG1.$PROGRAM_ID.one", program) }
        assertEquals("used_grant", refusal.reason)
        assertEquals("That stamp was already collected", refusal.message)
        val wrongProgram = assertFailsWith<LoyaltyException> { wallet.collectStamp("AKG1.$REWARD_KEY_ID.one", program) }
        assertEquals(LoyaltyException.Problem.NOT_A_STAMP_CODE, wrongProgram.problem)
        val short = assertFailsWith<LoyaltyException> { wallet.claimReward(program) }
        assertEquals(LoyaltyException.Problem.NOT_ENOUGH_STAMPS, short.problem)

        // A stamp the server says is used up is dropped, with the claim.
        store.save(LoyaltyHoldings(stamps = listOf(LoyaltyVectors.TOKEN)), PROGRAM_ID)
        assertFailsWith<LoyaltyRefusedException> { wallet.claimReward(program) }
        assertEquals(LoyaltyHoldings(), store.holdings(PROGRAM_ID))
    }

    @Test
    fun stampsFromAKeyNoLongerHonoredDoNotCount() = runTest {
        val store = InMemoryLoyaltyTokenStore()
        store.save(LoyaltyHoldings(stamps = listOf(LoyaltyVectors.TOKEN)), PROGRAM_ID)
        val wallet = wallet(signingStub(), store)

        assertEquals(1, wallet.card(program()).stamps)
        val rotated = LoyaltyProgram(PROGRAM_ID, "Regulars", stampsRequired = 2)
        assertEquals(0, wallet.card(rotated).stamps)
        val noKey = assertFailsWith<LoyaltyException> { wallet.collectStamp("AKG1.$PROGRAM_ID.one", rotated) }
        assertEquals(LoyaltyException.Problem.NO_KEY, noKey.problem)
    }

    @Test
    fun readsAVenuesProgramsAndToleratesAudiencesWithoutLoyalty() = runTest {
        val stub = StubTransport {
            StubTransport.json(
                200,
                """{"data":{"venues":{"venue":{"id":"v1","loyalty":{"programs":[{"id":"$PROGRAM_ID","name":"Stonewall Regulars","kind":"PUNCH_CARD","provider":"AUDIENCEKIT","stampsRequired":8,"reward":"A free well drink","terms":null,"barcodeFormat":null,"vendor":null,"url":null,"keys":[{"id":"${LoyaltyVectors.KEY_ID}","kind":"STAMP","publicKey":"${LoyaltyVectors.PUBLIC_KEY}","issuing":true},{"id":"$REWARD_KEY_ID","kind":"SOMETHING_NEW","publicKey":"x","issuing":true}],"venues":[{"id":"v1"},{"id":"v2"}]},{"id":"p2","name":"Chain card","kind":"DISCOUNT_CARD","provider":"HOLOGRAM","stampsRequired":null,"reward":null,"terms":null,"barcodeFormat":null,"vendor":null,"url":null,"keys":[],"venues":[]}]}}}}}""",
            )
        }

        val programs = loyaltyClient(stub).loyaltyPrograms("v1")

        assertEquals(2, programs.size)
        assertEquals(8, programs[0].stampsRequired)
        assertEquals(listOf("v1", "v2"), programs[0].venueIds)
        assertEquals(LoyaltyVectors.KEY_ID, programs[0].issuingKey(LoyaltyTokenKind.STAMP)?.id)
        assertNull(programs[0].issuingKey(LoyaltyTokenKind.REWARD))
        assertEquals(LoyaltyKind.DISCOUNT_CARD, programs[1].kind)
        assertNull(programs[1].provider)

        val without = StubTransport {
            StubTransport.json(
                200,
                """{"errors":[{"message":"Field 'loyalty' doesn't exist on type 'Venue'","extensions":{"code":"undefinedField"}}]}""",
            )
        }
        assertTrue(loyaltyClient(without).loyaltyPrograms("v1").isEmpty())
        val none = StubTransport { StubTransport.json(200, """{"data":{"venues":{"venue":{"id":"v1","loyalty":null}}}}""") }
        assertTrue(loyaltyClient(none).loyaltyPrograms("v1").isEmpty())
    }

    @Test
    fun oneSeamForTokensTheVenuesOwnCardAndVendors() = runTest {
        val secrets = InMemoryLoyaltySecretStore()
        val tokens = LoyaltyWallet(LoyaltyTokenService(StubTransport.BASE_URL, signingStub()), secrets.tokens)
        val providers = LoyaltyProviders(tokens, LoyaltyCardNumbers(secrets))
        val pseudonym = PairwisePseudonym(secrets)
        providers.register(
            object : LoyaltyProvider {
                override suspend fun state(program: LoyaltyProgram) =
                    LoyaltyCardState(enrolled = true, presentation = LoyaltyPresentation.Qr(pseudonym.id(program.id)))

                override suspend fun accept(input: String, program: LoyaltyProgram) = state(program)
            },
            "acme",
        )

        val punch = program()
        val tokenProvider = assertNotNull(providers.provider(punch))
        assertFalse(tokenProvider.state(punch).enrolled)
        val stamped = tokenProvider.accept("AKG1.$PROGRAM_ID.one", punch)
        assertEquals(1, stamped.held)
        assertEquals(2, stamped.needed)
        assertEquals(LoyaltyPresentation.None, stamped.presentation)

        val plastic = LoyaltyProgram(
            "card-1", "Discount card", LoyaltyKind.DISCOUNT_CARD, LoyaltyProviderKind.CARD, barcodeFormat = "code39",
        )
        val cardProvider = assertNotNull(providers.provider(plastic))
        assertEquals(LoyaltyPresentation.None, cardProvider.state(plastic).presentation)
        assertEquals(
            LoyaltyPresentation.Barcode("0042 1337", "code39"),
            cardProvider.accept(" 0042 1337 ", plastic).presentation,
        )
        assertTrue(cardProvider.state(plastic).enrolled)
        assertFalse(cardProvider.accept("", plastic).enrolled)

        val vendor = LoyaltyProgram("vendor-1", "Acme", provider = LoyaltyProviderKind.EXTERNAL, vendor = "acme")
        assertEquals(true, providers.provider(vendor)?.state(vendor)?.enrolled)
        assertNull(providers.provider(LoyaltyProgram("x", "Other", provider = LoyaltyProviderKind.EXTERNAL, vendor = "nobody")))
        assertNull(providers.provider(LoyaltyProgram("y", "Newer", provider = null)))
        // The wallet's tokens went into the same on-device store.
        assertEquals(1, secrets.tokens.holdings(PROGRAM_ID).stamps.size)
    }

    @Test
    fun pseudonymsAreStablePerProgramAndUnrelatedAcrossPrograms() {
        val secrets = InMemoryLoyaltySecretStore()
        val pseudonym = PairwisePseudonym(secrets)

        val first = pseudonym.id("Program-A")
        assertEquals(64, first.length)
        assertEquals(first, pseudonym.id("program-a"))
        assertNotEquals(first, pseudonym.id("program-b"))
        assertEquals(first, PairwisePseudonym(secrets).id("program-a"))

        pseudonym.reset()
        assertNotEquals(first, pseudonym.id("program-a"))
    }
}
