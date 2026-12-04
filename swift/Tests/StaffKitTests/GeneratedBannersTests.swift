import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func session(_ stub: Stub) -> AudienceManagementSession {
    AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session)
}

@Test func generatingAVenueBannerAsksForTheVenueAndStyle() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"generateBanner":{"posterArt":{"id":"b1","kind":"BANNER","status":"GENERATING","orientation":"LANDSCAPE","url":null,"artistName":null,"error":null}}}}
        """#) }
    let art = try #require(try await VenueManagementClient(session: session(stub)).generateVenueBanner(venueID: "v1", hint: "  velvet "))
    #expect(art.isGenerating)
    #expect(art.banner)
    let body = try #require(stub.requests.last).jsonBody()
    let variables = body["variables"] as? [String: Any]
    #expect(variables?["type"] as? String == "VENUE")
    #expect(variables?["id"] as? String == "v1")
    #expect(variables?["hint"] as? String == "velvet")
    #expect((body["query"] as? String)?.contains("generateBanner") == true)
}

@Test func anEventsBannersLeaveItsPosterArtOut() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"events":{"event":{"id":"e1","posterArt":[
          {"id":"b2","kind":"BANNER","status":"READY","orientation":"LANDSCAPE","url":"https://cdn/b2.png","artistName":null,"error":null},
          {"id":"g1","kind":"BACKGROUND","status":"READY","orientation":"PORTRAIT","url":"https://cdn/g1.png","artistName":null,"error":null}]}}}}
        """#) }
    let banners = try await TalentManagementClient(session: session(stub)).eventBanners(eventID: "e1")
    #expect(banners.map(\.id) == ["b2"])
}

@Test func applyingABannerAnswersTheNewBannerURL() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"applyBanner":{"posterArt":{"id":"b2"},"venue":null,"event":{"id":"e1","bannerUrl":"https://cdn/b2.png"}}}}
        """#) }
    let url = try await TalentManagementClient(session: session(stub)).applyEventBanner(artID: "b2")
    #expect(url == "https://cdn/b2.png")
    #expect((try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any])?["id"] as? String == "b2")
}

@Test func postersNeverUseAPageBanner() {
    let pack = SharePack(link: nil, title: "Disco", when: "", place: "", performers: [], art: [], bannerUrl: nil)
        .with(art: [SharePack.Art(id: "b1", kind: "BANNER", status: "READY", orientation: "LANDSCAPE", url: "https://cdn/b1.png", artistName: nil),
                    SharePack.Art(id: "b2", kind: "BANNER", status: "GENERATING", orientation: "LANDSCAPE", url: nil, artistName: nil)])
    #expect(pack.backgrounds.isEmpty)
    #expect(pack.art.isEmpty)
    #expect(pack.pending.isEmpty)
}
