import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

@Test func guestWifiJoinCodesMatchTheAPIs() {
    #expect(VenueGuestWifi.joinCode(ssid: "Bar Guest", password: "letmein123", security: .wpa, hidden: false)
            == "WIFI:T:WPA;S:Bar Guest;P:letmein123;;")
    #expect(VenueGuestWifi.joinCode(ssid: #"Bar; "Guest""#, password: #"a:b,c\d1234"#, security: .wpa, hidden: false)
            == #"WIFI:T:WPA;S:Bar\; \"Guest\";P:a\:b\,c\\d1234;;"#)
    #expect(VenueGuestWifi.joinCode(ssid: "Free", password: "ignored", security: .none, hidden: true)
            == "WIFI:T:nopass;S:Free;H:true;;")
    #expect(VenueGuestWifi(ssid: "Pony", password: nil, security: .none).joinCode == "WIFI:T:nopass;S:Pony;;")
}

@Test func guestWifiFollowsTheAPIsRules() {
    #expect(VenueGuestWifi.problem(ssid: " ", password: "", security: .none) != nil)
    #expect(VenueGuestWifi.problem(ssid: String(repeating: "x", count: 33), password: "", security: .none) != nil)
    #expect(VenueGuestWifi.problem(ssid: "Guest", password: "short", security: .wpa) != nil)
    #expect(VenueGuestWifi.problem(ssid: "Guest", password: "", security: .wep) != nil)
    #expect(VenueGuestWifi.problem(ssid: "Guest", password: "letmein123", security: .wpa) == nil)
    #expect(VenueGuestWifi.problem(ssid: "Guest", password: "", security: .none) == nil)
    #expect(VenueGuestWifi.Security.allCases.map(\.hasPassword) == [true, true, false])
    #expect(!VenueGuestWifi.Security.wep.label.isEmpty)
}

@Test func guestWifiReadsAndSavesThroughTheVenue() async throws {
    let saved = #"{"ssid":"Bar Guest","password":"letmein123","security":"WPA","hidden":false,"shown":true,"joinCode":"WIFI:T:WPA;S:Bar Guest;P:letmein123;;"}"#
    let stub = Stub { request in
        let body = String(data: request.body ?? Data(), encoding: .utf8) ?? ""
        if body.contains("updateVenue") {
            return .json(status: 200, body: #"{"data":{"updateVenue":{"venue":{"guestWifi":"# + (body.contains(#""ssid":"""#) ? "null" : saved) + "}}}}")
        }
        return .json(status: 200, body: #"{"data":{"venues":{"venue":{"guestWifi":"# + saved + "}}}}")
    }
    let client = VenueManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
    let wifi = try #require(try await client.guestWifi(venueID: "venue"))
    #expect(wifi == VenueGuestWifi(ssid: "Bar Guest", password: "letmein123", security: .wpa, shown: true))

    _ = try await client.setGuestWifi(venueID: "venue", ssid: " Bar Guest ", password: nil, security: .wpa, hidden: false, shown: true)
    var sent = try #require(stub.requests.last).jsonBody()
    var input = try #require((sent["variables"] as? [String: Any])?["input"] as? [String: Any])
    var fields = try #require((input["venue"] as? [String: Any])?["guestWifi"] as? [String: Any])
    #expect(input["id"] as? String == "venue")
    #expect(fields["ssid"] as? String == "Bar Guest")
    #expect(fields["password"] == nil)
    #expect(fields["security"] as? String == "WPA")

    _ = try await client.setGuestWifi(venueID: "venue", ssid: "Open", password: "dropped", security: .none, hidden: false, shown: false)
    sent = try #require(stub.requests.last).jsonBody()
    input = try #require((sent["variables"] as? [String: Any])?["input"] as? [String: Any])
    fields = try #require((input["venue"] as? [String: Any])?["guestWifi"] as? [String: Any])
    #expect(fields["password"] == nil)

    #expect(try await client.showGuestWifi(venueID: "venue", false)?.ssid == "Bar Guest")
    try await client.removeGuestWifi(venueID: "venue")
    sent = try #require(stub.requests.last).jsonBody()
    input = try #require((sent["variables"] as? [String: Any])?["input"] as? [String: Any])
    fields = try #require((input["venue"] as? [String: Any])?["guestWifi"] as? [String: Any])
    #expect(fields as? [String: String] == ["ssid": ""])
}
