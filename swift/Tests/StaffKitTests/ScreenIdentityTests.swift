import Foundation
import Testing
@testable import StaffKitServices

// One physical TV across its AirPlay, Cast and app routes: identifiers match the way the API normalizes them, and a
// physical screen decodes with or without the name a read asked for.

@Test func screenIdentifiersMatchAsTheAPINormalizesThem() {
    let airplay = StaffScreenIdentifier(kind: "airplay", value: "8E:B6:65:32:E3:F3")
    #expect(airplay.matches(.init(kind: "airplay", value: "8eb66532e3f3")))
    #expect(airplay.matches(.init(kind: "airplay", value: "8e-b6-65-32-e3-f3")))
    #expect(!airplay.matches(.init(kind: "google_cast", value: "8E:B6:65:32:E3:F3")))
    #expect(!airplay.matches(.init(kind: "airplay", value: "8E:B6:65:32:E3:F4")))
    let display = StaffScreenIdentifier(kind: "macos_display_uuid", scope: "mac-1", value: "ABC")
    #expect(display.matches(.init(kind: "macos_display_uuid", scope: "mac-1", value: "abc")))
    #expect(!display.matches(.init(kind: "macos_display_uuid", scope: "mac-2", value: "abc")))
    #expect(display.matches(.init(kind: "macos_display_uuid", value: "abc")))
}

@Test func physicalScreensDecodeWithOrWithoutAName() throws {
    let named = try JSONDecoder().decode(StaffPhysicalScreen.self, from: Data(
        #"{"id":"p1","name":"Bar TV","identifiers":[{"kind":"airplay","scope":"","value":"8E:B6:65:32:E3:F3"}]}"#.utf8))
    #expect(named.name == "Bar TV")
    #expect(named.identifiers.count == 1)
    let bare = try JSONDecoder().decode(StaffPhysicalScreen.self, from: Data(#"{"id":"p2","identifiers":[]}"#.utf8))
    #expect(bare.name == nil)
}

@Test func featureSidecarsKeepTheirSourcePath() throws {
    let json = #"""
    {"format":"velvet-features/1","source":{"path":"/Music/song.m4a","stamp":"1:2"},
     "recording":{"title":"Song","artist":"Artist"},"analysis":{}}
    """#
    let features = try JSONDecoder().decode(AudioFeatureMetadata.self, from: Data(json.utf8))
    #expect(features.source?.path == "/Music/song.m4a")
}
