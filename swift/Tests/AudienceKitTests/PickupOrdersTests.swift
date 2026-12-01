@testable import AudienceCore
import Foundation
import Testing
@testable import AudienceKit

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let pickupAudienceID = "00000000-0000-4000-8000-000000000042"

private func pickupClient(_ stub: Stub) -> AudienceKitClient {
    let endpoint = URL(string: GraphQLEndpoint.consumer.path(audienceID: pickupAudienceID), relativeTo: stub.baseURL)!
        .absoluteURL
    let store = InMemoryCredentialStore(credential: Credential(token: "session-token", userId: "u-1",
                                                               audienceId: pickupAudienceID, role: "member",
                                                               endpoint: endpoint))
    let configuration = AudienceKitConfiguration(baseURL: stub.baseURL, audienceID: pickupAudienceID)
    return AudienceKitClient(configuration: configuration, credentialStore: store, session: stub.session)
}

private extension RecordedRequest {
    var operationName: String? { (try? jsonBody())?["operationName"] as? String }
    var variables: [String: Any] { ((try? jsonBody())?["variables"] as? [String: Any]) ?? [:] }
}

private let readyJSON = """
{"id":"o-1","number":"42","label":"Jamie R.","items":"2 drinks","pickupPoint":"the patio bar","status":"ready",
 "readyAt":"2026-11-30T23:01:30Z","createdAt":"2026-11-30T22:50:00.123Z"}
"""

@Suite struct PickupOrdersTests {
    @Test func listsTheOrdersTheyFollowTonight() async throws {
        let waiting = #"{"id":"o-2","number":"7","label":"Jamie R.","items":null,"pickupPoint":null,"status":"waiting","readyAt":null,"createdAt":null}"#
        let stub = Stub { _ in
            .json(status: 200, body: #"{"data":{"venues":{"venue":{"myPickupOrders":["# + waiting + "," + readyJSON + "]}}}}")
        }

        let orders = try await pickupClient(stub).myPickupOrders(venueID: "v-1")

        #expect(orders.map(\.number) == ["7", "42"])
        #expect(orders[0].status == .waiting)
        #expect(orders[0].statusLine == "Waiting for the bar to start it")
        #expect(orders[1].statusLine == "Ready! Pick it up at the patio bar")
        #expect(orders[1].readyAt != nil)
        #expect(orders[1].createdAt != nil)
        #expect(orders.allSatisfy { $0.isOpen })
        let request = try #require(stub.requests.first)
        #expect(request.operationName == "MyPickupOrders")
        #expect(request.variables["id"] as? String == "v-1")
    }

    @Test func followsAndStopsFollowingByNumber() async throws {
        let stub = Stub { _ in .json(status: 200, body: #"{"data":{"followPickupOrder":{"order":"# + readyJSON + "}}}") }
        let client = pickupClient(stub)

        let order = try await client.followPickupOrder(venueID: "v-1", number: "42")
        try await client.unfollowPickupOrder(venueID: "v-1", number: "42")

        #expect(order.label == "Jamie R.")
        #expect(stub.requests.map(\.operationName) == ["FollowPickupOrder", "FollowPickupOrder"])
        #expect(stub.requests.map { $0.variables["leave"] as? Bool } == [false, true])
        #expect(stub.requests.first?.variables["number"] as? String == "42")
    }

    @Test func readsAnUnknownStatusAsBeingMadeAndNormalizesNumbers() throws {
        let json = #"{"id":"o-3","number":"9","status":"sent_to_kitchen"}"#
        let order = try JSONDecoder().decode(PickupOrder.self, from: Data(json.utf8))
        #expect(order.status == .making)
        #expect(order.pickupPlace == "the bar")
        #expect(PickupOrder.normalizedNumber(" #42a ") == "42A")
        #expect(PickupOrder.normalizedNumber("  ") == nil)
        #expect(PickupOrder.normalizedNumber(String(repeating: "1", count: 13)) == nil)
    }
}
