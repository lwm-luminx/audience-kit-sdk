import Foundation
import Testing
import AudienceKit
@testable import StaffKitCore
@testable import StaffKitServices

private func staffSession(_ stub: Stub) -> AudienceManagementSession {
    AudienceManagementSession(
        baseURL: stub.baseURL,
        credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "audience", on: stub.baseURL)),
        session: stub.session
    )
}

private let sampleChatPromptsJSON = #"""
{
  "promptsEnabled": true,
  "rotateMinutes": 30,
  "idleMinutes": 15,
  "nightlyCap": 6,
  "pauseDuringActs": true,
  "nextPromptAt": "2026-11-22T05:00:00Z",
  "prompts": [
    {"id":"p2","kind":"CONVERSATION","text":"Favorite song tonight?","answer":null,"position":1,"shownAt":null,"shownAs":null,"revealAt":null,"answerCount":0,"takenDown":false},
    {"id":"p1","kind":"CONVERSATION","text":"Who came from afar?","answer":null,"position":0,"shownAt":"2026-11-22T04:15:00Z","shownAs":"PINNED","revealAt":null,"answerCount":4,"takenDown":false},
    {"id":"p3","kind":"TRIVIA","text":"Year Stonewall opened?","answer":"1967","position":2,"shownAt":null,"shownAs":null,"revealAt":null,"answerCount":0,"takenDown":false}
  ],
  "starterSets": [
    {"key":"drag","name":"Drag show","prompts":[{"kind":"CONVERSATION","text":"Best look so far?","answer":null}]}
  ]
}
"""#

@Suite struct EventChatPromptsTests {
    @Test func draftEditingValidationReorderingAndInput() throws {
        let chat = try JSONDecoder().decode(EventChatPrompts.self, from: Data(sampleChatPromptsJSON.utf8))
        #expect(chat.prompts.map(\.id) == ["p1", "p2", "p3"])
        #expect(chat.livePrompt?.id == "p1")
        #expect(chat.nextPrompt?.id == "p2")
        #expect(chat.prompts[2].isTrivia && !chat.prompts[2].isShown)

        let takenDownChat = EventChatPrompts(prompts: [
            EventChatPrompt(id: "p1", text: "Gone", shownAt: "2026-11-22T04:15:00Z", shownAs: "PINNED", takenDown: true)
        ])
        #expect(takenDownChat.livePrompt == nil)

        var draft = EventChatPromptsDraft(chat)
        #expect(!draft.hasChanges && draft.isValid && draft.canAdd)
        #expect(draft.shown.map(\.id) == ["p1"])
        #expect(draft.upcoming.map(\.promptID) == ["p2", "p3"])

        let newPromptID = draft.addPrompt(kind: "TRIVIA")
        let addedID = try #require(newPromptID)
        #expect(!draft.isValid) // blank trivia prompt
        if let idx = draft.upcoming.firstIndex(where: { $0.id == addedID }) {
            draft.upcoming[idx].text = "  Who won Season 5?  "
            draft.upcoming[idx].answer = "  Jinkx Monsoon "
        }
        #expect(draft.isValid && draft.hasChanges)

        draft.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(draft.upcoming.first?.id == addedID)
        draft.remove(atOffsets: IndexSet(integer: 0))
        #expect(draft.upcoming.count == 2)

        draft.rotateMinutes = nil
        draft.idleMinutes = 500
        #expect(!draft.isValid)
        draft.idleMinutes = 10
        #expect(draft.isValid)

        let starter = try #require(chat.starterSets.first)
        #expect(starter.id == "drag")
        draft.start(from: starter)
        #expect(draft.upcoming.count == 1 && draft.upcoming[0].text == "Best look so far?")

        let input = draft.input(eventID: "e1")
        #expect(input["id"] == .string("e1"))
        #expect(input["rotateMinutes"] == .null)
        #expect(input["idleMinutes"] == .int(10))
    }

    @Test func eventChatPromptsClientOperations() async throws {
        let stub = Stub { request in
            let query = ((try? request.jsonBody())?["query"] as? String) ?? ""
            if query.contains("StaffEventChatPrompts") {
                return .json(status: 200, body: #"{"data":{"events":{"event":{"id":"e1","chat":\#(sampleChatPromptsJSON)}}}}"#)
            }
            if query.contains("setEventChatPrompts") {
                return .json(status: 200, body: #"{"data":{"setEventChatPrompts":{"event":{"id":"e1","chat":\#(sampleChatPromptsJSON)}}}}"#)
            }
            if query.contains("showNextChatPrompt") {
                return .json(status: 200, body: #"{"data":{"showNextChatPrompt":{"event":{"id":"e1","chat":\#(sampleChatPromptsJSON)}}}}"#)
            }
            return .json(status: 200, body: #"{"data":{"removeChatPrompt":{"event":{"id":"e1","chat":\#(sampleChatPromptsJSON)}}}}"#)
        }
        let client = EventChatPromptsClient(session: staffSession(stub))
        let loaded = try #require(try await client.chatPrompts(eventID: "e1"))
        #expect(loaded.promptsEnabled)

        var draft = EventChatPromptsDraft(loaded)
        draft.promptsEnabled = false
        #expect(try await client.save(eventID: "e1", draft: draft).nightlyCap == 6)
        #expect(try await client.applyStarterSet(eventID: "e1", key: "drag").prompts.count == 3)
        #expect(try await client.setPromptsEnabled(eventID: "e1", true).promptsEnabled)
        #expect(try await client.showNext(eventID: "e1").livePrompt?.id == "p1")
        let atVenue = try await client.showNext(venueID: "v1")
        #expect(atVenue.eventID == "e1" && atVenue.chat.promptsEnabled)
        #expect(try await client.remove(promptID: "p2").prompts.count == 3)

        // Missing payload error paths.
        let emptyStub = Stub { _ in .json(status: 200, body: #"{"data":{}}"#) }
        let emptyClient = EventChatPromptsClient(session: staffSession(emptyStub))
        await #expect(throws: AudienceKitError.self) { _ = try await emptyClient.setPromptsEnabled(eventID: "e1", true) }
        await #expect(throws: AudienceKitError.self) { _ = try await emptyClient.showNext(eventID: "e1") }
        await #expect(throws: AudienceKitError.self) { _ = try await emptyClient.remove(promptID: "p1") }
    }

    @Test func staffInvitesModelsDraftsAndClient() async throws {
        func makeInvite(status: String, app: String = "velvet", kind: String? = "join", access: String = "manager",
                        claimedBy: String? = "Jamie A.", scanned: String? = nil, subjectName: String? = "The Wildrose") throws -> StaffInvite {
            let obj: [String: Any?] = [
                "id": "i1", "app": app, "kind": kind, "access": access, "status": status,
                "url": "https://audiencekit.com/v/K7QX2M9PH4TD", "code": "K7QX-2M9P-H4TD", "note": "Welcome",
                "expiresAt": "2026-11-10T00:00:00Z", "createdAt": "2026-11-07T00:00:00Z",
                "createdByName": "Rick", "claimedByName": claimedBy, "firstScannedAt": scanned, "lastScannedAt": scanned,
                "claimedAt": nil, "acceptedAt": nil, "subjectId": "v1", "subjectName": subjectName,
                "localeName": "Seattle", "venueName": nil, "listingName": "Wildrose",
                "awaitingApprovalAt": nil, "declinedAt": nil, "decidedByName": nil
            ]
            let data = try JSONSerialization.data(withJSONObject: obj.compactMapValues { $0 })
            return try JSONDecoder().decode(StaffInvite.self, from: data)
        }

        let pending = try makeInvite(status: "pending", claimedBy: nil, scanned: nil)
        #expect(pending.isOpen && pending.isVenue && pending.appName == "Velvet" && pending.accessTitle == "Manager")
        #expect(pending.progress == "Waiting to be scanned")
        #expect(try makeInvite(status: "pending", scanned: "2026-11-07T01:00:00Z").progress == "Scanned")
        #expect(try makeInvite(status: "claimed").progress == "Jamie A. signed in")
        #expect(try makeInvite(status: "awaiting_approval").isAwaitingApproval)
        #expect(try makeInvite(status: "awaiting_approval").progress == "Jamie A. says The Wildrose is theirs")
        #expect(try makeInvite(status: "accepted").progress == "Jamie A. joined")
        let newListing = try makeInvite(status: "accepted", app: "backstage", kind: "new_listing", access: "owner", subjectName: "Lady Lux")
        #expect(newListing.isNewListing && !newListing.isVenue && newListing.appName == "Backstage" && newListing.accessTitle == "New performer")
        #expect(newListing.progress == "Jamie A. added Lady Lux")
        #expect(try makeInvite(status: "declined").progress == "Declined")
        #expect(try makeInvite(status: "expired").progress == "Expired")
        #expect(try makeInvite(status: "revoked").progress == "Revoked")

        #expect(StaffInviteAccess.choices(venue: true) == [.staff, .manager, .owner])
        #expect(StaffInviteAccess.choices(venue: false) == [.owner, .manager])
        for access in StaffInviteAccess.allCases {
            #expect(access.id == access.rawValue && !access.title.isEmpty)
            #expect(!access.summary(venue: true).isEmpty && !access.summary(venue: false).isEmpty)
        }
        #expect(StaffInviteAccess.owner.title(venue: false) == "The performer")
        #expect(StaffInviteExpiry.allCases.map(\.title) == ["1 hour", "1 day", "3 days", "7 days"])
        #expect(StaffInviteExpiry.week.id == 168)

        var draft = StaffInviteDraft.newListing(app: "velvet", localeID: "loc-1", venueID: "v1")
        draft.note = "  Welcome aboard "
        draft.title = "Door lead"
        let input = draft.input(subjectID: "sub-1")
        #expect(input["access"] == .string("owner") && input["expiresInHours"] == .int(72))
        #expect(input["note"] == .string("Welcome aboard") && input["subjectId"] == .string("sub-1"))

        let inviteJSON = #"{"id":"i1","app":"velvet","kind":"join","access":"staff","status":"pending","url":null,"code":"ABCD-EFGH-JKLM","note":null,"expiresAt":"2026-11-10T00:00:00Z","createdAt":"2026-11-07T00:00:00Z"}"#
        let stub = Stub { request in
            let query = ((try? request.jsonBody())?["query"] as? String) ?? ""
            if query.contains("onboardingInvites") {
                return .json(status: 200, body: #"{"data":{"onboardingInvites":[\#(inviteJSON)]}}"#)
            }
            for field in ["createOnboardingInvite", "renewOnboardingInvite", "revokeOnboardingInvite",
                          "approveOnboardingInvite", "declineOnboardingInvite"] where query.contains(field) {
                return .json(status: 200, body: #"{"data":{"\#(field)":{"invite":\#(inviteJSON)}}}"#)
            }
            return .json(status: 200, body: #"{"data":{}}"#)
        }
        let client = StaffInvitesClient(session: staffSession(stub))
        #expect(try await client.invites(subjectID: "v1").count == 1)
        #expect(try await client.invites(.venue("v1"), includeEnded: true).count == 1)
        #expect(try await client.invites(.curated).count == 1)
        #expect(try await client.create(StaffInviteDraft(venue: false), subjectID: "p1").id == "i1")
        #expect(try await client.renew("i1", expiry: .day).id == "i1")
        #expect(try await client.revoke("i1").id == "i1")
        #expect(try await client.approve("i1").id == "i1")
        #expect(try await client.decline("i1").id == "i1")

        let emptyClient = StaffInvitesClient(session: staffSession(Stub { _ in .json(status: 200, body: #"{"data":{}}"#) }))
        await #expect(throws: AudienceKitError.self) { _ = try await emptyClient.revoke("i1") }
    }

    @Test func audienceCardsClientReadsSavesAndDeletes() async throws {
        let cardJSON = #"{"id":"c1","category":"charity","label":"Charity","sponsorName":"Pride Foundation","headline":"Support youth","body":null,"imageUrl":null,"imageAlt":null,"linkUrl":"https://pride.example","linkLabel":"Learn more","startsOn":"2026-11-01","endsOn":null,"weekdays":[],"screens":["NOW"],"localeIds":[],"priceCents":0,"paused":false,"paymentStatus":null,"venue":null,"event":null,"publication":null,"weeklyViewers":[]}"#
        let stub = Stub { request in
            let query = ((try? request.jsonBody())?["query"] as? String) ?? ""
            if query.contains("AudienceCards") {
                return .json(status: 200, body: #"{"data":{"advertising":"OPEN","cardCategories":[],"promoPlacements":[\#(cardJSON)]}}"#)
            }
            if query.contains("savePromoPlacement") {
                return .json(status: 200, body: #"{"data":{"savePromoPlacement":{"promoPlacement":\#(cardJSON)}}}"#)
            }
            return .json(status: 200, body: #"{"data":{"deletePromoPlacement":{"deletedId":"c1"}}}"#)
        }
        let client = SoapboxClient(session: staffSession(stub))
        let list = try await client.audienceCards()
        #expect(list.level == .open && list.cards.map(\.id) == ["c1"])
        #expect(list.categories == AudienceCardCategory.defaults)
        let saved = try await client.saveCard(AudienceCardDraft(category: "charity", sponsorName: "Pride Foundation",
                                                                headline: "Support youth", startsOn: "2026-11-01"))
        #expect(saved?.id == "c1")
        try await client.deleteCard(id: "c1")
    }
}
