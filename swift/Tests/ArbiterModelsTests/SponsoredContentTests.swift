import Foundation
import Testing
@testable import ArbiterModels

/// The sponsored content checker's own rules, as Arbiter and the composers run them.
@Suite struct SponsoredContentTests {
    typealias Check = SponsoredContent

    @Test func aVenuesOwnNightIsLeftToTheModel() {
        let findings = Check.check("Drag bingo tonight at 9! Our gifted DJs spin till 2. Presented by House of Haus.")
        #expect(findings.signals.isEmpty)
        #expect(findings.settled == nil)
        #expect(!findings.isSponsored)
    }

    @Test func anAffiliateLinkWithNoLabelNeedsOne() {
        let findings = Check.check("Obsessed with these boots https://amzn.to/3abcDEF")
        #expect(findings.signals == [.affiliateLink])
        #expect(findings.affiliateHosts == ["amzn.to"])
        #expect(findings.settled == .needsDisclosure)
        #expect(findings.suggestedLabel == "#ad (affiliate link)")
    }

    @Test func aStoreLinkWithSomeonesTagIsAnAffiliateLink() {
        #expect(Check.affiliateHost("https://www.amazon.com/dp/B0123?tag=rick-20") == "amazon.com")
        #expect(Check.affiliateHost("https://www.amazon.com/dp/B0123") == nil)
        #expect(Check.affiliateHost("https://example.com/shop?utm_medium=affiliate") == "example.com")
        #expect(Check.affiliateHost("https://shop.example.com/?tag=summer") == nil)
        #expect(Check.affiliateHost("https://hotmess.social/events/1") == nil)
    }

    @Test func aLabelledPartnershipIsDisclosed() {
        let findings = Check.check("#ad Paid partnership with Glitter Co. Their new palette is unreal.")
        #expect(findings.signals.contains(.paidPartnership))
        #expect(findings.isDisclosed)
        #expect(findings.settled == .disclosed)
    }

    @Test func sponsoredBySaysSoOnItsOwn() {
        #expect(Check.check("Tonight's party is sponsored by Absolut").settled == .disclosed)
    }

    @Test func aPartnershipWithNoLabelNeedsOne() {
        let findings = Check.check("So excited to be in partnership with Glitter Co this Pride!")
        #expect(findings.settled == .needsDisclosure)
        #expect(findings.suggestedLabel == "#ad")
    }

    @Test func aGiftAloneIsLabelledGifted() {
        let findings = Check.check("Thanks @glitterco for sending this PR package!")
        #expect(findings.signals == [.gifted])
        #expect(findings.settled == .needsDisclosure)
        #expect(findings.suggestedLabel == "#gifted")
        #expect(Check.check("#gifted by Glitter Co, love it").settled == .disclosed)
    }

    @Test func aPromoCodeAloneIsLeftToTheModel() {
        let findings = Check.check("Use code DRAG5 for $5 off tickets to Saturday's show")
        #expect(findings.signals == [.promoCode])
        #expect(!findings.isSponsored)
        #expect(findings.settled == nil)
    }

    @Test func anAdultVenueGetsNoAffiliateLinks() {
        let rules = Check.Rules(json: .object(["affiliate_links": .bool(false), "third_party_ads": .bool(true)]))
        let findings = Check.check("#ad grab yours https://rstyle.me/abc", rules: rules)
        #expect(findings.settled == .notAllowed)
        #expect(findings.violations.count == 1)
    }

    @Test func aPaidPartnershipWhereNoOutsideAdsRunGoesToAPerson() {
        let rules = Check.Rules(affiliateLinks: true, thirdPartyAds: false)
        let findings = Check.check("#ad Paid partnership with Glitter Co", rules: rules)
        #expect(findings.settled == nil)
        #expect(findings.reasons.contains { $0.contains("outside brands") })
    }

    @Test func linksSentBesideTheWordsCount() {
        let findings = Check.check("New drop!", links: ["https://go.skimresources.com/?id=1&url=x"])
        #expect(findings.signals == [.affiliateLink])
    }

    @Test func missingRulesAllow() {
        let rules = Check.Rules(json: nil)
        #expect(rules.affiliateLinks && rules.thirdPartyAds)
    }

    @Test func hashtagsNeedTheirOwnWord() {
        #expect(Check.check("Weekend in #adelaide with the girls").signals.isEmpty)
        #expect(Check.check("Weekend in #adelaide with the girls").disclosure == nil)
    }

    @Test func theLabelGoesUpFrontOnce() {
        #expect(Check.labelled("Obsessed with these boots", label: "#ad") == "#ad Obsessed with these boots")
        #expect(Check.labelled("#AD Obsessed", label: "#ad") == "#AD Obsessed")
    }

    @Test func reasonsQuoteNothing() {
        let findings = Check.check("Use code SECRETWORD at https://amzn.to/xyz, in partnership with Glitter Co")
        #expect(!findings.reasons.joined().contains("SECRETWORD"))
        #expect(!findings.reasons.joined().contains("Glitter"))
    }
}
