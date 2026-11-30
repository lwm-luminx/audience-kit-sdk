package com.audiencekit

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.IOException
import java.math.BigInteger
import java.nio.ByteBuffer
import java.util.Base64
import java.util.UUID

// Loyalty programs (the API's doc/LOYALTY.md): a venue's or a chain's punch card or discount card. The guest's card
// lives on their phone and nowhere else. On the `audiencekit` provider its stamps and rewards are blind-signed tokens
// (BlindRSA): the server signs them without seeing them, so it can check a reward and can't say who earned it. The
// other providers go through LoyaltyProvider (LoyaltyProviders.kt). The same as the Swift SDK's Loyalty.swift.

/** What a loyalty program is. */
public enum class LoyaltyKind { PUNCH_CARD, DISCOUNT_CARD }

/** Where the guest's side of a program lives. */
public enum class LoyaltyProviderKind {
    /** Blind-signed stamps and rewards kept on the phone ([LoyaltyWallet]). */
    AUDIENCEKIT,

    /** The venue's own card, scanned once and kept on the phone ([LoyaltyCardNumbers]). */
    CARD,

    /** A loyalty vendor the app talks to directly ([LoyaltyProvider]). */
    EXTERNAL,
}

/** What a loyalty key signs. */
public enum class LoyaltyTokenKind {
    STAMP,
    REWARD,

    /** One visit toward being a regular (LoyaltyRegulars.kt). Its key changes every week. */
    VISIT,

    /** A regular's pass, shown to staff once. */
    REGULAR,
}

/** What a phone sends to earn a visit. */
public enum class LoyaltyVisitProof {
    /** The frame it just heard from the venue's presence beacon. */
    BEACON,

    /** A tap on the venue's tag ([LoyaltyTap]). */
    TAP,
    BEACON_AND_TAP,
}

/** One of a program's public keys. */
public data class LoyaltyKey(
    val id: String,
    /** Null for a kind this SDK doesn't know. */
    val kind: LoyaltyTokenKind?,
    /** Base64 of its DER SubjectPublicKeyInfo. */
    val publicKey: String,
    /** Whether it signs new tokens now; older keys only check tokens already held. */
    val issuing: Boolean,
)

/** A venue's or a chain's loyalty program. */
public data class LoyaltyProgram(
    val id: String,
    val name: String,
    /** Null for a kind this SDK doesn't know. */
    val kind: LoyaltyKind? = LoyaltyKind.PUNCH_CARD,
    /** Null for a provider this SDK doesn't know: show the program's name and nothing to tap. */
    val provider: LoyaltyProviderKind? = LoyaltyProviderKind.AUDIENCEKIT,
    /** Stamps for one reward (the `audiencekit` provider). */
    val stampsRequired: Int? = null,
    /** What a full card earns, in the venue's words. */
    val reward: String? = null,
    val terms: String? = null,
    /** The `card` provider: how to draw the card's number (code128, code39, ean13, qr, pdf417 or text). */
    val barcodeFormat: String? = null,
    /** The `external` provider: the vendor's key, which [LoyaltyProviders] goes by. */
    val vendor: String? = null,
    /** The `external` provider: the vendor's page for the program. */
    val url: String? = null,
    val keys: List<LoyaltyKey> = emptyList(),
    /** The venues that honor it: several for a chain. */
    val venueIds: List<String> = emptyList(),
    /** Visits in this many different weeks make a regular; null when the program doesn't count visits. */
    val regularWeeks: Int? = null,
    /** What a regular's pass earns, in the venue's words. */
    val regularPerk: String? = null,
    /** What earns a visit. Null when the program doesn't count visits, or asks for something this SDK doesn't know. */
    val regularProof: LoyaltyVisitProof? = null,
) {
    /** The key signing [kind] tokens now. */
    public fun issuingKey(kind: LoyaltyTokenKind): LoyaltyKey? = keys.firstOrNull { it.kind == kind && it.issuing }
}

