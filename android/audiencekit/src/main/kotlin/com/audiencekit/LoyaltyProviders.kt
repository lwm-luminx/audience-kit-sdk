package com.audiencekit

import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

// The seam between an app and whatever runs a venue's loyalty program (the API's doc/LOYALTY.md). An app asks
// LoyaltyProviders for a program's provider and shows what it answers; it doesn't know whether that is AudienceKit's
// blind tokens, the venue's own plastic card, or a vendor. Whichever it is, AudienceKit's servers are told nothing
// about the guest. The same as the Swift SDK's LoyaltyProviders.swift.

/** What to draw for the guest to show at the bar. */
public sealed interface LoyaltyPresentation {
    /** A QR code of [text]. */
    public data class Qr(val text: String) : LoyaltyPresentation

    /** The venue's own card number, drawn in [format] (code128, code39, ean13, qr, pdf417 or text). */
    public data class Barcode(val number: String, val format: String) : LoyaltyPresentation

    /** Nothing to show yet. */
    public data object None : LoyaltyPresentation
}

/** What a card looks like right now, whoever keeps it. */
public data class LoyaltyCardState(
    /** Stamps held, when the program counts. */
    val held: Int? = null,
    /** Stamps a reward takes, when the program counts. */
    val needed: Int? = null,
    /** Whether the guest has joined: holds a stamp, saved their card number, or enrolled with the vendor. */
    val enrolled: Boolean,
    val presentation: LoyaltyPresentation,
)

/**
 * One way of running a loyalty program. Implement it to add a vendor: the adapter talks to the vendor itself,
 * identifying the guest only by [PairwisePseudonym.id], and nothing passes through AudienceKit.
 */
public interface LoyaltyProvider {
    /** The card as it stands. */
    public suspend fun state(program: LoyaltyProgram): LoyaltyCardState

    /** Takes what the guest scanned or typed (a stamp code, their card's number, a vendor's code). */
    public suspend fun accept(input: String, program: LoyaltyProgram): LoyaltyCardState
}

/**
 * The providers an app has, by program. AudienceKit's tokens and the venue's own card are built in; register a
 * vendor's adapter under the key its programs carry ([LoyaltyProgram.vendor]).
 */
public class LoyaltyProviders(private val wallet: LoyaltyWallet, private val cards: LoyaltyCardNumbers) {
    private val vendors = HashMap<String, LoyaltyProvider>()

    /** Adds a vendor's adapter. */
    @Synchronized
    public fun register(provider: LoyaltyProvider, vendor: String) {
        vendors[vendor] = provider
    }

    /** The provider for [program]; null when this app has none for it (an unknown provider or vendor). */
    @Synchronized
    public fun provider(program: LoyaltyProgram): LoyaltyProvider? = when (program.provider) {
        LoyaltyProviderKind.AUDIENCEKIT -> TokenLoyaltyProvider(wallet)
        LoyaltyProviderKind.CARD -> CardLoyaltyProvider(cards)
        LoyaltyProviderKind.EXTERNAL -> program.vendor?.let { vendors[it] }
        null -> null
    }
}

/** AudienceKit's blind tokens, as a [LoyaltyProvider]. [LoyaltyWallet] has the rest (claiming a reward). */
public class TokenLoyaltyProvider(private val wallet: LoyaltyWallet) : LoyaltyProvider {
    override suspend fun state(program: LoyaltyProgram): LoyaltyCardState = state(wallet.card(program))

    /** [input] is the stamp code staff showed. */
    override suspend fun accept(input: String, program: LoyaltyProgram): LoyaltyCardState =
        state(wallet.collectStamp(input, program))

    private fun state(card: LoyaltyCard) = LoyaltyCardState(
        card.stamps,
        card.program.stampsRequired,
        card.stamps > 0 || card.rewards.isNotEmpty(),
        card.rewards.firstOrNull()?.let { LoyaltyPresentation.Qr(it) } ?: LoyaltyPresentation.None,
    )
}

/** The venue's own card: the number the guest scanned off it, kept on the phone and drawn at the bar. */
public class CardLoyaltyProvider(private val cards: LoyaltyCardNumbers) : LoyaltyProvider {
    override suspend fun state(program: LoyaltyProgram): LoyaltyCardState = state(cards.number(program.id), program)

