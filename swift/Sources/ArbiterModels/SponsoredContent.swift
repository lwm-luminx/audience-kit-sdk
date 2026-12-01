import Foundation

/// The sponsored content checker's own rules (audience_kit_api doc/SPONSORED_CONTENT.md): whether a post is paid content
/// (an affiliate link, a brand's paid partnership, something gifted, a promo code) and whether it says so the way the FTC
/// asks (#ad, #sponsored, "Paid partnership", #gifted, "Affiliate link"), and AudienceKit's ad rules for where it goes out.
///
/// Arbiter runs these first on each `sponsored_content` decision and asks its model only about what they can't settle;
/// the Backstage and console composers can run them as people type, to offer the label before a post goes out. Plain
/// text matching on the device: nothing is sent anywhere and nothing is kept.
///
/// ```swift
/// let findings = SponsoredContent.check("Use code TRY20 https://amzn.to/abc")
/// findings.settled        // .needsDisclosure
/// findings.suggestedLabel // "#ad (affiliate link)"
/// SponsoredContent.labelled(text, label: findings.suggestedLabel)
/// ```
public enum SponsoredContent {
    /// The evaluation queue's type.
    public static let evaluationType = "sponsored_content"
    /// The console's worker for it (the API's AI::Workers `sponsored`).
    public static let workerKey = "sponsored"

    /// The decision's options, as the API names them.
    public enum Verdict: String, Codable, Sendable, CaseIterable {
        /// Nobody paid for it, gave anything for it or earns from its links.
        case organic
        /// Paid, gifted or earning from a link, and a clear label says so.
        case disclosed
        /// Paid, gifted or earning from a link, with nothing clear saying so.
        case needsDisclosure = "needs_disclosure"
        /// Paid content where the ad rules forbid it.
        case notAllowed = "not_allowed"
    }

    /// What in a post points to it being paid content. Only the kind is reported, never the words.
    public enum Signal: String, Codable, Sendable, CaseIterable, Comparable {
        /// A link that earns a commission: an affiliate network's host, or a store link carrying an affiliate tag.
        case affiliateLink = "affiliate_link"
        /// A brand paid for it: "sponsored by", "paid partnership", "brand ambassador", "in partnership with".
        case paidPartnership = "paid_partnership"
        /// Something was given for it: a PR package, "sent me", "#gifted".
        case gifted
        /// A discount code. Weak on its own: a venue's own code for its own tickets isn't sponsored.
        case promoCode = "promo_code"

        /// Whether it says on its own that the post is paid content.
        public var isStrong: Bool { self != .promoCode }