/**
 * A finished loyalty token: `AKT1.` and the unpadded URL-safe Base64 of its key's ID (16 bytes), the nonce this phone
 * chose (32) and the key's signature over them. It names no guest, venue or time.
 */
public class LoyaltyToken(keyId: String, nonce: ByteArray, signature: ByteArray) {
    public val keyId: String = keyId.lowercase()
    private val nonceBytes = nonce.copyOf()
    private val signatureBytes = signature.copyOf()

    public val nonce: ByteArray get() = nonceBytes.copyOf()
    public val signature: ByteArray get() = signatureBytes.copyOf()

    /** The text to keep, send and show as a QR code. */
    public val text: String
        get() {
            val id = uuidBytes(keyId) ?: return ""
            return PREFIX + Base64.getUrlEncoder().withoutPadding().encodeToString(id + nonceBytes + signatureBytes)
        }

    override fun equals(other: Any?): Boolean = other is LoyaltyToken && other.text == text
    override fun hashCode(): Int = text.hashCode()
    override fun toString(): String = "LoyaltyToken(keyId=$keyId)"

    public companion object {
        public const val PREFIX: String = "AKT1."
        internal const val NONCE_SIZE: Int = 32
        private val CONTEXT = "audiencekit-loyalty-v1".toByteArray() + byteArrayOf(0)

        /** What a key signs for a token: the context, the key's own ID and the nonce. Null when [keyId] isn't a UUID. */
        public fun message(keyId: String, nonce: ByteArray): ByteArray? = uuidBytes(keyId)?.let { CONTEXT + it + nonce }

        /** Reads a token's text; null when it isn't one. */
        public fun parse(text: String): LoyaltyToken? {
            if (!text.startsWith(PREFIX)) return null
            val raw = try {
                Base64.getUrlDecoder().decode(text.removePrefix(PREFIX))
            } catch (_: IllegalArgumentException) {
                return null
            }
            if (raw.size <= 16 + NONCE_SIZE) return null
            val buffer = ByteBuffer.wrap(raw, 0, 16)
            val id = UUID(buffer.long, buffer.long)
            return LoyaltyToken(
                id.toString(), raw.copyOfRange(16, 16 + NONCE_SIZE), raw.copyOfRange(16 + NONCE_SIZE, raw.size),
            )
        }

        internal fun uuidBytes(text: String): ByteArray? {
            // UUID.fromString takes short forms too; a key ID is always the full 36 characters.
            if (text.length != 36) return null
            val id = try {
                UUID.fromString(text)
            } catch (_: IllegalArgumentException) {
                return null
            }
            return ByteBuffer.allocate(16).putLong(id.mostSignificantBits).putLong(id.leastSignificantBits).array()
        }
    }
}

/**
 * A reward being claimed: kept until the server's answer arrives, so a dropped connection can ask again with the same
 * request. Binary values are Base64.
 */
@Serializable
public data class LoyaltyPendingReward(
    val keyId: String,
    val nonce: String,
    val blinded: String,
    internal val inverse: String,
    val stamps: List<String>,
)

/** What this phone holds for one program. This is the whole card: it exists nowhere else. */
@Serializable
public data class LoyaltyHoldings(
    /** Stamp tokens, as [LoyaltyToken.text]. */
    val stamps: List<String> = emptyList(),
    /** Reward tokens not yet used. */
    val rewards: List<String> = emptyList(),
    val pendingReward: LoyaltyPendingReward? = null,
    /** Visits toward being a regular, each with the key on this phone it was made for. */
    val visits: List<LoyaltyHeldToken> = emptyList(),
    /** A regular's passes not yet shown. */
    val passes: List<LoyaltyHeldToken> = emptyList(),
    val pendingRegular: LoyaltyPendingRegular? = null,
)

/**
 * Where a phone keeps its loyalty tokens. They are bearer tokens: keep them where the app keeps secrets
 * ([LoyaltySecretStore.tokens] over an encrypted store), never on a server.
 */
