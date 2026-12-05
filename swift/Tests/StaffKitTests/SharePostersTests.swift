import Foundation
import Testing
import AudienceKit
import StaffKitCore
import StaffKitServices

private func backstage(_ stub: Stub) -> TalentManagementClient {
    TalentManagementClient(session: AudienceManagementSession(baseURL: stub.baseURL, credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)), session: stub.session))
}

@Test func eventShareCarriesTheSignedLinkCutOutsAndFinishedArt() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"shareLink":{"url":"https://hotmess.social/events/e1?e=v3.abc"},
         "events":{"event":{"id":"e1","name":"Karaoke at PAX","startAt":"2026-10-31T04:00:00Z","bannerUrl":null,
          "venue":{"name":"PAX","venue":{"id":"v1","tickets":{"cover":{"timeZone":"America/Los_Angeles"}}}},
          "people":{"lineup":{"nodes":[{"id":"p1","name":"Anya","posterCutoutUrl":"https://cdn/anya.png"},{"id":"p2","name":"Darcy","posterCutoutUrl":null}]}},
          "posterArt":[{"id":"a1","kind":"BACKGROUND","status":"READY","orientation":"SQUARE","url":"https://cdn/sq.png","artistName":null},
                       {"id":"a2","kind":"BACKGROUND","status":"READY","orientation":"PORTRAIT","url":"https://cdn/tall.png","artistName":null}]}}}}
        """#) }
    let pack = try #require(try await backstage(stub).eventShare(id: "e1"))
    #expect(pack.link?.absoluteString == "https://hotmess.social/events/e1?e=v3.abc")
    #expect(pack.when == "Fri, Oct 30 · 9 PM")
    #expect(pack.billing == "with Anya · Darcy")
    #expect(pack.background(for: "PORTRAIT")?.id == "a2")
    #expect(pack.background(for: "LANDSCAPE")?.id == "a1")
    #expect(pack.artistPoster == nil)
    #expect(pack.caption() == "Karaoke at PAX\nFri, Oct 30 · 9 PM · PAX\nwith Anya · Darcy\nhttps://hotmess.social/events/e1?e=v3.abc")
    let variables = try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any]
    #expect(variables?["path"] as? String == "/events/e1")
}

@Test func aTroupeOnAnEventsLineupStandsAsItsMembersBilledAsTheTroupe() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"shareLink":null,
         "events":{"event":{"id":"e1","name":"Coven Night","startAt":"2026-10-31T04:00:00Z","bannerUrl":null,
          "venue":{"name":"PAX","venue":{"id":"v1","tickets":null}},
          "people":{"lineup":{"nodes":[
            {"id":"t1","name":"The Coven","posterCutoutUrl":"https://cdn/group.png","members":[
              {"id":"m1","name":"Jinx","posterCutoutUrl":"https://cdn/jinx.png"},
              {"id":"m2","name":"Hex","posterCutoutUrl":null}]},
            {"id":"t2","name":"Duo Only Group Shot","posterCutoutUrl":"https://cdn/duo.png","members":[
              {"id":"m3","name":"Pip","posterCutoutUrl":null}]},
            {"id":"m1","name":"Jinx","posterCutoutUrl":"https://cdn/jinx.png","members":[]},
            {"id":"p1","name":"Anya","posterCutoutUrl":"https://cdn/anya.png","members":[]}]}},
          "posterArt":[]}}}}
        """#) }
    let pack = try #require(try await backstage(stub).eventShare(id: "e1"))
    #expect(pack.performers.map(\.id) == ["m1", "m2", "t2", "p1"])
    #expect(pack.performers.map(\.billedAs) == ["The Coven", "The Coven", "Duo Only Group Shot", "Anya"])
    #expect(pack.billing == "with The Coven · Duo Only Group Shot · Anya")
    let query = try #require(stub.requests.last).jsonBody()["query"] as? String
    #expect(query?.contains("members {") == true)
}

