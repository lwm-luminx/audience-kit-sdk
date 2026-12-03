import Foundation
import Testing
import AudienceKit
@testable import StaffKitCore
@testable import StaffKitServices

private func venueClient(_ stub: Stub) -> VenueManagementClient {
    VenueManagementClient(
        session: AudienceManagementSession(
            baseURL: stub.baseURL,
            credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)),
            session: stub.session
        )
    )
}

private let sampleSlideJSON = #"{"id":"sl1","kind":"STILL","current":true,"imageUrl":"https://cdn/s1.jpg","videoUrl":null,"videoContentType":null,"muted":true,"startsOn":"2026-10-01","endsOn":"2026-12-01","event":{"id":"e1","name":"Drag Bingo"}}"#
private let sampleSlideshowJSON = #"{"id":"ss1","name":"Default posters","default":true,"slides":[\#(sampleSlideJSON),{"id":"sl2","kind":"VIDEO","current":false,"imageUrl":null,"videoUrl":"https://cdn/v.mp4","videoContentType":"video/mp4","muted":false,"startsOn":null,"endsOn":null,"event":null},{"id":"sl3","kind":"UPCOMING_POSTERS","current":true,"imageUrl":null,"videoUrl":null,"videoContentType":null,"muted":true,"startsOn":null,"endsOn":null,"event":null}]}"#
private let sampleDisplayJSON = #"{"id":"d1","name":"Bar TV","kind":"APPLE_TV","off":false,"nowPlaying":true,"deviceKey":"main","lastSeenAt":"2026-11-22T20:00:00Z","ranking":[{"type":"BOARD","slideshowId":"ss1","slideId":null,"seconds":null,"photos":true,"chatSize":"LARGE"},{"type":"SLIDESHOW","slideshowId":"ss1","slideId":"sl1","seconds":15,"photos":false,"chatSize":"MEDIUM"},{"type":"CHAT","slideshowId":null,"slideId":null,"seconds":null,"photos":false,"chatSize":"SMALL"}],"slideshows":[\#(sampleSlideshowJSON)]}"#