public interface LoyaltyTokenStore {
    public fun holdings(programId: String): LoyaltyHoldings
    public fun save(holdings: LoyaltyHoldings, programId: String)
}

/** Keeps tokens in memory: for tests and previews. */
public class InMemoryLoyaltyTokenStore : LoyaltyTokenStore {
    private val stored = HashMap<String, LoyaltyHoldings>()

    @Synchronized
    override fun holdings(programId: String): LoyaltyHoldings = stored[programId] ?: LoyaltyHoldings()

    @Synchronized
    override fun save(holdings: LoyaltyHoldings, programId: String) {
        stored[programId] = holdings
    }
}

/**
 * The server said no to a token call (HTTP 422): [reason] is its code (`used_grant`, `expired_grant`, `unknown_grant`,
 * `not_enough`, `spent`, `inactive`...), [message] its words for the guest.
 */
public class LoyaltyRefusedException(public val reason: String, message: String) : Exception(message)

/** Something about the program or the code doesn't fit, found before anything was sent, or the answer was no answer. */
public class LoyaltyException(public val problem: Problem) : Exception(problem.name) {
    public enum class Problem {
        /** Not a stamp code, or one for another program. */
        NOT_A_STAMP_CODE,

        /** The program has no key signing that kind of token (not the `audiencekit` provider, or switched off). */
        NO_KEY,

        /** Fewer stamps than a reward takes. */
        NOT_ENOUGH_STAMPS,

        /** The server's answer wasn't one. */
        BAD_RESPONSE,

        /** The wallet was made without [LoyaltyHolderKeys], which visits and passes need. */
        NO_HOLDER_KEYS,

        /** The program doesn't count visits, or asks for proof this phone didn't bring. */
        NO_PROOF,

        /** Visits in fewer different weeks than a regular takes. */
        NOT_ENOUGH_VISITS,
    }
}

/** A stamp code staff show: `AKG1.<program ID>.<secret>`. */
public class LoyaltyStampCode private constructor(public val programId: String, public val text: String) {
    public companion object {
        public const val PREFIX: String = "AKG1."

        /** Reads what the scanner read; null when it isn't a stamp code. */
        public fun parse(text: String): LoyaltyStampCode? {
            if (!text.startsWith(PREFIX)) return null
            val parts = text.removePrefix(PREFIX).split(".", limit = 2)
            if (parts.size != 2 || parts[1].isEmpty() || LoyaltyToken.uuidBytes(parts[0]) == null) return null
            return LoyaltyStampCode(parts[0].lowercase(), text)
        }
    }
}

/**
 * The two calls that sign tokens. They carry no session, cookie, device ID or SDK header, on purpose: the server must
 * have nothing to tie a stamp or a reward to a person. Never route them through [AudienceKitClient]. Give it a
 * [transport] that adds nothing of its own (the default does not; an app's shared OkHttp client with a cookie jar or
 * interceptors would).
 */