@Test func aTroupeStandsAsItsMembersAndAnArtistPosterTakesOver() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"shareLink":null,"people":{"person":{"id":"t1","name":"The Coven","posterCutoutUrl":null,"bannerUrl":null,
          "members":[{"id":"m1","name":"Jinx","posterCutoutUrl":"https://cdn/jinx.png"}],
          "posterArt":[{"id":"a3","kind":"COMMISSIONED","status":"READY","orientation":"PORTRAIT","url":"https://cdn/art.png","artistName":"Kiki"},
                       {"id":"a4","kind":"BACKGROUND","status":"GENERATING","orientation":"PORTRAIT","url":null,"artistName":null}]}}}}
        """#) }
    let pack = try #require(try await backstage(stub).personShare(id: "t1"))
    #expect(pack.performers.map(\.id) == ["m1"])
    #expect(pack.artistPoster?.artistName == "Kiki")
    #expect(pack.art.map(\.id) == ["a3"])
    #expect(pack.link == nil)
    #expect(pack.caption() == "The Coven\nwith Jinx")
}

@Test func theStudioGetsEveryUsableHeadshotTheVenuesPhotosAndWhatsStillGenerating() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"shareLink":null,
         "events":{"event":{"id":"e1","name":"Drag Bingo","startAt":"2026-10-31T04:00:00Z","bannerUrl":null,
          "venue":{"name":"PAX","venue":{"id":"v1","tickets":null,"screenBackdrops":[
            {"url":"https://cdn/bar.jpg","source":"banner","hasText":false,"focalPoint":{"x":0.4,"y":0.3},"faces":[]},
            {"url":"https://cdn/flyer.jpg","source":"instagram","hasText":true,"focalPoint":null,"faces":[]},
            {"url":"https://cdn/stage.jpg","source":"google","hasText":null,"focalPoint":null,"faces":[]}]}},
          "people":{"lineup":{"nodes":[
            {"id":"p1","name":"Anya","posterCutoutUrl":"https://cdn/a1.png","headshots":[
              {"usable":true,"cutoutUrl":"https://cdn/a1.png"},{"usable":false,"cutoutUrl":"https://cdn/a2.png"},
              {"usable":true,"cutoutUrl":"https://cdn/a3.png"}]},
            {"id":"p2","name":"Darcy","posterCutoutUrl":"https://cdn/d1.png","headshots":[]}]}},
          "posterArt":[{"id":"g1","kind":"BACKGROUND","status":"GENERATING","orientation":"PORTRAIT","url":null,"artistName":null,"error":null}]}}}}
        """#) }
    let pack = try #require(try await backstage(stub).eventShare(id: "e1"))
    #expect(pack.subjectType == "EVENT")
    #expect(pack.subjectID == "e1")
    #expect(pack.performers[0].cutouts == ["https://cdn/a1.png", "https://cdn/a3.png"])
    #expect(pack.performers[1].cutouts == ["https://cdn/d1.png"])
    #expect(pack.venuePhotos.map(\.url) == ["https://cdn/bar.jpg", "https://cdn/stage.jpg"])
    #expect(pack.venuePhotos.first?.focus.focalPoint?.x == 0.4)
    #expect(pack.art.isEmpty)
    #expect(pack.pending.map(\.id) == ["g1"])

    let done = pack.with(art: [SharePack.Art(id: "g1", kind: "BACKGROUND", status: "READY", orientation: "PORTRAIT",
                                             url: "https://cdn/g1.png", artistName: nil)])
    #expect(done.pending.isEmpty)
    #expect(done.backgrounds.map(\.id) == ["g1"])
    #expect(done.venuePhotos.count == 2)
}

@Test func generatingABackgroundAsksForTheSubjectAndShape() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"generatePosterBackground":{"posterArt":{"id":"g2","kind":"BACKGROUND","status":"GENERATING","orientation":"SQUARE","url":null,"artistName":null,"error":null}}}}
        """#) }
    let art = try #require(try await backstage(stub).generatePosterBackground(subjectType: "PERSON", id: "p1", orientation: "SQUARE", hint: "  pink neon "))
    #expect(art.isGenerating)
    let body = try #require(stub.requests.last).jsonBody()
    let variables = body["variables"] as? [String: Any]
    #expect(variables?["type"] as? String == "PERSON")
    #expect(variables?["id"] as? String == "p1")
    #expect(variables?["orientation"] as? String == "SQUARE")
    #expect(variables?["hint"] as? String == "pink neon")
    #expect((body["query"] as? String)?.contains("generatePosterBackground") == true)
}

@Test func pollingReadsAPerformersArtWithFailures() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"people":{"person":{"id":"p1","posterArt":[
          {"id":"g3","kind":"BACKGROUND","status":"FAILED","orientation":"PORTRAIT","url":null,"artistName":null,"error":"Model refused"}]}}}}
        """#) }
    let art = try await backstage(stub).posterArt(subjectType: "PERSON", id: "p1")
    #expect(art.first?.error == "Model refused")
    #expect(art.first?.isReady == false)
    #expect(art.first?.isGenerating == false)
}

