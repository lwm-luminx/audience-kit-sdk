// tvOS: AudienceKitUI on Apple TV is only the shared look (Theme, DesignTokens, AudienceAvatar) for Velvet's TV app.
#if !os(tvOS)
#if canImport(SwiftUI)
import AudienceKit
import SwiftUI

/// A venue's group trivia round as a card for its chat: the question ("Myth or Legend?"), the statement, and a button
/// per choice showing how the room is split. The room talks it over and votes together; tapping a choice votes (or
/// changes the vote) while it's open. Once revealed it shows the answer, the room's call and the story; while a segment
/// holds the answers to its end, it says so. Counts only: nobody is named, scored or ranked.
///
/// A team round (``TriviaRound/teams``) is played by teams instead: the card asks them to join or start a team
/// (`onPickTeam`), lets them pick a choice (or write an answer for fill in the blank) and lock it in for the team
/// (`onLockIn`, final), shows how many teams have locked in, and once revealed whether their team got it.
public struct TriviaRoundCard: View {
    private let round: TriviaRound
    private let onVote: (@MainActor (String) async -> Void)?
    private let team: TriviaTeam?
    private let onLockIn: (@MainActor (String) async -> Void)?
    private let onPickTeam: (@MainActor () -> Void)?
    @State private var picked: String?
    @State private var written = ""

    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme
    @State private var voting: String?

    /// - Parameters:
    ///   - round: the round, e.g. ``VenueShow/trivia``.
    ///   - onVote: votes for a choice (``AudienceSession/voteTrivia(roundID:choice:)``) and refreshes the round; nil
    ///     shows the card without voting, e.g. for someone not at the venue.
    ///   - team: a team round: the user's team tonight, if they're on one (``VenueShow/myTeam``).
    ///   - onLockIn: a team round: locks in the team's answer (``AudienceSession/lockInTrivia(roundID:answer:)``) and
    ///     refreshes the round; nil shows where the teams stand without playing.
    ///   - onPickTeam: a team round: opens the team picker (``TriviaTeamPicker``).
    public init(round: TriviaRound, onVote: (@MainActor (String) async -> Void)? = nil, team: TriviaTeam? = nil,
                onLockIn: (@MainActor (String) async -> Void)? = nil, onPickTeam: (@MainActor () -> Void)? = nil) {
        self.round = round
        self.onVote = onVote
        self.team = team
        self.onLockIn = onLockIn
        self.onPickTeam = onPickTeam
    }

    private var colors: DesignTokens.Colors { preset.colors(scheme) }

    public var body: some View {
        if round.teams { teamBody } else { roomBody }
    }