public class LoyaltyTokenService(
    /** The API's, as in [AudienceKitConfiguration.baseUrl]. */
    public val baseUrl: String,
    private val transport: HttpTransport = UrlConnectionTransport(),
) {
    internal class Signed(val keyId: String, val blindSignature: ByteArray)

    internal class SignedMany(val keyId: String, val blindSignatures: List<ByteArray>)

    @Serializable
    private data class Answer(
        val key_id: String? = null,
        val blind_signature: String? = null,
        val blind_signatures: List<String>? = null,
        val error: String? = null,
        val message: String? = null,
    )

    internal suspend fun stamp(grant: String, blinded: ByteArray): Signed = post(
        "v1/loyalty/stamps",
        mapOf("grant" to JsonPrimitive(grant), "blinded" to JsonPrimitive(encode(blinded))),
    )

    internal suspend fun reward(programId: String, tokens: List<String>, blinded: ByteArray): Signed = post(
        "v1/loyalty/rewards",
        mapOf(
            "program_id" to JsonPrimitive(programId),
            "tokens" to JsonArray(tokens.map { JsonPrimitive(it) }),
            "blinded" to JsonPrimitive(encode(blinded)),
        ),
    )

    internal suspend fun post(path: String, body: Map<String, JsonElement>): Signed {
        val answer = postForSignatures(path, body)
        val signature = answer.blindSignatures.singleOrNull() ?: throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        return Signed(answer.keyId, signature)
    }

    internal suspend fun postForSignatures(path: String, body: Map<String, JsonElement>): SignedMany {
        val request = HttpRequest(
            "POST",
            baseUrl.trimEnd('/') + "/" + path,
            // The same User-Agent for every app and version, so it says nothing about the phone.
            mapOf(
                "Content-Type" to "application/json",
                "Accept" to "application/json",
                "User-Agent" to "AudienceKit-Loyalty",
            ),
            JsonObject(body).toString().toByteArray(),
        )
        val response = try {
            transport.execute(request)
        } catch (error: IOException) {
            throw AudienceKitException.Network(error)
        }
        val answer = try {
            AudienceKitClient.json.decodeFromString(Answer.serializer(), response.body.toString(Charsets.UTF_8))
        } catch (_: Exception) {
            null
        }
        if (response.status == 422 && answer?.error != null) {
            throw LoyaltyRefusedException(answer.error, answer.message.orEmpty())
        }
        val sent = answer?.blind_signatures ?: listOfNotNull(answer?.blind_signature)
        val signatures = sent.mapNotNull(::decode)
        if (response.status != 200 || answer?.key_id == null || signatures.isEmpty() || signatures.size != sent.size) {
            throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        }
        return SignedMany(answer.key_id.lowercase(), signatures)
    }

    internal companion object {
        fun encode(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)

        fun decode(text: String): ByteArray? = try {
            Base64.getDecoder().decode(text)
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/** A program's card as this phone holds it. */
public data class LoyaltyCard(
    val program: LoyaltyProgram,
    /** Stamps held toward the next reward. */
    val stamps: Int,
    /** Rewards earned and not yet used, as the text to show staff as a QR code. */
    val rewards: List<String>,
) {
    /** Whether there are enough stamps to claim a reward. */
    val canClaimReward: Boolean get() = program.stampsRequired?.let { stamps >= it } ?: false
}

/**
 * The guest's loyalty cards: collects stamps, trades a full card for a reward, and hands out the reward to show.
 * Everything it knows is in its [LoyaltyTokenStore] on this phone.
 */
public class LoyaltyWallet(
    internal val service: LoyaltyTokenService,
    internal val store: LoyaltyTokenStore,
    /** Makes the keys that tie visits and passes to this phone; null for a wallet that only keeps punch cards. */
    internal val holderKeys: LoyaltyHolderKeys? = null,
) {
    internal val mutex = Mutex()

    internal class Blinded(val key: LoyaltyKey, val nonce: ByteArray, val pending: BlindRSA.Pending)

    /** The card for [program], counting only stamps its current keys still honor. */
    public fun card(program: LoyaltyProgram): LoyaltyCard {
        val holdings = store.holdings(program.id)
        return LoyaltyCard(program, honored(holdings.stamps, program).size, honored(holdings.rewards, program))
    }

    /** Trades the stamp code staff showed for one stamp. The code must be for [program]. */
    public suspend fun collectStamp(code: String, program: LoyaltyProgram): LoyaltyCard = mutex.withLock {
        val stampCode = LoyaltyStampCode.parse(code)
        if (stampCode == null || stampCode.programId != program.id.lowercase()) {
            throw LoyaltyException(LoyaltyException.Problem.NOT_A_STAMP_CODE)
        }
        val blinded = blindToken(program, LoyaltyTokenKind.STAMP)
        val answer = service.stamp(stampCode.text, blinded.pending.blinded)
        val token = finish(blinded.pending, blinded.key, blinded.nonce, answer)

        val holdings = store.holdings(program.id)
        store.save(holdings.copy(stamps = holdings.stamps + token.text), program.id)
        card(program)
    }

    /**
     * Trades a full card's stamps for a reward. Safe to call again after a failed attempt: an unfinished claim is sent
     * again exactly as it was.
     */
    public suspend fun claimReward(program: LoyaltyProgram): LoyaltyCard = mutex.withLock {
        var holdings = store.holdings(program.id)
        val claim = holdings.pendingReward ?: run {
            val needed = program.stampsRequired ?: throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
            val stamps = honored(holdings.stamps, program).take(needed)
            if (stamps.size != needed) throw LoyaltyException(LoyaltyException.Problem.NOT_ENOUGH_STAMPS)
            val blinded = blindToken(program, LoyaltyTokenKind.REWARD)
            val inverse = BlindRSA.bytes(blinded.pending.inverse, blinded.pending.key.size)
                ?: throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
            LoyaltyPendingReward(
                blinded.key.id.lowercase(),
                LoyaltyTokenService.encode(blinded.nonce),
                LoyaltyTokenService.encode(blinded.pending.blinded),
                LoyaltyTokenService.encode(inverse),
                stamps,
            ).also {
                holdings = holdings.copy(pendingReward = it)
                store.save(holdings, program.id)
            }
        }
        val nonce = LoyaltyTokenService.decode(claim.nonce)
        val blindedBytes = LoyaltyTokenService.decode(claim.blinded)
        val inverse = LoyaltyTokenService.decode(claim.inverse)
        if (nonce == null || blindedBytes == null || inverse == null) {
            store.save(holdings.copy(pendingReward = null), program.id)
            throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        }

        val answer = try {
            service.reward(program.id, claim.stamps, blindedBytes)
        } catch (refusal: LoyaltyRefusedException) {
            // The server will never sign this claim: drop it, and drop stamps it says are used up.
            val stamps = if (refusal.reason == "spent") holdings.stamps - claim.stamps.toSet() else holdings.stamps
            store.save(holdings.copy(stamps = stamps, pendingReward = null), program.id)
            throw refusal
        }

        val key = program.keys.firstOrNull { it.id.lowercase() == claim.keyId }
        val publicKey = key?.let { runCatching { BlindRSA.PublicKey.fromBase64(it.publicKey) }.getOrNull() }
        val message = LoyaltyToken.message(claim.keyId, nonce)
        if (key == null || publicKey == null || message == null) throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
        val pending = BlindRSA.Pending(publicKey, message, blindedBytes, BigInteger(1, inverse))
        val token = finish(pending, key, nonce, answer)

        store.save(
            holdings.copy(
                stamps = holdings.stamps - claim.stamps.toSet(),
                rewards = holdings.rewards + token.text,
                pendingReward = null,
            ),
            program.id,
        )
        card(program)
    }

    /** Forgets a reward once staff have scanned it. */
    public suspend fun removeReward(text: String, program: LoyaltyProgram): Unit = mutex.withLock {
        val holdings = store.holdings(program.id)
        store.save(holdings.copy(rewards = holdings.rewards - text), program.id)
    }

    internal fun honored(tokens: List<String>, program: LoyaltyProgram): List<String> {
        val keys = program.keys.map { it.id.lowercase() }.toSet()
        return tokens.filter { text -> LoyaltyToken.parse(text)?.let { it.keyId in keys } ?: false }
    }

    internal fun blindToken(program: LoyaltyProgram, kind: LoyaltyTokenKind, tiedTo: ByteArray? = null): Blinded {
        val key = program.issuingKey(kind)
        val publicKey = key?.let { runCatching { BlindRSA.PublicKey.fromBase64(it.publicKey) }.getOrNull() }
        val nonce = tiedTo ?: BlindRSA.randomBytes(LoyaltyToken.NONCE_SIZE)
        val message = key?.let { LoyaltyToken.message(it.id, nonce) }
        if (key == null || publicKey == null || message == null) throw LoyaltyException(LoyaltyException.Problem.NO_KEY)
        return Blinded(key, nonce, BlindRSA.blind(message, publicKey))
    }

    internal fun finish(
        pending: BlindRSA.Pending,
        key: LoyaltyKey,
        nonce: ByteArray,
        answer: LoyaltyTokenService.Signed,
    ): LoyaltyToken {
        // Signed with another key (it rotated between reading the program and asking): nothing usable.
        if (answer.keyId != key.id.lowercase()) throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        val signature = try {
            BlindRSA.finalize(pending, answer.blindSignature)
        } catch (_: BlindRSA.BadSignatureException) {
            throw LoyaltyException(LoyaltyException.Problem.BAD_RESPONSE)
        }
        return LoyaltyToken(key.id, nonce, signature)
    }
}

// Reading programs

internal object LoyaltyQueries {
    /** [regulars] adds the fields an API older than regulars by beacon doesn't have. */
    fun venue(regulars: Boolean): String = """
        query VenueLoyalty(${'$'}id: ID!) {
          venues {
            venue(id: ${'$'}id) {
              id
              loyalty {
                programs {
                  id name kind provider stampsRequired reward terms barcodeFormat vendor url
                  ${if (regulars) "regularWeeks regularPerk regularProof" else ""}
                  keys { id kind publicKey issuing }
                  venues { id }
                }
              }
            }
          }
        }
    """
}

@Serializable
internal data class VenueLoyaltyResponse(val venues: Venues? = null) {
    @Serializable
    data class Venues(val venue: Venue? = null)

    @Serializable
    data class Venue(val loyalty: Loyalty? = null)

    @Serializable
    data class Loyalty(val programs: List<Program> = emptyList())

    @Serializable
    data class Ref(val id: String)

    @Serializable
    data class Key(val id: String, val kind: String, val publicKey: String, val issuing: Boolean = false)

    @Serializable
    data class Program(
        val id: String,
        val name: String,
        val kind: String? = null,
        val provider: String? = null,
        val stampsRequired: Int? = null,
        val reward: String? = null,
        val terms: String? = null,
        val barcodeFormat: String? = null,
        val vendor: String? = null,
        val url: String? = null,
        val keys: List<Key> = emptyList(),
        val venues: List<Ref> = emptyList(),
        val regularWeeks: Int? = null,
        val regularPerk: String? = null,
        val regularProof: String? = null,
    ) {
        fun program(): LoyaltyProgram = LoyaltyProgram(
            id, name,
            LoyaltyKind.entries.firstOrNull { it.name == kind },
            LoyaltyProviderKind.entries.firstOrNull { it.name == provider },
            stampsRequired, reward, terms, barcodeFormat, vendor, url,
            keys.map { key ->
                LoyaltyKey(key.id, LoyaltyTokenKind.entries.firstOrNull { it.name == key.kind }, key.publicKey, key.issuing)
            },
            venues.map { it.id },
            regularWeeks, regularPerk,
            LoyaltyVisitProof.entries.firstOrNull { it.name == regularProof },
        )
    }
}

/**
 * The loyalty programs a venue honors: empty when it has none, or its audience doesn't run the loyalty module. Reading
 * them says nothing about the reader's card, which never leaves the phone.
 */
public suspend fun AudienceKitClient.loyaltyPrograms(venueId: String): List<LoyaltyProgram> {
    // Newest first: an API from before regulars doesn't know those fields, and one without loyalty knows none.
    for (regulars in listOf(true, false)) {
        try {
            return graphQL(
                LoyaltyQueries.venue(regulars), VenueLoyaltyResponse.serializer(), graphQLVariables("id" to venueId),
                "VenueLoyalty",
            ).venues?.venue?.loyalty?.programs.orEmpty().map { it.program() }
        } catch (error: AudienceKitException.GraphQL) {
            if (!error.isUndefinedField) throw error
        }
    }
    return emptyList()
}

/** The token calls for this client's API, which run without its session ([LoyaltyTokenService]). */
public val AudienceKitClient.loyaltyTokenService: LoyaltyTokenService
    get() = LoyaltyTokenService(configuration.baseUrl)
