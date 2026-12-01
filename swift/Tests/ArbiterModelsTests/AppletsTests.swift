import Foundation
import Testing
@testable import ArbiterModels

/// The applet contract on the Mac (api doc/ARBITER_APPLETS.md): a manifest, readiness, and the report the queue hears.
@Suite struct AppletsTests {
    struct Fake: ArbiterApplet {
        let manifest = AppletManifest(key: "poster_background", version: 2, name: "Poster backgrounds",
                                      workerKey: "images", resource: .heavy)
        let state: AppletReadiness
        var label: String { "fake" }
        func readiness() -> AppletReadiness { state }
        func decide(_ work: DecisionWork) async throws -> EngineAnswer { throw CancellationError() }
    }

    @Test func reportsItsKeyVersionAndWhetherItIsReady() {
        #expect(Fake(state: .ready).report == AppletReport(key: "poster_background", version: 2, ready: true))
        #expect(Fake(state: .missingModels(["FLUX.1 schnell"])).report.ready == false)
        #expect(Fake(state: .unavailable("Needs Apple silicon")).report.ready == false)
    }

    @Test func saysWhatItNeedsInSettings() {
        #expect(AppletReadiness.ready.line == "Ready")
        #expect(AppletReadiness.missingModels(["BiRefNet", "FLUX.1 schnell"]).line == "Needs BiRefNet, FLUX.1 schnell")
        #expect(AppletReadiness.unavailable("Needs macOS 15").line == "Needs macOS 15")
    }

    @Test func aReportEncodesAsTheMutationTakesIt() throws {
        let data = try JSONEncoder().encode(AppletReport(key: "headshot_cutout", version: 1, ready: true))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["key"] as? String == "headshot_cutout")
        #expect(object["version"] as? Int == 1)
        #expect(object["ready"] as? Bool == true)
    }

    @Test func aModelFileIsNamedByItsURL() throws {
        let url = try #require(URL(string: "https://example.com/models/birefnet.mlpackage.zip"))
        let file = AppletModelFile(name: "BiRefNet", use: "Cut-outs", url: url, license: "MIT", commercialUse: true)
        #expect(file.file == "birefnet.mlpackage.zip")
        #expect(file.id == file.file)
        #expect(!file.optional)
    }
}
