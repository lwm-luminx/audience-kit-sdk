package com.audiencekit

import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.math.BigInteger
import java.time.Instant
import java.time.ZoneOffset

// Discount cards on tokens, claim codes, activity tokens and digital tips (the API's doc/LOYALTY.md). All of it is
// the same machinery as stamps: the phone blinds a token, the server signs what it can't read, and what is later
// shown or given can't be matched to what was signed.
//
// - A discount card is a `card` token plus a batch of single-use `show` passes for the period. Each new period the
//   phone trades the card for a new card and batch.
// - A claim code (`AKC1.`) is a printed code that works wherever a staff code does.
// - An activity token is one a day for a signed-in member; enough days trade for a stamp, with no session.
// - A tip is a token bought at the bar and given to a performer. The venue holds the money and pays the performer.
//
// Every request here is kept until it is answered, so a dropped connection sends the same request again and loses
// nothing. The same as the Swift SDK's LoyaltyCards.swift.

/** One token being asked for: what was sent, and what turns the answer into a token. Binary values are Base64. */
@Serializable
public data class LoyaltyBlank(val keyId: String, val nonce: String, val blinded: String, val inverse: String)

/** A request for several tokens, kept until the server answers it. */
@Serializable
public data class LoyaltyPendingBatch(
    /** The discount card itself, when the request is for one. */
    val card: LoyaltyBlank? = null,
    val blanks: List<LoyaltyBlank> = emptyList(),
    /** Tokens the request trades in. */
    val spend: List<String> = emptyList(),
    /** The code it was started with, or for an activity token the day. */
    val code: String? = null,
)

/** Tips on their way to a performer, kept until the server answers. */
@Serializable
public data class LoyaltyPendingGift(val tokens: List<String>, val venueId: String, val personId: String)

/** A discount card as this phone holds it. */
public data class LoyaltyDiscountCard(
    val program: LoyaltyProgram,
    /** Whether the phone holds the card. */
    val isHeld: Boolean,
    /** Passes not yet shown, as the text to show staff as a QR code. One is used each time the discount is given. */
    val passes: List<String>,
    /** Whether a new period has started: [renewDiscountCard] gets this period's passes. */
    val needsRenewal: Boolean,
)

/** A tip this phone holds. */
public data class LoyaltyTip(val token: String, val cents: Int)

private fun problem(problem: LoyaltyException.Problem) = LoyaltyException(problem)

private fun texts(values: List<String>) = JsonArray(values.map { JsonPrimitive(it) })

// Discount cards

/** The discount card for [program], counting only what its current keys still honor. */
public fun LoyaltyWallet.discountCard(program: LoyaltyProgram): LoyaltyDiscountCard {
    val holdings = store.holdings(program.id)
    val key = holdings.card?.let { LoyaltyToken.parse(it) }?.let { card ->
        program.keys.firstOrNull { it.id.lowercase() == card.keyId }
    }
    return LoyaltyDiscountCard(program, key != null, honored(holdings.shows, program), key?.issuing == false)
}

/** Trades the code staff showed, or a claim code the venue printed, for the card and this period's passes. */
public suspend fun LoyaltyWallet.claimDiscountCard(code: String, program: LoyaltyProgram): LoyaltyDiscountCard =
    mutex.withLock {
        val stampCode = LoyaltyStampCode.parse(code)
        if (stampCode == null || stampCode.programId != program.id.lowercase()) {
            throw problem(LoyaltyException.Problem.NOT_A_STAMP_CODE)
        }
        val holdings = store.holdings(program.id)
        if (holdings.pendingCard == null) {
            store.save(holdings.copy(pendingCard = cardRequest(program, stampCode.text, emptyList())), program.id)
        }
        finishCard(program)
    }

/**
 * In a new period, trades the card for this period's card and passes. Throws [LoyaltyException.Problem.NO_CARD] when
 * there is no card, or it is already good for this period.
 */
public suspend fun LoyaltyWallet.renewDiscountCard(program: LoyaltyProgram): LoyaltyDiscountCard = mutex.withLock {
    val holdings = store.holdings(program.id)
    if (holdings.pendingCard == null) {
        val card = holdings.card
        if (card == null || !discountCard(program).needsRenewal) throw problem(LoyaltyException.Problem.NO_CARD)
        store.save(holdings.copy(pendingCard = cardRequest(program, null, listOf(card))), program.id)
    }
    finishCard(program)
}

/** Forgets a pass once staff have scanned it. */
public suspend fun LoyaltyWallet.removeDiscountPass(text: String, program: LoyaltyProgram): Unit = mutex.withLock {
    val holdings = store.holdings(program.id)
    store.save(holdings.copy(shows = holdings.shows - text), program.id)
}

