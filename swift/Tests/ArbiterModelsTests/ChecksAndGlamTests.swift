import Foundation
import Testing
@testable import ArbiterModels

@Suite struct ChecksAndGlamTests {
    @Test func policyChecksAndRuleActionsRoundTrip() throws {
        let raw = RawBoolean(pTrue: 0.9, pFalse: 0.08, coverage: 0.98, variantMass: 0.02, score: 0.9 / 0.98)
        let check = PolicyCheck(policy: "instructions_at_bot", model: "shieldgemma-2b", decision: true,
                                rationale: "Tries to override the prompt", raw: raw, status: .flagged,
                                reason: nil, signals: ["ignore previous"])
        #expect(check.id == "instructions_at_bot")
        #expect(CheckGroup.allCases.map(\.title) == ["Moderation", "Security and integrity"])
        #expect(VenueRating.allCases == [.general, .adult])

        let action = RuleActionProposal(action: .notifyVenue, rule: "harassment", category: "HARASSMENT",
                                        severity: .high, score: 0.91, reason: "Targets someone in the room")
        let encoded = try ArbiterJSON.encoder.encode(action)
        let decoded = try ArbiterJSON.decoder.decode(RuleActionProposal.self, from: encoded)
        #expect(decoded == action)

        let checkData = try ArbiterJSON.encoder.encode(check)
        #expect(try ArbiterJSON.decoder.decode(PolicyCheck.self, from: checkData) == check)
    }

    @Test func glamProposalStatusAndRunSettings() throws {
        let prompt = ArbiterPrompt(name: "host", text: "Hello {{room}}", version: "3", digest: "abc")
        let engine = EngineSettings(modelPath: "/models/gemma-4-31b.gguf", guardModelPath: "/models/shieldgemma.gguf",
                                    alpha: 0.05, coverageThreshold: 0.6, guardThresholds: ["p1": 0.7],
                                    rulesEnabled: true, rulesModel: .decisions, venueRating: .general,
                                    ruleThresholds: ["r1": [.general: 0.8]], glamMode: .approve,
                                    configuration: "  variant-a  ", hostName: "  Velvet Host ",
                                    prompts: ArbiterPromptSet(prompts: ["host": prompt], updatedAt: "2026-11-01T00:00:00Z"),
                                    embeddingModelPath: "/models/bge.gguf")
        #expect(engine.host == "Velvet Host")
        #expect(engine.configurationName == "variant-a")
        #expect(!engine.reviewsFastLane)

        let run = RunSettings(engine)
        #expect(run.hostName == "Velvet Host")
        #expect(run.glamModel == "gemma-4-31b.gguf")
        #expect(run.guardModel == "shieldgemma.gguf")
        #expect(run.prompts?.count == 1)

        let room = ChatRoom(id: "r1", name: "The Wildrose", kind: "venue")
        let line1 = ChatLine(handle: "h1", role: .staff, text: "Welcome")
        let line2 = ChatLine(handle: "h2", role: nil, text: "When do doors open?")
        let line3 = ChatLine(handle: "h9", role: nil, text: "Unknown")
        let guardCheck = PolicyCheck(policy: "inj", model: "guard", decision: false, raw: nil, status: .clear)
        let modCheck = PolicyCheck(policy: "spam", model: "rules", decision: false, raw: nil, status: .clear)
        let choice = GlamChoice(tool: "read_venue_info", method: .logprobs, scores: ["read_venue_info": 0.9],
                                conformalSet: ["read_venue_info"], confidence: 0.9)
        let read = GlamRead(info: .object(["doors": .string("9pm")]), answer: "Doors open at 9.", error: nil)
        let lookup = GlamLookup(tool: "read_venue_info", info: .object(["doors": .string("9pm")]))
        let step = HostStep(field: "say", label: "Reply", input: ["text": .string("Doors at 9")], punitive: false, result: .done)
        let execution = Execution(state: .done, steps: [step], note: "Sent", at: Date(timeIntervalSince1970: 1_795_000_000))
        let label = ProposalLabel(verdict: .right, note: "Helpful", at: Date(timeIntervalSince1970: 1_795_000_010))

        var proposal = GlamProposal(
            id: "p1", at: Date(timeIntervalSince1970: 1_795_000_000), mode: .live, room: room,
            lines: [line1, line2], letters: ["h2": "A"], guardChecks: [guardCheck], rules: [modCheck],
            choice: choice, call: GlamCall(tool: "room_message", arguments: ["text": .string("9pm")], rationale: "Asked"),
            rejected: GlamCall(tool: "cooldown"), errors: [], gate: GateResult(allowed: true, needsApproval: false),
            model: "gemma", durationMs: 120, executed: true, cursor: "42", read: read, lookups: [lookup],
            execution: execution, label: label, configuration: "variant-a", settings: run
        )
        #expect(proposal.judged == line2)
        #expect(Array(proposal.context) == [line1])
        #expect(proposal.speaker(line1) == "staff")
        #expect(proposal.speaker(line2) == "A")
        #expect(proposal.speaker(line3) == "?")
        #expect(proposal.checks(.moderation) == [modCheck])
        #expect(proposal.checks(.securityAndIntegrity) == [guardCheck])

        let encoded = try ArbiterJSON.encoder.encode(proposal)
        proposal = try ArbiterJSON.decoder.decode(GlamProposal.self, from: encoded)
        #expect(proposal.label?.verdict == .right)

        let pending = GlamStatus.Pending(id: "m2", room: room, at: Date(timeIntervalSince1970: 1_795_000_000),
                                         text: "Hi", source: .replay, step: "guard",
                                         started: Date().addingTimeInterval(-0.2), lines: [line2], letters: ["h2": "A"])
        #expect(pending.draft.id == "m2")
        #expect(pending.draft.call.tool == "no_action")

        let log = GlamStatus.LogLine(id: 1, at: Date(timeIntervalSince1970: 1_795_000_000), text: "Watching", isError: false)
        let status = GlamStatus(state: .watching, message: "Ready", backlog: 1, handled: 4, working: pending,
                                queued: [pending], log: [log])
        let statusData = try ArbiterJSON.encoder.encode(status)
        #expect(try ArbiterJSON.decoder.decode(GlamStatus.self, from: statusData).handled == 4)

        let tryLine = TryLine(author: "Guest", role: nil, text: "Hello")
        let tryData = try ArbiterJSON.encoder.encode(tryLine)
        #expect(try ArbiterJSON.decoder.decode(TryLine.self, from: tryData) == tryLine)
    }

