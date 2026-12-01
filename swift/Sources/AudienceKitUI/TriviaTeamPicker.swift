// tvOS: AudienceKitUI on Apple TV is only the shared look (Theme, DesignTokens, AudienceAvatar) for Velvet's TV app.
#if !os(tvOS)
#if canImport(SwiftUI)
import AudienceKit
import SwiftUI

/// Picks a team for tonight's team trivia at a venue: tonight's teams to join (with how many are on each, never who),
/// a field to start a new one, leaving, and the standings so far. Only team names show on the venue's screens.
///
/// The caller does the calls (``AudienceSession/joinTriviaTeam(teamID:)``,
/// ``AudienceSession/createTriviaTeam(venueID:name:)``, ``AudienceSession/leaveTriviaTeam(venueID:)``) and refreshes
/// ``VenueShow``; each closure returns the server's refusal to show, or nil when it worked.
public struct TriviaTeamPicker: View {
    private let teams: [TriviaTeam]
    private let myTeam: TriviaTeam?
    private let standings: TriviaStandings?
    private let onJoin: @MainActor (TriviaTeam) async -> String?
    private let onCreate: @MainActor (String) async -> String?
    private let onLeave: @MainActor () async -> String?

    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    public init(teams: [TriviaTeam], myTeam: TriviaTeam?, standings: TriviaStandings? = nil,
                onJoin: @escaping @MainActor (TriviaTeam) async -> String?,
                onCreate: @escaping @MainActor (String) async -> String?,
                onLeave: @escaping @MainActor () async -> String?) {
        self.teams = teams
        self.myTeam = myTeam
        self.standings = standings
        self.onJoin = onJoin
        self.onCreate = onCreate
        self.onLeave = onLeave
    }

    private var colors: DesignTokens.Colors { preset.colors(scheme) }
    /// Longest name the server takes.
    static let maxName = 30

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(String(localized: "Team name"), text: $name)
                            .onChange(of: name) { new in
                                if new.count > Self.maxName { name = String(new.prefix(Self.maxName)) }
                            }
                            .submitLabel(.go)
                            .onSubmit { create() }
                        Button(String(localized: "Start")) { create() }
                            .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text(String(localized: "Start a team"))
                } footer: {
                    Text(String(localized: "The name shows on the venue's screens. Who's on a team never does."))
                }

                if !teams.isEmpty {
                    Section(String(localized: "Tonight's teams")) {
                        ForEach(teams) { team in teamRow(team) }
                    }
                }

                if let standings, !standings.teams.isEmpty {
                    Section(String(localized: "Standings")) {
                        ForEach(standings.teams) { row in
                            HStack {
                                Text("\(row.rank)").font(TokenFont.label).monospacedDigit().frame(minWidth: 24)
                                Text(row.team.name).font(TokenFont.body)
                                Spacer()
                                Text("\(row.total)").font(TokenFont.label).monospacedDigit()
                            }
                            .foregroundStyle(Color(row.team.id == myTeam?.id ? colors.accentInk : colors.ink))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                if myTeam != nil {
                    Section {
                        Button(String(localized: "Leave my team"), role: .destructive) {
                            run { await onLeave() }
                        }
                        .disabled(busy)
                    }
                }
            }
            .navigationTitle(String(localized: "Team trivia"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } }
            }
            .alert(String(localized: "Couldn't do that"), isPresented: Binding(get: { error != nil },
                                                                              set: { if !$0 { error = nil } })) {
                Button(String(localized: "OK"), role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func teamRow(_ team: TriviaTeam) -> some View {
        let mine = team.id == myTeam?.id
        return Button {
            guard !mine else { return }
            run { await onJoin(team) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(team.name).font(TokenFont.label).foregroundStyle(Color(colors.ink))
                    Text(team.memberCount == 1 ? String(localized: "1 player")
                         : String(localized: "\(team.memberCount) players"))
                        .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                }
                Spacer()
                if mine {
                    Label(String(localized: "Your team"), systemImage: "checkmark.circle.fill")
                        .labelStyle(.iconOnly).foregroundStyle(Color(colors.accentInk))
                } else {
                    Text(String(localized: "Join")).font(TokenFont.label).foregroundStyle(Color(colors.accentInk))
                }
            }
        }
        .disabled(busy)
        .accessibilityLabel(mine ? String(localized: "\(team.name), your team") : String(localized: "Join \(team.name)"))
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        run {
            let refusal = await onCreate(trimmed)
            if refusal == nil { name = "" }
            return refusal
        }
    }

    private func run(_ action: @escaping @MainActor () async -> String?) {
        busy = true
        Task { @MainActor in
            error = await action()
            busy = false
        }
    }
}
#endif
#endif
