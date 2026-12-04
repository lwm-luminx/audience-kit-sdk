#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
import Foundation
import Testing
@testable import StaffKitCore

/// ASWebAuthenticationSession calls its completion on a queue of its own (on the Mac, the SafariLaunchAgent XPC
/// queue). Velvet 1.0 (1648) trapped there because the handler was main-actor isolated. The handler must run from any
/// queue and resume the waiting sign-in once.
@Test func theCompletionRunsOffTheMainActorAndResumesOnce() async throws {
    let url = try #require(URL(string: "audiencekit-apple://callback?code=c"))
    let received: URL = try await withCheckedThrowingContinuation { continuation in
        let handler = WebAuthenticationRun.completion(WebAuthenticationRun.ResumeOnce(continuation))
        let queue = DispatchQueue(label: "com.apple.NSXPCConnection.test")
        queue.async {
            handler(url, nil)
            // A session that fails to start can call its completion too: ignored.
            handler(nil, CocoaError(.userCancelled))
        }
    }
    #expect(received == url)
}

@Test func aCompletionWithNothingSaysSo() async {
    await #expect(throws: WebAuthenticationRun.Failure.self) {
        let _: URL = try await withCheckedThrowingContinuation { continuation in
            let handler = WebAuthenticationRun.completion(WebAuthenticationRun.ResumeOnce(continuation))
            DispatchQueue.global().async { handler(nil, nil) }
        }
    }
}
#endif