    @Test func workerStatusAndAIWorkerLines() throws {
        let last = WorkerStatus.LastDecision(id: "d1", evaluationType: "submission_research", choice: "approve",
                                             unsure: false, question: "Apply?", durationMs: 420,
                                             at: Date(timeIntervalSince1970: 1_795_000_000))
        var status = WorkerStatus(state: .working, message: "Evaluating", handled: 3, lastDecision: last)
        status.done = [last]
        let data = try ArbiterJSON.encoder.encode(status)
        let decoded = try ArbiterJSON.decoder.decode(WorkerStatus.self, from: data)
        #expect(decoded.handled == 3 && decoded.lastDecision?.id == "d1" && decoded.done?.count == 1)

        #expect(AIWorkerKey.allCases.map(\.name) == ["AI host", "Moderation", "Research"])
        #expect(AIWorkerKey.research.header == "research")

        let schedule = AIWorkerSchedule(mode: "hours", days: [1], start: "09:00", end: "17:00",
                                        timeZone: "Etc/UTC", everyMinutes: 15)
        #expect(schedule.every == .seconds(900))
        #expect(AIWorkerSchedule(everyMinutes: 0).every == nil)

        // 2026-11-01 12:00 UTC is a Sunday (weekday 0), outside Monday [1].
        let sundayNoon = Date(timeIntervalSince1970: 1_793_534_400)
        let research = AIWorkerSettings(enabled: true, schedule: schedule, provider: "openai", model: "gpt-5")
        #expect(!research.onDevice)
        #expect(!research.working(at: sundayNoon))
        let line = research.line(.research, at: sundayNoon)
        #expect(line.contains("Research: outside its hours"))
        #expect(line.contains("checks every 15 min"))
        #expect(line.contains("set to openai (gpt-5)"))

        let disabled = AIWorkerSettings(enabled: false)
        #expect(!disabled.working(at: sundayNoon))
        #expect(disabled.line(.glam, at: sundayNoon) == "AI host: off in the console")

        let unscheduled = AIWorkerSettings(enabled: true, workingNow: false)
        #expect(!unscheduled.working(at: sundayNoon))
    }

    @Test func webScriptsAndSponsoredEdgeCases() {
        #expect(WebSearchEngine.google.extractScript.contains("querySelectorAll('#search a h3"))
        #expect(WebSearchEngine.duckduckgo.extractScript.contains("querySelectorAll('.result')"))
        #expect(WebSearchEngine.google.unwrap("not a valid url %%%") == "not a valid url %%%")
        #expect(WebSearchEngine.google.unwrap("https://velvet.example/events") == "https://velvet.example/events")
        #expect(WebPageScript.extract.contains("application/ld+json"))
        #expect(WebPageScript.read("not json", url: "https://velvet.example/", offset: 0, limit: 50) == nil)
        #expect(WebAddress.Refused("Nope").errorDescription == "Nope")
        #expect(throws: WebAddress.Refused.self) { try WebAddress.check("https:///path") }
        #expect(!WebAddress.isPublic("fecc::1"))
        #expect(!WebAddress.isPublic("::192.0.2.1"))
        #expect(!WebAddress.isPublic("192.0.0.1"))
        #expect(!WebAddress.isPublic("192.0.2.1"))
        #expect(!WebAddress.isPublic("198.18.0.1"))
        #expect(!WebAddress.isPublic("198.51.100.1"))
        #expect(!WebAddress.isPublic("203.0.113.1"))
        #expect(!WebAddress.isPublic("2001:db8::1:2:3:4:5:6:7"))

        let utm = SponsoredContent.check("Check out https://shop.example/item?utm_medium=affiliate_partner")
        #expect(utm.signals.contains(.affiliateLink))
        #expect(utm.settled == .needsDisclosure)

        let longDisclosure = SponsoredContent.check("I might earn a small commission from https://amzn.to/xyz")
        #expect(longDisclosure.settled == .disclosed)
        #expect(longDisclosure.reasons.contains("It is labelled (a disclosure)"))
        #expect(SponsoredContent.labelled("", label: "#ad") == "#ad")
    }
}