@Test func aPerformersTipPosterGetsTheirTipLinksHomeVenueAndAPlainBanner() async throws {
    let stub = Stub { request in
        let query = (try? request.jsonBody()["query"] as? String) ?? ""
        if query.contains("BackstageTipLinks") {
            return .json(status: 200, body: #"""
                {"data":{"people":{"person":{"id":"p1","avatarUrl":"https://cdn/anya.jpg","tipping":{"options":[
                  {"provider":"cashapp","handle":"$anya","url":"https://cash.app/$anya"},
                  {"provider":"venmo","handle":"anya-b","url":"https://venmo.com/anya-b"},
                  {"provider":"paypal","handle":"anya","url":null}]}}}}}
                """#)
        }
        if query.contains("BackstageHomeVenuePhotos") {
            return .json(status: 200, body: #"""
                {"data":{"people":{"person":{"id":"p1","venues":{"home":{"id":"v1","name":"PAX","screenBackdrops":[
                  {"url":"https://cdn/flyer.jpg","source":"instagram","hasText":true,"focalPoint":null,"faces":[]},
                  {"url":"https://cdn/bar.jpg","source":"banner","hasText":false,"focalPoint":null,"faces":[]}]}}}}}}
                """#)
        }
        return .json(status: 200, body: #"""
            {"data":{"shareLink":null,"people":{"person":{"id":"p1","name":"Anya","posterCutoutUrl":null,"headshots":[],
              "bannerUrl":null,"members":[],"posterArt":[]}}}}
            """#)
    }
    let pack = try #require(try await backstage(stub).personShare(id: "p1"))
    #expect(pack.tips == [SharePack.Tip(provider: "Cash App", handle: "$anya", url: "https://cash.app/$anya"),
                          SharePack.Tip(provider: "Venmo", handle: "@anya-b", url: "https://venmo.com/anya-b")])
    #expect(pack.photoUrl == "https://cdn/anya.jpg")
    #expect(pack.homeVenueName == "PAX")
    #expect(pack.tipBannerUrl == "https://cdn/bar.jpg")
    let painted = pack.with(art: [SharePack.Art(id: "b1", kind: "BACKGROUND", status: "READY", orientation: "PORTRAIT",
                                                url: "https://cdn/painted.png", artistName: nil)])
    #expect(painted.tipBannerUrl == "https://cdn/painted.png")
    #expect(painted.tips.count == 2)
}

@Test func venueShareIsTheVenuesOwnPosterWithItsPhotosAndLink() async throws {
    let stub = Stub { _ in .json(status: 200, body: #"""
        {"data":{"shareLink":{"url":"https://hotmess.social/venues/v1?e=v3.abc"},
         "venues":{"venue":{"id":"v1","name":"PAX","bannerUrl":"https://cdn/banner.jpg","locale":{"name":"Seattle"},
          "screenBackdrops":[{"url":"https://cdn/bar.jpg","source":"OWN","hasText":false,"focalPoint":null,"faces":[]},
                             {"url":"https://cdn/menu.jpg","source":"OWN","hasText":true,"focalPoint":null,"faces":[]}],
          "posterArt":[{"id":"a1","kind":"COMMISSIONED","status":"READY","orientation":"PORTRAIT","url":"https://cdn/mine.jpg","artistName":null},
                       {"id":"a2","kind":"BACKGROUND","status":"GENERATING","orientation":"PORTRAIT","url":null,"artistName":null}]}}}}
        """#) }
    let pack = try #require(try await backstage(stub).venueShare(id: "v1"))
    #expect(pack.subjectType == "VENUE")
    #expect(pack.subjectID == "v1")
    #expect(pack.title == "PAX")
    #expect(pack.place == "Seattle")
    #expect(pack.performers.isEmpty)
    #expect(pack.venuePhotos.map(\.url) == ["https://cdn/bar.jpg"])
    #expect(pack.artistPoster?.id == "a1")
    #expect(pack.pending.map(\.id) == ["a2"])
    #expect(pack.caption() == "PAX\nSeattle\nhttps://hotmess.social/venues/v1?e=v3.abc")
    let variables = try #require(stub.requests.last).jsonBody()["variables"] as? [String: Any]
    #expect(variables?["path"] as? String == "/venues/v1")
}