    private var roomBody: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Label(round.question, systemImage: "sparkles")
                .font(TokenFont.label).foregroundStyle(Color(colors.accentInk))
                .accessibilityAddTraits(.isHeader)
            Text(round.statement).font(TokenFont.subheading).foregroundStyle(Color(colors.ink))
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: DesignTokens.Spacing.s2) {
                ForEach(round.choices) { choice in choiceButton(choice) }
            }
            footer
        }
        .padding(DesignTokens.Spacing.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(colors.surfaceRaised), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble))
        .overlay { RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble).strokeBorder(Color(colors.border)) }
    }

    private func choiceButton(_ choice: TriviaRound.Choice) -> some View {
        let mine = round.myChoice == choice.label
        let right = round.answer == choice.label
        let share = round.share(of: choice)
        return Button {
            guard let onVote, round.voting, voting == nil else { return }
            voting = choice.label
            Task { @MainActor in
                await onVote(choice.label)
                voting = nil
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.s2) {
                if right { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(colors.success)) }
                else if mine { Image(systemName: "hand.raised.fill").foregroundStyle(Color(colors.accentInk)) }
                Text(choice.label).font(TokenFont.label)
                Spacer(minLength: DesignTokens.Spacing.s2)
                if voting == choice.label { ProgressView().controlSize(.small) }
                Text("\(choice.count)").font(TokenFont.bodySm).monospacedDigit()
                    .foregroundStyle(Color(colors.inkMuted))
            }
            .foregroundStyle(Color(colors.ink))
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    Rectangle().fill(Color(right ? colors.successSoft : colors.accentSoft))
                        .frame(width: geometry.size.width * share)
                }
            }
            .background(Color(colors.surface))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                    .strokeBorder(Color(mine ? colors.accent : colors.border), lineWidth: mine ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(onVote == nil || !round.voting)
        .accessibilityLabel(choiceLabel(choice, mine: mine, right: right))
        .accessibilityHint(round.voting && onVote != nil ? String(localized: "Votes for this") : "")
    }

    private func choiceLabel(_ choice: TriviaRound.Choice, mine: Bool, right: Bool) -> String {
        var parts = [choice.label, String(localized: "\(choice.count) votes")]
        if mine { parts.append(String(localized: "your vote")) }
        if right { parts.append(String(localized: "the answer")) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var footer: some View {
        if round.isRevealed, let answer = round.answer {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(String(localized: "It's \(answer). \(roomLine(answer))")).font(TokenFont.label)
                    .foregroundStyle(Color(colors.ink))
                if let reveal = round.reveal, !reveal.isEmpty {
                    Text(reveal).font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if round.voting {
            Text(onVote == nil ? String(localized: "Talk it over with the room.")
                 : String(localized: "Talk it over, then vote as a room. You can change your vote until it closes."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        } else {
            Text(round.revealsAtEnd ? String(localized: "Votes are in. The answers come at the end.")
                 : String(localized: "Votes are in. The answer's coming."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        }
    }

    // MARK: Team mode

    private var myLockIn: String? { round.myTeamAnswer }
    private var canLockIn: Bool { round.voting && team != nil && onLockIn != nil && myLockIn == nil && voting == nil }

    private var teamBody: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            HStack {
                Label(round.isFillBlank ? String(localized: "Team trivia: fill in the blank")
                      : String(localized: "Team trivia: \(round.question)"), systemImage: "person.3.fill")
                    .font(TokenFont.label).foregroundStyle(Color(colors.accentInk))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DesignTokens.Spacing.s2)
                if let team {
                    Button { onPickTeam?() } label: {
                        Text(team.name).font(TokenFont.caption).lineLimit(1)
                            .padding(.horizontal, DesignTokens.Spacing.s2).padding(.vertical, DesignTokens.Spacing.s1)
                            .background(Color(colors.accentSoft), in: Capsule())
                            .foregroundStyle(Color(colors.accentInk))
                    }
                    .buttonStyle(.plain)
                    .disabled(onPickTeam == nil)
                    .accessibilityLabel(String(localized: "Your team, \(team.name)"))
                }
            }
            Text(round.statement).font(TokenFont.subheading).foregroundStyle(Color(colors.ink))
                .fixedSize(horizontal: false, vertical: true)
            if round.isFillBlank {
                fillBlankAnswer
            } else {
                VStack(spacing: DesignTokens.Spacing.s2) {
                    ForEach(round.choices) { choice in teamChoice(choice) }
                }
            }
            teamAction
            teamFooter
        }
        .padding(DesignTokens.Spacing.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(colors.surfaceRaised), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble))
        .overlay { RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble).strokeBorder(Color(colors.border)) }
    }

    private func teamChoice(_ choice: TriviaRound.Choice) -> some View {
        let chosen = (myLockIn ?? picked) == choice.label
        let right = round.answer == choice.label
        return Button {
            guard canLockIn else { return }
            picked = choice.label
        } label: {
            HStack(spacing: DesignTokens.Spacing.s2) {
                if right { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(colors.success)) }
                else if chosen { Image(systemName: myLockIn == nil ? "circle.inset.filled" : "lock.fill")
                    .foregroundStyle(Color(colors.accentInk)) }
                Text(choice.label).font(TokenFont.label)
                Spacer(minLength: DesignTokens.Spacing.s2)
                if round.isRevealed {
                    Text(String(localized: "\(choice.count) teams")).font(TokenFont.bodySm).monospacedDigit()
                        .foregroundStyle(Color(colors.inkMuted))
                }
            }
            .foregroundStyle(Color(colors.ink))
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(right ? colors.successSoft : chosen ? colors.accentSoft : colors.surface))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                    .strokeBorder(Color(chosen ? colors.accent : colors.border), lineWidth: chosen ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(!canLockIn)
        .accessibilityLabel([choice.label, chosen ? String(localized: "your team's pick") : nil,
                             right ? String(localized: "the answer") : nil].compactMap { $0 }.joined(separator: ", "))
    }

    @ViewBuilder
    private var fillBlankAnswer: some View {
        if let myLockIn {
            Label(String(localized: "Locked in: \(myLockIn)"), systemImage: "lock.fill")
                .font(TokenFont.label).foregroundStyle(Color(colors.ink))
        } else if canLockIn {
            TextField(String(localized: "Your team's answer"), text: $written)
                .font(TokenFont.body)
                .padding(DesignTokens.Spacing.s3)
                .background(Color(colors.surface), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
                .overlay { RoundedRectangle(cornerRadius: DesignTokens.Radius.lg).strokeBorder(Color(colors.border)) }
                .submitLabel(.done)
        }
        if let answer = round.answer {
            Text(String(localized: "It's \(answer).")).font(TokenFont.heading).foregroundStyle(Color(colors.ink))
        }
    }

    /// Join a team, or lock in the pick.
    @ViewBuilder
    private var teamAction: some View {
        if round.voting && team == nil && onPickTeam != nil {
            Button { onPickTeam?() } label: {
                Label(String(localized: "Join or start a team to play"), systemImage: "person.badge.plus")
                    .font(TokenFont.label).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        } else if canLockIn {
            let answer = round.isFillBlank ? written.trimmingCharacters(in: .whitespacesAndNewlines) : (picked ?? "")
            Button {
                voting = answer
                Task { @MainActor in
                    await onLockIn?(answer)
                    voting = nil
                    picked = nil
                }
            } label: {
                HStack {
                    if voting != nil { ProgressView().controlSize(.small) }
                    Text(answer.isEmpty ? String(localized: "Pick your team's answer")
                         : String(localized: "Lock in \(answer) for your team"))
                        .font(TokenFont.label).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(answer.isEmpty)
            .accessibilityHint(String(localized: "Your team gets one answer. It can't be changed."))
        }
    }

    @ViewBuilder
    private var teamFooter: some View {
        let teams = round.lockIns.count
        if round.isRevealed {
            let right = round.lockIns.filter { $0.correct == true }.count
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                if let mine = team.flatMap({ team in round.lockIns.first { $0.team.id == team.id } }) {
                    Text(mine.correct == true ? String(localized: "\(mine.team.name) got it. One point.")
                         : mine.locked ? String(localized: "Not this time for \(mine.team.name).")
                         : String(localized: "\(mine.team.name) didn't lock in."))
                        .font(TokenFont.label).foregroundStyle(Color(colors.ink))
                }
                Text(String(localized: "\(right) of \(teams) teams got it.")).font(TokenFont.bodySm)
                    .foregroundStyle(Color(colors.inkMuted))
                if let reveal = round.reveal, !reveal.isEmpty {
                    Text(reveal).font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if round.voting {
            Text(myLockIn != nil
                 ? String(localized: "Locked in. \(round.lockedInCount) of \(teams) teams are in.")
                 : String(localized: "One answer per team, and it's final. \(round.lockedInCount) of \(teams) teams are in."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        } else {
            Text(round.revealsAtEnd ? String(localized: "Answers are in. They're marked at the end.")
                 : String(localized: "Answers are in. The answer's coming."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        }
    }

    private func roomLine(_ answer: String) -> String {
        guard let call = round.roomCall else { return String(localized: "The room was split.") }
        return call == answer ? String(localized: "The room got it.") : String(localized: "The room said \(call).")
    }
}
#endif
#endif
