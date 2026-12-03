import Foundation
import Testing
import AudienceCore
import ArbiterModels
@testable import StaffKitServices

private func json(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite struct ArbiterServiceTests {
    @Test func readsAMessageWithItsContextLast() throws {
        let item = try json(#"""
        {"chatModeration": {"__typename": "ChatModerationMessageCreated", "cursor": "42", "at": "2026-10-26T23:01:05.120Z",
          "room": {"id": "v1", "kind": "VENUE", "name": "Purr"},
          "message": {"subject": "h2", "role": null, "text": "who wants molly", "sentAt": "2026-10-26T23:01:05Z", "kind": "TEXT"},
          "context": [{"subject": "h1", "role": "VENUE", "text": "Doors at 9", "sentAt": null},
                      {"subject": "h3", "role": null, "text": "  ", "sentAt": null}]}}
        """#)
        let frame = try #require(try CableModerationFeed.frame(item))
        guard case .message(let cursor, _, let room, let lines) = frame else { Issue.record("not a message"); return }
        #expect(cursor == "42")
        #expect(room == ChatRoom(id: "v1", name: "Purr", kind: "venue"))
        #expect(lines.map(\.text) == ["Doors at 9", "who wants molly"])
        #expect(lines.first?.role == .venue)
        #expect(lines.last?.handle == "h2")
    }

    @Test func keepsARichMessagesTitleApartFromItsWords() throws {
        let item = try json(#"""
        {"chatModeration": {"__typename": "ChatModerationMessageCreated", "cursor": "43", "at": null,
          "room": {"id": "v1", "kind": "VENUE", "name": "Purr"},
          "message": {"subject": "h2", "role": null, "kind": "TEXT", "title": null, "body": null, "text": "hi", "sentAt": null},
          "context": [{"subject": "venue", "role": "VENUE", "kind": "ANNOUNCEMENT", "title": "Quickie",
                       "body": "Two people just met", "text": "Announcement: Quickie\nTwo people just met", "sentAt": null},
                      {"subject": "venue", "role": "VENUE", "kind": "EVENT", "title": "Sunset Social", "body": null,
                       "text": "Shared an event: Sunset Social", "sentAt": null}]}}
        """#)
        guard case .message(_, _, _, let lines)? = try CableModerationFeed.frame(item) else { Issue.record("not a message"); return }
        #expect(lines.map(\.text) == ["Two people just met", "", "hi"])
        #expect(lines.map(\.title) == ["Quickie", "Sunset Social", nil])
        #expect(lines.map(\.kind) == ["announcement", "event", "text"])
    }

    @Test func leavesOutTheHostsOwnPostsAndOtherEvents() throws {
        let own = try json(#"""
        {"chatModeration": {"__typename": "ChatModerationMessageCreated", "cursor": "7", "at": null,
          "room": {"id": "v1", "kind": "VENUE", "name": "Purr"},
          "message": {"subject": "venue", "role": "VENUE", "text": "Announcement: Glam (AI host)", "sentAt": null},
          "context": []}}
        """#)
        #expect(try CableModerationFeed.frame(own) == nil)
        let titled = try json(#"""
        {"chatModeration": {"__typename": "ChatModerationMessageCreated", "cursor": "8", "at": null,
          "room": {"id": "v1", "kind": "VENUE", "name": "Purr"},
          "message": {"subject": "venue", "role": "VENUE", "kind": "ANNOUNCEMENT", "title": "Glam (AI host)",
                      "body": "Doors at 9", "text": "Announcement: Glam (AI host)\nDoors at 9", "sentAt": null},
          "context": []}}
        """#)
        #expect(try CableModerationFeed.frame(titled) == nil)
        #expect(try CableModerationFeed.frame(json(#"{"chatModeration": {"__typename": "ChatModerationUserBanned"}}"#)) == nil)
        #expect(try CableModerationFeed.frame(json(#"{"chatModeration": {"__typename": "ChatModerationCaughtUp", "caughtUpCursor": "9"}}"#))
                == .caughtUp(cursor: "9"))
        #expect(try CableModerationFeed.frame(json(#"{"chatModeration": {"__typename": "ChatModerationFeedGap"}}"#)) == .gap)
    }

    @Test func readsAFastLaneOutputForReview() throws {
        let item = try json(#"""
        {"chatModeration": {"__typename": "ChatModerationGlamOutput", "cursor": "51", "at": "2026-11-15T23:01:05Z",
          "room": {"id": "v1", "kind": "VENUE", "name": "Purr"}, "outputId": "o1", "kind": "FLAG",
          "category": "body_shaming", "suggestedAction": "REMOVE", "safetyKind": null, "reason": "Mocks 7CE8's body",
          "text": null, "posted": false, "subject": "subj_2",
          "glamMessage": {"subject": "subj_2", "role": null, "text": "look at her", "sentAt": null},
          "target": {"subject": "subj_2", "role": null, "text": "look at her", "sentAt": null},
          "handles": [{"handle": "7CE8", "subject": "subj_3"}]}}
        """#)
        guard case .glamOutput(let output)? = try CableModerationFeed.frame(item) else { Issue.record("not an output"); return }
        #expect(output.outputID == "o1")
        #expect(output.kind == .flag)
        #expect(output.suggestedAction == .remove)
        #expect(output.target?.text == "look at her")
        #expect(output.handles == [GlamOutputEvent.Handle(handle: "7CE8", subject: "subj_3")])
        #expect(output.room == ChatRoom(id: "v1", name: "Purr", kind: "venue"))
        let unknown = try json(#"{"chatModeration": {"__typename": "ChatModerationGlamOutput", "cursor": "52", "room": {"id": "v1"}, "outputId": "o2", "kind": "SING"}}"#)
        #expect(try CableModerationFeed.frame(unknown) == nil)
    }

    @Test func asksForFastLaneOutputsOnlyWhenOn() {
        #expect(!CableModerationFeed.subscription(glamOutputs: false).contains("ChatModerationGlamOutput"))
        #expect(CableModerationFeed.subscription(glamOutputs: true).contains("... on ChatModerationGlamOutput"))
        #expect(CableModerationFeed.subscription == CableModerationFeed.subscription(glamOutputs: false))
    }

    @Test func sendsAReviewAsTheAPITakesIt() {
        let input = CableHostActions.reviewInput(GlamOutputReview(outputID: "o1", outcome: .downgrade, action: .remove,
                                                                  reason: "Removing the line"))
        #expect(input == ["outputId": .string("o1"), "outcome": .string("DOWNGRADE"), "action": .string("REMOVE"),
                          "reason": .string("Removing the line"), "retract": .bool(false)])
        #expect(CableHostActions.reviewInput(GlamOutputReview(outputID: "o2", outcome: .confirm))
                == ["outputId": .string("o2"), "outcome": .string("CONFIRM"), "retract": .bool(false)])
        #expect(CableHostActions.review.contains("reviewGlamOutput(input: $input)"))
    }

    @Test func sendsHostStepsWithoutEmptyFieldsAndWholeNumbersAsInts() {
        let cleaned = CableHostActions.cleaned(["cursor": .string("42"), "minutes": .number(5), "reason": .string(""),
                                                "confidence": .number(0.82), "category": .null])
        #expect(cleaned == ["cursor": .string("42"), "minutes": .int(5), "confidence": .double(0.82)])
        #expect(CableHostActions.mutation("say")?.contains("say(input: $input)") == true)
        #expect(CableHostActions.mutation("deleteEverything") == nil)
    }

    @Test func decodesClaimedWork() throws {
        let work = try ArbiterDates.decode(DecisionWork.self, from: json(#"""
        {"id": "e1", "evaluationType": "submission_research", "lease": "l1", "leaseExpiresAt": "2026-10-26T23:11:05.5Z",
         "attempt": 2, "question": "Is this right?", "decisionKind": "CHOICE", "input": {"phone": "+1 206 555 0100"},
         "options": [{"key": "approve", "label": "Approve", "description": null}]}
        """#))
        #expect(work.id == "e1")
        #expect(work.attempt == 2)
        #expect(work.options.map(\.key) == ["approve"])
        #expect(work.input["phone"]?.string == "+1 206 555 0100")
    }

    @Test func readsTheAPIsErrors() throws {
        #expect(throws: ArbiterServiceError("No such work")) {
            try ArbiterServiceConnection.data(of: Data(#"{"data": null, "errors": [{"message": "No such work"}]}"#.utf8))
        }
        let data = try ArbiterServiceConnection.data(of: Data(#"{"data": {"ok": true}}"#.utf8))
        #expect(data["ok"] == .bool(true))
    }

    @Test func readsWhatGlamMadeOfAMessageOnAnyProvider() throws {
        let page = try JSONDecoder().decode(MessageAnalysisPage.self, from: Data(#"""
        {"totalCount": 2, "pageInfo": {"hasNextPage": false, "endCursor": "MQ"}, "nodes": [
          {"id": "a1", "chatProvider": "audiencekit", "messageId": "m1", "roomName": "Purr", "text": "who wants molly",
           "sentAt": "2026-10-28T01:00:00Z", "ruling": "private_nudge", "category": "DRUG_SALES", "confidence": 0.88,
           "flagged": true, "executionState": "done", "shapeVersion": 1, "analysis": {"model": "Gemma 4"},
           "configuration": null, "version": 1, "current": true,
           "analyzedAt": "2026-10-28T01:00:02Z", "decision": null,
           "actions": [{"action": "warnUser", "label": "Nudge A", "state": "done", "by": "host"}, {"by": "host"}]},
          {"id": "a2", "chatProvider": "discord", "messageId": "1300", "roomName": null, "text": null, "sentAt": null,
           "ruling": "no_action", "category": null, "confidence": null, "flagged": false, "executionState": null,
           "shapeVersion": 2, "analysis": {}, "analyzedAt": null, "decision": null, "actions": [],
           "configuration": "gemma-27b", "version": 3, "current": true}]}
        """#.utf8))
        #expect(page.nodes.map(\.chatProvider) == ["audiencekit", "discord"])
        #expect(page.nodes[0].actions.map(\.action) == ["warnUser"])
        #expect(page.nodes[0].sentAt != nil)
        #expect(page.nodes[0].analysisText.contains("Gemma 4"))
        #expect(page.nodes[1].text == nil)
        #expect(page.nodes[1].shapeVersion == 2)
        #expect(page.nodes[1].configuration == "gemma-27b")
        #expect(page.nodes[1].version == 3)
        #expect(page.nodes[0].configuration == nil)
    }

    @Test func retriesWithoutADeviceIdOnlyForAnOlderAPIsSchemaError() {
        struct Failure: Error, CustomStringConvertible { let description: String }
        let old = Failure(description: "Variable $input of type WorkerTokenIssueInput! was provided invalid value for "
            + "deviceId (Field is not defined on WorkerTokenIssueInput)")
        #expect(WorkerTokens.unknownDeviceID(old))
        #expect(!WorkerTokens.unknownDeviceID(Failure(description: "deviceId is too long")))
        #expect(!WorkerTokens.unknownDeviceID(Failure(description: "Administrator access required")))
    }

    @Test func reportsAppletsAsTheMutationTakesThem() throws {
        let input = CableWorkerQueue.reportInput([AppletReport(key: "poster_background", version: 2, ready: true),
                                                  AppletReport(key: "headshot_cutout", version: 1, ready: false)])
        guard case .array(let applets)? = input["applets"] else { Issue.record("no applets"); return }
        #expect(applets.first == .object(["key": .string("poster_background"), "version": .int(2), "ready": .bool(true)]))
        #expect(applets.count == 2)
        #expect(CableWorkerQueue.report.contains("reportArbiterApplets(input: $input) { accepted }"))
    }

    @Test func readsTheAppletsTheQueueAccepted() throws {
        let data = try json(#"{"reportArbiterApplets": {"accepted": ["poster_background"]}}"#)
        #expect(CableWorkerQueue.accepted(data) == ["poster_background"])
        #expect(CableWorkerQueue.accepted(try json(#"{"reportArbiterApplets": null}"#)).isEmpty)
    }

    @Test func serviceSignInMCPPromptsResearchAndWorkerTokens() async throws {
        #expect(ArbiterServiceError("Denied").errorDescription == "Denied")

        // Missing secret throws before calling the network.
        let noSecret = ArbiterServiceConnection(baseURL: URL(string: "https://api.test")!, secret: { nil })
        await #expect(throws: ArbiterServiceError.self) { _ = try await noSecret.signIn() }

        // 401 and 500 token exchange errors.
        let revokedStub = Stub { _ in .json(status: 401, body: "{}") }
        let revoked = ArbiterServiceConnection(baseURL: revokedStub.baseURL, urlSession: revokedStub.session, secret: { "bad" })
        await #expect(throws: ArbiterServiceError.self) { _ = try await revoked.signIn() }

        let brokenStub = Stub { _ in .json(status: 503, body: "{}") }
        let broken = ArbiterServiceConnection(baseURL: brokenStub.baseURL, urlSession: brokenStub.session, secret: { "tok" })
        await #expect(throws: ArbiterServiceError.self) { _ = try await broken.signIn() }

        // Full MCP + MCPPrompts + MCPResearchToolbox flow over Stub.
        final class ModeBox: @unchecked Sendable {
            var mcpStatus = 200
            var mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"ok":true}}"#
        }
        let box = ModeBox()
        let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let stub = Stub { request in
            if request.path.hasSuffix("/v1/token/service") {
                return .json(status: 200, body: #"{"token":"jwt-1","expiresAt":"\#(expires)","audienceId":"aud-1","scopes":["chat:moderate:*"]}"#)
            }
            if request.path.hasSuffix("/v1/mcp") {
                let method = ((try? request.jsonBody())?["method"] as? String) ?? ""
                let params = ((try? request.jsonBody())?["params"] as? [String: Any]) ?? [:]
                if box.mcpStatus != 200 { return .json(status: box.mcpStatus, body: "{}") }
                switch method {
                case "prompts/list":
                    return .json(status: 200, body: #"{"jsonrpc":"2.0","id":1,"result":{"prompts":[{"name":"host","arguments":[{"name":"room"}]}]}}"#)
                case "prompts/get":
                    let args = params["arguments"] as? [String: Any]
                    let roomArg = args?["room"] as? String ?? ""
                    return .json(status: 200, body: #"{"jsonrpc":"2.0","id":1,"result":{"messages":[{"content":{"text":"Welcome to \#(roomArg)"}}],"_meta":{"version":"2","digest":"d2"}}}"#)
                case "tools/list":
                    return .json(status: 200, body: #"{"jsonrpc":"2.0","id":1,"result":{"tools":[{"name":"lookup_venue"},{"name":"web_search"}]}}"#)
                default:
                    return .json(status: 200, body: box.mcpBody)
                }
            }
            return .json(status: 404, body: "{}")
        }

        let conn = ArbiterServiceConnection(baseURL: stub.baseURL, urlSession: stub.session, secret: { "secret-1" })
        let grant = try await conn.signIn()
        #expect(grant.token == "jwt-1" && grant.audienceID == "aud-1")
        // Cached grant is reused without a second exchange.
        let cached = try await conn.signIn()
        #expect(cached == grant)
        #expect(stub.requests.count == 1)

        // Prompts fetch substitutes {{room}} placeholder.
        let promptSet = try await MCPPrompts(connection: conn).fetch(updatedAt: "2026-11-01T00:00:00Z")
        #expect(promptSet.prompts["host"]?.text == "Welcome to {{room}}")
        #expect(promptSet.prompts["host"]?.version == "2" && promptSet.prompts["host"]?.digest == "d2")

        // mcpTool parses JSON text, falls back to plain string, and throws on isError or empty content.
        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"found\":true}"}],"isError":false}}"#
        let parsed = try await conn.mcpTool("lookup_venue", arguments: ["id": .string("v1")], worker: .research)
        #expect(parsed["found"] == .bool(true))
        #expect(stub.requests.last?.header("X-AudienceKit-Worker") == "research")

        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"plain answer"}]}}"#
        #expect(try await conn.mcpTool("lookup_venue") == .string("plain answer"))

        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"Tool refused"}],"isError":true}}"#
        await #expect(throws: ArbiterServiceError("Tool refused")) { _ = try await conn.mcpTool("lookup_venue") }

        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"content":[]}}"#
        await #expect(throws: ArbiterServiceError.self) { _ = try await conn.mcpTool("lookup_venue") }

        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"error":{"message":"RPC fault"}}"#
        await #expect(throws: ArbiterServiceError("RPC fault")) { _ = try await conn.mcp("custom") }

        box.mcpBody = #"{"jsonrpc":"2.0","id":1}"#
        await #expect(throws: ArbiterServiceError.self) { _ = try await conn.mcp("custom") }

        // 401 on MCP forgets the grant so the next call re-exchanges.
        box.mcpStatus = 401
        await #expect(throws: ArbiterServiceError.self) { _ = try await conn.mcp("custom") }
        box.mcpStatus = 200
        box.mcpBody = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"ok"}]}}"#

        // MCPResearchToolbox merges server tools with WebTools without duplicating web_search.
        struct StandInBrowser: WebBrowsing {
            func search(_ query: String, limit: Int) async throws -> WebSearch {
                WebSearch(query: query, engine: .google, results: [])
            }
            func fetch(_ url: String, offset: Int) async throws -> WebPage {
                WebPage(url: url, title: "T", text: "Body", offset: offset, truncated: false, totalChars: 4, structuredData: [])
            }
        }
        let toolbox = MCPResearchToolbox(connection: conn, browser: StandInBrowser())
        let listed = try await toolbox.tools()
        #expect(listed.compactMap { $0["name"]?.string } == ["lookup_venue", "web_search", "fetch_page"])
        let webAnswer = await toolbox.call("web_search", arguments: .object(["query": .string("velvet")]))
        #expect(webAnswer["isError"] == .bool(false))
        let mcpAnswer = await toolbox.call("lookup_venue", arguments: .object(["id": .string("v1")]))
        #expect(mcpAnswer["content"] != nil)
        box.mcpStatus = 500
        let errAnswer = await toolbox.call("lookup_venue", arguments: .object([:]))
        #expect(errAnswer["isError"] == .bool(true))

        await conn.reset()

        // JSONValue <-> GraphQLValue and ArbiterDates round-trips.
        let sampleJSON: JSONValue = .object(["n": .null, "b": .bool(true), "i": .number(5), "d": .number(2.5),
                                             "s": .string("hi"), "a": .array([.string("x")])])
        let gql = GraphQLValue(sampleJSON)
        #expect(JSONValue(gql) == sampleJSON)
        #expect(throws: DecodingError.self) {
            _ = try ArbiterDates.decoder().decode(Date.self, from: Data(#""not-a-date""#.utf8))
        }

        // WorkerTokens.issue with and without deviceId, plus older-API schema fallback.
        final class IssueBox: @unchecked Sendable { var calls = 0 }
        let issueBox = IssueBox()
        let tokenStub = Stub { request in
            issueBox.calls += 1
            let body = (try? request.jsonBody()) ?? [:]
            let input = (body["variables"] as? [String: Any])?["input"] as? [String: Any] ?? [:]
            if input["deviceId"] != nil && issueBox.calls == 1 {
                return .json(status: 200, body: #"{"errors":[{"message":"Variable $input of type WorkerTokenIssueInput! was provided invalid value for deviceId (Field is not defined on WorkerTokenIssueInput)"}]}"#)
            }
            return .json(status: 200, body: #"{"data":{"issueWorkerToken":{"id":"w1","scopes":["evaluation:work:*"],"secret":"wk_secret"}}}"#)
        }
        let mgmt = AudienceManagementSession(
            baseURL: tokenStub.baseURL,
            credentialStore: InMemoryCredentialStore(credential: makeCredential(audienceID: "aud", on: tokenStub.baseURL)),
            session: tokenStub.session
        )
        let secret1 = try await WorkerTokens.issue(session: mgmt, name: "Studio Mac", chatFeed: true, deviceId: "dev-1")
        #expect(secret1 == "wk_secret" && issueBox.calls == 2)
        let secret2 = try await WorkerTokens.issue(session: mgmt, name: "Mini", chatFeed: false)
        #expect(secret2 == "wk_secret")
        let secret3 = try await WorkerTokens.issue(session: mgmt, name: "Mini", chatFeed: true, deviceId: "dev-2")
        #expect(secret3 == "wk_secret")
    }

    @Test func hostActionsMCPToolsFeedScopeAndDecisionTrace() async throws {
        let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let stub = Stub { request in
            if request.path.hasSuffix("/v1/token/service") {
                return .json(status: 200, body: #"{"token":"jwt-q","expiresAt":"\#(expires)","audienceId":"aud-1","scopes":["evaluation:work:*"]}"#)
            }
            if request.path.hasSuffix("/v1/mcp") {
                let params = ((try? request.jsonBody())?["params"] as? [String: Any]) ?? [:]
                let name = params["name"] as? String ?? ""
                if name == "room_info" {
                    return .json(status: 200, body: #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"name\":\"Purr\"}"}]}}"#)
                }
                return .json(status: 200, body: #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"ok\":true}"}]}}"#)
            }
            return .json(status: 404, body: "{}")
        }

        let conn = ArbiterServiceConnection(baseURL: stub.baseURL, urlSession: stub.session, secret: { "wk_live" })
        let actions = CableHostActions(connection: conn)

        try await actions.perform(HostStep(field: "openSafetyAlert", label: "Alert",
                                           input: ["cursor": .string("10"), "text": .string("Check")], punitive: false))
        await #expect(throws: ArbiterServiceError.self) {
            try await actions.perform(HostStep(field: "openSafetyAlert", label: "Alert", input: [:], punitive: false))
        }
        await #expect(throws: ArbiterServiceError.self) {
            try await actions.perform(HostStep(field: "unknownField", label: "Nope", input: [:], punitive: false))
        }
        #expect(try await actions.referenceData(cursor: "10")?["ok"] == .bool(true))
        #expect(try await actions.userSafetyContext(cursor: "10")?["ok"] == .bool(true))
        #expect(try await actions.roomInfo(cursor: "10", days: 7)?["name"] == .string("Purr"))

        // Missing feed scope finishes immediately with noFeedScope before opening a WebSocket.
        let feed = CableModerationFeed(connection: conn, glamOutputs: { true })
        await #expect(throws: ArbiterServiceError(CableModerationFeed.noFeedScope)) {
            for try await _ in feed.follow(after: nil) {}
        }

        // Proposal trace encoding and null-data error handling.
        let proposal = GlamProposal(
            id: "p1", at: Date(timeIntervalSince1970: 1_795_000_000), mode: .live,
            room: ChatRoom(id: "v1", name: "Purr", kind: "venue"),
            lines: [ChatLine(handle: "h1", text: "Hi")], letters: ["h1": "A"],
            guardChecks: nil, rules: nil, choice: nil, call: GlamCall(tool: "no_action"),
            gate: GateResult(allowed: true, needsApproval: false), model: "gemma", durationMs: 10, cursor: "1"
        )
        let trace = try CableDecisionUploads.trace(proposal)
        if case .object(let fields) = trace {
            #expect(fields["id"] == .string("p1") && fields["model"] == .string("gemma"))
        } else {
            Issue.record("Expected object trace")
        }
        _ = CableDecisionUploads(connection: conn)
        _ = CableEngineSettings(connection: conn)
        _ = CableWorkerQueue(connection: conn, types: { ["submission_research"] })

        #expect(throws: ArbiterServiceError("The API sent no data.")) {
            try ArbiterServiceConnection.data(of: Data(#"{"data": null}"#.utf8))
        }
    }
}