    /** [input] is the card's number; empty forgets it. */
    override suspend fun accept(input: String, program: LoyaltyProgram): LoyaltyCardState {
        val number = input.trim().ifEmpty { null }
        cards.setNumber(number, program.id)
        return state(number, program)
    }

    private fun state(number: String?, program: LoyaltyProgram) = LoyaltyCardState(
        enrolled = number != null,
        presentation = number?.let { LoyaltyPresentation.Barcode(it, program.barcodeFormat ?: "code128") }
            ?: LoyaltyPresentation.None,
    )
}

/** The numbers of the venues' own cards this guest saved, by program, in a [LoyaltySecretStore]. */
public class LoyaltyCardNumbers(private val secrets: LoyaltySecretStore) {
    public fun number(programId: String): String? = secrets.data("card:$programId")?.toString(Charsets.UTF_8)

    public fun setNumber(number: String?, programId: String) {
        secrets.set("card:$programId", number?.toByteArray())
    }
}

/**
 * An ID for this guest that is stable for one program and unrelated at every other: HMAC-SHA-384 of the program's ID
 * under a random secret that is made on this phone and never leaves it. A vendor adapter gives it to the vendor in
 * place of a name, phone number or AudienceKit user ID. Two programs can't compare notes, and AudienceKit, which never
 * sees the secret or the IDs, has nothing to join.
 */
public class PairwisePseudonym(private val secrets: LoyaltySecretStore) {
    /** The guest's ID at [programId]: 32 bytes as 64 hex characters. */
    @Synchronized
    public fun id(programId: String): String =
        hmac(secret(), "loyalty:${programId.lowercase()}".toByteArray()).take(32).joinToString("") { "%02x".format(it) }

    /** Makes every ID new: the guest leaves every vendor program at once, as far as the vendors can tell. */
    @Synchronized
    public fun reset() {
        secrets.set(SECRET_NAME, null)
    }

    private fun secret(): ByteArray {
        secrets.data(SECRET_NAME)?.takeIf { it.size >= 32 }?.let { return it }
        return BlindRSA.randomBytes(32).also { secrets.set(SECRET_NAME, it) }
    }

    internal companion object {
        const val SECRET_NAME = "pseudonym-secret"

        fun hmac(key: ByteArray, message: ByteArray): ByteArray =
            Mac.getInstance("HmacSHA384").apply { init(SecretKeySpec(key, "HmacSHA384")) }.doFinal(message)
    }
}

/**
 * Small secrets kept on the phone, by name: `KeystoreLoyaltyStore` from `audiencekit-android` on Android, which keeps
 * them encrypted under an Android Keystore key. Never plain preferences.
 */
public interface LoyaltySecretStore {
    public fun data(name: String): ByteArray?

    /** Null removes it. */
    public fun set(name: String, data: ByteArray?)
}

/** The same store, holding [LoyaltyWallet]'s tokens too. */
public val LoyaltySecretStore.tokens: LoyaltyTokenStore get() = SecretBackedTokenStore(this)

private class SecretBackedTokenStore(private val secrets: LoyaltySecretStore) : LoyaltyTokenStore {
    override fun holdings(programId: String): LoyaltyHoldings {
        val data = secrets.data("tokens:$programId") ?: return LoyaltyHoldings()
        return runCatching {
            AudienceKitClient.json.decodeFromString(LoyaltyHoldings.serializer(), data.toString(Charsets.UTF_8))
        }.getOrDefault(LoyaltyHoldings())
    }

    override fun save(holdings: LoyaltyHoldings, programId: String) {
        val text = AudienceKitClient.json.encodeToString(LoyaltyHoldings.serializer(), holdings)
        secrets.set("tokens:$programId", text.toByteArray())
    }
}

/** Keeps secrets in memory: for tests and previews. */
public class InMemoryLoyaltySecretStore : LoyaltySecretStore {
    private val stored = HashMap<String, ByteArray>()

    @Synchronized
    override fun data(name: String): ByteArray? = stored[name]?.copyOf()

    @Synchronized
    override fun set(name: String, data: ByteArray?) {
        if (data == null) stored.remove(name) else stored[name] = data.copyOf()
    }
}
