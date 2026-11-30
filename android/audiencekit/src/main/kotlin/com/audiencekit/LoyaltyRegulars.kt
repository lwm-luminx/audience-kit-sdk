package com.audiencekit

import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.math.BigInteger
import java.net.URI
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import java.util.UUID

// Regulars by beacon (the API's doc/LOYALTY.md, "Regulars by beacon" and "Countersigns"): a guest proves they are a
// regular and nobody keeps track of their visits. A phone in the venue trades the presence beacon's frame, a tap on
// the bar's tag, or both, for a blind-signed visit token under a key that changes every week. Visits from enough
// different weeks trade for one-time passes, and staff scan a pass like a reward.
//
// So that neither a visit nor a pass can be handed to another phone, each is tied to a key made here that can't be
// copied out (LoyaltyHolderKeys): the token's nonce is a hash of the public key, and spending the token takes a
// signature from the private one. One key per token, used once, so two tokens share nothing. The same as the Swift
// SDK's LoyaltyRegulars.swift.

/**
 * Makes and uses the keys that tie a visit or a pass to this phone: P-256 keys that can't leave it
 * (`KeystoreLoyaltyHolderKeys` from `audiencekit-android` on Android).
 */
public interface LoyaltyHolderKeys {
    /** Makes a new key, kept under [name]. Returns its public key as 65 bytes: 0x04, X, Y. */
    public fun makeKey(name: String): ByteArray

    /** The key's ECDSA signature over the SHA-256 of [message], DER encoded. */
    public fun sign(message: ByteArray, keyName: String): ByteArray

    /** Forgets a key once its token is spent or gone. */
    public fun removeKey(name: String)

    public companion object {
        /** A P-256 public key as 65 bytes: 0x04, X, Y. */
        public fun point(key: ECPublicKey): ByteArray =
            byteArrayOf(4) + BlindRSA.bytes(key.w.affineX, 32)!! + BlindRSA.bytes(key.w.affineY, 32)!!
    }
}

/** Keys kept in memory, which is no protection at all: for tests and previews. */
public class InMemoryLoyaltyHolderKeys : LoyaltyHolderKeys {
    private val keys = HashMap<String, KeyPair>()

    @Synchronized
    override fun makeKey(name: String): ByteArray {
        val pair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }
            .generateKeyPair()
        keys[name] = pair
        return LoyaltyHolderKeys.point(pair.public as ECPublicKey)
    }

    @Synchronized
    override fun sign(message: ByteArray, keyName: String): ByteArray {
        val pair = keys[keyName] ?: throw LoyaltyException(LoyaltyException.Problem.NO_HOLDER_KEYS)
        return Signature.getInstance("SHA256withECDSA").apply { initSign(pair.private); update(message) }.sign()
    }

    @Synchronized
    override fun removeKey(name: String) {
        keys.remove(name)
    }

    /** The names of the keys held. */
    @get:Synchronized
    public val names: List<String> get() = keys.keys.sorted()
}

/** A visit or a pass with the key it was made for. Binary values are Base64. */
@Serializable
public data class LoyaltyHeldToken(
    /** The token, as [LoyaltyToken.text]. */
    val token: String,
    /** The name its key is kept under in [LoyaltyHolderKeys]. */
    val keyName: String,
    /** The key's public half, 65 bytes. */
    val publicKey: String,
)

/**
 * A trade of visits for passes that hasn't been answered yet: kept so a dropped connection asks again with the same
 * request (the server answers the same request the same way, and nothing more). Binary values are Base64.
 */
@Serializable
public data class LoyaltyPendingRegular(
    val keyId: String,
    val visits: List<LoyaltyHeldToken>,
    val blanks: List<Blank>,
) {
    /** One pass being asked for: its key and the values that finish it when the answer comes. */
    @Serializable
    public data class Blank(
        val keyName: String,
        val publicKey: String,
        val nonce: String,
        val blinded: String,
        val inverse: String,
    )
}

