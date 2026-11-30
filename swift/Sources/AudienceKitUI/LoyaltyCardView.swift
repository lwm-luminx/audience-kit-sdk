// tvOS: AudienceKitUI on Apple TV is only the shared look (Theme, DesignTokens, AudienceAvatar) for Velvet's TV app.
#if !os(tvOS)
#if canImport(SwiftUI)
import AudienceKit
import SwiftUI

/// What a guest's phone holds for one loyalty program, read from a ``LoyaltyWallet``: everything ``LoyaltyCardView``
/// draws, for a program on AudienceKit's tokens. Nothing in it came from the server; it is the card.
public struct LoyaltyHeldCard: Sendable, Hashable {
    public let program: LoyaltyProgram
    /// A punch card: stamps held, and rewards to show.
    public var stamps: Int
    public var rewards: [String]
    /// Regulars: weeks counted, and whether a pass is ready to show.
    public var regularWeeks: Int
    public var regularPasses: Int
    /// A discount card: whether it is held, its passes, and whether a new period has started.
    public var holdsDiscountCard: Bool
    public var discountPasses: [String]
    public var needsRenewal: Bool
    /// Days in the app toward a stamp.
    public var activityDays: Int
    /// Tips bought and not yet given.
    public var tips: [LoyaltyTip]

    public init(program: LoyaltyProgram, stamps: Int = 0, rewards: [String] = [], regularWeeks: Int = 0,
                regularPasses: Int = 0, holdsDiscountCard: Bool = false, discountPasses: [String] = [],
                needsRenewal: Bool = false, activityDays: Int = 0, tips: [LoyaltyTip] = [])
    {
        self.program = program
        self.stamps = stamps
        self.rewards = rewards
        self.regularWeeks = regularWeeks
        self.regularPasses = regularPasses
        self.holdsDiscountCard = holdsDiscountCard
        self.discountPasses = discountPasses
        self.needsRenewal = needsRenewal
        self.activityDays = activityDays
        self.tips = tips
    }

    /// Reads the card for `program` from the wallet on this phone.
    public static func read(_ program: LoyaltyProgram, from wallet: LoyaltyWallet) async -> LoyaltyHeldCard {
        var state = LoyaltyHeldCard(program: program)
        if let card = try? await wallet.card(for: program) {
            state.stamps = card.stamps
            state.rewards = card.rewards
        }
        if let standing = try? await wallet.regularStanding(for: program) {
            state.regularWeeks = standing.weeks
            state.regularPasses = standing.passes
        }
        if let discount = try? await wallet.discountCard(for: program) {
            state.holdsDiscountCard = discount.isHeld
            state.discountPasses = discount.passes
            state.needsRenewal = discount.needsRenewal
        }
        state.activityDays = (try? await wallet.activityDays(for: program)) ?? 0
        state.tips = (try? await wallet.tips(for: program)) ?? []
        return state
    }

    /// What the guest holds in tips, in cents.
    public var tipCents: Int { tips.reduce(0) { $0 + $1.cents } }
}

/// What the guest asked a loyalty card to do. The app does it with its ``LoyaltyWallet`` and passes the new
/// ``LoyaltyHeldCard`` back in.
public enum LoyaltyCardAction: Sendable, Hashable {
    /// Open the scanner for a code staff are showing, or one printed on a flyer.
    case scanCode
    /// Trade a full card for its reward.
    case claimReward
    /// Trade weeks of visits for a regular's passes.
    case becomeRegular
    /// Get this period's passes for a discount card.
    case renewCard
    /// Trade days in the app for a stamp.
    case tradeDays
    /// Staff scanned the code that was showing: forget it.
    case used(String)
}

/// One loyalty program as the guest holds it: a punch card's stamps and reward, a discount card's passes, a regular's
/// standing, or tips to give. Nothing fetches here: pass the state (``LoyaltyHeldCard/read(_:from:)``) and act on
/// what `onAction` reports. The codes it shows are the guest's to show staff: they name nobody.
public struct LoyaltyCardView: View {
    private let state: LoyaltyHeldCard
    private let onAction: @MainActor (LoyaltyCardAction) async -> Void
    private let regularPass: (@MainActor () async -> String?)?
    @State private var showing: String?
    @State private var busy = false

    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme

    /// - Parameters:
    ///   - state: the card as the phone holds it.
    ///   - regularPass: makes the code for a regular's pass (``LoyaltyWallet/passToShow(program:at:)``). It is signed
    ///     on the spot and good for about a minute, so it is asked for when the guest taps Show. Nil hides the button.
    ///   - onAction: does what the guest asked and passes the new state back in.
    public init(state: LoyaltyHeldCard, regularPass: (@MainActor () async -> String?)? = nil,
                onAction: @escaping @MainActor (LoyaltyCardAction) async -> Void)
    {
        self.state = state
        self.regularPass = regularPass
        self.onAction = onAction
    }

