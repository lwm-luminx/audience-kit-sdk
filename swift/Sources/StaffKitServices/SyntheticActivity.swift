import Foundation
import AudienceCore

/// A made-up live activity for UI tests and App Store screenshots (Rick, 2026-11-22: "running a synthetic sing along /
/// bingo game"): a bingo game whose host calls a number every few seconds, or a sing-along whose lyrics run from the
/// moment it starts. Debug builds launched with `AK_UI_TEST_ACTIVITY=bingo` or `sing_along` get it from
/// `venueGames(venueID:)` instead of the venue's own, so every screen that follows the live activity shows it with
/// nothing running at the venue; `none` stands for a venue with nothing set, whatever is running there for real (the
/// demo venue may have a game going). Release builds never read the variable.
///
/// The sing-along's song and words are written for this demo; they're not anyone's lyrics.
public enum SyntheticActivity {
    /// The variable a UI test sets on the app's launch environment.
    public static let environmentKey = "AK_UI_TEST_ACTIVITY"
    /// When the demo started: the bingo host's first call and the song's first beat.
    public static let started = Date()

    /// The activity the launch environment asks for, if any. Only Debug builds look.
    public static var requested: String? {
        #if DEBUG
        let value = ProcessInfo.processInfo.environment[environmentKey]
        return value?.isEmpty == false ? value : nil
        #else
        return nil
        #endif
    }

    /// What the screens show for `kind` (`bingo`, `sing_along`, `team_trivia` (a team question, then its answer),
    /// `team_trivia_standings` (answered, with the standings), `drawing`, `drawing_winner`, or `none` for nothing
    /// set) at `now`; nil for any other kind.
    public static func games(_ kind: String, now: Date = Date(), started: Date = started) -> VenueGames? {
        switch kind {
        case "none":
            return VenueGames(followsActivity: true)
        case "bingo":
            return VenueGames(bingo: bingo(now: now, started: started),
                              activity: VenueLiveActivity(kind: VenueLiveActivity.bingo), followsActivity: true)
        case "sing_along":
            let song = singAlong(started: started)
            return VenueGames(activity: VenueLiveActivity(kind: VenueLiveActivity.singAlong, song: song),
                              followsActivity: true)
        case "team_trivia":
            return VenueGames(trivia: teamTrivia(now: now, started: started),
                              activity: VenueLiveActivity(kind: VenueLiveActivity.trivia), followsActivity: true,
                              standings: teamStandings)
        case "team_trivia_standings":
            return VenueGames(trivia: teamTrivia(now: started.addingTimeInterval(600), started: started),
                              activity: VenueLiveActivity(kind: VenueLiveActivity.trivia), followsActivity: true,
                              standings: teamStandings)
        case "drawing":
            return VenueGames(followsActivity: true, drawing: drawing(now: now, started: started, drawn: false))
        case "drawing_winner":
            return VenueGames(followsActivity: true, drawing: drawing(now: now, started: started, drawn: true))
        default:
            return nil
        }
    }

    /// A room drawing for the screens: open with entries ticking up and fifteen minutes on the clock, or with its
    /// winner up. The prize and the winner are made up.
    static func drawing(now: Date, started: Date, drawn: Bool) -> RoomDrawing {
        let entries = 37 + max(0, Int(now.timeIntervalSince(started) / 6))
        return RoomDrawing(id: "synthetic-drawing", prize: "A bottle of bubbly for your table",
                           claimNote: "Show your phone at the bar by 1 AM",
                           drawsAt: ISO8601.string(from: started.addingTimeInterval(15 * 60)),
                           state: drawn ? RoomDrawing.drawn : RoomDrawing.open, entryCount: entries,
                           winnerName: drawn ? "Jamie R." : nil,
                           enterURL: "https://hotmess.social/venues/00000000-0000-0000-0000-000000000000/drawing")
    }

    /// The demo's teams (made-up names).
    static let teamNames = ["Quizteama Aguilera", "Les Quizerables", "Trivia Newton-John", "Sashay Away Team",
                            "The Spilled Tea", "Bar Lessons"]