/** A tap on a venue's tag: what the tag put in its link, which is different for every tap and works once. */
public class LoyaltyTap private constructor(
    /** The tag's ID and tap counter, sealed: 32 hex characters. */
    public val picc: String,
    /** The tag's signature over that tap: 16 hex characters. */
    public val cmac: String,
) {
    public companion object {
        private val HEX = Regex("[0-9a-fA-F]+")

        /** Null unless [picc] is 32 hex characters and [cmac] 16. */
        public fun of(picc: String, cmac: String): LoyaltyTap? =
            if (picc.length == 32 && cmac.length == 16 && HEX.matches(picc + cmac)) {
                LoyaltyTap(picc.lowercase(), cmac.lowercase())
            } else {
                null
            }

        /** Reads the link the phone got from the tag (`https://audiencekit.com/t?p=…&c=…`); null when it isn't one. */
        public fun parse(url: String): LoyaltyTap? {
            val query = runCatching { URI(url).rawQuery }.getOrNull() ?: return null
            val items = query.split("&").mapNotNull { item ->
                val parts = item.split("=", limit = 2)
                if (parts.size == 2) parts[0] to URLDecoder.decode(parts[1], "UTF-8") else null
            }.toMap()
            return of(items["p"].orEmpty(), items["c"].orEmpty())
        }
    }
}

/** How far along a guest is toward being a regular, as this phone holds it. */
public data class LoyaltyRegularStanding(
    val program: LoyaltyProgram,
    /** Different weeks with a visit that still counts. */
    val weeks: Int,
    /** Passes held and not yet shown. */
    val passes: Int,
) {
    /** Whether there are visits in enough different weeks to become a regular. */
    val canBecomeRegular: Boolean get() = program.regularWeeks?.let { weeks >= it } ?: false
}

internal object LoyaltyHolder {
    const val PASS_PREFIX: String = "AKP1."
    const val STEP_SECONDS: Long = 30

    /** Passes asked for in one trade: the most the server gives. */
    const val PASSES: Int = 8
    private val TRADE_CONTEXT = "audiencekit-loyalty-trade-v1".toByteArray() + byteArrayOf(0)
    private val SHOW_CONTEXT = "audiencekit-loyalty-show-v1".toByteArray() + byteArrayOf(0)

    /** A token's nonce for the key it is tied to: the first 32 bytes of the SHA-384 of the public key. */
    fun nonce(publicKey: ByteArray): ByteArray = BlindRSA.sha384(publicKey).copyOf(LoyaltyToken.NONCE_SIZE)

    /** What each visit signs when visits are traded: the program and the passes asked for. */
    fun tradeMessage(programId: String, blinded: List<ByteArray>): ByteArray {
        val joined = blinded.joinToString(".") { LoyaltyTokenService.encode(it) }
        return TRADE_CONTEXT + programId.lowercase().toByteArray() + byteArrayOf(0) + BlindRSA.sha384(joined.toByteArray())
    }

    /** What a pass signs when it is shown: itself and the half-minute. */
    fun showMessage(nonce: ByteArray, step: Long): ByteArray =
        SHOW_CONTEXT + nonce + ByteBuffer.allocate(4).putInt(step.toInt()).array()

