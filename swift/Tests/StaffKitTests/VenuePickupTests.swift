import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func pickupClient(_ handler: @escaping @Sendable (String) -> String) -> (VenueManagementClient, Stub) {
    let stub = Stub { request in
        .json(status: 200, body: handler(String(data: request.body ?? Data(), encoding: .utf8) ?? ""))
    }
    let client = VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
    return (client, stub)
}

@Test func pickupBoardReadsReadyMakingAndBanners() async throws {
    let (client, _) = pickupClient { _ in
        #"{"data":{"venues":{"venue":{"pickupBoard":{"active":true,"orderUrl":"https://order.example.com/rr","pickupPoint":"the bar","ready":[{"id":"o1","number":"42","label":"Jamie R.","items":"drinks","pickupPoint":"the main bar","status":"ready","readyAt":"2026-11-30T22:40:00.123Z","followed":true}],"making":[{"id":"o2","number":"43","label":"Table 7","items":null,"pickupPoint":null,"status":"making","readyAt":null,"followed":false}],"banners":[{"id":"o1","number":"42","label":"Jamie R.","items":"drinks","pickupPoint":"the main bar","status":"ready","readyAt":"2026-11-30T22:40:00Z","followed":true}]}}}}}"#
    }
    let board = try #require(try await client.pickupBoard(venueID: "venue"))
    #expect(board.active)
    #expect(board.orderURL?.absoluteString == "https://order.example.com/rr")
    #expect(board.ready.first?.number == "42")
    #expect(board.ready.first?.readyAt != nil)
    #expect(board.making.first?.status == .making)
    #expect(board.banners.first?.bannerHeadline == "Jamie R., your drinks are ready")
}

@Test func bannerHeadlineWithoutANameOrItems() {
    #expect(VenuePickupOrder(id: "o", number: "7").bannerHeadline == "Your order is ready")
    #expect(VenuePickupOrder(id: "o", number: "7", label: "Table 4", items: "nachos").bannerHeadline == "Table 4, your nachos are ready")
}

@Test func anOlderServerHasNoPickupBoard() async throws {
    let (client, _) = pickupClient { _ in #"{"errors":[{"message":"Field 'pickupBoard' doesn't exist on type 'Venue'"}]}"# }
    #expect(try await client.pickupBoard(venueID: "venue") == nil)
    #expect(try await client.menuItems(venueID: "venue").isEmpty)
}

@Test func markingReadyByNumberSendsTheDetails() async throws {
    let (client, _) = pickupClient { body in
        let sent = body.contains("markPickupOrderReady") && body.contains(#""number":"42""#)
            && body.contains(#""label":"Jamie Rivera""#) && !body.contains(#""pickupPoint":"#)
        guard sent else { return #"{"errors":[{"message":"unexpected request"}]}"# }
        return #"{"data":{"markPickupOrderReady":{"order":{"id":"o1","number":"42","label":"Jamie R.","items":null,"pickupPoint":null,"status":"ready","readyAt":"2026-11-30T22:40:00Z","followed":false}}}}"#
    }
    let order = try await client.markPickupOrderReady(venueID: "venue", number: "42", label: "Jamie Rivera")
    #expect(order.label == "Jamie R.")
    #expect(order.status == .ready)
}