private fun LoyaltyWallet.cardRequest(program: LoyaltyProgram, code: String?, spend: List<String>) =
    LoyaltyPendingBatch(
        blank(program, LoyaltyTokenKind.CARD),
        List(maxOf(program.cardUses ?: 8, 1)) { blank(program, LoyaltyTokenKind.SHOW) },
        spend, code,
    )

private suspend fun LoyaltyWallet.finishCard(program: LoyaltyProgram): LoyaltyDiscountCard {
    val holdings = store.holdings(program.id)
    val pending = holdings.pendingCard
    val cardBlank = pending?.card ?: throw problem(LoyaltyException.Problem.NO_CARD)
    val body = HashMap<String, JsonElement>()
    body["blinded_card"] = JsonPrimitive(cardBlank.blinded)
    body["blinded"] = texts(pending.blanks.map { it.blinded })
    if (pending.code != null) {
        body["grant"] = JsonPrimitive(pending.code)
    } else {
        body["program_id"] = JsonPrimitive(program.id)
        body["card"] = JsonPrimitive(pending.spend.firstOrNull().orEmpty())
    }

    val answer = try {
        service.send("v1/loyalty/cards", body)
    } catch (refusal: LoyaltyRefusedException) {
        // The server will never sign this request: drop it, and drop a card it says is used up or lapsed.
        val lost = pending.code == null && refusal.reason in setOf("spent", "expired", "unreadable")
        store.save(holdings.copy(pendingCard = null, card = if (lost) null else holdings.card), program.id)
        throw refusal
    }

    val cardSignature = answer.card_signature?.let(LoyaltyTokenService::decode)
    val signatures = answer.blind_signatures.orEmpty().mapNotNull(LoyaltyTokenService::decode)
    if (answer.card_key_id == null || answer.key_id == null || cardSignature == null ||
        signatures.size != pending.blanks.size
    ) {
        throw problem(LoyaltyException.Problem.BAD_RESPONSE)
    }
    val card = finish(cardBlank, program, answer.card_key_id, cardSignature)
    val shows = pending.blanks.zip(signatures).map { (blank, signature) ->
        finish(blank, program, answer.key_id, signature)
    }
    // Last period's passes are honored a little longer: keep the ones that still are.
    store.save(
        holdings.copy(pendingCard = null, card = card, shows = honored(holdings.shows, program) + shows),
        program.id,
    )
    return discountCard(program)
}

// Activity tokens

internal object LoyaltyActivityQueries {
    const val SIGN: String = """
        mutation SignLoyaltyActivity(${'$'}input: LoyaltyActivitySignInput!) {
          signLoyaltyActivity(input: ${'$'}input) { keyId blindSignature }
        }
    """
}

@Serializable
internal data class SignLoyaltyActivityResponse(val signLoyaltyActivity: Payload) {
    @Serializable
    data class Payload(val keyId: String, val blindSignature: String)
}

/** Days in the app held toward the next stamp. */
public fun LoyaltyWallet.activityDays(program: LoyaltyProgram): Int =
    honored(store.holdings(program.id).activity, program).size

/**
 * Counts today toward a stamp, once a day, for a program that gives stamps for using the app
 * ([LoyaltyProgram.activityDays]). This is the one loyalty call that is signed in: the server learns that this member
 * opened the app today, as it does from any signed-in request, and keeps only "already counted today", until the day
 * is over. The token it signs is blinded, so it can't be matched to the stamp it later earns. Returns the days now
 * held.
 */
public suspend fun LoyaltyWallet.collectActivity(
    program: LoyaltyProgram,
    client: AudienceKitClient,
    now: Instant = Instant.now(),
): Int = mutex.withLock {
    if (program.activityDays == null) throw problem(LoyaltyException.Problem.NO_KEY)
    val today = now.atOffset(ZoneOffset.UTC).toLocalDate().toString()
    var holdings = store.holdings(program.id)
    if (holdings.pendingActivity?.code != today) holdings = holdings.copy(pendingActivity = null)
    if (holdings.activityDay == today && holdings.pendingActivity == null) return@withLock activityDays(program)
    if (holdings.pendingActivity == null) {
        val pending = LoyaltyPendingBatch(blanks = listOf(blank(program, LoyaltyTokenKind.ACTIVITY)), code = today)
        holdings = holdings.copy(pendingActivity = pending)
        store.save(holdings, program.id)
    }
    val blank = holdings.pendingActivity?.blanks?.firstOrNull() ?: throw problem(LoyaltyException.Problem.NO_KEY)

    val answer = try {
        client.graphQL(
            LoyaltyActivityQueries.SIGN,
            SignLoyaltyActivityResponse.serializer(),
            mapOf(
                "input" to JsonObject(
                    mapOf("programId" to JsonPrimitive(program.id), "blinded" to JsonPrimitive(blank.blinded)),
                ),
            ),
            "SignLoyaltyActivity",
        ).signLoyaltyActivity
    } catch (error: AudienceKitException.GraphQL) {
        // The server answered and said no (today is already counted, or the program stopped): don't ask again today.
        store.save(holdings.copy(pendingActivity = null, activityDay = today), program.id)
        throw error
    }

    val signature = LoyaltyTokenService.decode(answer.blindSignature)
        ?: throw problem(LoyaltyException.Problem.BAD_RESPONSE)
    val token = finish(blank, program, answer.keyId, signature)
    store.save(
        holdings.copy(pendingActivity = null, activityDay = today, activity = holdings.activity + token),
        program.id,
    )
    activityDays(program)
}

