#if !os(tvOS)
#if canImport(SwiftUI)
import AudienceCore
import AudienceKit
import SwiftUI

// The privacy settings screen and the nudge card (the API's doc/PRIVACY_SETTINGS.md). One PrivacySettingsModel feeds
// both, so a nudge accepted on Now shows in settings and the other way round. Rules: "Not now" is as easy as yes, a
// nudge says what turning something on gets them and never what other people are doing, and every setting is one tap
// back off.

/// Loads and changes the signed-in person's privacy settings.
@MainActor
public final class PrivacySettingsModel: ObservableObject {
    /// Nil until ``load()`` has answered, and while the API can't say (signed out, an older API).
    @Published public private(set) var settings: PrivacySettings?
    @Published public private(set) var working = false
    @Published public var error: String?

    public let client: AudienceKitClient

    public init(client: AudienceKitClient) {
        self.client = client
    }

    public func load() async {
        do { settings = try await client.privacySettings() } catch { settings = nil }
    }

    /// Forgets the last person's settings, at sign-out.
    public func forget() {
        settings = nil
        error = nil
    }

    public func choose(_ level: PrivacyLevel) async {
        await change { try await $0.updatePrivacySettings(level: level) }
    }

    public func setShowAtVenues(_ on: Bool) async { await change { try await $0.updatePrivacySettings(showAtVenues: on) } }

    public func setRSVPVisibility(_ visibility: RSVPVisibility) async {
        await change { try await $0.updatePrivacySettings(rsvpVisibility: visibility) }
    }

    public func setNameDisplay(_ display: NameDisplay) async {
        await change { try await $0.updatePrivacySettings(nameDisplay: display) }
    }

    public func setChatPhoto(_ on: Bool) async { await change { try await $0.updatePrivacySettings(chatPhoto: on) } }

    public func accept(_ nudge: PrivacyNudge) async { await change { try await $0.acceptPrivacyNudge(nudge) } }

    public func dismiss(_ nudge: PrivacyNudge) async {
        // Hide it at once; the API keeps the snooze for every device.
        settings?.nudges.removeAll { $0 == nudge }
        await change { try await $0.dismissPrivacyNudge(nudge) }
    }

    private func change(_ call: @escaping (AudienceKitClient) async throws -> PrivacySettings) async {
        working = true
        defer { working = false }
        do {
            settings = try await call(client)
            error = nil
        } catch {
            self.error = "That didn't save. Check your connection and try again."
        }
    }
}

/// The settings screen: the three levels as big choices, then each setting on its own. Push it from a Privacy row.
public struct PrivacySettingsView: View {
    @ObservedObject private var model: PrivacySettingsModel
    private let appName: String
    /// The person's own name, for the "how strangers see your name" example.
    private let exampleName: String
    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme

    public init(model: PrivacySettingsModel, appName: String, exampleName: String = "Aurora B.") {
        self.model = model
        self.appName = appName
        self.exampleName = exampleName
    }