@Suite struct VenueDisplaysAndGroupsTests {
    @Test func screenTypesChatSizesSlidesAndDisplayHelpers() throws {
        #expect(StaffVenueDisplay.Screen.allCases.count == 10)
        for screen in StaffVenueDisplay.Screen.allCases {
            #expect(screen.id == screen.rawValue)
            #expect(!screen.title.isEmpty && !screen.summary.isEmpty)
        }
        #expect(StaffVenueDisplay.Screen.available(onKind: "APPLE_TV").contains(.karaoke))
        #expect(!StaffVenueDisplay.Screen.available(onKind: "AIRPLAY").contains(.karaoke))

        #expect(StaffVenueDisplay.ChatSize.allCases.map(\.scale) == [0.85, 1.0, 1.2, 1.45])
        #expect(StaffVenueDisplay.ChatSize.allCases.map(\.title) == ["Small", "Medium", "Large", "Extra large"])
        #expect(StaffVenueDisplay.ChatSize.extraLarge.id == "EXTRA_LARGE")

        let fixedSlide = StaffVenueDisplay.Entry(type: .slideshow, slideshowId: "ss1", slideId: "sl1", seconds: 10).input
        #expect(fixedSlide == .object(["type": .string("SLIDESHOW"), "slideshowId": .string("ss1"), "slideId": .string("sl1")]))
        let rotating = StaffVenueDisplay.Entry(type: .slideshow, slideshowId: "ss1", seconds: 12).input
        #expect(rotating == .object(["type": .string("SLIDESHOW"), "slideshowId": .string("ss1"), "seconds": .int(12)]))
        let chatWall = StaffVenueDisplay.Entry(type: .chat, chatSize: .large).input
        #expect(chatWall == .object(["type": .string("CHAT"), "chatSize": .string("LARGE")]))
        let plain = StaffVenueDisplay.Entry(type: .pickup).input
        #expect(plain == .object(["type": .string("PICKUP")]))

        let unknownEntry = try JSONDecoder().decode(
            StaffVenueDisplay.Entry.self,
            from: Data(#"{"type":"FUTURE_SCREEN","chatSize":"HUGE"}"#.utf8)
        )
        #expect(unknownEntry.type == .board && unknownEntry.chatSize == .medium)

        let display = try JSONDecoder().decode(StaffVenueDisplay.self, from: Data(sampleDisplayJSON.utf8))
        #expect(display.kindTitle == "Apple TV")
        #expect(StaffVenueDisplay(id: "2", name: "Mac", kind: "MAC_SCREEN").kindTitle == "Mac screen")
        #expect(StaffVenueDisplay(id: "3", name: "Air", kind: "AIRPLAY").kindTitle == "AirPlay")
        #expect(StaffVenueDisplay(id: "4", name: "Cast", kind: "CHROMECAST").kindTitle == "Chromecast")
        #expect(StaffVenueDisplay(id: "5", name: "Other", kind: "HDMI").kindTitle == "Screen")
        #expect(display.screenTypes.contains(.karaoke))
        #expect(display.slideshow(for: display.ranking[0])?.id == "ss1")
        #expect(display.slideshow(for: StaffVenueDisplay.Entry(type: .board))?.id == "ss1")

        let slideshow = try #require(display.slideshows.first)
        #expect(slideshow.current.map(\.id) == ["sl1", "sl3"])
        #expect(slideshow.slides[0].title == "Poster: Drag Bingo")
        #expect(slideshow.slides[1].isVideo && slideshow.slides[1].title == "Video")
        #expect(slideshow.slides[2].isUpcomingPosters && slideshow.slides[2].title == "Upcoming event posters")
        #expect(StaffVenueSlide(id: "s4", kind: StaffVenueSlide.still).title == "Picture")
    }

    @Test func displaySlideshowGroupAndSnapshotClientMutations() async throws {
        let groupJSON = #"{"id":"g1","name":"Bar TVs","off":false,"nowPlaying":true,"displayIds":["d1"],"ranking":[{"type":"BOARD","slideshowId":null,"slideId":null,"seconds":null,"photos":true,"chatSize":"MEDIUM"}],"slideshows":[\#(sampleSlideshowJSON)]}"#
        let stub = Stub { request in
            let query = ((try? request.jsonBody())?["query"] as? String) ?? ""
            if query.contains("StaffVenueDisplays(") {
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"displays":[\#(sampleDisplayJSON)]}}}}"#)
            }
            if query.contains("StaffVenueSlideshows(") {
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"slideshows":[\#(sampleSlideshowJSON)]}}}}"#)
            }
            if query.contains("registerVenueDisplay") {
                return .json(status: 200, body: #"{"data":{"registerVenueDisplay":{"display":\#(sampleDisplayJSON)}}}"#)
            }
            if query.contains("updateVenueDisplay") {
                return .json(status: 200, body: #"{"data":{"updateVenueDisplay":{"display":\#(sampleDisplayJSON)}}}"#)
            }
            if query.contains("deleteVenueDisplay(") {
                return .json(status: 200, body: #"{"data":{"deleteVenueDisplay":{"id":"d1"}}}"#)
            }
            if query.contains("saveVenueSlideshow") {
                return .json(status: 200, body: #"{"data":{"saveVenueSlideshow":{"slideshow":\#(sampleSlideshowJSON)}}}"#)
            }
            if query.contains("deleteVenueSlideshow") {
                return .json(status: 200, body: #"{"data":{"deleteVenueSlideshow":{"id":"ss1"}}}"#)
            }
            if query.contains("saveVenueSlide") {
                return .json(status: 200, body: #"{"data":{"saveVenueSlide":{"slideshow":\#(sampleSlideshowJSON)}}}"#)
            }
            if query.contains("removeVenueSlide") {
                return .json(status: 200, body: #"{"data":{"removeVenueSlide":{"slideshow":\#(sampleSlideshowJSON)}}}"#)
            }
            if query.contains("reorderVenueSlides") {
                return .json(status: 200, body: #"{"data":{"reorderVenueSlides":{"slideshow":\#(sampleSlideshowJSON)}}}"#)
            }
            if query.contains("StaffVenueDisplayGroups") {
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"displayGroups":[\#(groupJSON)]}}}}"#)
            }
            if query.contains("saveVenueDisplayGroup") {
                return .json(status: 200, body: #"{"data":{"saveVenueDisplayGroup":{"group":\#(groupJSON)}}}"#)
            }
            if query.contains("deleteVenueDisplayGroup") {
                return .json(status: 200, body: #"{"data":{"deleteVenueDisplayGroup":{"id":"g1"}}}"#)
            }
            return .json(status: 200, body: #"""
            {"data":{"me":{"cover":{"doorVenues":{"nodes":[{
              "id":"v1","name":"Velvet","description":null,"point":"POINT(-122.3 47.6)","photoUrl":null,
              "locale":{"id":"l1","name":"Seattle"},
              "tickets":{"cover":{"canWorkDoor":true,"timeZone":"America/Los_Angeles","from":"21:00","until":"02:00","door":{"night":"2026-11-22","paidCount":4,"checkedInCount":3,"gross":{"cents":4000,"currency":"usd"}}}},
              "ping":{"count":7},"bannerUrl":null,"bannerPhotos":[{"url":"https://cdn/b.jpg"}],
              "profile":{"address":"1 Pike","phone":null,"website":"https://velvet.example","socialLinks":{"nodes":[]}},
              "activity":null,"upcomingEvents":{"upcoming":{"nodes":[]}}
            }]}}}}}
            """#)
        }

        let client = venueClient(stub)
        #expect(try await client.venueDisplays(venueID: "v1").map(\.id) == ["d1"])
        #expect(try await client.venueSlideshows(venueID: "v1").map(\.id) == ["ss1"])
        #expect(try await client.registerVenueDisplay(name: "Bar TV", kind: "APPLE_TV", deviceKey: "main").id == "d1")
        #expect(try await client.updateVenueDisplay(id: "d1", name: "Patio TV", off: false, nowPlaying: true,
                                                    ranking: StaffVenueDisplay.defaultRanking).id == "d1")
        try await client.deleteVenueDisplay(id: "d1")
        #expect(try await client.saveVenueSlideshow(id: "ss1", venueID: "v1", name: "Tonight").id == "ss1")
        try await client.deleteVenueSlideshow(id: "ss1")

        let draft = VenueManagementClient.VenueSlideDraft(
            id: "sl1", slideshowID: "ss1", kind: "STILL", photo: "https://cdn/p.jpg",
            eventID: "e1", roomFileID: "rf1", muted: true, startsOn: "2026-11-01", endsOn: nil
        )
        #expect(try await client.saveVenueSlide(draft).id == "ss1")
        #expect(try await client.removeVenueSlide(id: "sl1").id == "ss1")
        #expect(try await client.reorderVenueSlides(slideshowID: "ss1", ids: ["sl3", "sl1"]).id == "ss1")

        let groups = try await client.venueDisplayGroups(venueID: "v1")
        #expect(groups.first?.showsLine == "Board")
        #expect(StaffVenueDisplayGroup(id: "g2", name: "Off", off: true).showsLine == "Off (logo only)")
        #expect(StaffVenueDisplayGroup.of("d1", in: groups)?.id == "g1")
        #expect(try await client.saveVenueDisplayGroup(id: "g1", venueID: "v1", name: "Bar TVs", off: false,
                                                       nowPlaying: true, ranking: StaffVenueDisplay.defaultRanking).id == "g1")
        try await client.deleteVenueDisplayGroup(id: "g1")
        #expect(try await client.assignVenueDisplay(id: "d1", toGroup: "g1").id == "d1")
        #expect(try await client.assignVenueDisplay(id: "d1", toGroup: nil).id == "d1")

        let snapshots = try await client.venueSnapshots()
        let restored = try #require(snapshots.first?.venue)
        #expect(restored.id == "v1" && restored.door?.paidCount == 4 && restored.pingCount == 7)

        // Subscription event decoding.
        let okData = Data(#"{"data":{"venueDisplay":\#(sampleDisplayJSON)}}"#.utf8)
        if case .display(let d)? = VenueManagementClient.venueDisplayEvent(from: .result(okData)) {
            #expect(d.id == "d1")
        } else {
            Issue.record("Expected display event")
        }
        let refusedData = Data(#"{"data":null,"errors":[{"message":"Forbidden"}]}"#.utf8)
        if case .rejected? = VenueManagementClient.venueDisplayEvent(from: refusedData) {} else { Issue.record("Expected rejected") }
        if case .rejected? = VenueManagementClient.venueDisplayEvent(from: .rejected) {} else { Issue.record("Expected rejected") }
        if case .offline(let r)? = VenueManagementClient.venueDisplayEvent(from: .disconnected(reason: nil, reconnects: false)) {
            #expect(r == "Signed out")
        } else {
            Issue.record("Expected offline")
        }
        #expect(VenueManagementClient.venueDisplayEvent(from: .subscribed) == nil)
        #expect(VenueManagementClient.venueDisplayEvent(from: Data("not json".utf8)) == nil)
    }

    @Test func venueScreenLookQueriesMutationsAndThemeHelpers() async throws {
        for layout in StaffBoardLayout.allCases {
            #expect(layout.id == layout.rawValue && !layout.title.isEmpty && !layout.summary.isEmpty)
        }
        for side in StaffChatSide.allCases {
            #expect(side.id == side.rawValue && !side.title.isEmpty)
        }
        for font in StaffScreenTheme.Font.allCases {
            #expect(font.id == font.rawValue && !font.title.isEmpty)
        }
        for corner in StaffScreenTheme.Corner.allCases {
            #expect(corner.id == corner.rawValue && !corner.title.isEmpty)
        }
        #expect(StaffScreenTheme.Corner.topLeft.isTop && StaffScreenTheme.Corner.topLeft.isLeading)
        #expect(!StaffScreenTheme.Corner.bottomRight.isTop && !StaffScreenTheme.Corner.bottomRight.isLeading)

        for kind in StaffScreenLayout.Kind.allCases {
            #expect(kind.id == kind.rawValue && !kind.title.isEmpty && !kind.symbol.isEmpty)
            #expect(kind.startingSize.w > 0 && kind.startingSize.h > 0)
        }
        let unknownBlock = try JSONDecoder().decode(
            StaffScreenLayout.Block.self,
            from: Data(#"{"type":"HOLOGRAM","x":1,"y":2,"w":3,"h":4}"#.utf8)
        )
        #expect(unknownBlock.type == .posters && unknownBlock.id == "1,2")
        #expect(StaffScreenLayout(id: "L", name: "Empty", blocks: []).problem() == "Add at least one block.")

        let themeJSON = ##"{"accentColor":"#ff5500","secondColor":"#0055ff","backgroundColor":"#101018","textColor":"#ffffff","font":"ROUNDED","logoUrl":"https://cdn/logo.png","logoCorner":"TOP_LEFT","overlayUrl":null,"custom":true}"##
        let layoutJSON = #"{"id":"L1","name":"Wide","columns":12,"rows":8,"blocks":[{"type":"LINEUP","x":0,"y":0,"w":6,"h":8},{"type":"CHAT","x":6,"y":0,"w":6,"h":8}]}"#
        let stub = Stub { request in
            let query = ((try? request.jsonBody())?["query"] as? String) ?? ""
            if query.contains("StaffVenueScreenLook") {
                let id = ((try? request.jsonBody())?["variables"] as? [String: Any])?["id"] as? String
                if id == "missing" { return .json(status: 200, body: #"{"data":{"venues":{"venue":null}}}"#) }
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"screenTheme":\#(themeJSON),"screenLayouts":[\#(layoutJSON)],"displays":[{"id":"d1","ranking":[{"layout":"CUSTOM","chatSide":"LEFT","layoutId":"L1"}]}]}}}}"#)
            }
            if query.contains("StaffVenueOpenSafetyAlert") {
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"openSafetyAlert":true}}}}"#)
            }
            if query.contains("StaffVenueGroupStyles") {
                return .json(status: 200, body: #"{"data":{"venues":{"venue":{"displayGroups":[{"id":"g1","ranking":[{"layout":"SPOTLIGHT","chatSide":"RIGHT","layoutId":null}]}]}}}}"#)
            }
            if query.contains("saveVenueScreenTheme") {
                return .json(status: 200, body: #"{"data":{"saveVenueScreenTheme":{"theme":\#(themeJSON)}}}"#)
            }
            if query.contains("saveVenueScreenLayout") {
                return .json(status: 200, body: #"{"data":{"saveVenueScreenLayout":{"layout":\#(layoutJSON)}}}"#)
            }
            return .json(status: 200, body: #"{"data":{"deleteVenueScreenLayout":{"id":"L1"}}}"#)
        }

        let client = venueClient(stub)
        let look = try await client.venueScreenLook(venueID: "v1", displayID: "d1")
        #expect(look.theme.font == .rounded && look.theme.custom)
        #expect(look.layout(id: "L1")?.name == "Wide")
        #expect(look.styles.first?.layout == .custom)
        #expect(try await client.venueScreenLook(venueID: "missing") == .standard)
        #expect(try await client.venueOpenSafetyAlert(venueID: "v1"))
        #expect(try await client.venueDisplayGroupStyles(venueID: "v1", groupID: "g1").first?.layout == .spotlight)

        let savedTheme = try await client.saveVenueScreenTheme(
            venueID: "v1",
            .init(accentColor: "#ff5500", secondColor: "#0055ff", backgroundColor: "#101018",
                  textColor: "#ffffff", font: .rounded, logoCorner: .topLeft, logo: "https://cdn/logo.png", overlay: "")
        )
        #expect(savedTheme.accentColor == "#ff5500")

        let savedLayout = try await client.saveVenueScreenLayout(
            id: "L1", venueID: "v1", name: "Wide", columns: 12, rows: 8,
            blocks: [.init(type: .lineup, x: 0, y: 0, w: 6, h: 8)]
        )
        #expect(savedLayout.id == "L1")
        try await client.deleteVenueScreenLayout(id: "L1")
    }
}