    fun base64Url(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
}

internal suspend fun LoyaltyTokenService.visit(
    programId: String,
    venueId: String,
    beaconFrame: ByteArray?,
    tap: LoyaltyTap?,
    blinded: ByteArray,
): LoyaltyTokenService.Signed {
    val body = HashMap<String, JsonElement>()
    body["program_id"] = JsonPrimitive(programId)
    body["venue_id"] = JsonPrimitive(venueId)
    body["blinded"] = JsonPrimitive(LoyaltyTokenService.encode(blinded))
    beaconFrame?.let { body["proof"] = JsonPrimitive(LoyaltyTokenService.encode(it)) }
    tap?.let { body["tap"] = JsonObject(mapOf("picc" to JsonPrimitive(it.picc), "cmac" to JsonPrimitive(it.cmac))) }
    return post("v1/loyalty/visits", body)
}

internal suspend fun LoyaltyTokenService.regulars(
    programId: String,
    visits: List<Map<String, String>>,
    blinded: List<ByteArray>,
): LoyaltyTokenService.SignedMany = postForSignatures(
    "v1/loyalty/regulars",
    mapOf(
        "program_id" to JsonPrimitive(programId),
        "visits" to JsonArray(visits.map { visit -> JsonObject(visit.mapValues { JsonPrimitive(it.value) }) }),
        "blinded" to JsonArray(blinded.map { JsonPrimitive(LoyaltyTokenService.encode(it)) }),
    ),
)

/** Where the guest stands toward being a regular at [program]. */
public fun LoyaltyWallet.regularStanding(program: LoyaltyProgram): LoyaltyRegularStanding {
    val holdings = store.holdings(program.id)
    return LoyaltyRegularStanding(program, weeks(holdings.visits, program).size, counted(holdings.passes, program).size)
}

/**
 * Earns a visit at one of the program's venues. Bring what the program's [LoyaltyProgram.regularProof] asks for: the
 * presence beacon's frame as just heard, a tap on the venue's tag, or both. A second visit in the same week adds
 * nothing, so it is safe to call whenever the guest is there.
 */
public suspend fun LoyaltyWallet.collectVisit(
    program: LoyaltyProgram,
    venueId: String,
    beaconFrame: ByteArray? = null,
    tap: LoyaltyTap? = null,
): LoyaltyRegularStanding = mutex.withLock {
    val keys = holderKeys ?: throw LoyaltyException(LoyaltyException.Problem.NO_HOLDER_KEYS)
    val proof = program.regularProof
    val brought = proof != null && (proof == LoyaltyVisitProof.TAP || beaconFrame != null) &&
        (proof == LoyaltyVisitProof.BEACON || tap != null)
    if (!brought) throw LoyaltyException(LoyaltyException.Problem.NO_PROOF)
    val issuing = program.issuingKey(LoyaltyTokenKind.VISIT) ?: throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
    val holdings = store.holdings(program.id)
    // This week's visit is already held: don't spend a tap on another.
    if (holdings.visits.any { LoyaltyToken.parse(it.token)?.keyId == issuing.id.lowercase() }) {
        return@withLock regularStanding(program)
    }

    val keyName = "visit-" + UUID.randomUUID()
    val publicKey = keys.makeKey(keyName)
    try {
        val blinded = blindToken(program, LoyaltyTokenKind.VISIT, LoyaltyHolder.nonce(publicKey))
        val answer = service.visit(
            program.id, venueId,
            if (proof == LoyaltyVisitProof.TAP) null else beaconFrame,
            if (proof == LoyaltyVisitProof.BEACON) null else tap,
            blinded.pending.blinded,
        )
        val token = finish(blinded.pending, blinded.key, blinded.nonce, answer)
        val held = LoyaltyHeldToken(token.text, keyName, LoyaltyTokenService.encode(publicKey))
        store.save(holdings.copy(visits = holdings.visits + held), program.id)
    } catch (error: Exception) {
        keys.removeKey(keyName)
        throw error
    }
    regularStanding(program)
}

/**
 * Trades visits from enough different weeks for a regular's passes. Safe to call again after a failed attempt: an
 * unfinished trade is sent again as it was.
 */
public suspend fun LoyaltyWallet.becomeRegular(program: LoyaltyProgram): LoyaltyRegularStanding = mutex.withLock {
    val keys = holderKeys ?: throw LoyaltyException(LoyaltyException.Problem.NO_HOLDER_KEYS)
    var holdings = store.holdings(program.id)
    val trade = holdings.pendingRegular ?: run {
        val needed = program.regularWeeks ?: throw LoyaltyException(LoyaltyException.Problem.NO_PROOF)
        val visits = weeks(holdings.visits, program).take(needed)
        if (visits.size != needed) throw LoyaltyException(LoyaltyException.Problem.NOT_ENOUGH_VISITS)
        val keyId = program.issuingKey(LoyaltyTokenKind.REGULAR)?.id?.lowercase()
            ?: throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
        LoyaltyPendingRegular(keyId, visits, blanks(program, keys)).also {
            holdings = holdings.copy(pendingRegular = it)
            store.save(holdings, program.id)
        }
    }

    val blinded = trade.blanks.mapNotNull { LoyaltyTokenService.decode(it.blinded) }
    val message = LoyaltyHolder.tradeMessage(program.id, blinded)
    val signed = trade.visits.map { visit ->
        mapOf(
            "token" to visit.token,
            "key" to visit.publicKey,
            "signature" to LoyaltyTokenService.encode(keys.sign(message, visit.keyName)),
        )
    }
    val answer = try {
        service.regulars(program.id, signed, blinded)
    } catch (refusal: LoyaltyRefusedException) {
        // The server will never sign this trade: drop it, and drop visits it says are used up or lapsed.
        trade.blanks.forEach { keys.removeKey(it.keyName) }
        val gone = if (refusal.reason in setOf("spent", "expired", "not_holder")) trade.visits else emptyList()
        gone.forEach { keys.removeKey(it.keyName) }
        store.save(holdings.copy(visits = holdings.visits - gone.toSet(), pendingRegular = null), program.id)
        throw refusal
    }

    val key = program.keys.firstOrNull { it.id.lowercase() == trade.keyId }
    val publicKey = key?.let { runCatching { BlindRSA.PublicKey.fromBase64(it.publicKey) }.getOrNull() }
    if (key == null || publicKey == null || answer.blindSignatures.size != trade.blanks.size) {
        throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
    }
    val passes = trade.blanks.zip(answer.blindSignatures).map { (blank, signature) ->
        val nonce = LoyaltyTokenService.decode(blank.nonce)
        val inverse = LoyaltyTokenService.decode(blank.inverse)
        val blindedBytes = LoyaltyTokenService.decode(blank.blinded)
        val tokenMessage = nonce?.let { LoyaltyToken.message(trade.keyId, it) }
        if (nonce == null || inverse == null || blindedBytes == null || tokenMessage == null) {
            throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        }
        val pending = BlindRSA.Pending(publicKey, tokenMessage, blindedBytes, BigInteger(1, inverse))
        val token = finish(pending, key, nonce, LoyaltyTokenService.Signed(answer.keyId, signature))
        LoyaltyHeldToken(token.text, blank.keyName, blank.publicKey)
    }

    trade.visits.forEach { keys.removeKey(it.keyName) }
    store.save(
        holdings.copy(
            visits = holdings.visits - trade.visits.toSet(),
            passes = holdings.passes + passes,
            pendingRegular = null,
        ),
        program.id,
    )
    regularStanding(program)
}

/**
 * The next pass as the text to show staff as a QR code, or null when there is none. The text is good for about a
 * minute: draw it again every 30 seconds while it is on screen. Call [removePass] with it once staff have scanned it.
 */
public fun LoyaltyWallet.passToShow(
    program: LoyaltyProgram,
    atEpochSeconds: Long = System.currentTimeMillis() / 1000,
): String? {
    val keys = holderKeys ?: throw LoyaltyException(LoyaltyException.Problem.NO_HOLDER_KEYS)
    val pass = counted(store.holdings(program.id).passes, program).firstOrNull() ?: return null
    val token = LoyaltyToken.parse(pass.token) ?: return null
    val publicKey = LoyaltyTokenService.decode(pass.publicKey) ?: return null
    val step = atEpochSeconds / LoyaltyHolder.STEP_SECONDS
    val signature = keys.sign(LoyaltyHolder.showMessage(token.nonce, step), pass.keyName)
    return LoyaltyHolder.PASS_PREFIX + listOf(
        pass.token.removePrefix(LoyaltyToken.PREFIX), LoyaltyHolder.base64Url(publicKey), step.toString(),
        LoyaltyHolder.base64Url(signature),
    ).joinToString(".")
}

/** Forgets the pass behind [shown] (from [passToShow]) once staff have scanned it. */
public suspend fun LoyaltyWallet.removePass(shown: String, program: LoyaltyProgram): Unit = mutex.withLock {
    val holdings = store.holdings(program.id)
    val text = LoyaltyToken.PREFIX + shown.removePrefix(LoyaltyHolder.PASS_PREFIX).substringBefore(".")
    val gone = holdings.passes.filter { it.token == text }
    gone.forEach { holderKeys?.removeKey(it.keyName) }
    store.save(holdings.copy(passes = holdings.passes - gone.toSet()), program.id)
}

/** Held tokens the program's current keys still honor. */
private fun LoyaltyWallet.counted(held: List<LoyaltyHeldToken>, program: LoyaltyProgram): List<LoyaltyHeldToken> {
    val honored = honored(held.map { it.token }, program).toSet()
    return held.filter { it.token in honored }
}

/** One visit from each week that still counts: each week has its own key. */
private fun LoyaltyWallet.weeks(visits: List<LoyaltyHeldToken>, program: LoyaltyProgram): List<LoyaltyHeldToken> =
    counted(visits, program).distinctBy { LoyaltyToken.parse(it.token)?.keyId }

private fun LoyaltyWallet.blanks(program: LoyaltyProgram, keys: LoyaltyHolderKeys): List<LoyaltyPendingRegular.Blank> =
    List(LoyaltyHolder.PASSES) {
        val keyName = "pass-" + UUID.randomUUID()
        val publicKey = keys.makeKey(keyName)
        val blinded = blindToken(program, LoyaltyTokenKind.REGULAR, LoyaltyHolder.nonce(publicKey))
        val inverse = BlindRSA.bytes(blinded.pending.inverse, blinded.pending.key.size)
            ?: throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
        LoyaltyPendingRegular.Blank(
            keyName,
            LoyaltyTokenService.encode(publicKey),
            LoyaltyTokenService.encode(blinded.nonce),
            LoyaltyTokenService.encode(blinded.pending.blinded),
            LoyaltyTokenService.encode(inverse),
        )
    }
