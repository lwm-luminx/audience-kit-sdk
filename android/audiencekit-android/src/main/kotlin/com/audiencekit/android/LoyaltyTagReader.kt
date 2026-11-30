package com.audiencekit.android

import android.app.Activity
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.tech.Ndef
import com.audiencekit.LoyaltyTap

// Reads a venue's tap tag (the API's doc/LOYALTY.md, "Countersigns"): an NTAG 424 DNA whose link changes on every
// tap, `https://audiencekit.com/t?p=<picc>&c=<cmac>`. The phone reads the link and hands the two values to
// LoyaltyWallet.collectVisit; it never needs the tag's keys. An app can also take the same link from an intent
// (LoyaltyTap.parse) when the guest taps with the app closed. The same as the Swift SDK's LoyaltyTagReader.swift.

/** Listens for a tap on a venue's tag while an activity is in front. Needs no permission beyond NFC being on. */
public class LoyaltyTagReader(private val activity: Activity) {
    private val adapter: NfcAdapter? = NfcAdapter.getDefaultAdapter(activity)

    /** Whether this phone can read tags and NFC is switched on. */
    public val isAvailable: Boolean get() = adapter?.isEnabled == true

    /**
     * Starts listening; call from `onResume`. [onTap] gets the tag's answer, or null for a tag that isn't a venue's
     * tap tag, on an NFC thread: hop to your own before touching views. Returns false when the phone can't read tags.
     */
    public fun start(onTap: (LoyaltyTap?) -> Unit): Boolean {
        val nfc = adapter?.takeIf { it.isEnabled } ?: return false
        val flags = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS
        nfc.enableReaderMode(activity, { tag ->
            val message = runCatching {
                Ndef.get(tag)?.run {
                    connect()
                    try {
                        ndefMessage
                    } finally {
                        close()
                    }
                }
            }.getOrNull()
            val tap = message?.records.orEmpty().firstNotNullOfOrNull { record: NdefRecord ->
                record.toUri()?.toString()?.let(LoyaltyTap::parse)
            }
            onTap(tap)
        }, flags, null)
        return true
    }

    /** Stops listening; call from `onPause`. */
    public fun stop() {
        adapter?.disableReaderMode(activity)
    }
}