    public var body: some View {
        let colors = preset.colors(scheme)
        List {
            Section {
                Text(PrivacySettingsCopy.intro(appName: appName))
                    .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
            }
            if let settings = model.settings {
                Section {
                    ForEach(PrivacyLevel.choices, id: \.self) { level in
                        levelRow(level, selected: settings.level == level, colors: colors)
                    }
                    if settings.level == .custom {
                        levelRow(.custom, selected: true, colors: colors).disabled(true)
                    }
                }
                Section {
                    Toggle(PrivacySettingsCopy.showAtVenues, isOn: binding(settings.showAtVenues) { await model.setShowAtVenues($0) })
                        .accessibilityIdentifier("privacy.showAtVenues")
                } footer: {
                    Text(PrivacySettingsCopy.showAtVenuesDetail)
                }
                Section {
                    Picker(PrivacySettingsCopy.rsvpVisibility,
                           selection: binding(settings.rsvpVisibility) { await model.setRSVPVisibility($0) }) {
                        ForEach(RSVPVisibility.allCases, id: \.self) { Text(PrivacySettingsCopy.rsvpLabel($0)).tag($0) }
                    }
                    .accessibilityIdentifier("privacy.rsvpVisibility")
                } footer: {
                    Text(PrivacySettingsCopy.rsvpVisibilityDetail)
                }
                Section {
                    Picker(PrivacySettingsCopy.nameDisplay,
                           selection: binding(settings.nameDisplay) { await model.setNameDisplay($0) }) {
                        ForEach(NameDisplay.allCases, id: \.self) {
                            Text(PrivacySettingsCopy.nameLabel($0, example: exampleName)).tag($0)
                        }
                    }
                    .accessibilityIdentifier("privacy.nameDisplay")
                    Toggle(PrivacySettingsCopy.chatPhoto, isOn: binding(settings.chatPhoto) { await model.setChatPhoto($0) })
                        .accessibilityIdentifier("privacy.chatPhoto")
                } footer: {
                    Text("\(PrivacySettingsCopy.nameDisplayDetail) \(PrivacySettingsCopy.chatPhotoDetail)")
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let error = model.error {
                Section { Text(error).foregroundStyle(Color(colors.danger)) }
            }
        }
        .navigationTitle(PrivacySettingsCopy.title)
        .disabled(model.working)
        .task { await model.load() }
    }

    private func levelRow(_ level: PrivacyLevel, selected: Bool, colors: DesignTokens.Colors) -> some View {
        Button {
            Task { await model.choose(level) }
        } label: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.s3) {
                Image(systemName: PrivacySettingsCopy.levelSymbol(level))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(selected ? colors.accent : colors.inkMuted))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                    Text(PrivacySettingsCopy.levelLabel(level)).font(TokenFont.label).foregroundStyle(Color(colors.ink))
                    Text(PrivacySettingsCopy.levelDetail(level))
                        .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Color(colors.accent))
                }
            }
            .padding(.vertical, DesignTokens.Spacing.s1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("privacy.level.\(level.rawValue)")
    }

    private func binding<Value: Sendable>(
        _ value: Value, _ set: @escaping @MainActor @Sendable (Value) async -> Void
    ) -> Binding<Value> {
        Binding(get: { value }, set: { new in Task { @MainActor in await set(new) } })
    }
}

/// One nudge, as a card: what it gets them, a yes button and "Not now". Draws nothing when none of `allowed` is due, so
/// a screen can place it unconditionally. `onReview` opens ``PrivacySettingsView`` for ``PrivacyNudge/review``.
public struct PrivacyNudgeCard: View {
    @ObservedObject private var model: PrivacySettingsModel
    private let allowed: Set<PrivacyNudge>
    private let appName: String
    private let onReview: @MainActor () -> Void
    @Environment(\.audiencePreset) private var preset
    @Environment(\.colorScheme) private var scheme

    public init(model: PrivacySettingsModel, allowed: Set<PrivacyNudge>, appName: String,
                onReview: @escaping @MainActor () -> Void = {})
    {
        self.model = model
        self.allowed = allowed
        self.appName = appName
        self.onReview = onReview
    }

    public var body: some View {
        if let nudge = model.settings?.nudge(in: allowed) {
            let colors = preset.colors(scheme)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.s3) {
                    Image(systemName: PrivacySettingsCopy.nudgeSymbol(nudge))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color(colors.accentInk))
                        .frame(width: 40, height: 40)
                        .background(Color(colors.accentSoft), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                        Text(PrivacySettingsCopy.nudgeTitle(nudge))
                            .font(TokenFont.heading).foregroundStyle(Color(colors.ink))
                            .accessibilityAddTraits(.isHeader)
                        Text(PrivacySettingsCopy.nudgeBody(nudge, appName: appName))
                            .font(TokenFont.bodySm).foregroundStyle(Color(colors.inkMuted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: DesignTokens.Spacing.s2) {
                    Button {
                        if nudge == .review { onReview() } else { Task { await model.accept(nudge) } }
                    } label: {
                        Text(PrivacySettingsCopy.nudgeAction(nudge))
                            .font(TokenFont.label).foregroundStyle(Color(colors.onAccent))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(colors.accent), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("privacyNudge.accept")
                    // As big as yes: declining is never the harder tap.
                    Button {
                        Task { await model.dismiss(nudge) }
                    } label: {
                        Text(PrivacySettingsCopy.notNow)
                            .font(TokenFont.label).foregroundStyle(Color(colors.accentInk))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(colors.accentSoft), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("privacyNudge.notNow")
                }
                .disabled(model.working)
            }
            .padding(DesignTokens.Spacing.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(colors.surfaceRaised), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.photo))
            .overlay { RoundedRectangle(cornerRadius: DesignTokens.Radius.photo).strokeBorder(Color(colors.border)) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("privacyNudge.\(nudge.rawValue)")
        }
    }
}
#endif
#endif