/**
 * Trades enough days for one stamp, with no session. Call it a random while after the last day was counted, not
 * straight away: a stamp asked for the moment a day is counted could be matched to it by timing.
 */
public suspend fun LoyaltyWallet.tradeActivity(program: LoyaltyProgram): LoyaltyCard = mutex.withLock {
    var holdings = store.holdings(program.id)
    if (holdings.pendingActivityStamp == null) {
        val needed = program.activityDays ?: throw problem(LoyaltyException.Problem.NO_KEY)
        val days = honored(holdings.activity, program).take(needed)
        if (days.size != needed) throw problem(LoyaltyException.Problem.NOT_ENOUGH_DAYS)
        val pending = LoyaltyPendingBatch(blanks = listOf(blank(program, LoyaltyTokenKind.STAMP)), spend = days)
        holdings = holdings.copy(pendingActivityStamp = pending)
        store.save(holdings, program.id)
    }
    val pending = holdings.pendingActivityStamp
    val blank = pending?.blanks?.firstOrNull() ?: throw problem(LoyaltyException.Problem.NO_KEY)

    val answer = try {
        service.post(
            "v1/loyalty/stamps",
            mapOf(
                "program_id" to JsonPrimitive(program.id),
                "activity" to texts(pending.spend),
                "blinded" to JsonPrimitive(blank.blinded),
            ),
        )
    } catch (refusal: LoyaltyRefusedException) {
        val gone = refusal.reason in setOf("spent", "expired")
        store.save(
            holdings.copy(
                pendingActivityStamp = null,
                activity = if (gone) holdings.activity - pending.spend.toSet() else holdings.activity,
            ),
            program.id,
        )
        throw refusal
    }

    val stamp = finish(blank, program, answer.keyId, answer.blindSignature)
    store.save(
        holdings.copy(
            pendingActivityStamp = null,
            activity = holdings.activity - pending.spend.toSet(),
            stamps = holdings.stamps + stamp,
        ),
        program.id,
    )
    card(program)
}

// Digital tips

/** The tips this phone holds for [program], counting only ones its keys still honor. */
public fun LoyaltyWallet.tips(program: LoyaltyProgram): List<LoyaltyTip> =
    honored(store.holdings(program.id).tips, program).mapNotNull { text ->
        val keyId = LoyaltyToken.parse(text)?.keyId
        program.keys.firstOrNull { it.id.lowercase() == keyId }?.cents?.let { LoyaltyTip(text, it) }
    }

/** Trades the code staff showed, once the guest has paid the bar, for the tips it is for. */
public suspend fun LoyaltyWallet.collectTips(code: String, program: LoyaltyProgram): List<LoyaltyTip> =
    mutex.withLock {
        val stampCode = LoyaltyStampCode.parse(code)
        val count = stampCode?.tipCount
        val kind = stampCode?.tipCents?.let { LoyaltyTokenKind.tip(it) }
        if (stampCode == null || stampCode.programId != program.id.lowercase() || count == null ||
            count !in 1..100 || kind == null
        ) {
            throw problem(LoyaltyException.Problem.NOT_A_TIP_CODE)
        }
        var holdings = store.holdings(program.id)
        if (holdings.pendingTips?.code != stampCode.text) {
            val pending = LoyaltyPendingBatch(blanks = List(count) { blank(program, kind) }, code = stampCode.text)
            holdings = holdings.copy(pendingTips = pending)
            store.save(holdings, program.id)
        }
        val pending = holdings.pendingTips ?: throw problem(LoyaltyException.Problem.NO_KEY)

        val answer = try {
            service.postForSignatures(
                "v1/loyalty/tips",
                mapOf("grant" to JsonPrimitive(stampCode.text), "blinded" to texts(pending.blanks.map { it.blinded })),
            )
        } catch (refusal: LoyaltyRefusedException) {
            store.save(holdings.copy(pendingTips = null), program.id)
            throw refusal
        }

        if (answer.blindSignatures.size != pending.blanks.size) throw problem(LoyaltyException.Problem.BAD_RESPONSE)
        val bought = pending.blanks.zip(answer.blindSignatures).map { (blank, signature) ->
            finish(blank, program, answer.keyId, signature)
        }
        store.save(holdings.copy(pendingTips = null, tips = holdings.tips + bought), program.id)
        tips(program)
    }

