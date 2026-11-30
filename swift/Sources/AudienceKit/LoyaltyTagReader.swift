#if canImport(CoreNFC) && os(iOS)
import CoreNFC
import Foundation

// Reads a venue's tap tag (the API's doc/LOYALTY.md, "Countersigns"): an NTAG 424 DNA whose link changes on every
// tap, `https://audiencekit.com/t?p=<picc>&c=<cmac>`. The phone reads the link and hands the two values to
// LoyaltyWallet.collectVisit; it never needs the tag's keys. An app can also take the same link as a universal link
// (LoyaltyTap(url:)) when the guest taps with the app closed. The same as the Kotlin SDK's LoyaltyTagReader.kt.

/// Asks the guest to hold their phone to the venue's tag and answers what the tag said.
public final class LoyaltyTagReader: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<LoyaltyTap, any Error>?
    private var session: NFCNDEFReaderSession?

    /// Whether this phone can read tags at all.
    public static var isAvailable: Bool { NFCNDEFReaderSession.readingAvailable }

    override public init() { super.init() }

    /// Shows the system's "hold near the tag" sheet with `prompt` and waits for one tap. Throws
    /// ``LoyaltyError/noProof`` when the tag isn't a venue's tap tag, and the system's error when the guest cancels.
    public func read(prompt: String) async throws -> LoyaltyTap {
        try await withCheckedThrowingContinuation { continuation in
            let session = NFCNDEFReaderSession(delegate: self, queue: nil, invalidateAfterFirstRead: true)
            session.alertMessage = prompt
            lock.withLock {
                self.continuation = continuation
                self.session = session
            }
            session.begin()
        }
    }

    public func readerSession(_: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        let tap = messages.flatMap(\.records).compactMap { $0.wellKnownTypeURIPayload() }
            .compactMap(LoyaltyTap.init(url:)).first
        finish(tap.map { .success($0) } ?? .failure(LoyaltyError.noProof))
    }

    public func readerSession(_: NFCNDEFReaderSession, didInvalidateWithError error: any Error) {
        finish(.failure(error))
    }

    public func readerSessionDidBecomeActive(_: NFCNDEFReaderSession) {}

    private func finish(_ result: Result<LoyaltyTap, any Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<LoyaltyTap, any Error>? in
            defer { continuation = nil; session = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
#endif