    private var colors: DesignTokens.Colors { preset.colors(scheme) }
    private var program: LoyaltyProgram { state.program }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Label(program.name, systemImage: icon)
                .font(TokenFont.heading).foregroundStyle(Color(colors.ink))
                .accessibilityAddTraits(.isHeader)
            switch program.kind {
            case .discountCard: discountCard
            case .tips: tips
            default: punchCard
            }
            if program.regularWeeks != nil { regulars }
            if let terms = program.terms, !terms.isEmpty {
                Text(terms).font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
            }
            Text(String(localized: "Your card lives on this phone. Nobody keeps a record of who holds it."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        }
        .padding(DesignTokens.Spacing.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(colors.surfaceRaised), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble))
        .overlay { RoundedRectangle(cornerRadius: DesignTokens.Radius.bubble).strokeBorder(Color(colors.border)) }
        .sheet(item: Binding(get: { showing.map(ShownCode.init) }, set: { showing = $0?.text })) { code in
            LoyaltyCodeSheet(code: code.text, title: program.name) {
                showing = nil
                Task { await onAction(.used(code.text)) }
            }
        }
    }

    private var icon: String {
        switch program.kind {
        case .discountCard: "creditcard"
        case .tips: "banknote"
        default: "seal"
        }
    }

    // MARK: Punch card

    @ViewBuilder private var punchCard: some View {
        let needed = max(program.stampsRequired ?? 0, 1)
        if let reward = program.reward {
            Text(reward).font(TokenFont.subheading).foregroundStyle(Color(colors.accentInk))
        }
        HStack(spacing: DesignTokens.Spacing.s2) {
            ForEach(0 ..< min(needed, 20), id: \.self) { index in
                Image(systemName: index < state.stamps ? "seal.fill" : "seal")
                    .foregroundStyle(Color(index < state.stamps ? colors.accent : colors.border))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(min(state.stamps, needed)) of \(needed) stamps"))
        if let reward = state.rewards.first {
            button(String(localized: "Show your reward"), systemImage: "qrcode", primary: true) { showing = reward }
        } else if state.stamps >= needed {
            button(String(localized: "Claim your reward"), systemImage: "gift", primary: true) {
                await run(.claimReward)
            }
        }
        button(String(localized: "Scan a stamp code"), systemImage: "qrcode.viewfinder", primary: false) {
            await run(.scanCode)
        }
        if let days = program.activityDays {
            HStack {
                Text(String(localized: "\(min(state.activityDays, days)) of \(days) days in the app toward a stamp"))
                    .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                Spacer()
                if state.activityDays >= days {
                    Button(String(localized: "Get the stamp")) { Task { await run(.tradeDays) } }
                        .font(TokenFont.label).disabled(busy)
                }
            }
        }
    }

    // MARK: Discount card

    @ViewBuilder private var discountCard: some View {
        if let reward = program.reward {
            Text(reward).font(TokenFont.subheading).foregroundStyle(Color(colors.accentInk))
        }
        if !state.holdsDiscountCard {
            button(String(localized: "Scan to get the card"), systemImage: "qrcode.viewfinder", primary: true) {
                await run(.scanCode)
            }
        } else if state.needsRenewal {
            button(String(localized: "Get this period's passes"), systemImage: "arrow.clockwise", primary: true) {
                await run(.renewCard)
            }
        }
        if let pass = state.discountPasses.first {
            button(String(localized: "Show for your discount"), systemImage: "qrcode", primary: !state.needsRenewal) {
                showing = pass
            }
            Text(String(localized: "\(state.discountPasses.count) uses left this period"))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        } else if state.holdsDiscountCard, !state.needsRenewal {
            Text(String(localized: "You've used this period's passes. More arrive next period."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        }
    }

    // MARK: Tips

    @ViewBuilder private var tips: some View {
        Text(state.tips.isEmpty
            ? String(localized: "Buy tips at the bar, then give them to a performer from their page.")
            : String(localized: "You're holding \(Self.money(state.tipCents)) in tips to give."))
            .font(TokenFont.body).foregroundStyle(Color(colors.ink))
        button(String(localized: "Scan the bar's code"), systemImage: "qrcode.viewfinder", primary: state.tips.isEmpty) {
            await run(.scanCode)
        }
    }

    // MARK: Regulars

    @ViewBuilder private var regulars: some View {
        if let weeks = program.regularWeeks {
            Divider()
            if let perk = program.regularPerk {
                Text(perk).font(TokenFont.subheading).foregroundStyle(Color(colors.accentInk))
            }
            Text(String(localized: "\(min(state.regularWeeks, weeks)) of \(weeks) weeks as a regular"))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
            if state.regularPasses > 0, let regularPass {
                button(String(localized: "Show your regular's pass"), systemImage: "qrcode", primary: false) {
                    showing = await regularPass()
                }
            } else if state.regularPasses == 0, state.regularWeeks >= weeks {
                button(String(localized: "Get your regular's passes"), systemImage: "person.badge.shield.checkmark",
                       primary: false) { await run(.becomeRegular) }
            }
        }
    }

    // MARK: Pieces

    private func button(_ title: String, systemImage: String, primary: Bool,
                        action: @escaping @MainActor () async -> Void) -> some View
    {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: systemImage).font(TokenFont.label)
                .frame(maxWidth: .infinity).padding(.vertical, DesignTokens.Spacing.s2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(primary ? colors.onAccent : colors.accentInk))
        .background(Color(primary ? colors.accent : colors.surface),
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
        .overlay {
            if !primary { RoundedRectangle(cornerRadius: DesignTokens.Radius.lg).strokeBorder(Color(colors.border)) }
        }
        .disabled(busy)
    }

    private func run(_ action: LoyaltyCardAction) async {
        guard !busy else { return }
        busy = true
        await onAction(action)
        busy = false
    }

    static func money(_ cents: Int) -> String {
        (Double(cents) / 100).formatted(.currency(code: "USD").precision(.fractionLength(cents % 100 == 0 ? 0 : 2)))
    }
}

private struct ShownCode: Identifiable, Hashable {
    let text: String
    var id: String { text }
}

/// A reward or a pass, large, for staff to scan. Each works once: "They scanned it" forgets it from the phone.
struct LoyaltyCodeSheet: View {
    let code: String
    let title: String
    let onUsed: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: DesignTokens.Spacing.s5) {
                Group {
                    if let image = QRCode.image(for: code) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: 300, maxHeight: 300)
                .padding(DesignTokens.Spacing.s4)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel(String(localized: "Code for staff to scan"))
                Text(String(localized: "Show this to staff. It works once.")).foregroundStyle(.secondary)
                Button(String(localized: "They scanned it")) { onUsed() }.buttonStyle(.borderedProminent)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Close")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Gives tips to a performer: pick how many of what the guest holds, then send. For a performer's page.
public struct LoyaltyTipGiver: View {
    private let performer: String
    private let tips: [LoyaltyTip]
    private let onGive: @MainActor ([LoyaltyTip]) async -> Void
    @State private var counts: [Int: Int] = [:]
    @State private var giving = false

    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme

    /// - Parameters:
    ///   - performer: their name, for the button.
    ///   - tips: what the guest holds (``LoyaltyWallet/tips(for:)``).
    ///   - onGive: gives the chosen tips (``LoyaltyWallet/giveTips(_:to:at:program:)``) and refreshes.
    public init(performer: String, tips: [LoyaltyTip], onGive: @escaping @MainActor ([LoyaltyTip]) async -> Void) {
        self.performer = performer
        self.tips = tips
        self.onGive = onGive
    }

    private var colors: DesignTokens.Colors { preset.colors(scheme) }
    private struct Held: Identifiable {
        let cents: Int
        let count: Int
        var id: Int { cents }
    }

    private var held: [Held] {
        Dictionary(grouping: tips, by: \.cents).map { Held(cents: $0.key, count: $0.value.count) }
            .sorted { $0.cents < $1.cents }
    }

    private var chosen: [LoyaltyTip] {
        held.flatMap { amount in tips.filter { $0.cents == amount.cents }.prefix(counts[amount.cents] ?? 0) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            ForEach(held) { amount in
                Stepper(value: Binding(get: { counts[amount.cents] ?? 0 }, set: { counts[amount.cents] = $0 }),
                        in: 0 ... amount.count)
                {
                    Text(String(localized: "\(counts[amount.cents] ?? 0) of \(amount.count) × \(LoyaltyCardView.money(amount.cents))"))
                        .font(TokenFont.body).foregroundStyle(Color(colors.ink))
                }
            }
            let total = chosen.reduce(0) { $0 + $1.cents }
            Button {
                Task {
                    giving = true
                    await onGive(chosen)
                    counts = [:]
                    giving = false
                }
            } label: {
                Text(String(localized: "Tip \(performer) \(LoyaltyCardView.money(total))"))
                    .font(TokenFont.label).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(total == 0 || giving)
            Text(String(localized: "\(performer) sees the tip, not who gave it."))
                .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
        }
    }
}
#endif
#endif