/**
 * Gives tips to a performer at a venue, with no session: the performer is known, the tipper is not. All of them or
 * none. A gift that lost its connection is sent again first, unchanged. Returns what was given, in cents.
 */
public suspend fun LoyaltyWallet.giveTips(
    tips: List<LoyaltyTip>,
    personId: String,
    venueId: String,
    program: LoyaltyProgram,
): Int = mutex.withLock {
    if (store.holdings(program.id).pendingGift != null) sendGift(program)
    val holdings = store.holdings(program.id)
    val tokens = tips.map { it.token }.filter { it in holdings.tips }
    if (tokens.isEmpty()) return@withLock 0
    store.save(holdings.copy(pendingGift = LoyaltyPendingGift(tokens, venueId, personId)), program.id)
    sendGift(program)
}

/** Sends a gift that never got its answer; 0 when there is none. */
public suspend fun LoyaltyWallet.finishGift(program: LoyaltyProgram): Int = mutex.withLock { sendGift(program) }

private suspend fun LoyaltyWallet.sendGift(program: LoyaltyProgram): Int {
    val holdings = store.holdings(program.id)
    val gift = holdings.pendingGift ?: return 0
    val answer = try {
        service.send(
            "v1/loyalty/tips",
            mapOf(
                "program_id" to JsonPrimitive(program.id),
                "venue_id" to JsonPrimitive(gift.venueId),
                "person_id" to JsonPrimitive(gift.personId),
                "tokens" to texts(gift.tokens),
            ),
        )
    } catch (refusal: LoyaltyRefusedException) {
        val gone = refusal.reason in setOf("spent", "expired")
        store.save(
            holdings.copy(pendingGift = null, tips = if (gone) holdings.tips - gift.tokens.toSet() else holdings.tips),
            program.id,
        )
        throw refusal
    }
    val cents = answer.cents ?: throw problem(LoyaltyException.Problem.BAD_RESPONSE)
    store.save(holdings.copy(pendingGift = null, tips = holdings.tips - gift.tokens.toSet()), program.id)
    return cents
}

// Shared

/** A fresh token of [kind], blinded, with what it takes to finish it later. */
internal fun LoyaltyWallet.blank(program: LoyaltyProgram, kind: LoyaltyTokenKind): LoyaltyBlank {
    val blinded = blindToken(program, kind)
    val inverse = BlindRSA.bytes(blinded.pending.inverse, blinded.pending.key.size)
        ?: throw problem(LoyaltyException.Problem.NO_KEY)
    return LoyaltyBlank(
        blinded.key.id.lowercase(),
        LoyaltyTokenService.encode(blinded.nonce),
        LoyaltyTokenService.encode(blinded.pending.blinded),
        LoyaltyTokenService.encode(inverse),
    )
}

/** The token a blank becomes, once the server's signature is checked against the key it was blinded for. */
internal fun LoyaltyWallet.finish(
    blank: LoyaltyBlank,
    program: LoyaltyProgram,
    keyId: String,
    signature: ByteArray,
): String {
    val key = program.keys.firstOrNull { it.id.lowercase() == blank.keyId }
    val publicKey = key?.let { runCatching { BlindRSA.PublicKey.fromBase64(it.publicKey) }.getOrNull() }
    val nonce = LoyaltyTokenService.decode(blank.nonce)
    val blinded = LoyaltyTokenService.decode(blank.blinded)
    val inverse = LoyaltyTokenService.decode(blank.inverse)
    val message = nonce?.let { LoyaltyToken.message(blank.keyId, it) }
    if (key == null || publicKey == null || nonce == null || blinded == null || inverse == null || message == null) {
        throw problem(LoyaltyException.Problem.NO_KEY)
    }
    val pending = BlindRSA.Pending(publicKey, message, blinded, BigInteger(1, inverse))
    return finish(pending, key, nonce, LoyaltyTokenService.Signed(keyId.lowercase(), signature)).text
}
