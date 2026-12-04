import Foundation

/// Local velvet-align audio sidecar. Embeddings are research data, not inferred mood labels.
public struct AudioFeatureMetadata: Decodable, Sendable {
    public let format: String
    public let recording: MediaRecording
    public let analysis: Analysis
    /// The audio file velvet-align measured (`source.path`, canonical), so a player can match the file it is playing.
    public let source: Source?

    public struct Source: Decodable, Sendable {
        public let path: String
    }

    public struct Analysis: Decodable, Sendable {
        public let pitch: SyllableTiming.Pitch?
        public let bass: SyllableTiming.Pitch?
        public let rhythm: Rhythm?
    }

    public struct Rhythm: Decodable, Sendable {
        public let bpm: Double?
        public let beats: [Double]?
        public let beatTimes: [Double]?
        public let beatsPerBar: Int?
        public let downbeats: [Double]?

        public var timing: SyllableTiming.Rhythm? {
            guard let bpm, bpm.isFinite, bpm > 0 else { return nil }
            let times = (beats ?? beatTimes ?? []).filter { $0.isFinite && $0 >= 0 }.sorted()
            guard !times.isEmpty else { return nil }
            return .init(bpm: bpm, beats: times, beatsPerBar: beatsPerBar,
                         downbeats: downbeats?.filter { $0.isFinite && $0 >= 0 })
        }
    }

    /// Preserve authored lyrics and their timing; add audio measurements where absent.
    public func enriching(_ lyrics: SyllableLyrics) -> SyllableLyrics {
        guard format == "velvet-features/1" else { return lyrics }
        var result = lyrics
        result.pitch = result.pitch ?? analysis.pitch
        result.bass = result.bass ?? analysis.bass
        result.rhythm = result.rhythm ?? analysis.rhythm?.timing
        return result
    }
}