    /// A team question that runs ninety seconds from the start, a team locking in every twelve seconds, then shows
    /// the answer.
    static func teamTrivia(now: Date, started: Date) -> MarqueeTriviaRound {
        let elapsed = now.timeIntervalSince(started)
        let revealed = elapsed >= 90
        let locked = min(teamNames.count, 1 + max(0, Int(elapsed / 12)))
        let lockIns = teamNames.enumerated().map { index, name in
            MarqueeTriviaLockIn(team: MarqueeTriviaTeam(id: "team-\(index)", name: name), locked: index < locked,
                                correct: revealed && index < locked ? index % 3 != 2 : nil)
        }
        let iso = ISO8601DateFormatter()
        return MarqueeTriviaRound(
            id: "synthetic-team-trivia", statement: "Who released the album Believe in 1998?",
            choices: ["Cher", "Madonna", "Kylie Minogue", "Whitney Houston"].map {
                StaffTriviaRound.Choice(label: $0, count: revealed ? ($0 == "Cher" ? 4 : $0 == "Madonna" ? 2 : 0) : 0)
            },
            voting: !revealed, closesAt: iso.string(from: started.addingTimeInterval(90)),
            answer: revealed ? "Cher" : nil,
            reveal: revealed ? "Its title track was the first big hit to use Auto-Tune as an effect." : nil,
            revealedAt: revealed ? iso.string(from: started.addingTimeInterval(90)) : nil, format: "MULTIPLE_CHOICE",
            roundTitle: "Round 2: Divas", questionNumber: 3, roundSize: 5, teams: true, lockIns: lockIns)
    }

    /// Standings after two rounds, with some movement.
    static let teamStandings = MarqueeTriviaStandings(
        rounds: ["Round 1: Warm-up", "Round 2: Divas"],
        teams: [
            .init(team: .init(id: "team-1", name: teamNames[1]), rank: 1, previousRank: 3, total: 9, roundScores: [4, 5]),
            .init(team: .init(id: "team-0", name: teamNames[0]), rank: 2, previousRank: 1, total: 8, roundScores: [5, 3]),
            .init(team: .init(id: "team-2", name: teamNames[2]), rank: 3, previousRank: 2, total: 7, roundScores: [4, 3]),
            .init(team: .init(id: "team-4", name: teamNames[4]), rank: 4, previousRank: 4, total: 5, roundScores: [2, 3]),
            .init(team: .init(id: "team-3", name: teamNames[3]), rank: 5, previousRank: 6, total: 4, roundScores: [1, 3]),
            .init(team: .init(id: "team-5", name: teamNames[5]), rank: 6, previousRank: 5, total: 3, roundScores: [2, 1]),
        ]
    )

    /// The order the demo host draws the balls in: spread over the board so every column lights up.
    static let draws = [7, 22, 41, 53, 68, 12, 30, 45, 61, 3, 19, 37, 50, 72, 26, 9, 58, 33, 66, 44, 15, 70, 28, 55, 1,
                        39, 63, 18, 47, 74, 11, 34, 60, 24, 52, 5, 42, 69, 31, 57]

    /// Twelve balls already out when the screen comes up, then one more every four seconds, up to forty.
    static func bingo(now: Date, started: Date) -> StaffBingoGame {
        let count = min(draws.count, 12 + max(0, Int(now.timeIntervalSince(started) / 4)))
        let letters = ["B", "I", "N", "G", "O"]
        let calls = draws.prefix(count).map { number in
            let letter = letters[(number - 1) / 15]
            return BingoCall(number: number, letter: letter)
        }
        return StaffBingoGame(id: "synthetic-bingo", pattern: "Four corners", calls: calls,
                              startedAt: ISO8601DateFormatter().string(from: started))
    }

    /// "Velvet Rope", by the demo's house band: a line every four seconds, from three seconds before the screen came up
    /// so the first line is already being sung.
    static func singAlong(started: Date) -> LiveSong {
        let words = [
            "Doors at nine, the line's around the block",
            "Glitter on the sidewalk, hands up on the clock",
            "Velvet rope, let us in tonight",
            "Every face a friend beneath the light",
            "DJ, turn it up and let the bass go low",
            "Everybody sing it, here we go",
            "Velvet rope, we're dancing till it's done",
            "Last call never comes when we're all one",
        ]
        let lines = (words + words).enumerated().map { LiveSong.Line(time: Double($0.offset) * 4, text: $0.element) }
        return LiveSong(title: "Velvet Rope", artist: "The Review Room House Band",
                        startedAt: ISO8601DateFormatter().string(from: started.addingTimeInterval(-3)), lines: lines)
    }
}