        public static func < (lhs: Signal, rhs: Signal) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }
    }

    /// Where the post goes out (the API's `input.rules`). Both allow by default.
    public struct Rules: Codable, Sendable, Hashable {
        /// False at an adult venue: its posts never carry affiliate links.
        public var affiliateLinks: Bool
        /// False in a protected audience with its own app (Hot Mess), in our own apps, in an ad-free audience and at a
        /// venue that doesn't carry ads (a paying venue, by default): no outside brand's paid promotions.
        public var thirdPartyAds: Bool

        public init(affiliateLinks: Bool = true, thirdPartyAds: Bool = true) {
            self.affiliateLinks = affiliateLinks; self.thirdPartyAds = thirdPartyAds
        }

        /// From a decision's `input.rules` (`affiliate_links`, `third_party_ads`); a missing rule allows.
        public init(json: JSONValue?) {
            func flag(_ key: String) -> Bool {
                if case .bool(let value)? = json?[key] { return value }
                return true
            }
            self.init(affiliateLinks: flag("affiliate_links"), thirdPartyAds: flag("third_party_ads"))
        }
    }

    /// What the rules found in one post.
    public struct Findings: Sendable, Hashable {
        /// What points to paid content, strongest first.
        public var signals: [Signal]
        /// The disclosure label the post already carries, as written; nil when there is none.
        public var disclosure: String?
        /// The affiliate links' hosts.
        public var affiliateHosts: [String]
        /// The ad rules it breaks, in a line each.
        public var violations: [String]
        /// The label to add when it needs one.
        public var suggestedLabel: String
        /// The verdict the rules reach on their own; nil when a model (or a person) has to read it.
        public var settled: Verdict?
        /// Why, in short lines that quote nothing from the post.
        public var reasons: [String]

        public var isSponsored: Bool { signals.contains(where: \.isStrong) }
        public var isDisclosed: Bool { disclosure != nil }
    }

    // MARK: Checking

    /// Checks a post's words, and any links sent beside them, against the rules.
    public static func check(_ text: String, links: [String] = [], rules: Rules = Rules()) -> Findings {
        let urls = Array(Set(links + matches(of: urlPattern, in: text))).sorted()
        let hosts = urls.compactMap(affiliateHost).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var signals: Set<Signal> = []
        if !hosts.isEmpty { signals.insert(.affiliateLink) }
        if contains(paidPatterns, in: text) { signals.insert(.paidPartnership) }
        if contains(giftedPatterns, in: text) { signals.insert(.gifted) }
        if contains(promoCodePatterns, in: text) { signals.insert(.promoCode) }
        let disclosure = disclosurePatterns.lazy.compactMap { firstMatch(of: $0, in: text) }.first
        let sorted = signals.sorted()

        var violations: [String] = []
        if signals.contains(.affiliateLink), !rules.affiliateLinks {
            violations.append("Affiliate links aren't allowed at an adult venue")
        }
        // An outside brand's paid promotion where no third-party ads may run. A venue's own nights aren't one, which the
        // words alone can't tell, so this never settles anything: the model reads it and a person decides.
        let thirdParty = signals.contains(.paidPartnership) && !rules.thirdPartyAds

        var reasons = sorted.map(\.reason)
        if let disclosure { reasons.append("It is labelled (\(disclosure.count <= 24 ? disclosure : "a disclosure"))") }
        reasons += violations
        if thirdParty { reasons.append("A paid partnership where no outside brands' ads may run, unless it's the venue's own") }

        let settled: Verdict?
        if !violations.isEmpty {
            settled = .notAllowed
        } else if thirdParty {
            settled = nil
        } else if disclosure != nil {
            settled = .disclosed
        } else if signals.contains(where: \.isStrong) {
            settled = .needsDisclosure
        } else {
            settled = nil
        }
        return Findings(signals: sorted, disclosure: disclosure, affiliateHosts: hosts, violations: violations,
                        suggestedLabel: suggestedLabel(for: signals), settled: settled, reasons: reasons)
    }

    /// The label to add for these signals: "#gifted" for a gift alone, "#ad (affiliate link)" for affiliate links,
    /// else "#ad".
    public static func suggestedLabel(for signals: Set<Signal>) -> String {
        if signals == [.gifted] { return "#gifted" }
        if signals.contains(.affiliateLink) { return "#ad (affiliate link)" }
        return "#ad"
    }

    /// The post with the label up front, where the FTC wants it seen before "more"; unchanged when it already carries it.
    public static func labelled(_ text: String, label: String) -> String {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, text.range(of: label, options: .caseInsensitive) == nil else { return text }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? label : "\(label) \(body)"
    }

    // MARK: Affiliate links

    /// Hosts that only carry affiliate traffic (networks, link shorteners for creators' storefronts).
    static let affiliateHosts: [String] = [
        "amzn.to", "rstyle.me", "liketk.it", "shopstyle.it", "go.skimresources.com", "click.linksynergy.com",
        "linksynergy.com", "anrdoezrs.net", "jdoqocy.com", "tkqlhce.com", "dpbolvw.net", "kqzyfj.com", "awin1.com",
        "shareasale.com", "prf.hn", "sjv.io", "pxf.io", "7eer.net", "ojrq.net", "howl.me", "shopmy.us", "go.magik.ly",
        "fave.co", "avantlink.com", "pntra.com", "pjtra.com", "gopjn.com", "narrativ.com", "bam-x.com",
    ]
    /// Query parameters that tag a store link with someone's affiliate ID (Amazon's `tag`, Impact's `irclickid`, ...).
    static let affiliateParameters: Set<String> = [
        "tag", "affid", "aff_id", "affiliate", "affiliate_id", "irclickid", "clickref", "ranmid", "ranean", "ransiteid",
        "afftrack", "aff_sub", "sscid", "cjevent", "awc",
    ]

    /// The link's host when it earns a commission, else nil.
    static func affiliateHost(_ link: String) -> String? {
        guard let components = URLComponents(string: link), let host = components.host?.lowercased() else { return nil }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if affiliateHosts.contains(where: { bare == $0 || bare.hasSuffix(".\($0)") }) { return bare }
        let tagged = (components.queryItems ?? []).contains { item in
            affiliateParameters.contains(item.name.lowercased()) && !(item.value ?? "").isEmpty
                && (item.name.lowercased() != "tag" || bare.contains("amazon."))
        }
        let utmAffiliate = (components.queryItems ?? []).contains {
            $0.name.lowercased() == "utm_medium" && ($0.value ?? "").lowercased().contains("affiliate")
        }
        return tagged || utmAffiliate ? bare : nil
    }

    // MARK: Patterns

    static let urlPattern = #"https?://[^\s<>"')\]]+"#
    /// Labels that say plainly it's paid content (FTC: "#ad", "#sponsored", "Paid partnership", "Advertisement").
    static let disclosurePatterns: [String] = [
        #"(?<![\w#])#(?:ad|ads|advert|advertisement|sponsored|paidpartnership|paidpartner|gifted|affiliate|affiliatelink)\b"#,
        #"\bpaid partnership\b"#,
        #"\bsponsored (?:by|post|content)\b"#,
        #"\b(?:this|it) (?:is|was) sponsored\b"#,
        #"\badvertisement\b"#,
        #"(?:^|\n)\s*ad\s*[:|·-]"#,
        #"\baffiliate links?\b"#,
        #"\b(?:i|we) (?:may |might |will )?(?:earn|get|receive) (?:a )?(?:small )?commission"#,
        #"\bgifted (?:by|from|to)\b"#,
        #"\b(?:this|these|it|they) (?:was|were) gifted\b"#,
    ]
    static let paidPatterns: [String] = [
        #"\bsponsored by\b"#, #"\bpaid partnership\b"#, #"\bin (?:paid )?partnership with\b"#,
        #"\bbrand ambassador\b"#, #"(?<![\w#])#(?:ambassador|sponsored|ad|paidpartnership)\b"#,
        #"\bpaid (?:me|us) to\b"#, #"\bthanks? (?:to )?@?\w+ for sponsoring\b"#,
    ]
    static let giftedPatterns: [String] = [
        #"(?<![\w#])#(?:gifted|prpackage)\b"#, #"\bgifted (?:by|from|to)\b"#, #"\b(?:was|were) gifted\b"#,
        #"\bpr (?:package|box|haul)\b"#,
        #"\bthanks? (?:to )?@?\w+ for sending\b"#, #"\bsent (?:me|us) (?:this|these|some)\b"#,
    ]
    static let promoCodePatterns: [String] = [
        #"\b(?:use|with|enter|apply) (?:my |our |the )?(?:promo |discount |coupon )?code:? ?[A-Za-z0-9]{3,}"#,
        #"\b(?:promo|discount|coupon) code\b"#,
    ]

    static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines])
    }

    static func firstMatch(of pattern: String, in text: String) -> String? {
        guard let regex = regex(pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        let found = text[range].trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":|·-")))
        return found.isEmpty ? nil : found
    }

    static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = regex(pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    static func contains(_ patterns: [String], in text: String) -> Bool {
        patterns.contains { firstMatch(of: $0, in: text) != nil }
    }
}

extension SponsoredContent.Signal {
    /// A short reason for a person, quoting nothing from the post.
    public var reason: String {
        switch self {
        case .affiliateLink: "It has an affiliate link"
        case .paidPartnership: "It says a brand paid for it or partners with it"
        case .gifted: "It mentions something given for free"
        case .promoCode: "It has a discount code"
        }
    }
}
