# Changelog

One changelog for the whole SDK from 0.24.0 on. Earlier releases are in [swift/CHANGELOG.md](swift/CHANGELOG.md)
(through 0.23.0) and [android/CHANGELOG.md](android/CHANGELOG.md) (through 0.19.0).

## Unreleased

- Swift + Kotlin (0.146.0): privacy settings, what a person shows other people (audience_kit_api doc/PRIVACY_SETTINGS.md).
  `privacySettings()`, `updatePrivacySettings(level:showAtVenues:rsvpVisibility:nameDisplay:chatPhoto:)`,
  `dismissPrivacyNudge(_:)`, `acceptPrivacyNudge(_:)`; `PrivacyLevel` (Only me / Friends / Community / custom),
  `RSVPVisibility`, `NameDisplay`, `PrivacyNudge` and shared `PrivacySettingsCopy`. AudienceKitUI adds
  `PrivacySettingsModel`, `PrivacySettingsView` (the levels, then each setting) and `PrivacyNudgeCard`, which draws one
  allowed nudge with "Not now" the same size as yes, or nothing.
- Swift (0.145.0): Threads linking for posting (audience_kit_api #1314). `SocialAccountsClient.threadsAuthorizationURL(_:app:)`
  asks the API's `startSocialThreads` for Threads' sign-in page; `ThreadsSignIn.link(authorizationURL:)` runs it in a
  web authentication session and returns the linked username from `audiencekit-social://threads?handle=…`
  (`ThreadsLink.handle(from:)`, with `.declined` / `.failed(reason)`). `LinkedSocialAccounts.threads`. Offer it only
  where `offeredProviders()` includes "threads": the API lists it once Threads is set up on that server. Not compiled
  here (needs a Mac).
- Swift (0.144.0): the Velvet follow-us slide never shows a Facebook Page by its number. `MarqueeSocial.displayHandle`
  takes `name` and `fallbackName`: a handle that is only a number (5+ digits) shows as the link's `name` (audience_kit_api
  `SocialLink.name`), else the venue's name; `VenueWorkspace.socialProfiles` passes the venue's name, and
  `VenueWorkspace.SocialLink.name` is decoded when a query reads it (none does yet, until the API field is on prod).
- Node: the Velvet TV logic the Google TV app has, for the Samsung TV app (staff-kit `apps/velvet_tizen`).
  `Velvet.tvShowing` picks what a screen shows from its ranked list (board, chat wall, slideshow, photo wall, live
  activity, pickup, menu, song requests); `Velvet.TVRotation` and `TVStagger` run the break slides (safety, tip,
  social, event poster, photo, slogan, slideshow frame) so several screens in a room don't show the same one;
  `Velvet.spotlight`, `boardCode`, `karaokeScan`, `requestedBy`, `comingUp`, `chatTag` and `mixer` fill the board;
  `Velvet.liveShowing` with the bingo, trivia (teams, lock-ins, standings) and sing-along helpers fills the live
  screen. New queries in `Velvet.Queries` (`venueDetails`, `displays`, `photos`, `nowPlaying`, `pickup`, `menu`,
  `requests`, `drawing`, `bingo`, `trivia`, `teamTrivia`, `triviaStandings`, `liveActivity`, `liveSongContent`,
  `screenBackdrops`, `tipBanner`, `safetyPoster`), each checked against the staff schema. Ported case for case
  from the Kotlin `VelvetTvLogic` tests.
- Swift (0.143.0): closed safety alerts for Arbiter. `SafetyResponderClient.closedAlerts(localeID:first:)` reads the
  API's `pastSafetyAlerts` (audience_kit_api, alert history): closed and cancelled alerts the caller covers, newest
  closed first, however long ago, with their outcome and staff note. An API before alert history refuses it.
- Swift + Kotlin (0.142.0): one find-friends card for two ways. `FindFriendsCard(model:offersOtherWay:otherWayName:
  onFind:otherWay:)` takes the app's other way to find friends (Hot Mess: Connect Facebook) and draws both in one
  compact card: "Find your friends", the Contacts and other-way buttons side by side, and "Not now" as a close
  button that hides the whole card for 30 days. `FindFriendsCard(model:onFind:)` is unchanged. New copy
  `ContactMatchingCopy.findYourFriends`, `.contacts` and `.cardBody(otherWay:contacts:)` (Kotlin
  `FIND_YOUR_FRIENDS`, `CONTACTS`, `cardBody`). Not compiled here (SwiftUI needs a Mac).
- Swift + Kotlin (0.141.0): trusted devices, so a member an audience admin vouched for signs in from a jailbroken or
  rooted phone where the audience enforces attestation (the API's `POST /v1/token/trust`, audience_kit_api #1289).
  `enrollTrustedDevice(code:)` spends the admin's one-time code on a certificate over a non-exportable P-256 key
  (Swift `SecureEnclaveTrustedDeviceKey`, Kotlin `KeystoreTrustedDeviceKey` with StrongBox where there is one);
  `TrustedDeviceAttestor` then signs each sign-in's challenge with it (`platform: "certificate"`) and otherwise falls
  back to App Attest / Play Integrity. It's now the default attestor on iOS and in `AudienceKitClient(context, …)`.
  Swift also enrolls WebAuthn security keys such as a YubiKey (`enrollTrustedDevice(code:securityKey: true)`,
  `ASSecurityKeyAuthenticator` and `TrustedDeviceAttestor.withSecurityKeys` in AudienceKitUI; the audience host must
  be a `webcredentials:` associated domain). Not compiled here: the Secure Enclave, AuthenticationServices and
  Android Keystore pieces need a Mac / the Android SDK; the shared logic is tested on Linux and the JVM.
- Swift (0.140.0): TestFlight invites, for Focus. `TestflightInvites` holds the staff endpoint's GraphQL
  (`me { testflightApps testflightTesters(groupId:) }`, `inviteTestflightTester`, `resendTestflightInvite`,
  `removeTestflightTester`) with `TestflightApp`, `TestflightGroup` (`invitable`: external groups only) and
  `TestflightTester` (`displayName`, `stateTitle`, `isPublicLink`), and `TestflightInvitesCopy`. AudienceKit
  administrators only; the API calls App Store Connect (API #1287, whose staff schema this carries, with
  `Audience.ownPerson` and `Person.audienceOwn` from API next).
- Swift (0.139.0): poster sets. `VenueMarqueeSettings.posterSets` (`MarqueePosterSet`: id, name, shared, on, posters;
  the API's `Venue.marqueePosterSets`) and `posterSetsOff`; set with `setMarqueeSettings(venueID:posterSetsOff:)`. With
  sets (`hasPosterSets`), a venue's screens show every poster of the sets it has on, and `hiddenSlogans` no longer
  leaves any out (also left out of the cast board).
- Swift (0.138.0): a venue picks which slides its screens rotate in between looks at the lineup, beyond the Hot Mess
  posters. `VenueMarqueeSettings.eventPosters`, `tipPosters` and `socialSlides` (the API's `Venue.marqueeEventPosters`,
  `marqueeTipPosters`, `marqueeSocialSlides`; all true from a server from before them, with `hasSlideChoices` false),
  read by `marqueeSettings(venueID:)` and set with `setMarqueeSettings(venueID:eventPosters:tipPosters:socialSlides:)`.
  Not compiled here: Swift needs a Mac.
- Swift: post sets (0.137.0), for Backstage. `PostSetsClient.sets()` (the API's `postSets`), `preview(_:for:target:posters:startsOn:)`
  (a `schedulePostSet` dry run, returning `PlannedSetPost`s with each post's time, words, link, poster or `drawn`, and
  whether it's gone by or taken) and `schedule(_:for:accountIDs:...)`. `PostSetTarget` points the posts at a city,
  venue, event or person page; `PostSetPosters` picks the set's own, one of its choices, random, or the page's
  picture. Also `LinkedSocialAccount.isPostable` and `LinkedSocialAccounts.postable(_:)` (connected with no refused
  post), so the apps post through the API instead of opening Instagram or Facebook when a working link exists.
- Swift (0.136.0): a venue's own poster. `TalentManagementClient.venueShare(id:)` reads the venue's name, city, own
  photos, poster art and a signed link to `/venues/<id>` as a `SharePack` with `subjectType` VENUE and no performers,
  for Velvet's poster studio; `posterArt(subjectType:id:)` reads a venue's art too. `addPosterArtwork` is also how the
  studio saves a generated poster as the listing's poster.
- Swift (0.135.0): "Cancel this and all future" for a date of a series, to end the series there.
  `VenueManagementClient.cancelEventAndFollowing(id:)` (the API's `cancelEventAndFollowing`): the date is canceled, the
  series' rule gets an UNTIL the day before, and later dates come off the calendar, except ones people RSVPed to, on a
  ticketing partner or edited on their own, which stay listed as canceled.
- Swift (0.134.0): fixes a crash when a web sign-in comes back on the Mac. `ASWebAuthenticationSession` calls its
  completion on its own queue (macOS: the SafariLaunchAgent XPC queue), and the sign-ins' completion closures were
  main-actor isolated, so Swift's isolation check trapped (`EXC_BREAKPOINT`, Velvet 1.0 (1648)). `FacebookSignIn` (iOS
  and Mac), `InstagramSignIn` and `MastodonSignIn` now run through `WebAuthenticationRun`, whose handler is made off
  the main actor and resumes once. Also Sign in with Google for the staff apps: `StaffGoogleSignIn` (AudienceKit's
  Google iOS client, which the Mac uses too) and `AudienceManagementSession.signIn(google:callbackURL:device:)`
  (`POST /v1/token/google` on the platform).
- Swift: posting now as a listing's linked accounts (0.133.0), for the apps' Post now and the Meta review screencast.
  `SocialAccountsClient.post(_:accountIDs:body:photo:)` (the API's `createSocialPost`; no subscription needed) and
  `posts(of:limit:)` (`Person.socialPosts` / `Venue.socialPosts`), returning `SocialPost` with each account's
  `Delivery` (status, live `remoteUrl`, or the network's `error`). Not compiled here: Swift needs a Mac.
- Swift: a venue's own automatic posting for Velvet (0.132.0). `SocialAutopostsClient.autoposts(venueID:)` and
  `autoposts(of:)` (the API's `Venue.socialAutopostPlan` / `socialPostingEntitled`, API #1271), plus `save(ownerID:)`,
  `approve(_:ownerID:)` and `skip(_:ownerID:)` for a person or a venue; the `personID:` versions call them. Not
  compiled here: Swift needs a Mac.
- Swift tests: the loyalty tests' fake server signs with Security's raw RSA on Apple platforms (CRT elsewhere)
  instead of the full private exponent, which took 46-90 s per signature in a debug build. The loyalty card tests
  timed out on their own, and in a parallel run they held up the shared stub until about 50 other tests timed out.
- Swift (0.131.0): social linking on the Mac, for Velvet's Social tab. `InstagramSignIn` and `MastodonSignIn` now
  build for macOS too (AppKit presentation anchor), and the Mac `FacebookSignIn` takes a `configurationID` and has
  `forLinkingPages(platform:)`, as on iOS. Linking on the Mac (Facebook's publishing dialog, Instagram with `publish`)
  isn't ephemeral, so it reuses the browser's sign-in to the venue's accounts; signing in to AudienceKit still is.
- Swift: the rest of the screen and song-asset calls Velvet Display on staff-kit next was already using (0.130.1),
  which the 0.130.0 recovery missed. `VenueManagementClient.discoveredScreens(venueID:)`,
  `addDiscoveredScreen(id:)` and `linkScreens(displayIDs:)` (the API's `Venue.discoveredScreens`,
  `addDiscoveredVenueScreen` and `linkVenueScreens`); `StaffPhysicalScreen.name`; `StaffScreenIdentifier.matches(_:)`;
  `ensureSongAsset(venueID:hash:body:)` (`reportSongAsset`) and `VenueNowPlaying.songAssetHash`, sent only when set;
  `AudioFeatureMetadata.source` (the sidecar's `source.path`). Built and tested on a Mac with Velvet Display.
- Swift and Android: work recovered from the local Sites/Developer checkout consolidation (0.130.0).
  `VenueManagementClient.reportScreenIdentifiers(displayID:identifiers:)` and `venueScreenIdentities(venueID:)`
  with `StaffScreenIdentifier`/`StaffPhysicalScreen` (the API's `reportVenueScreenIdentifiers` and
  `Display.physicalScreen`), for Velvet Display matching one physical TV across AirPlay, Cast and app routes.
  `AudioFeatureMetadata` reads velvet-align `velvet-features/1` sidecars and fills in pitch, bass and rhythm that
  authored lyrics lack; `SyllableTiming` keeps bass and rhythm when merging. `CommunityResource.religiousAffiliation`
  (Swift and Android) carries the API's `religious_affiliation`. Not compiled here: Swift needs a Mac.
- Swift: AI-generated banners for venue and event pages (0.129.0; audience_kit_api #1266, doc/BANNERS.md).
  `VenueManagementClient.generateVenueBanner(venueID:hint:)`, `venueBanners(venueID:)`, `applyVenueBanner(artID:)`
  for Velvet; `TalentManagementClient.generateEventBanner(eventID:hint:)`, `eventBanners(eventID:)`,
  `applyEventBanner(artID:)` for Backstage. `SharePack.Art.banner` marks kind BANNER, which the poster studio's
  `backgrounds`, `art`, `pending` and `tipBannerUrl` now leave out. `graphql/staff_schema.graphql` updated. Not
  compiled here: Swift needs a Mac.
- Swift: deduplicate StaffKitServices GraphQL fragments and safety alert mutations (0.128.0). `ZoneLineups` and
  `VenueNights` share `VelvetLineupSlot`, `VelvetLineupTask` and `VelvetAppearance` GraphQL fragments across lineup
  queries and mutations; `SafetyAlerts` and `SafetyResponders` share `StaffSafetyAlertMutations` for alert mutations.
  `graphql/*.graphql` are updated with the API's extracted shared GraphQL and StaffQL interfaces.
- Swift: report and block from the staff apps (App Store guideline 1.2, Velvet iOS rejection 2026-12-01) (0.127.0).
  `AudienceManagementSession.reportContent(_:id:reason:block:)`, `blockUser(_:)` and `unblockUser(_:)` call the
  staff endpoint's `reportContent`/`blockUser`/`unblockUser` (a signed-in person, not a venue device).
  `ReportTarget`, `ReportResult` and `ReportCopy` moved from AudienceKit to AudienceCore (AudienceKit re-exports it,
  so callers build unchanged); `ReportCopy` gains comment, post, photo and "Block <name>" wording. Not compiled
  here: Swift needs a Mac.
- Swift: Bluesky and Mastodon posting accounts for Backstage and Velvet (0.126.0; audience_kit_api
  doc/SOCIAL_PUBLISHING.md). `SocialAccountsClient.linkBluesky(_:handle:appPassword:)` (an app password, never the
  account password) and `mastodonAuthorizationURL(_:instance:app:)`, which `MastodonSignIn.link(authorizationURL:)`
  (StaffKitCore) opens in a web authentication session ending at `audiencekit-social://mastodon` with the linked
  handle (`MastodonLink.handle(from:)`). `LinkedSocialAccounts` gains `bluesky`, `mastodon` and `hasConnected`. Neither
  network has an app review. Not compiled in CI: needs a Mac.
- Swift + Android: `PlatformCredit` and `StaffApp` download links carry no `utm_*` tracking parameters any more
  (Rick, 2026-12-01). `source` and `campaign` arguments are kept and ignored, so callers build unchanged. Not
  compiled here: Swift needs a Mac.
- Swift: a troupe on an event's lineup stands as its members on the poster studio's share pack (0.125.0).
  `TalentManagementClient.eventShare(id:)` asks for each lineup person's `members` with their cut-outs, and
  `SharePack.standingAsMembers(_:)` puts them on the poster billed as the troupe (`Performer.troupe`, `billedAs`), so
  `billing` names the troupe once. A troupe keeps its own picture only when none of its members has a cut-out. Not
  compiled in CI: needs a Mac.
- Swift: guests' side of food and drink pickup (0.124.0; audience_kit_api doc/PICKUP_ORDERS.md "Guests"). `PickupOrder`
  (AudienceCore) with `statusLine`, `pickupPlace` and `normalizedNumber`; `AudienceSession.myPickupOrders(venueID:)`,
  `followPickupOrder(venueID:number:)` and `unfollowPickupOrder(venueID:number:)`. A guest can follow a number staff
  haven't started yet (`waiting`). `VenuePickupOrder.Status` gains `waiting` too. Not compiled in CI: needs a Mac.
- Swift and Kotlin: the rest of loyalty (0.123.0; audience_kit_api doc/LOYALTY.md, "Discount cards", "Claim codes",
  "Activity tokens", "Digital tips"). `LoyaltyWallet` gains discount cards on tokens (`discountCard`,
  `claimDiscountCard`, `renewDiscountCard`, `removeDiscountPass`), stamps for days in the app (`collectActivity`, the
  one signed-in loyalty call, and `tradeActivity`, which has no session) and digital tips (`collectTips`, `tips`,
  `giveTips`, `finishGift`). `LoyaltyStampCode` reads printed claim codes (`AKC1.`) and a tips code's
  `.<count>x<cents>`. `LoyaltyKind.tips`, token kinds for cards, passes, activity and tips, `LoyaltyKey.cents`,
  `LoyaltyProgram.cardUses`, `cardWeeks` and `activityDays`. Every request is kept until answered, so a dropped
  connection sends it again unchanged. A card saved by an older SDK still reads.
- Swift and Kotlin: `LoyaltyTagReader` reads a venue's NFC tap tag for a visit (CoreNFC on iOS; reader mode in
  `audiencekit-android`, which now declares the NFC permission as not required). Neither was compiled in CI: they need
  a Mac and an Android SDK build.
- Swift: staff side of loyalty on `VenueManagementClient`: `loyaltyProofs`, `saveLoyaltyTapTag`,
  `removeLoyaltyTapTag`, `loyaltyTotals`, `createLoyaltyClaimCode`, `removeLoyaltyClaimCode`, `grantLoyaltyTips` and
  `loyaltyTipStatement`. `graphql/*.graphql` are the API's schemas as of #1196.
- Swift: fixed a raw string in `VenueScreenLookTests` that stopped the StaffKit tests compiling.
- Swift: board layouts and venue screen themes (audience_kit_api doc/VENUE_DISPLAYS.md, "Layouts and venue themes").
  A board entry has `layout` (`StaffBoardLayout`: Classic, Timeline, Spotlight, Custom), `chatSide` and `layoutId`,
  sent only when set so older servers still take a plain board. `venueScreenLook(venueID:displayID:)` reads the
  venue's `StaffScreenTheme` (colours, type style, logo and corner, overlay), its `StaffScreenLayout`s (blocks on a
  grid, with the server's rules in `problem()` and `fits(_:)`) and the display's board styles, in its own query so a
  server from before them only loses the look; `StaffVenueDisplay.applying(_:)` puts the styles on the ranking.
  `saveVenueScreenTheme`, `saveVenueScreenLayout`, `deleteVenueScreenLayout`, `venueDisplayGroupStyles`.
- Node: Velvet screens on Samsung TVs draw the venue's screen theme. `Velvet.Queries.screenLook` reads the theme and
  the display's board chat side (its own query, so a server from before themes only loses the look), and
  `tvLook(response, displayId)` turns it into the cast receiver's `theme` and `chatSide`, to spread into `tvBoard`'s
  message. `graphql/staff*_schema.graphql` gain the theme fields (audience_kit_api #1179).
- Swift: `VenueCastBoard.theme` and `chatSide` send the venue's screen theme to the cast receiver.
- Swift: room drawings (audience_kit_api doc/ROOM_DRAWINGS.md), a free prize drawing for the people at a venue.
  `RoomDrawing` (AudienceCore) with its countdown and entry labels; guests' `roomDrawing(venueID:)`,
  `enterRoomDrawing(id:)` and `leaveRoomDrawing(id:)` on `AudienceSession`; staff's `currentRoomDrawing`,
  `openRoomDrawing`, `drawRoomDrawing` and `closeRoomDrawing` on `VenueManagementClient`. `VenueGames.drawing` and
  `Showing.drawing`: an open or drawn drawing takes over the games screen. `AK_UI_TEST_ACTIVITY=drawing` and
  `drawing_winner` show a made-up one.
- Swift: food and drink pickup on venue screens (0.122.0; audience_kit_api doc/PICKUP_ORDERS.md). `pickupBoard(venueID:)`
  reads `VenuePickupBoard` (ready orders, what's being made, the 20-second ready `banners`, `orderURL` for the screen's
  one code); `startPickupOrder`, `markPickupOrderReady` (by number or id), `closePickupOrder`; the order screen's menu
  with `menuItems`, `saveMenuItem`, `removeMenuItem`. `StaffVenueDisplay.Screen` gains `.pickup` and `.menu`.

- Swift: team trivia (0.121.0; audience_kit_api team mode). `TriviaRound` reads `teams`, `lockIns` (each team
  tonight, whether it locked in and, once revealed, whether it was right) and `myTeamAnswer`; `VenueShow` reads
  tonight's `teams`, `myTeam` and `standings` (`TriviaStandings`: rounds, and per team rank, previous rank, total and
  points per round), falling back on the show without them on an older API. `createTriviaTeam`, `joinTriviaTeam`,
  `leaveTriviaTeam` and `lockInTrivia` play. AudienceKitUI: `TriviaRoundCard` plays a team round (join a team, pick
  or write an answer, lock it in for the team) and `TriviaTeamPicker` joins, starts or leaves a team and shows the
  standings. Staff: `MarqueeTriviaRound.teams`/`lockIns`, `VenueGames.standings` (`triviaStandings(venueID:)`) for
  the screens, `ShowEntryDraft.teams` for the lineup editors (read from `showDetails`, falling back without it), and
  `AK_UI_TEST_ACTIVITY=team_trivia` / `team_trivia_standings` sample data. Team names only, never players.
  `graphql/*schema.graphql` are the API's from its team trivia branch.

- Swift and Kotlin: regulars (0.120.0; the API's doc/LOYALTY.md, "Regulars by beacon" and "Countersigns"). A guest
  proves they are a regular and nobody keeps track of their visits. `LoyaltyProgram` reads `regularWeeks`,
  `regularPerk` and `regularProof` (falling back on an older API). `LoyaltyWallet.collectVisit` trades what the
  program asks for (the presence beacon's frame, a `LoyaltyTap` read from the bar's tag, or both) for a blind-signed
  visit, one a week; `becomeRegular` trades visits from enough different weeks for eight one-time passes (an
  unfinished trade is sent again unchanged); `passToShow` gives the text staff scan, good for about a minute, and
  `removePass` forgets it. So that a visit or a pass can't be handed to another phone, each is tied to its own
  one-time P-256 key that can't be copied out (`LoyaltyHolderKeys`: `SecureEnclaveLoyaltyKeys` on Apple devices,
  `KeystoreLoyaltyHolderKeys` in `audiencekit-android`): the token's nonce is a hash of the public key, and spending
  it takes a signature from the private one. The binding is checked against the server's vectors in both SDKs.
  `SecureEnclaveLoyaltyKeys` and `KeystoreLoyaltyHolderKeys` have not been built or run on a device yet.
  `graphql/schema.graphql` is the API's as of its next branch.
- Swift and Kotlin: `PlatformCredit.companyEIN` / `COMPANY_EIN`, Love Wins Media, Inc.'s EIN (39-3571165), beside
  the legal name, for legal pages, receipts and tax forms. The credit doesn't show it.
- Swift: sing-along lyrics on a music service's song to the millisecond. `VenueTrackTiming` reads `startedAtMs` and
  `reportedAtMs` (falling back on older APIs), and `clock(serverOffset:)` runs from the service's own start time;
  `venueServerClockOffset(venueID:)` measures how far the server's clock is off this device's (shortest of a few
  round trips to `Venue.music.serverTimeMs`).
- Swift: `venueServiceLyrics(venueID:)` reads `Venue.music.serviceLyrics`: whether a venue's sing-along screens may
  time lyrics to its business music service. Soundtrack says that needs a karaoke license (2026-11-30), so it is off
  until the venue has one on file; false too on an older API or a failed read.
- Swift: Arbiter applets (0.119.0; audience_kit_api doc/ARBITER_APPLETS.md). An applet is one thing Arbiter does on a
  worker Mac instead of the server (cut-outs, poster backgrounds, the sponsored content checker), and on the Mac it is
  one `ArbiterApplet`: a `DecisionEngine` with an `AppletManifest` (its evaluation type, version, Settings name,
  console worker, light or heavy, and its `AppletModelFile`s with their hashes and licenses) and its `readiness()`.
  `AppletReport` is what the Mac tells the queue, and `CableWorkerQueue` is now an `AppletReporter`
  (Mutation.reportArbiterApplets), which answers the applets the queue may send it work for. `graphql/staff_schema.graphql`
  is the API's from its applets branch.
- Swift and Kotlin: loyalty programs that keep the guest's card on their phone and tell the server nothing about them
  (0.118.0; the API's doc/LOYALTY.md, audience_kit_api's loyalty module). `loyaltyPrograms(venueID:)` reads the punch
  cards and discount cards a venue or its chain honors. `LoyaltyWallet` collects a stamp from the code staff show
  (`collectStamp`), trades a full card for a reward (`claimReward`, which resends an unfinished claim unchanged) and
  hands out the reward to show as a QR code. Stamps and rewards are RSA blind signatures (`BlindRSA`: RFC 9474
  RSABSSA-SHA384-PSS, checked against the server's own test vectors), so the server signs tokens it can't see and
  can't match a reward to whoever earned it; the two token calls (`LoyaltyTokenService`) carry no session, cookie or
  SDK header. `LoyaltyProviders` is the seam to everything else: the venue's own card (`CardLoyaltyProvider`, its
  number kept on the phone and drawn as a barcode) and vendor adapters an app registers (`LoyaltyProvider`), which
  know the guest only by `PairwisePseudonym`, an ID that is different at every program and made from a secret that
  never leaves the phone. Secrets go in `KeychainLoyaltyStore` (Swift) or `KeystoreLoyaltyStore` (audiencekit-android).
  StaffKit: `VenueManagementClient.loyaltyDesk(venueID:)`, `grantLoyaltyStamp(programID:venueID:)` and
  `redeemLoyaltyReward(code:venueID:)` for whoever works the door. The schema copies in `graphql/` are the API's as of
  its loyalty branch.
- Swift: Arbiter's sponsored content checker rules (`ArbiterModels.SponsoredContent`). `check(_:links:rules:)` finds
  what points to paid content (affiliate links by host or tag, "sponsored by" and paid partnerships, gifts, promo
  codes), the disclosure the post already carries (#ad, #sponsored, Paid partnership, #gifted, Affiliate link), and the
  ad rules it breaks (`Rules`: no affiliate links at an adult venue; no outside brand's paid promotion where third-party
  ads don't run), and settles the verdict when the words alone do (`settled`), else leaves it to the model. Reasons
  quote nothing from the post. `labelled(_:label:)` puts the suggested label up front. For Arbiter's `sponsored_content`
  decisions (audience_kit_api doc/SPONSORED_CONTENT.md) and the composers.
- Sign-in with a token the host app issued, for apps that already have their own accounts: Swift
  `AudienceSession.signIn(appToken:device:)`, Kotlin `AudienceKitClient.signInWithAppToken(appToken, device)`. The app
  signs a short-lived JWT for the person (`iss`, `sub`, `aud`, `exp`, and `jti` when the audience asks for one-time
  tokens) and the API trades it for an AudienceKit session in that audience only, once the audience has added the app
  as a trusted issuer in the admin console. A refused token is `SIGN_IN_REJECTED`. Needs the API's
  `POST /v1/token/exchange` (audience_kit_api, "App sign-in").
- Swift: Backstage's Tip poster. A performer's `SharePack` carries their tip links (`tips`: Cash App, Venmo, PayPal
  with the handle as fans type it, at most three), picture (`photoUrl`) and home venue's name (`homeVenueName`), each
  from its own best-effort query since `tipping` and `venues` are modules. `tipBannerUrl` is the band across the top:
  the newest painted background, else the venue's first photo, never the performer's own banner (audience_kit_api #1129).
- Swift: Arbiter's embedding models carry their license (`EmbeddingModelSpec.license`), and `EmbeddingCatalog` offers
  only those whose license allows commercial use (`commercialLicenses`: MIT, Apache-2.0, Gemma). NVIDIA's
  Llama-Embed-Nemotron-8B (non-commercial) is gone from the list.
- Swift: Backstage's poster studio. `SharePack` carries what it's of (`subjectType`, `subjectID`), every usable
  headshot cut-out per performer (`Performer.cutouts`, their picture first; the API lists headshots only to whoever may
  change them), the venue's own photos (`venuePhotos`: an event's venue's or a performer's home venue's
  `screenBackdrops`, mostly-text ones left out, at most 12) and backgrounds still being made (`pending`).
  `TalentManagementClient.generatePosterBackground(subjectType:id:orientation:hint:)`, `posterArt(subjectType:id:)` to
  poll it, and `addPosterArtwork(subjectType:id:photo:artistName:width:height:)` for the performer's own poster. No API
  change: the same fields and mutations as the console's poster tabs (audience_kit_api #1125).
- Swift: the server's switch for which networks to offer linking for (`SocialAccountsClient.availability()`,
  `offeredProviders()`, `SocialLinkAvailability`): App Store installs get `socialLinkProviders`, TestFlight, App Review
  and Xcode installs `socialLinkSandboxProviders`. A server without the switch offers none. Needs audience_kit_api #1118.
- Swift and Kotlin: `localPublications` asks the API for the publications covering a locale (`publications(localeId:)`)
  instead of keeping only those whose own locale matches, so a statewide publication (The Utah Review) is among each
  city's local publishers, not only its state's.
- Swift and Kotlin: a review quoted from an article and the article are one card. `coverage(of:)` / `coverage(topic)`
  loads a venue's, event's or person's reviews and news together; `Coverage.merge` puts each article's quotes on one
  `ReviewCard` with the article and leaves that article out of `news`, which is still filled to `newsLimit`.
- Swift and Kotlin: community terms for apps that chat. `termsAccepted()` reads `me.termsAcceptedAt`, `acceptTerms()`
  runs `acceptTerms`, `isTermsRequired` spots the server's `terms_not_accepted` refusal, and `CommunityTermsCopy` holds
  the same words on both platforms. Tonight asks before the first message.
- Swift: a Facebook redirect that reaches the wrong app is sent on whatever Facebook app it came from
  (`FacebookOAuth.forwardingURL`), not only the receiving app's own: an App Store Velvet on the production app now
  hands a Backstage beta's redirect back. `FacebookSignIn` takes `usesFacebookApp`; `forLinkingPages` sets it false, so
  Link Facebook always opens in a web authentication session that takes the redirect itself.
- Swift: large-event passes in Backstage. `EventPassClient` reads an organization's `account(personID:)` (API
  `Person.eventPasses`: `EventPassAccount` with its `offers` and `passes`), starts a web `startCheckout(personID:tier:returnURL:)`
  (Stripe), `record(signedTransaction:personID:)`, `redeem(passID:eventID:)` and `release(passID:)`. `EventPassStore`
  buys the `com.audiencekit.backstage.event_pass.1k/.5k/.10k` consumables with StoreKit 2, the organization's ID as
  the account token, and records each before finishing it.
- Swift, Kotlin and Node: ticket links earn affiliate commission. From a server with `tickets { buyUrl }` (API #1058)
  the event documents ask for it, and `Event.ticketURL` / `ticketUrl` answer it: AudienceKit's link that counts the
  click and tags the ticket page for its platform's affiliate program. Against an older server, or for staff edit
  forms (`StaffKitServices` still reads `tickets { url }`), it's the page as entered.
- Swift: Backstage's volunteer mode. `CrewClient` reads `events()` (API `Audience.myCrewEvents`: each `CrewEvent`
  with `myCrew`, the user's roles, standing, crew code secret and shifts, and `openCrewShifts`, the shifts of their
  roles they may sign up for), `signUp(shiftID:on:)`, `scan(code:eventID:)` for ops and safety crew (`CrewScan`,
  with `idCheckNeeded`) and `confirmIDCheck(memberID:)`. `CrewPass.code(for:at:)` makes the rotating HMV1 crew code
  on the device. `AudienceManagementSession.crewJoinPreview(code:)` and `joinCrew(code:)` join a crew with its join
  code (`/v1/crew/:code`), and `choices(teams: true)` adds the `team` and `crew` audiences Backstage opens for a
  listing's team and event crew. `TalentManagementClient.socialListings()` (API `me.listings.social`) names the
  listings whose social media team they're on, for Backstage to open only their posts.
- Swift: link Instagram for posting without a Facebook Page. `InstagramOAuth(publish: true)` /
  `InstagramSignIn.signIn(publish: true)` asks Instagram to publish too, and
  `SocialAccountsClient.linkInstagram(_:ticket:verifier:)` hands the ticket to `connectSocialInstagram`.
  `LinkedSocialAccounts.instagramHint` now points to Link Instagram.
- Swift: door ID checks are a venue's choice. `DoorIDPolicy.enabled` (API `Venue.doorIdChecks`, off unless a manager
  turns it on; show no ID tools when false, as the API refuses checks there) and `keepsDetails` (Utah's log keeps the
  card's details; everywhere else it keeps only whether the ID passed). `setDoorIDChecks(venueID:enabled:)` flips the
  switch. `notice` (NONE, SIGN, CONSENT) with `noticeText`, and `defense`, from the API's per-state rules: Nebraska's
  door posts a sign, Georgia's asks the guest first. A policy from a server without the switch decodes as
  `enabled: false`. Arizona: `ageOptIn` says whether the venue may keep each guest's age for the visit, `keepsAge`
  whether its log does, and `setDoorIDKeepsAge(venueID:keep:)` flips that switch (API `Venue.doorIdKeepsAge`).
- Swift and Kotlin: the general app's (Tonight's) signed-out guest. `signInAsGuest(device:)` (`POST /v1/token/guest`)
  stores a read-only session and answers the demo room (`GuestDemo`: venue ID and the point to report outside every
  venue); `Credential.guest` / `SignInResult.guest` say a session is one. A guest's refused mutation has
  `isSignInRequired` (FORBIDDEN, reason `sign_in_required`): offer sign-in.
- Swift and Kotlin: `scannedCode(_:)` (`GET /v1/public/codes?url=`) says what a scanned share link, short link or
  safety poster names and where it opens (`ScannedCode.opensIn`: here, the venue's own audience app with its store
  links, or the web).
- Swift and Kotlin: `reportLocation(_:)` records where the device is and answers `WhereYouAre` (the venue it's in, if
  any), so an app that shows only the venue you're at needn't write the mutation itself.
- Swift: end-of-event wind-downs on venue screens (API `screenWindDown`, `windDown`, `saveWindDown`,
  `startWindDown`, `stopWindDown`). `ScreenWindDown` is tonight's closing screen (headline, message, reminder lines,
  `startsAt`/`endsAt`, `showing(at:)` so a screen switches over by itself); `WindDownSettings` a venue's default or
  an event's override, with `inherited` and `effective`; `WindDownChange` sends only changed fields and null to
  inherit. `VenueManagementClient.screenWindDown(venueID:)` answers nil from a server from before wind-downs.

## Node 0.5.3 (2026-11-28)

- Node only: the poster builder's venues carry `adultVenue` (`Website.PosterVenue.adultVenue`, and on
  `PosterEvent.venue.venue`), so a poster offers the adult-venue slogan lines only for a venue flagged for adult
  content, never on the maker's say-so.

## Node 0.5.2 (2026-11-28)

- Node only: `Website.WebsiteClient.audienceStats(subdomain)` reads an audience's public headline numbers
  (`GET /v1/public/audiences/:subdomain/stats`, no sign-in) as `Website.AudienceStats`, for hotmess.social's live
  venues board.

## 0.114.0 (2026-11-28)

- Swift: promotion credit for promoted cards (API `recordAdCreditPurchase`, `Venue.adCredit`, `Person.adCredit`,
  `bookPromoPlacement(payWith: CREDIT)`, doc/AD_CREDIT.md). `PromotionCreditClient` reads a venue's or person's
  credit (`PromotionCreditAccount`: balance, the packs its app sells, latest changes), records a pack bought on the
  App Store or Google Play, and quotes or books a card for a venue or an event, as the venue or (Backstage) as a person
  on its bill (`PromotionBooking`: quote, balance, `creditPack` to offer when short). `PromotionCreditStore`
  (StoreKit 2) buys packs as consumables with the owner's ID as `appAccountToken`, finishing each only once the API
  has recorded it, and resends unfinished ones.
- The staff schema copies are the API's as of its #1027.

## 0.113.0 (2026-11-28)

- Swift: `StorePurchasesClient.record(signedTransaction:for:)` sends a StoreKit transaction to the API's
  `recordStorePurchase` for an audience, venue, person or user, and answers the `StoreEntitlement` it grants. One
  path for Backstage's social posting, Focus's audience plan and Velvet.
- Swift: `SubscriptionStore` (StoreKit 2, Apple platforms): loads products, buys with the owner's ID as
  `appAccountToken`, listens to `Transaction.updates`, restores, and finishes a transaction only once the API has
  recorded it.
- Swift: `SocialAutopostsClient` for a performer's automatic posts in Backstage: whether they hold the social posting
  entitlement, their plan of `my_gig` and `my_post` slots, saving, running and deleting it, and approving or skipping
  its drafts.

## 0.112.0 (2026-11-28)

- Swift (StaffKitServices): a venue's guest Wi-Fi (`VenueGuestWifi`, the API's `Venue.guestWifi`): its network name,
  password, security (WPA, WEP or open), whether it's hidden, whether the venue shows it, and `joinCode`, the `WIFI:`
  code a phone camera joins it from, built by the API. `VenueManagementClient.guestWifi(venueID:)`,
  `setGuestWifi(venueID:ssid:password:security:hidden:shown:)` (a nil password keeps the one it has),
  `showGuestWifi(venueID:_:)` and `removeGuestWifi(venueID:)`. `VenueGuestWifi.joinCode(ssid:password:security:hidden:)`
  builds the same code for a preview, and `VenueGuestWifi.problem(ssid:password:security:)` checks a network against
  the API's rules. `graphql/` schemas refreshed from the API's next.

## Node 0.5.1 (2026-11-27)

- Node only: the website's person page (`Website.Queries.personPage`, `Website.Person`) reads a person's `description`,
  which hotmess.social shows on their page. `graphql/schema.graphql` is refreshed from production's consumer schema.

## 0.110.0 (2026-11-27)

- Swift, Kotlin and Node (node 0.5.0): every client paces its own requests and backs off when the API asks it to, so no app timer
  or retry loop can storm the API (on 2026-11-26 one address sent ~895k requests in a day, nearly all answered
  429). `RequestPacer` (one per `AudienceKitClient`, settable at init) lets up to 20 requests out at once, refilling
  at 8 a second, and makes the rest wait their turn. After a 429, or a 503 with a `Retry-After`, every request fails
  at once with a rate-limited error (Swift `RATE_LIMITED`, Kotlin and Node HTTP 429) without reaching the network,
  until `Retry-After` has passed, or, without one, for 1, 2, 4… seconds up to two minutes after each 429 in a row
  (with up to 25% jitter). A cached answer stands in where there is one. `pausedUntil()` says when it ends. Kotlin's
  `HttpResponse` and Node's `HttpResponse` gain `headers` (the default transports fill them in).

## 0.109.0 (2026-11-27)

- Reviews of a venue, event or person: Swift `reviews(of:)`, Kotlin `reviews(topic)`, newest first. A review that is a
  line quoted from a news article (the API's `featureArticleLink` quotes, e.g. City Weekly's guide to Salt Lake's LGBTQ
  bars) carries that `article`: `isQuote`, and `sourceName` for the publication to credit; open the article to read
  the rest. Empty on APIs without reviews, and for locales.

## 0.108.1 (2026-11-26)

- Swift: `AudienceKitClient` refreshes a session token only in its last 7 days (was 30). Staff sessions last 30
  days, so every staff token was due as soon as it was issued: each session refreshed on its first call and then
  hourly, about 46 `POST /v1/token/refresh` a minute across the apps.

## 0.108.0 (2026-11-26)

- StaffKit: Link Facebook and Link Instagram, for posting as a listing's Facebook Page and the Instagram professional
  account linked to it (the API's doc/SOCIAL_PUBLISHING.md). `SocialAccountsClient` reads a person's or venue's
  posting accounts (`LinkedSocialAccounts`, `LinkedSocialAccount`), links the Page with the code from Facebook's
  dialog (`linkFacebook(_:code:redirectURI:facebookAppID:pageID:)`; the API exchanges it) and unlinks an account.
  `ManagementPlatform.facebookPublishLoginConfigurationID` is the publishing Login for Business configuration
  (production 1658512575778916 on AudienceKit - Platform, next 1160883476308008 on AudienceKit - Next; `canLinkSocialAccounts` is false for a platform without one), and
  `FacebookSignIn.forLinkingPages(platform:)` opens the dialog with it. Needs the API's `facebookCode` and
  `redirectUri` on `connectSocialFacebook` (audience_kit_api #979).

## 0.107.0 (2026-11-26)

- StaffKit: YouTube videos as playlist tracks, and gathering their licenses (API doc/MEDIA_LICENSES.md). Many queer
  artists release a song only on YouTube, with no ISRC for a venue's music service or PRO license to cover.
  `VenueManagementClient.addMediaPlaylistLinks(playlistID:links:position:title:)` adds YouTube videos or Spotify
  tracks to a playlist from their links; `mediaPlaylistTracks(playlistID:)` reads its tracks (`MediaTrack`: YouTube
  link and channel, `youtubeOnly`, rights holder, `MediaLicenseStatus`); `mediaLicenses(_:)` lists the ones to gather
  (needed and requested by default) and `setMediaLicense(itemID:status:rightsHolder:note:)` records where one
  stands. Needs the API's `addMediaPlaylistLinks` and `MediaItem` license fields (audience_kit_api #974).

## 0.106.0 (2026-11-26)

- StaffKit: Backstage's departure timeline. `TalentManagementClient.showNightDepartures()` reads, by event, where each
  of the performer's coming appearances is (`ShowNightDeparture`: the venue's latitude, longitude and address) and
  when they go on (their first spot on its lineup, theirs or a troupe's, with its curtain call). It is its own query,
  so the listings still load against an API without it. `setShowNightPlan(eventID:times:)` hands the API only the
  times the app worked out (`ShowNightPlanTimes`: ready by, leave by, arrive by, curtain), for the show-night Live
  Activity it pushes; the phone's location stays on the phone. Needs the API's `setShowNightPlan` and
  `PersonEventEdge.appearances`.

## 0.105.0 (2026-11-26)

- StaffKit: letting go of a safety alert on staff devices (API doc/SAFETY_ALERTS.md, "Retention"). The API sends a
  silent push (`kind = safety_alert_retract`) once an alert's thread is deleted, or when the counselor takes the
  venue's staff out of the guest's side. `SafetyAlertRetraction(userInfo:)` reads it; on iOS and the Mac `apply()`
  takes that alert's delivered and pending notifications down (scope `.all`) and posts
  `SafetyAlertRetraction.received` for open screens. `reportSafetyAlertScreenshot(id:)` (Velvet) and
  `SafetyResponderClient.reportScreenshot(id:)` (Arbiter) put a screenshot of an alert in the crisis audit log.
  The staff schemas are refreshed from the API.

## 0.104.0 (2026-11-26)

- StaffKit: staff-only notes in a safety alert's thread (API doc/SAFETY_ALERTS.md, "The thread and its two rooms").
  `StaffSafetyAlert.Message.staffOnly` (API `internal`, false from an older API) marks a note the guest never sees,
  and `SafetyResponderClient.sendMessage(id:body:staffOnly:)` and `sendSafetyAlertMessage(id:body:staffOnly:)` send
  one. `StaffSafetyAlert.Message` has a public initializer, for showing a line before the API answers.

## 0.103.0 (2026-11-26)

- StaffKit: applying to be a safety responder (API doc/SAFETY_ALERTS.md, "Applying"). `SafetyResponderApplyClient`, on
  the audience-less staffql, lists the communities someone belongs to and their applications (`overview()`), applies
  with the accreditation they hold (`apply(_:)`, `SafetyResponderApplicationInput`) and withdraws (`withdraw(id:)`).
  Admins read an audience's queue with `SafetyResponderClient.applications(status:)` and decide with
  `review(id:approve:localeIDs:note:)`. `SafetyResponderApplication.credentials` lists the accreditations to offer.

## 0.102.0 (2026-11-26)

- StaffKit: `SafetyResponderClient.coverEveryVenue(kind:)`, so an admin can make themselves a safety responder for
  every venue from Arbiter (API `saveSafetyResponder` without `userId`).

## 0.101.0 (2026-11-26)

- StaffKitServices: safety responders, the social workers and moderators who back up venue staff on safety alerts
  from Arbiter (API doc/SAFETY_ALERTS.md, "Responders"). `SafetyResponderClient` reads the alerts the caller covers
  (`alerts(localeID:)`, the whole community or their locales; admins every venue), their own settings
  (`responder()`, `SafetyResponder`: kind, coverage, when they're pushed) and changes them (`setDuty`), registers Arbiter for pushes (`registerDevice`), and acts on an
  alert as venue staff do (`see`, `acknowledge`, `sendMessage`, `shareSupport`, `close`), plus `shareResource`, which
  puts a community resource (`resources(localeID:)`) in the thread and its chat room. `StaffSafetyAlert` gains
  `venue` (with its locale), `acknowledgedByResponder` and each message's shared `resource` (`SharedResource`, with `sensitive`), all
  optional so Velvet's reads are unchanged. `SafetyAlertPush.isForResponder` tells a responder's push apart. The
  staff and consumer schemas are refreshed from the API's next branch.

## 0.100.0 (2026-11-25)

- StaffKitServices: MagTek card readers at the door, through Magensa's Unigate gateway (API `Payments::Magtek`).
  `VenueManagementClient.connectMagtek` / `disconnectMagtek` / `cardReaderAccount` manage a venue's MagTek account
  (its Magensa credentials, next to the Stripe or Square account the apps pay; `VenuePaymentAccount.Provider.magtek`,
  `processorName`). `chargeCoverAtDoor` sells a walk-in's cover with the ARQC a MagTek reader or Tap to Pay on iPhone
  produced (`DoorCardSale`: approved, message, the pass), and `tapToPayToken` gets the Magensa-signed token that
  activates ProximityReader. The staff and consumer schemas are refreshed from the API's next branch.

## 0.99.1 (2026-11-25)

- StaffKitServices: reading a karaoke app's queue off the venue's Mac. `KaraokeQueueTurn` and `KaraokeQueueText`
  (Foundation only, so the Velvet helper compiles it in) turn a window's recognized text or Accessibility rows into
  turns; `VenueManagementClient.reportKaraokeQueue` sends them and `karaokeQueue(venueID:)` reads the venue's queue.

## 0.99.0 (2026-11-25)

- StaffKitServices: `VelvetScreenAdvert`, the `_velvet._tcp` Bonjour advert Velvet on Apple TV and Google TV publish
  (TXT v, platform, device, display, venue, audience, app, build, model), so the Velvet helper on the venue's Mac finds
  our own TV apps and keeps each on one screen record with its AirPlay and Chromecast adverts.

## 0.98.4 (2026-11-25)

- StaffKitServices: Backstage's show-night Live Activity tokens, `TalentManagementClient.registerShowNightToken` (the
  app's push-to-start token with the listing chosen, or one activity's own token with its event) and
  `endShowNightToken`, so the API (ShowNight) starts the activity on the day, follows a moved event and ends it after
  the set. The staff schemas are refreshed for them.

## 0.98.3 (2026-11-25)

- StaffKitServices: `VenueMusicControl` change from staff-kit #466 (Velvet Display's steadier Soundtrack lyrics
  clock), which landed on staff-kit's copy after the move.

## 0.98.2 (2026-11-25)

- StaffKitServices: partner offers for a venue's managers, `VenueManagementClient.referralOffers(venueID:placement:)`,
  `recordReferralOfferClick` and `dismissReferralOffer` (staff-kit #465, which landed on staff-kit's copy just after
  the move). The staff schemas are refreshed for `referralOffers`.

## 0.98.1 (2026-11-25)

- StaffKitServices: `VenueMusicControl` follows a venue's Soundtrack or Rockbot player (staff-kit #461, which landed
  on staff-kit's copy just before the move).
- StaffKitTests: `VenueClockTests` passes on a device set to a 24-hour clock.

## 0.98.0 (2026-11-25)

- Sign in with Google for Swift (Rick, 2026-11-25: "lets add google sign in to hotmess ios"), matching Kotlin's
  `signInWithGoogle` / `connectGoogle`, without Google's SDK:
  - `AudienceSession.signIn(googleIDToken:accessToken:name:device:)` and `connectGoogle(idToken:device:)`
    (`POST /v1/token/google`; connecting sends the session and a refusal keeps it).
  - `GoogleOAuthClient` / `GoogleAuthorization`: Google's consent URL for an iOS OAuth client with PKCE (S256),
    `audience` = the server (web) client so the ID token is issued for a client the API already accepts, the redirect
    to the reversed client ID, and the code-for-tokens form. `signIn(google:callbackURL:device:connect:)` finishes it;
    `googleTokens(authorization:callbackURL:)` stops at Google's tokens.
  - AudienceKitUI: `WebAuthenticationSession.signInWithGoogle(_:client:device:scopes:connect:)` runs the whole thing;
    `GoogleSignInCopy` has the button words.

## 0.97.0 (2026-11-25)

- StaffKit's API modules move here from the private staff-kit repository and are now part of the public SDK (Rick,
  2026-11-24: "keep the UX components binary only and the API components open"). New Swift products:
  - `StaffKitCore`: the staff session (`AudienceManagementSession`, platform sign-in, audience selection, scoped
    venue-device sessions, `StaffCredentialStore`) and `StaffCable`, the Action Cable socket for staff subscriptions.
  - `StaffKitServices`: the staffql clients, feeds and models (venues, talent, events and lineups, the door, chat
    moderation, cover, devices, the decision queue).
  - `ArbiterModels`: Arbiter's engine-facing types and protocols. `ArbiterControl`: Arbiter's control-socket protocol.
  
  Source moved as is, without staff-kit's history. Their tests come along (`StaffKitTests`, `ArbiterModelsTests`,
  `ArbiterControlTests`), and CI checks their GraphQL documents against the staff schemas, now in `graphql/`.
  StaffKit's SwiftUI modules (StaffKitUI, ArbiterUI, SoapboxUI, VenueMarqueeUI, StaffOnboarding) stay private and
  ship only as binaries from lwm-luminx/staff-kit-binaries.
- CI's Swift coverage floor stays at 85% for the member modules (87.7% now). StaffKit's API modules get their own
  floor at the 68.2% they arrived with, to be raised as their tests grow.
- `scripts/graphql/check.mjs` takes staff-kit's newer copy: literals joined with `+` are one document, and `{name}`
  placeholders aren't selections.

## 0.96.1 (2026-11-25)

- AudienceKitUI: `AppCheckView.swift` and `ContactMatchingModel.swift` import Combine. Without it, builds with library
  evolution (StaffKit's binary package, Xcode 27.2) fail on `@Published` and `ObservableObject`. No API change.

## 0.96.0 (2026-11-24)

- "Show more" news (Rick, 2026-11-24: Hot Mess 2.10 "ensure news has a show more view", "with local publishers at the
  top and a combined list of articles after"). Swift and Kotlin:
  - `articlesPage(localeID:publicationID:first:after:)` (Kotlin `articlesPage(localeId, publicationId, first,
    after)`): a page of `soapbox.articles` with `ArticlesPage.endCursor` and `hasNextPage`, for lists that load more
    as they scroll. `ArticlesPage.empty` / `EMPTY` without Soapbox.
  - `localPublications(localeID:)`: the publications covering a locale, for the publishers at the top of its news.

## 0.95.0 (2026-11-23)

- A lone KJ, DJ or VJ hosts the night (Rick, 2026-11-23: "if the only linked person is a KJ they are a defacto
  host").
  - `Event.hostedBy` (Swift, Kotlin; Node `eventHostedBy`): who to bill after "Hosted by": hosts, then jockeys as
    billed (["Mama Alma", "KJ Dalton"]), or ["KJ Dalton"] alone. `Event.isHostedByJockey` when the jockey is the only
    host.
  - Swift `VenueLineup.jockeyCaption` says "Your host tonight" when the jockey is the only one, and `hostNames` bills
    jockeys ("Sign up in person with KJ Dalton").

## 0.94.0 (2026-11-23)

- Jockeys: the KJ, DJ or VJ of a night (Swift, Kotlin and Node; audience_kit_api #881, Rick 2026-11-22: "KJ Dalton"
  beside the host). One role, labelled by the kind of night: KJ at karaoke, VJ for video or visuals, else DJ. Needs
  audience_kit_api #894; on an older API the fields are left out (SchemaShape, or the lineup's next try) and come back
  empty.
  - `Event.jockeys`, `jockeyLabel` and `jockeyTitles` (["KJ Dalton"]); `JockeyTitle.text(label:name:)`. Node:
    `eventJockeys`, `eventJockeyTitles`, `jockeyTitle`.
  - Swift `VenueLineup.jockeysTonight` and `jockeyLabel` (`jockeysTonight` / `jockeyLabelTonight`),
    `featuredJockeys` for the host row beside `featuredHost`, and `jockeyTitle(_:)`. `featuredHost` skips a host
    entry whose people are all jockeys (a KJ put on now as the host shows once, as the KJ), and `hostNames` adds the
    jockeys, so "Sign up in person with Dalton" names the KJ. `featuredJockeys` entries are titled "KJ Dalton", and
    `jockeyCaption` ("Your KJ tonight") goes under them: `VenueHostRow(host:links:onTip:onSelect:caption:)`.
- graphql/schema.graphql: the API's next consumer schema with the jockey fields.

## 0.93.0 (2026-11-23)

- Choosing a Soapbox publication to work on, like choosing a locale (Swift and Kotlin; Rick, 2026-11-23, "soapbox
  needs a select publisher like selecting a locale - with search and near me for admins to use it"). Staff
  documents (`# endpoint: staff`) for StaffKit's Soapbox; no API change.
  - `PublisherChooserDocuments.publishersQuery` (`myPublications`, every publication for the audience's admins, with
    its locale's ancestors and point) and `localesAtQuery` (`locales(at:)`), with their answers.
  - `PublisherDirectory`: by name; `search(_:)` ranks names, then masthead or person, then the place covered
    ("Utah" finds every Utah paper), ignoring case and accents; `nearby(_:containing:radius:limit:)` puts the
    publications covering a locale the device is in first, then the closest within 150 km.
  - `PublisherRecents`: the ones chosen last in an audience on the device, newest first (Swift keeps them in
    `UserDefaults`; Kotlin gives the key and `adding`).

## 0.92.0 (2026-11-23)

- Drops 0.91.0's KaraFun song search (Rick, 2026-11-23: "we dont want to say 'search karafun'"): `KaraokeSongbook`
  and `VenueKaraoke.songbookSearchURL(_:)` are gone, and `KaraokeQueue` on a KaraFun night with no code shows only
  "Sign up in person with Dalton".

## 0.91.0 (2026-11-23)

- KaraFun nights with no code (Swift; Rick, 2026-11-23, "search without queue with a sign up in person flow").
  - `VenueKaraoke.signsUpInPerson`: a partner's night tonight with no session to join. `KaraokeQueue` shows "Sign up
    in person with Dalton" (`KaraokeSignUpInPerson.text(hostNames:)`, from `VenueLineup.hostNames`, the featured
    host) in place of "Ask the host how to join the karaoke session.", and still no queue or Sign up to sing.
  - Find a song: on a KaraFun night `KaraokeQueue` has a search box that opens KaraFun's songbook search
    (`KaraokeSongbook.searchURL(provider:query:)`, `VenueKaraoke.songbookSearchURL(_:)`), so guests can pick a song
    without signing up in the app. KaraFun's catalog API is partnership-only, so this opens its site.

## 0.90.0 (2026-11-23)

- Privacy choices, per audience (Swift and Kotlin; Rick, 2026-11-23, "per audience data collection / ad choices /
  dont-sell-my-data and buy-back-my-privacy"). Needs audience_kit_api's privacy choices (doc/PRIVACY_CHOICES.md); on an
  older API `privacy()` fails, so apps should hide the row when it does.
  - `privacy()`: what the audience offers (`PrivacyOffer`: `choices`, `passCents`, `passDays`) and what the member
    chose (`PrivacyChoices`: the do-not-sell-or-share opt-out and how it was made, including a Global Privacy Control
    signal, ad measurement, personalized ads, and a running privacy pass). Signed out, the defaults.
  - `updatePrivacyChoices(...)` / `setPrivacyChoice(_:on:)`: one switch per call, the same call both ways.
  - `startPrivacyPass(returnURL:)`: a one-off web Checkout for the audience's privacy pass (no paid cards, no optional
    data use, nothing renews). Offer it only where `PrivacyChoicesCopy.isPassOffered` says: US storefronts, or the web.
  - `PrivacyChoicesCopy`: the words for the screen ("Your privacy choices"), each choice and the pass, not yet
    reviewed by a lawyer.
- `graphql/schema.graphql` brought up to the API's next with the privacy choices.

## 0.89.0 (2026-11-23)

- Festivals and the events that are part of them (Swift and Kotlin; Rick, 2026-11-22, Pride festivals as
  super-events). Needs audience_kit_api #862; on an older API both are nil.
  - `Event.parentEvent`: the festival or conference an event is part of (`EventSummary`: id, name, start, end), for a
    "Part of …" row. Lists and `event(id:)` ask for it.
  - `Event.childEvents`: the events that are part of a festival (its parade and the bars' parties), soonest first.
    Only `event(id:)` asks for these.
  - The API's city lists now leave a festival's parts out, so a festival shows once.
- `graphql/schema.graphql` brought up to the API's next.

## 0.88.0 (2026-11-22)

- An audience's own cards for staff apps (Swift and Kotlin; Rick, 2026-11-22, "Soapbox iOS lacks card / ad
  management"). AudienceCore `AudienceCards` / `com.audiencekit.AudienceCards`: the staff-endpoint documents behind
  Olympus Audience › Cards (`promoPlacements`, `savePromoPlacement`, `deletePromoPlacement`), so Soapbox's admins
  add, change, pause and remove the audience's promoted, charity and announcement cards.
  - `AudienceCard` (status from its dates and pause, `editable`, weekly viewers), `AudienceCardDraft` (with
    `problems` checked before sending), `AudienceCardCategory`, `AudienceCardScreen`, `AudienceCardsLevel`.
  - Publishers' ads come back in the same API list and are left out; they stay `SoapboxAds`.
  - `AudienceCardsCopy` for the words the apps show.

## 0.87.0 (2026-11-21)

- The Spotify bridge (Swift and Kotlin; Rick, 2026-11-21, "connects and bridges in the music from personal libraries
  to venues and back out"). Needs audience_kit_api #838; on an older API the reads answer nil. Nobody signs in to
  Spotify, and Spotify only plays on the person's own account.
  - `spotifyLink(url:)` / `spotifyLink(url)`: what a shared or pasted Spotify link names (`SpotifyLink`: kind,
    title, artist, artwork, URI, link, embed player).
  - `requestSong(venueID:spotifyURL:title:note:)` / `requestSong(venueId, spotifyUrl, title, note)`: a song request
    from a Spotify song link.
  - `setList(eventID:)` / `setList(eventId)`: the night's set list as a public Spotify playlist (`EventSetList`), for
    a Listen in Spotify button.
  - `SpotifyLink.firstLink(in:)` / `SpotifyLink.firstLink(text)`: the Spotify link in shared text.
- `graphql/schema.graphql` brought up to the API's next.

## 0.86.0 (2026-11-21)

- Sliding-scale cover (Swift, Kotlin and Node; Rick, 2026-11-21, "build out sliding scale cover, max, min,
  suggested"). Needs audience_kit_api's `CoverCharge.scale` and `buyCover(amount:)`.
  - `CoverCharge.scale` (`CoverScale`: `min`, `max`, `suggested`), null for a fixed cover; the charge's `amount` is
    then the suggested amount.
  - `buyCover(venueID:amountCents:)` / `buyCover(venueId, amountCents)`: what the buyer chose for each cover, from
    min to max; left out, the suggested (or fixed) amount.
  - `CoverScale.step` / `clamped` (`clamp` in Kotlin): a picker's whole-dollar steps, kept in the range.

## 0.85.0 (2026-11-21)

- `cachedVenues(maxAge:)` / `cachedVenues(maxAgeMillis)` (Swift and Kotlin; Rick, 2026-11-21, "venues list is slow
  to load"): the venues `venues()` last fetched, read from the GraphQL cache without asking the API, so a Venues
  screen draws at once and refreshes behind them. `venues()` now keeps its answer under a fixed cache key
  (`venuesCacheKey` / `VENUES_CACHE_KEY`, "Venues") whatever the audience's modules, so the list is found after a
  relaunch, before the session has learned the audience's schema shape. Lists kept under the old key are fetched
  again once.

## 0.84.0 (2026-11-20)

- Sing-along nights (Swift and Kotlin; Rick, 2026-11-20, "showing the rotation / requesting a song flows" for Hot Mess
  2.9). Reads what audience_kit_api already serves on production (#760, `Venue.music.nowPlaying`); nothing new is
  needed there.
  - `singAlong(eventID:)`: whether an event is a sing-along (`Event.karaoke.singAlong`), its playlist (`url`, `uri`,
    `shuffle`, `tracks`) and its venue's rotation now. `nowPlaying(venueID:)` refreshes the rotation alone. Both drop
    a report past its `expiresAt`.
  - `NowPlaying` (title, artist, artwork, `upNext`), `SingAlongPlaylist`, `SingAlongTrack`.
  - For the request picker: `pickableTracks(matching:)` (A to Z, searched by title and artist ignoring case, accents
    and punctuation) and `status(of:)`: playing now, up next, requested by me, or in the queue. Requests go through
    the existing `requestSong`.
  - graphql/schema.graphql refreshed from audience_kit_api next.

## 0.83.0 (2026-11-20)

- Apple TV (Rick, 2026-11-20, "build a tvOS app for the same bundle id as velvet"). The Swift package now lists
  tvOS 17, so Velvet on Apple TV can link it. AudienceCore and AudienceKit build for tvOS as they are. On tvOS,
  AudienceKitUI has only the shared look: `Theme`, `DesignTokens` and `AudienceAvatar`. Its screens and sheets (update
  prompts, find friends, karaoke, song requests, calendar, Discord, App Check, delete account) are left out there,
  since they need iOS or macOS. iOS and macOS builds are unchanged.

## 0.82.0 (2026-11-19)

- Proposed changes and "Not a duplicate" undo for staff apps (Swift and Kotlin; Rick, 2026-11-19, "build out the
  proposed changes and duplicates features into focus"). The GraphQL runs on the staff endpoint, which audience_kit_api
  next already serves; nothing new is needed there.
  - `ProposedChanges`: the review queue (`submissions(open:first:)`, 24 at a time as on the console), its open count,
    `decideSubmission` (approve, approve another social handle with EDIT_APPROVE, reject with a reason, ask the
    venue), `headshotsToReview` with approve and remove, and `venues { dismissedDuplicates }` with
    `restoreVenueDuplicate`.
  - `ProposedChange` reads a `Submission` for a row: `title`, `source`, `changes` (field, from, to), social `choices`
    with `choiceProfiles`, `evidenceLinks`, `researchLine` and `decisionLine`. `HeadshotToReview` and
    `VenueDuplicateDismissal` read the other two lists.
  - `ProposedChangesCopy`: the console's words for them.

## 0.81.0 (2026-11-19)

- Roll-ups (Swift and Kotlin; Rick, 2026-11-19, "when events have linked entities they roll up and can be queried for
  the venue that holds them"). Needs audience_kit_api's `rollUp` (doc/ROLL_UP.md); returns nothing where the API
  doesn't have it yet.
  - `rollUp(id:kinds:limit:statuses:)`: the items (podcast episodes, films, series episodes, articles, people) linked
    to a venue, event, event series, person or locale, or to anything under it, newest first. A venue's include
    those linked to its events, so an episode recorded live at a party shows among the hosting venue's items.
  - `RolledUpItem` is flat for a list row: `kind`, `title`, `subtitle` (the event, a film's year, an episode's code),
    `url`, `artworkUrl`, `streamUrl`, `publishedAt`, `event`, `status`, `isMatched` (found by fuzzy matching) and
    `score`. Each item type's fragment is left out where the audience lacks its module.

## 0.80.0 (2026-11-19)

- Feature an event's host before anyone puts them on (Swift; Rick, 2026-11-19, "the hosts don't pull forward to the
  Now page for an event"). Needs audience_kit_api `IVenuePeople.hostsTonight`; an API without it is asked again
  without it, as with the signup cutoff.
  - `VenueLineup.hostsTonight`: who's hosting at the venue now (the hosts on now, else the event under way's lineup
    hosts, else the hosts listed on it).
  - `VenueLineup.featuredHost`: the host entry on now, else the karaoke host, else the first of `hostsTonight` as an
    upcoming host entry, for `VenueHostRow` and its Tip.
  - The `VenueLineup` document is now `Queries.venueLineup(hosts:cutoff:)` and is rendered for the schema check.

## 0.79.0 (2026-11-18)

- Venue opening hours (Swift and Kotlin; Rick, 2026-11-18, "Venues aren't showing open closed hours so we saw
  places not open in tonight"). Needs audience_kit_api #734 (`profile { places { hours } }`); left out of the query
  where the API doesn't have it yet.
  - `Venue.hours`: `OpeningHours` with `status` (OPEN, CLOSED, UNKNOWN, CLOSED_TEMPORARILY, CLOSED_PERMANENTLY),
    `isOpen`, `label` ("Open until 2 AM", "Opens at 4 PM", in the venue's time zone), `opensAt`, `closesAt`,
    `lines` (the week, a line a day), `timeZone` and `isClosedForNow`. `PlacesProfile.hours` in Kotlin.
  - `venueFields` asks for it (`OPENING_HOURS_FIELDS` / `openingHoursFields`); `PlacesProfile` joins the listing
    types the schema shape checks.

## 0.78.0 (2026-11-17)

- Soapbox publishers' ads, rate sheet and media library (Swift and Kotlin; Rick, 2026-11-17, "get the soapbox
  management of cards / ads / media into a build"). Needs audience_kit_api #698.
  - Readers' side (AudienceKit; `AudienceKitClient`): `publisherAd(articleID:)` / `publisherAdForArticle` and
    `publisherAd(publicationID:)` / `publisherAdForPublication`, the one ad after an article or on a publication's
    page; `PromoCard.soldBy` and `isPublisherAd`; `PublisherAdCopy`.
  - Managers' and admins' side (AudienceCore; `com.audiencekit.SoapboxAds`), staff endpoint only: documents for a
    publication's ads, rate sheet and media, saving (with a dry run that returns problems), deleting, admins'
    review queue, approve or turn down, take down, switching a publication's ads on and the audience's mode, with
    their variables and answers. `PublisherAd`, `PublisherAdDraft`, `PublisherAdStatus`, `PublisherAdSpot`,
    `PublisherAdsMode`, `PublisherAdWeek` (weekly readers, under 20 shown as fewer than 20), `PublicationRateSheet`,
    `PublicationRate`, `PublicationMediaItem`; `SoapboxAdsCopy`.

## 0.77.0 (2026-11-17)

- Add with AI in Focus (Swift and Kotlin; Rick, 2026-11-17, "an add path for people and venues that fills out via
  AI"). Needs audience_kit_api #702 (`researchListing`, `Audience.listingResearch`), staff endpoint only.
  - `ListingResearch`: `startMutation`/`START_MUTATION`, `query`/`QUERY`, their variables, the poll interval and
    timeout; `ListingResearchDraft` (the AI's draft: fields, `links` as provider and handle, `evidence`, same-name
    `matches`, `locale`, a venue's `googlePlaceId`), `ListingResearchKind`, `ListingResearchState`.
  - `ListingResearchCopy`: the words every staff app shows.

## 0.76.0 (2026-11-17)

- Deleting and merging listings from a staff app (Swift and Kotlin; Rick, 2026-11-17, "I'd like delete venue / page in
  focus as well as merge"). For Focus; the API has had the mutations for the web console.
  - `ListingCuration` (AudienceCore; `com.audiencekit.ListingCuration`): the staff-endpoint documents
    `deleteMutation` (`deleteVenue`), `deletePersonMutation` (`deletePerson`), `mergeMutation` (`mergeVenue` with
    `takeFromSource`), `duplicatesQuery` (`venues { duplicates }`) and `dismissDuplicateMutation`
    (`dismissVenueDuplicate`), their variables, and their answers (`DeleteResponse`, `MergeResponse`,
    `DuplicatesResponse`; on Kotlin `parseDelete`, `parseMerge`, `parseDuplicates`).
  - `VenueMergeField` (with `offered`, the choices a phone's merge form shows), `VenueDuplicateReason`,
    `VenueDuplicate` (with `reasonLine`) and, on Kotlin, `VenueMergeResult` and `VenueMergeCount`.
  - `ListingCurationCopy`: the shared words, matching the web console's.

## 0.75.0 (2026-11-16)

- Friend matching from contacts (Swift and Kotlin; Rick, 2026-11-16, "build out the friend matching with twilio sms
  verification"). The API has had it since audience_kit_api #22; this is the client side. Needs audience_kit_api
  #684 for `textCodesAvailable` and `contactHash`; against an older API the SDK asks without them.
  - `ContactHashing` (AudienceCore; `com.audiencekit.ContactHashing`): the hashing spec from the API's
    doc/CONTACT_FRIEND_MATCHING.md. `normalizeName`, `e164(_:region:)` (a saved number to E.164, using the phone's
    region for numbers without a country code), `hash(firstName:lastName:e164:)` and `batch(_:region:limit:)`, which
    turns `DeviceContact`s into a `ContactHashBatch`: the shuffled hashes to send, how many contacts they cover, how
    many were skipped and why, and the saved name behind each hash, which stays on the phone. Swift and Kotlin are
    tested against the same vectors.
  - `ContactMatching` (`me.contactMatching`), `ContactMatch`, `FriendRequest`, and on the session/client:
    `contactMatching()`, `startContactPhoneVerification`, `verifyContactPhone`, `checkContacts`,
    `setContactMatchName`, `disableContactMatching`, `sendFriendRequest`, `respondToFriendRequest`.
    `ContactMatching.canOffer` is false while the platform can't text codes.
  - `ContactMatchNames`: what each match is saved as ("In your contacts as Jordan Park"), kept on the phone only
    (`UserDefaults`; on Android a `ContactMatchNameStore`, with `contactMatchNames(context, audienceId)` in
    audiencekit-android).
  - `ContactMatchingCopy`: the shared words.
  - AudienceKitUI (Swift): `ContactMatchingModel`, `FindFriendsCard`, `FindFriendsFlow` (what happens, name and
    number, the code, the contacts prompt, the check, the matches), `ContactMatchesView`, `FriendRequestCards`,
    `ContactMatchingSettings`, and `ContactsReader`, which reads only names and numbers. Apps add
    `NSContactsUsageDescription`.
  - audiencekit-android: `DeviceContacts.read(context)` reads names and numbers from the phone's contacts
    (the app declares and asks for `READ_CONTACTS`), and `DeviceContacts.region(context)` gives the phone's region.

## 0.74.0 (2026-11-16)

- Ping and Quickie chats (Rick, 2026-11-16, "build out pings and quickie using ephemeral chat via XMPP"; API
  audience_kit_api #681, doc/PRIVATE_CHATS.md). A short-lived chat for a ping's circle, or a Quickie pair once both
  accepted. It lives in a private room on the XMPP server and is deleted when it closes; apps still talk only GraphQL.
  - `PrivateChat` (`id`, `closesAt`, `messages`), `PrivateChatMessage` (`id`, `chatId`, `body`, `isMine`, `sender`,
    `sentAt`), and `PrivateChat.graphQLFields` / `PrivateChat.GRAPHQL_FIELDS` to put in an app's own ping or Quickie
    query (`chat { … }` on `Ping` and `PairUpMatch`).
  - `pingChat(pingID:)`, `sendPrivateChatMessage(_:chatID:)`, and on the cable `privateChats(audienceID:)`: every chat
    the person is in, as `PrivateChatUpdate` (`.event(.message)` / `.event(.closed)`). Kotlin: `pingChat(pingId)`,
    `sendPrivateChatMessage(body, chatId)`, `CableConnection.privateChats(audienceId)`.
  - `ReportTarget.privateMessage` / `PRIVATE_MESSAGE` reports a line by its id. `PrivateChatCopy` for shared wording.
  - graphql/schema.graphql updated from the API branch.

## 0.73.0 (2026-11-16)

- On-device GraphQL cache (Swift and Kotlin; Rick, 2026-11-15, "build our local cache for data so we get less errors if data is
  flakey with a background update job"). Off unless the app passes one, so nothing changes for other callers.
  - `AudienceSession(cache:defaultCachePolicy:)`: a `GraphQLCache` (`FileGraphQLCache` in Caches, readable after first
    unlock so background refreshes work; `InMemoryGraphQLCache` for tests) and the policy for calls that don't pass one.
  - `GraphQLCachePolicy`: `.networkOnly` (default), `.networkFirst(maxAge:)` (the last good answer, a week at most,
    when the API can't answer: offline, 5xx, GraphQL errors, undecodable responses; refusals such as 401/403/404 and
    `undefinedField`, which the SDK retries with fewer fields, still throw), `.cacheFirst(freshFor:maxAge:)`, and
    `.refresh` (keep a good answer, never serve one: for background jobs that need to see failures and back off).
  - `graphQL(...)` takes `cachePolicy:` and `cacheKey:`; `graphQLResult(...)` says whether the answer is from the
    network or the cache, when it was fetched and why the API failed; `cachedGraphQL(...)` reads the cache only, for
    screens that show the last answer at once. Only queries are kept, plus mutations given a `cacheKey`. Entries are
    keyed by API, audience, person, endpoint and document plus sorted variables; sign-out and account deletion empty
    the cache, and entries past the default policy's max age are pruned at launch.
  - `layout(screen:...)` keeps each screen's layout under one key (`Layout:<screen>`), so a failing Layout request
    returns the last layout instead of failing (and an app that refetches on failure stops looping).
  - `VisitedLocales`: the locales the person has been in lately, on the phone only (`UserDefaults`, per audience, 5
    within 30 days by default), for apps to choose what a background refresh keeps fresh.
  - `RefreshBackoff`: spaces background refreshes, doubling after each failure (15 minutes to 6 hours by default).
  - Kotlin: the same on `AudienceKitClient(cache = …, defaultCachePolicy = …)`: `GraphQLCachePolicy.NetworkOnly`,
    `NetworkFirst`, `CacheFirst`, `Refresh`; `graphQLResult`, `cachedGraphQL`; `FileGraphQLCache(directory)` (pass a
    folder under `context.cacheDir`); `VisitedLocales(store)` with `FileVisitedLocaleStore` (under
    `noBackupFilesDir`); `RefreshBackoff`. Entries are keyed by the session token's JWT `sub`. audiencekit-android: `AudienceKitClient(context, …, cache, defaultCachePolicy)`, `graphQLCache(context)` and `visitedLocales(context, audienceId)`.

## 0.72.0 (2026-11-16)

- `Branding.facebookScopes` (`facebook_scopes`): the Facebook permissions an audience's apps ask for at sign-in,
  `production` for store builds and `nonProduction` for debug and simulator builds, so they change without a new app
  build (Rick, 2026-11-16). `scopes(nonProduction:)` picks one. `nil` from an older API; apps keep built-in lists for
  that. Needs audience_kit_api #667.

## 0.71.0 (2026-11-15)

- Digital flyers and community resources (Rick, 2026-11-15, "Digital Flyers & Safety Resources"). Needs API next
  (audience_kit_api, "Digital flyers and community resources"); an older API has no `FlyersCard` type and the layout
  simply leaves the fragment out.
  - `CardKind.flyers` / `CardKind.FLYERS`: the city's flyers on Now, chosen by the server from the city and the time
    only. `LayoutCard.flyers` carries the disclosure ("Based on your city and the time, nothing else."), the explainer
    link and the pool. Each `DigitalFlyer` has a server-chosen `tone` (gentle, health, playful), a `category` and its
    tone's `lines`.
  - `FlyerDismissals`: dismiss one flyer or hide a category, on the phone only (Swift: `UserDefaults`, never iCloud;
    Kotlin: a `FlyerDismissalStore`, `FlyerDismissalPreferences` on Android, to keep out of Auto Backup). Never sent.
  - `FlyerLinePicker`: a random line per showing, never the same one twice in a row on that phone.
  - `communityDirectory(localeID:)` / `communityDirectory(localeId)`: a city's whole resource directory, fetched
    without the session token, filtered on the phone (`resources(for:)` / `resourcesFor(need)`), with neutral titles
    and `sensitive` for DV and stalking resources. `flyerCopy()` reads the categories, "I need..." choices, advocacy
    lines and quick-exit label.
- An `undefinedType` error (a fragment on a type an older API lacks) now makes the SDK ask the schema and retry, like
  `undefinedField`.
- `graphql/schema.graphql` refreshed from the API.

## 0.70.0 (2026-11-15)

- National news (Rick, 2026-11-15: "Arbiter needs new research task to determine what publisher articles should be
  featured nationally"). `nationalArticles(localeID:first:)` (Swift) / `nationalArticles(localeId, first)` (Kotlin)
  read the articles an audience's admins featured nationally in the last 14 days, most recently featured first:
  Arbiter weighs the newest articles from trusted publications and a person decides each one. Empty for an audience
  without Soapbox or an API without national news (no `Article.featuredNationally`). Needs API next
  (audience_kit_api, "Soapbox national news").
- Kotlin: when Play Integrity can't give a verdict, the sign-in now says why instead of `attest_failed`.
  `DeviceAttestor.failureReason(error)` (default `attest_failed`) names the reason sent as `attestation.reason`;
  `PlayIntegrityAttestor` answers Play's own error as `pi_<code>` (`pi_play_services_version_outdated`,
  `pi_play_store_not_found`, `pi_play_store_account_not_found`, `pi_network_error`, …). The API turns these into
  words the person can act on and records them for admins (Rick, 2026-11-15: "We need some info for android when
  there are safety net failures").

## 0.69.1 (2026-11-14)

- Android: `audiencekit-android` depends on `androidx.fragment:fragment` 1.8.9. Play Integrity pulls in Fragment 1.1.0
  through Play services, and Play Console flags that as an outdated SDK (Hack Different 1.1.0 in production).

## 0.69.0 (2026-11-14)

- Kotlin: read-only rooms, as Swift already has. `ChatRoomEvent.Joined` gains `readOnly` and `replyUrl`: when a room
  mirrors a provider's channel (a read-only Discord bridge), people read and report its messages but sending fails,
  so hide the composer and offer `replyUrl` to reply on Discord. The chat subscription now asks for both. For Hack
  Different Android parity (Rick, 2026-11-14).

## 0.68.0 (2026-11-14)

- Tip to read without ads (Rick, 2026-11-14: "we should build tip to remove all ads to soapbox content"). A reader
  tips a Soapbox publication, all of it the publisher's (no cut, like performers' tips), and a tip of at least
  `adFreeTipCents` reads that publication without ads for `adFreeDays`. `Publication` gains `adFreeOffered`,
  `adFreeTipCents`, `adFreeDays`, `viewerAdFree` and `viewerAdFreeUntil`; `PublicationSummary` gains
  `adFreeOffered`; `Article` gains `viewerAdFree` (`showsWithoutAds`: leave ads and sponsored spots out around it).
  The fields are only asked for when the API has them. A tip tied to ads going away isn't a gift in the stores'
  eyes, so it's paid on the web: `startAdFreeTip(publicationID:amountCents:)` returns `AdFreeTipCheckout` with a
  `checkoutURL` to open in the reader's browser, then `confirmTip(id:)` (`TipConfirmation`, `readsAdFreeUntil`)
  when they come back. Offer it only where `AdFreeTips.isOffered(_:storefrontCountryCode:)` says so: US storefronts
  only. `AdFreeTips` has the words, the same on iOS and Android. Needs API next (audience_kit_api, "Tip a Soapbox
  publication to read it without ads").

## 0.67.1 (2026-11-14)

- Tests and CI only, no change to the SDK's behavior. Every AudienceKitUI view (the lineup strip, karaoke queue and
  signup, song requests, the trivia card, the host row, avatars, the update sheet, screen and banner, the calendar
  menu, community chat links, the credit footer, Delete Account, Connect Discord, Check the app, staff app links and
  the theme presets) is hosted in a window in its states, light and dark and at a large accessibility text size
  (`swift/Tests/AudienceKitTests/UI`). The views that call the API talk to a `GraphQLStub`. AudienceKitUI's line
  coverage on macOS goes from 0.2% to 77%. These tests need SwiftUI and AppKit, so Linux builds them to nothing and
  its 85% floor is unchanged. Run them with `swift test` on a Mac; the `apple` CI job now runs it too.

## 0.67.0 (2026-11-14)

- Reporting an intimate image shared without consent (regulatory review, 2026-11-14). `ReportCopy.reasons` /
  `REASONS` gain "Intimate image shared without consent" (`ReportCopy.intimateImage` / `INTIMATE_IMAGE`). The API
  gives a report with that reason a 48-hour deadline and tells the admins so, which is what the US Take It Down
  Act asks of an app that hosts people's photos. Apps that list `ReportCopy.reasons` show it with no change.

## 0.66.0 (2026-11-14)

- No silent attestation failures (Rick, 2026-11-14: "build out warnings about no SafetyNet or DeviceCheck and that
  it prevents login on the login paths so no silent errors"). `deviceAttestationNotice()` on iOS and Android answers
  the warning a login screen shows when the device can't attest (no App Attest, no Play Integrity, or no attestor
  at all): a `DeviceAttestationNotice` with `reason`, `blocksSignIn`, `title` and `message`. It reads the audience's
  policy from `GET /v1/token/methods` (`deviceAttestation`, audience_kit_api security hardening PR); the message
  says outright when sign-in is blocked. Nil when the device can attest or the audience doesn't check. A refused
  sign-in still throws `deviceNotTrusted`, whose message from the API now says why and what to do.

## 0.65.0 (2026-11-14)

- Sessions expire (Rick, 2026-11-14: "build in exp to tokens"). The API now puts an `exp` on session tokens (90 days
  for a member, 30 for staff; audience_kit_api security hardening PR) and `expiresAt` is no longer null. On iOS the
  SDK refreshes by itself: before a call, when the token has under 30 days left or ran out up to 30 days ago, it
  trades it at `POST /v1/token/refresh` and stores the new credential (no `SessionEvent`; it retries at most hourly
  when offline). `refreshSession()` does it on demand. Venue device credentials are left alone, they end with their
  grant. Android has `refreshSession()` already but does not yet call it by itself; that is a follow-up, and tokens
  minted before this are good until 2027-02-15.
- The iOS Keychain item is now `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, so a session token is not carried
  to another device by a backup restore or device transfer. Existing items change the next time the credential is
  saved (a sign-in or a refresh).

## 0.64.0 (2026-11-14)

- Publisher ads are the publisher's (Rick, 2026-11-14: "when showing soapbox content the user will acknowledge that
  the publisher is responsible for their ad relationship"; "this relationship is to support the publishers and let
  them continue to support writers and content"; "we take no cut like performers"). `PublisherAdsCopy` gives the
  one-time note a reader acknowledges before their first Soapbox story (title, `body(appName:)`, "I understand" /
  "Not now"), and `PublisherAdsAcknowledgement` remembers who acknowledged it by user ID: on iOS in `UserDefaults`
  plus the private iCloud key-value store, on Android in private shared preferences
  (`com.audiencekit.android.PublisherAdsAcknowledgement`). Nothing goes to the server; a guest is never recorded,
  so they see it each time. Same words on iOS and Android.

## 0.63.0 (2026-11-14)

- Ad-free audiences (Rick, 2026-11-14: "begin building advertising"). `advertising()` reads whether the audience is
  open to sponsors or ad-free (`AudienceAdvertising`, `.open` / `.adFree`, `OPEN` / `AD_FREE` on Android) and who
  pays for it (`adFreeSponsor`). `adFreeNote` gives what "Cards you see" can say ("Ad-free, thanks to …"). An ad-free
  audience's layouts already come without promoted cards, so the apps don't filter anything themselves. Needs
  audience_kit_api #560; older servers throw, so treat a failure as open. An unknown mode reads as open. Same on iOS
  and Android.

## 0.62.0 (2026-11-14)

- Readable text on an audience's accent (Rick, 2026-11-14: "the lime color of hack different has white (low contrast
  text on it)"). `Branding.Theme.onAccent(dark:)` and `foreground(on:dark:)` give the color for text and icons on an
  `accent` (or any `token`) fill: the theme's `on-<token>` when it reaches WCAG AA 4.5:1 on that fill, otherwise
  near-black (#111411, `RGBAColor.inkOnLight` / `INK_ON_LIGHT`) or white, whichever has more contrast. `RGBAColor`
  gains `relativeLuminance`, `contrastRatio(with:)` and `readableForeground`. Apps that skin from `/v1/branding`
  should use these instead of white on the accent: on Hack Different's lime (#c5f467) white is 1.3:1 and the derived
  dark text is 14.6:1. Same on iOS and Android.

## 0.61.0 (2026-11-14)

- Flagged messages for Velvet (Rick, 2026-11-14: "build some amount of the message flag / decision UX into velvet for
  message that are flagged (simplified)"). `FlaggedMessage`, `FlaggedMessageAction` (Dismiss, Remove, Warn, Cooldown,
  Escalate, Ban), the shared GraphQL (`FlaggedMessages.query` / `reviewMutation` with their variables and responses)
  and `FlaggedMessageCopy`, in AudienceCore on iOS and `com.audiencekit` on Android, word for word. They run on the
  staff endpoint, so StaffKit sends them; `availableActions` leaves only Dismiss and Escalate for the room's own
  people. Needs audience_kit_api #544.

## 0.60.0 (2026-11-14)

- Android parity with Hot Mess iOS 2.7 (Rick, 2026-11-14: "fill the gaps"). Kotlin `titles(personId)` reads a
  performer's community titles (pageant crowns, Imperial Court reigns, club titles, chapter leads; the API's
  `PersonOffice::TITLES`), reigning first, as the Swift `titles(personID:)` does; `PersonOffice.detail` is the place
  and years under each. Kotlin `AppCheck` and `GraphQLOperationLog` port "Check the app" from Swift: the same steps,
  OK/EMPTY/FAIL/SKIP marks and plain-text report, with the client's recent failed requests (the log is a
  `GraphQLMonitor` and can pass events on to another; the Android `AudienceKitClient(context, …)` factory now takes a
  `monitor`). Compose apps draw their own screen from `AppCheck.state`.

## 0.59.0 (2026-11-13)

- GitHub and GitHub Projects (Rick, 2026-11-13: "integrate github sdk and projects into hack different"). The API's
  new `github` module reads the community's GitHub organization with the audience's own GitHub App: its public
  repositories and its public Projects (v2) with each item's Status. `gitHubCommunity(repositories:)` reads the
  organization, repositories and projects for a GitHub tab; `gitHubProject(number:)` reads one project's README and
  items, which `GitHubProject.columns` groups into a board by Status; `myGitHubItems()` lists the items assigned to
  the signed-in person's connected GitHub account. `GitHubCopy` has the shared words. Audiences without a GitHub App
  get nil/empty, so apps can call them unconditionally. Needs audience_kit_api with the github module.

## 0.58.0 (2026-11-12)

- Local news on Now (Rick, 2026-11-12: "a few articles from publishers cards into now for your locale").
  `CardKind.articlesLocale` (`ARTICLES_LOCALE` on Android) is the API's new `articles.locale` card: when the viewer's
  locale has recent articles from its publishers (Soapbox, including teasers from publishers' RSS feeds), the Now
  layout ranks a "Local news" card after Coming up. It arrives as a `PostsCard` with the locale's id
  (`LayoutCard.localeID`), so the layout query is unchanged and works against any API; load the articles with
  `articles(about: .locale(id), first: 3)` (`articlesAbout(ArticleTopic.Locale(id), first = 3)` on Android). An API without the kind never sends it.

## 0.57.0 (2026-11-11)

- `StaffApp.velvet(venueID:audienceID:eventID:)` (and `velvet(venueId, audienceId, eventId)` on Android) links to an
  event at a venue: `audiencekit-velvet://venue?id=<venue>&audience=<audience>&event=<event>`. Velvet 1.10 opens the
  venue and then the event's page, so Hot Mess can say "Open in Velvet" on events at venues the person manages.

## 0.56.0 (2026-11-11)

- Community titles (Rick, 2026-11-11: titles reuse offices, audience_kit_api #518). `OfficeKind` gains
  `pageantTitle`, `courtTitle`, `clubTitle` and `chapterLead`, with `isTitle`: a Hot Mess crown or Imperial Court
  reign, a club title (Mr. Leather), a Hack Different chapter lead. `offices(at:localeID:status:titles:)` keeps only
  titles (true) or only civic offices (false), filtered in the SDK so it works against an API from before titles;
  `OfficeHolder.titles` and `civicOffices` split a person's page; `[PersonOffice].only(titles:)`.
  `titles(personID:)` reads just someone's titles (a `PersonTitles` query), for a performer's page in Hot Mess.
- graphql/schema.graphql is copied again from the API's next (the title kinds and `titles:` arguments).

## 0.55.0 (2026-11-11)

- Community chats (Rick, 2026-11-11: link Hack Different's hackerspaces and conferences to the chats they use).
  `SocialLink.isCommunityChat` picks out `discord`, `matrix`, `irc` and `mailing_list` links, `networkName` names the
  network ("Matrix", "IRC", "Mailing list"), and `communityChats` on `Event` and `VenueDetail` lists them. Events
  carry their own links (`Event.socialLinks`, the API's new `Event.socialLinks`, such as DEF CON's Discord or 40C3's
  Matrix space): `event(id:)` asks for them, lists leave them out to keep their cost down, and an API without the
  field gets the query again without it.
- `CommunityChatLinks` (AudienceKitUI): "Join on Discord", "Join on Matrix", "Join on IRC" and "Mailing list" buttons
  that open each chat.
- `graphql/schema.graphql` updated from the API.

## 0.54.0 (2026-11-11)

- AudienceKit's own cards and credit (Rick, 2026-11-10: "I'm my own first advertising client"). Promo cards in the new
  `audiencekit` category are labelled "From AudienceKit", can't be hidden, and carry `staffApp` (velvet, backstage or
  focus) when they're about getting a staff app. `CardFilter.installedStaffApps` skips those on a phone that already
  has the app, checked on the device, so the server never learns. On an API without `PromoCard.staffApp` the layout
  asks again without it.
- `StaffApp` (AudienceCore, and `com.audiencekit.StaffApp` on Android): Focus, Velvet and Backstage with their names,
  App Store and Android IDs, URL schemes, download links (audiencekit.com/apps/<app>/) and deep links
  (`StaffApp.velvet(venueID:audienceID:)`, `StaffApp.backstage(personID:audienceID:)`). `StaffAppLink`
  (AudienceKitUI) opens the app when it's installed and its download page when it isn't ("Open in Velvet", "Join the
  Velvet beta", "Get Backstage"); `StaffApps.installed(context)` in audiencekit-android checks the packages.
- `PlatformCredit` and `PlatformCreditFooter` (AudienceKitUI): "Powered by AudienceKit", "A Love Wins Media product",
  audiencekit.com's Privacy, Terms, Child safety and Contact pages, "Bring AudienceKit to your venue" and the
  copyright line, with links tagged `utm_source=<bundle>&utm_medium=app`. The same words and links on Android.

## 0.53.0 (2026-11-11)

- "Check the app", moved out of the DNC demo app so every app gets it (Rick, 2026-11-11: shared features belong in the
  SDK). `GraphQLOperationLog` (AudienceCore) is a `GraphQLMonitor` that keeps the last 100 operations and their errors,
  writes failures to the unified log (category `graphql`), and passes everything on to the app's own monitoring.
  `AppCheck` runs the app's steps (each one OK, empty, failed or skipped, timed) and builds a plain-text report;
  `AppCheckView` (AudienceKitUI) is the screen, with "Copy report" and the recent failed requests. Empty screens
  caused by a refused query, which apps hid behind `try?` (DNC's events, Hack Different's catalog), now show up there.
- New `AudienceKitTesting` library for apps' unit tests: `GraphQLStub` answers an audience's GraphQL from a closure,
  records each request, hands out a signed-in member `AudienceSession`, and `withinComplexityBudget(perItem:)`
  refuses an over-budget page with the API's own error, so a page size the server would turn away fails in a test.
- CI checks the documents the SDK builds from a `SchemaShape` (events, locales, offices, Soapbox and others) against
  the API schema too: `RenderedDocumentsTests` writes them out and the graphql job validates them. The source check
  skipped all 16 of them, including every query the DNC demo app reads.
- License 1.2 (Rick, 2026-11-08): no license of any kind is granted beyond the express grant (no implied, estoppel or
  trademark rights); misrepresenting the SDK or Love Wins Media's work (authorship, origin, notices, endorsement) is
  expressly prohibited and a material breach; Modifications may be made only in a fork of the repository, after
  written notice to Love Wins Media (a "Derived work notice" issue). The Earlier versions section now points to the
  README's list, so the same text can be used in StaffKit. Package metadata says `LicenseRef-AudienceKit-SDK-1.2`.
- License: the SDK moves from the MIT License to the [AudienceKit SDK License](LICENSE) (Rick, 2026-11-06), now
  version 1.1 (Rick, 2026-11-08). The SDK is source-available, not open source: it may be used only in apps that
  connect to AudienceKit as hosted by Love Wins Media, and every other use is prohibited unless Love Wins Media, Inc.
  permits it in a signed written agreement and issues an audience ID or token for that use. 1.1 also adds patent
  terms and a 30-day cure on notice, and lists exactly which releases stay MIT (Swift tags through 0.41.0, source
  through 0.42.0, the `audience-kit` gem 0.1.0 and 0.1.1). Package metadata now says so: `LicenseRef-AudienceKit-SDK-1.1`
  in the gemspec, `composer.json` and `pyproject.toml` (with the `License :: Other/Proprietary License` classifier),
  `SEE LICENSE IN LICENSE` in the npm package (which now ships the file, as the Python release does), and a POM
  `<licenses>` entry on every Maven publication.

## 0.52.0 (2026-11-10)

- Civic organizing in Swift, for the DNC demo app (Rick, 2026-11-10; the API's `PersonOffice`, audience_kit_api #477).
  `AudienceSession.offices(at:localeID:status:)` gives someone's representatives and candidates, most local first (the
  API's root `offices`), each with its holder and their `DonationTarget`; `officeHolder(id:)` reads one person's page
  (offices, Donate target, website, social accounts, upcoming events, and the voter issues they share with the
  signed-in person). New models: `OfficeKind` (unknown kinds kept), `OfficeStatus`, `PersonOffice`, `OfficeLocale`,
  `OfficeHolderSummary`, `OfficeHolder`, `DonationTarget`, `SocialAccount`. An audience without offices gets none back
  (the documents drop fields its schema lacks). Kotlin follows.
- graphql/schema.graphql is copied again from the API's next (offices, nested locales, donation targets).

## 0.51.0 (2026-11-10)

- App Review sign-in is never offered in an App Store install (Rick, 2026-11-10). Swift: `InstallSource.offersReviewCode`
  (false only for `.appStore`; App Review runs builds in StoreKit's sandbox like TestFlight, so reviewers still see it),
  `InstallSource.signedAppTransaction` (the AppTransaction JWS), `AudienceSession.reviewCodeAvailable()` (install source
  plus `GET /v1/token/review`) and `signIn(reviewCode:device:)`, which sends the AppTransaction as `app_transaction` so
  the API refuses the code for an App Store install (403, reason `store_install`). Android is unchanged: Play can't tell
  a reviewer's install from anyone else's, so the code stays gated by App Review mode there.

## 0.50.0 (2026-11-10)

- Device attestation at sign-in (Rick, 2026-11-10; the API's doc/DEVICE_ATTESTATION.md, audience_kit_api #459). Every
  sign-in now asks `POST /v1/token/attestation` for a one-use challenge and sends proof over it as `attestation`, so an
  audience can refuse tokens minted anywhere but its genuine app on a genuine device. Apps change nothing beyond
  updating the SDK:
  - Swift: `AppAttestAttestor` (App Attest / DeviceCheck), on by default on iOS (`AudienceSession`'s new
    `deviceAttestor:` parameter, `AppAttestAttestor.platformDefault`). The first sign-in from an install attests a
    Secure Enclave key; later ones send an assertion. The key ID is kept in `UserDefaults`
    (`UserDefaultsAttestationKeyStore`). Simulators send `unsupported` without a challenge round trip.
  - Kotlin: `DeviceAttestor` and `AudienceKitClient(deviceAttestor = …)`; `audiencekit-android` adds
    `PlayIntegrityAttestor` (Play Integrity, `com.google.android.play:integrity`), on by default in
    `AudienceKitClient(context, configuration)`.
  - When the audience enforces attestation and the device fails, sign-in throws `AudienceKitError` code
    `DEVICE_NOT_TRUSTED` (Swift) or `AudienceKitException.DeviceNotTrusted` (Kotlin, a new subclass). When the API
    doesn't know an App Attest key (a restored backup), the SDK makes a new one and retries once. When the audience has
    attestation off, or the API is older, nothing extra is sent.

## 0.49.0 (2026-11-10)

- Swift: read-only chat rooms. A room that mirrors a provider's channel (the API's read-only Discord bridge) sends
  `ChatRoomEvent.readOnly(replyURL:)` right after `.joined`: signed-in people read and report its messages, sending
  fails, and `replyURL` opens the channel on Discord to reply there. The subscription now asks for `ChatJoined`'s
  `readOnly` and `replyUrl`, so it needs an API with them (audience_kit_api #428). `.readOnly` is a new case, so
  exhaustive switches over `ChatRoomEvent` need it. Kotlin follows.

## 0.48.0 (2026-11-09)

- Soapbox (Swift and Kotlin): articles from the audience's publications (a newspaper such as QSaltLake, a candidate)
  and op-eds readers send them. `articles(localeID:publicationID:first:)` is a locale's or a publication's news,
  `article(id:)` reads one with its Markdown body and what it's about, `articles(about:)` (Kotlin `articlesAbout`)
  lists a venue's, event's, person's or locale's "In the news", `publications()` / `publication(id:)` back a
  publication page, `myOpEds()` shows where the signed-in person's op-eds stand, and `submitOpEd(...)` sends one.
  Articles carry the publication's `disclosure` (show it above the article) and `teaser` (link to `canonicalUrl`
  instead of a body). Audiences without the Soapbox module get empty lists and nil, never an error. `SoapboxCopy`
  keeps the apps' words the same. Needs audience_kit_api #436 (on next).
- `graphql/schema.graphql` is the API's consumer schema as of next, with Soapbox.

## 0.47.0 (2026-11-09)

- Connect Discord (Swift and Kotlin): someone who signed in another way (Sign in with Apple, say) connects their
  Discord account so the audience's Discord bridge knows them as the same person. `DiscordConnection` makes the
  verifier and the API's authorize URL and reads the `audiencekit-discord://callback` hand-back;
  `connectDiscord(...)` posts it with `connect: true` and stores the session the API returns; `connectedDiscord()`
  reads `me { self { signedInWithDiscord discordUsername } }` (nil on an API older than those fields). iOS also gets
  `AudienceKitUI`'s `ConnectDiscordButton` (iOS 16.4+, ASWebAuthenticationSession); Android apps declare an intent
  filter for scheme `audiencekit-discord`, host `callback`. `ConnectDiscordCopy` keeps both apps' words the same.
  Needs audience_kit_api #427.

## 0.46.2 (2026-11-08)

- The audience-less endpoint's docs and tests name the API's `/v1/staffql`: selfQL (`/v1/selfql`) is gone (Rick,
  2026-11-08). The pathed `/v1/audience/<id>/staffql` stays the same sign-in scoped to one audience. No code change.

## 0.46.1 (2026-11-08)

- `DeleteAccountCopy` warning (Swift and Kotlin) now says deleting removes the account in this app only, with any
  staff or admin role in it, and leaves the person's accounts in other AudienceKit apps alone. Account deletion is per
  audience (Rick, 2026-11-08): an app built on AudienceKit can't wipe what someone did in another app. Needs
  audience_kit_api's per-audience `deleteAccount`; this replaces 0.45.1's "every app" wording.

## 0.46.0 (2026-11-08)

- `GraphQLEndpoint` can be audience-less (`GraphQLEndpoint(rawValue:audienceless:)` in Swift, `audienceless = true`
  in Kotlin): its path is `/v1/<segment>` and calls to it need no audience. StaffKit uses it for the API's
  audience-less `/v1/staffql`: one staff sign-in's audiences and the listings it manages, in no audience or any
  number of them (Rick, 2026-11-08); `/v1/audience/<id>/staffql` stays the same sign-in scoped to one audience. `path(audienceID:)` takes an optional ID.

## 0.45.1 (2026-11-07)

- `DeleteAccountCopy` warning (Swift and Kotlin) now says deleting removes the account in every AudienceKit app,
  including Hot Mess and Hack Different, and any staff or admin roles, since accounts are shared across apps.

## 0.45.0 (2026-11-07)

Report and block in the SDK (Rick, 2026-11-07, for Hack Different's Google Play and App Store review: Play's
user-generated content policy and App Store guideline 1.2), so apps stop hand-writing them as Hot Mess did.

- `reportContent` (Swift `reportContent(_:id:reason:block:)`, Kotlin `reportContent(targetType, targetId, reason,
  block)`) with `ReportTarget` and `ReportResult`: files a report with the audience's admins, and can block the person
  behind it in the same call.
- `blockUser` / `unblockUser` for a member's user id.
- `ReportCopy` (Swift and Kotlin): the same report and block wording, and report reasons, on both platforms.

## 0.44.0 (2026-11-07)

Delete account in the SDK (Rick, 2026-11-07, for Hack Different's App Store review: guideline 5.1.1(v) and Google
Play's account deletion rule), so apps stop hand-writing it as Hot Mess did.

- `deleteAccount()` on the client (Swift and Kotlin): `deleteAccount(input: { confirm: true })`. When the API says the
  account is gone, the session is forgotten on this device and `signedOut` is sent; otherwise they stay signed in.
- SwiftUI: `DeleteAccountButton(client:appName:onDeleted:)` asks first, shows progress and errors.
- `DeleteAccountCopy` (Swift and Kotlin): the same confirmation and failure wording on both platforms.

## 0.43.0 (2026-11-06)

Calendar sync in the SDK (Rick, 2026-11-06: "sync one venue to my calendar like 801labs" in Hack Different), so apps
stop hand-writing it as staff-kit did. Needs the API's `setCalendarFeedVenue` and `CalendarFeed.venues`
(audience_kit_api #398).

- `CalendarFeed` (links plus the venues it follows) and `CalendarLinks` (https, webcal:// and Google Calendar links).
- `calendarFeed()`, `createCalendarFeed(reset:)`, `deleteCalendarFeed()`: the person's one private subscription.
- `followVenueInCalendar(venueID:following:)`: adds every event at a venue to that same feed (one subscription, not a
  calendar per venue). The feed reads as the person, so a venue that bans them drops out.
- SwiftUI: `VenueCalendarButton` (Add to Calendar on a venue, then offers to subscribe), `CalendarSubscribeMenu` and
  `CalendarSubscribeButtons`. Android: `Context.subscribeToCalendar`, `addToGoogleCalendar`, `copyCalendarLink` in
  audiencekit-android.
- `graphql/schema.graphql` is the API's next schema with those fields.

## 0.42.0 (2026-11-06)

Tests for the shared calls apps are moving onto, with a Fable review for gaps line coverage hides, and fixes for what
they found (Rick, 2026-11-06: "build out this testing"). Line coverage is 86.8% on Swift (Linux) and 90.7% on Kotlin,
up from 81.7% and 82.3%, and CI now fails under 85% on either (`scripts/swift-coverage.sh`, Kover's `koverVerify`).

- Android: a chat room the server refuses (`ChatRoomUpdate.Refused`) now ends the flow, as documented; it stayed open.
- One chat message or roster entry that doesn't decode (a bad date, a missing id) is left out of a join instead of
  losing the whole `joined` event (Swift) or failing the flow with a raw serialization error (Android).
- Swift: the cable ends the session on an `unauthorized` disconnect even when the frame doesn't say `reconnect: false`
  (it reconnected with the dead token), runs an operation once however often the channel is confirmed, and ignores
  results for an operation the current socket hasn't confirmed, as Android already did.
- WKT points that aren't on Earth (NaN, infinity, out of range, often latitude and longitude swapped) decode as no
  coordinate on both platforms.
- The promo view recorder reports one promo seen in two layouts in each of them (the second overwrote the first).
- Android: `venueDetail` reports a venue that doesn't decode as `AudienceKitException.Decoding`, like every other call.

## 0.41.1 (2026-11-06)

Hack Different's events came back empty: `events()` and `eventSeries()` asked for `first: 100`, and the API costs a
page as `first` times an event (about 75 with every module), far over its 1000 complexity budget, so the query was
refused. Fixed.

- `events(window:localeID:venueID:first:)` and `eventSeries(localeID:venueID:first:)` take `first` as optional and
  leave it out by default, so the API returns every upcoming event at the cost of one.
- `venueDetail` shows the venue's next five events (was twenty, also over budget with the chat history).

## 0.41.0 (2026-11-06)

What Hack Different still queried itself after moving to 0.40, so the app can drop its last ticketing queries.
Additive.

- Events carry their offers: `Event.ticketOffers` (every way in on sale, whichever module sells it: tickets on partner
  listings and the night's cover, as `AdmissionOffer` with price, URL and seller) and `Event.coverCharge` (the Cover
  module's charge for that night). Both are nil where the audience doesn't have the module.
- `venueOffers(venueID:night:)` lists every way into a venue on a night (tonight by default).
- `venueCover(venueID:)` follows the audience's modules too: without Ticketing or Cover it returns the venue with no
  charge instead of failing.
- `venueDetail(id:recentMessages:)` takes how many chat messages to load (20 by default, the API's most).

## 0.40.0 (2026-11-06)

Apps no longer write their own GraphQL for what every AudienceKit app shows (Rick, 2026-11-06: "apps should be easily
built with little custom code"). Hack Different's hand-written event queries decoded a venue's point as numbers rather
than WKT and showed no events; these come from the SDK now, on Swift and Android. Additive.

- Queries follow the audience's modules. The API leaves a module's fields out of an audience that hasn't installed it
  (Facebook Pages, Google Places, Listings, RSVP, People, Ticketing, Friends), and asking for one failed the whole
  query, so `venues()`, `locales()`, `people()` and `closestLocale()` came back as errors for Hack Different. When the
  API refuses a field (`undefinedField`), the SDK asks the schema which fields the types it reads have
  (`schemaFields(of:)`, introspection, cached for the session) and runs the query again with only those; later
  queries go straight to the right document. An audience with every module still makes one call.
- Events: `events(window:localeID:venueID:first:)`, `event(id:)` and `eventSeries(localeID:venueID:first:)`, with
  `Event` (its venue with a decoded location, RSVP, hosts and lineup, ticket URL; nil without the module),
  `EventSeries`, `EventVenue`, `EventPerson` and `EventWindow`. Android: `EventRSVPSummary` and `Connection<T>`.
- Venue pages: `venueDetail(id:)` returns `VenueDetail` (description, address, phone, website, social links, whether
  chat is open and its recent messages, upcoming events).
- Chat: `ChatMessage`, `ChatRoom` (`.venue`/`.locale`), `sendChatMessage(_:in:promptID:)`, `removeChatMessage(id:)`,
  and the room's subscription: `AudienceCable.chat(_:watch:audienceID:)` (Swift) and `CableConnection.chat(…)`
  (Android) stream `ChatRoomEvent`s (joined with roster, history and pin; posted, updated, removed, pin changed,
  cleared, presence, range, left).

## 0.39.0 (2026-11-04)

Update prompts compare build numbers only within the branch that made them (Rick, 2026-11-04): main and next builds
share Xcode Cloud's counter, so main's TestFlight installs were offered next's betas. Additive.

- `AppRelease.testFlightBeta` (`testflight_beta`): the TestFlight channel for betas (next and feature branches);
  `testFlight` is main's archives. `AppRelease.forBeta()` reads the beta channel as TestFlight's.
- `AudienceUpdates(isBeta:)` and `AudienceUpdates.configure(…, isBeta:)`: a beta build is compared with the beta
  channel, and gets no TestFlight prompt when there is none.

## 0.38.0 (2026-11-02)

Coat check on Android, as Hot Mess iOS has it (Android parity, 2026-11-02). Additive.

- `AudienceKitClient.buyCoatCheck(venueId, quantity)`: starts paying tonight's coat check, paid the same way as
  cover (Stripe's payment sheet then `confirmCover`, or Square's token then `payCover`).
- `CoverCharge.coatCheck` (`CoatCheck`: amount, fee, total, night, payable) and `VenueCover.viewerCoatCheck`.
- `Admission.kind` (`AdmissionKind.COVER` / `COAT_CHECK`, `isCoatCheck`), `quantity`, `tier` and `claimCheckNumber`;
  `Queries.ADMISSION_FIELDS` asks for them.

## 0.37.0 (2026-11-02)

The Venues screen's Everywhere view lists locales, each with some of its venues in turn, and opens a locale's own
screen (Rick, 2026-11-02). Additive.

- `LayoutScreen.everywhere` / `EVERYWHERE`: a `locales.showcase` card per locale (`CardKind.localesShowcase` /
  `LOCALES_SHOWCASE`), carrying the locale and a few of its venues to rotate through. The viewer's locale comes first.
- `LayoutScreen.locale` / `LOCALE`: one locale's screen (pass its id as the locale id): `events.upcoming`,
  `venues.tonight`, `venues.all`, plus announcements and promo slots.

## 0.36.0 (2026-10-31)

A Mac app keeps its sign-in across rebuilds (Rick, 2026-10-31: Arbiter's keychain items didn't match the M4 build's
signature). Additive.

- `KeychainCredentialStore(dataProtection:)` keeps the item in the data protection keychain on the Mac, which goes by
  the app's team and bundle ID, instead of the file keychain, whose items open only for the exact signature that saved
  them. Off by default; the app must be signed with a provisioning profile. No change on iOS.

## 0.35.0 (2026-10-31)

The lineup strip snaps to who's on (Rick, 2026-10-31).

- `VenueLineupStrip` snaps card by card (iOS 17 and macOS 14 on) and rests on the act on now, with a hint of the one
  done before it at the leading edge (`VenueLineupStrip.peek`, 64 points), following as the venue advances. Earlier
  systems keep scrolling freely to the act on now.
- Blank space after the last card lets the act on now reach that spot even when little or nothing follows it.

## 0.34.0 (2026-10-31)

A lineup lists who's on, not an act's billing (Rick, 2026-10-31: Hot Mess showed "First Set"). Additive.

- Swift `LineupEntry.scenes` (each with its performers and when it went on and came off) and `afterSceneID` (a
  break inside an act). `VenueLineup.entries` lists an act with scenes as its scenes in turn (`LineupEntry.inTurn`),
  each with its performers and its own state and followed by the breaks after it; `onStageID` and `upNextID` name the
  scene (`LineupEntry.turnID`).
- `graphql/schema.graphql` is the API's consumer schema as of next.

## 0.33.0 (2026-10-31)

Keeping a production sign-in on Next (Rick, 2026-10-31). Additive; needs audience_kit_api #253 with
`TRUSTED_API_ORIGIN` set on the next API.

- Swift `AudienceKitConfiguration.trustedCredentialOrigins`: the API instances whose sign-ins `baseURL` takes. A
  credential one of them issued is sent to `baseURL` (GraphQL and `AudienceCable`) instead of its own instance;
  `apiBase(for:)` says where a credential goes. Empty by default, which keeps today's behaviour.

## 0.32.0 (2026-10-26)

The lineup's "+" and host-only lineups (Rick, 2026-10-26). Additive; the signup cutoff needs audience_kit_api #191,
and an API without it is asked again without those fields.

- Swift `SongRequestWindow`: `cutOff`, `reopened` and `closesAt` (signups and requests close by themselves near the
  end of the event or night, unless the venue reopens them), and `closed` (closed early or past the cutoff).
- AudienceKitUI `VenueLineupStrip(additions:)`: a "+" at the end of the lineup, on an empty lineup too, mirroring the
  lineup editor. `LineupAddition.karaoke(_:action:)` opens the signup and `.songRequests(_:action:)` a song request.
  It is greyed with the reason while nobody's on to take them, and becomes a "Signups closed" / "Requests closed"
  marker once they're closed for the night.
- A lineup of only hosts drops the running-order cards: "Hosted by A and B", side by side in billing order, avatars
  tapping through (`onSelectPerson`).
- `KaraokeQueue(showsSignUp:)` and `SongRequestsSection(showsRequestButton:)` leave their buttons out when the "+"
  takes over. Their closed lines say "Signups closed" / "Requests closed".

## 0.31.1 (2026-10-26)

- Swift: `AudienceSession.graphQL` checks `errors` before it decodes `data`, as Android has since 0.29.1. A refused
  mutation (`{"errors":[…],"data":{"field":null}}`) used to throw `AudienceKitError` with code `DECODING` and hide
  the refusal (Hot Mess iOS Quickie, terms not yet agreed).

## 0.31.0 (2026-10-25)

- Kotlin: `AudienceKitClient.signInWithReviewCode(code, device)` signs in with an App Review code (`POST
  /v1/token/review`), as Hot Mess for iOS does, and stores the session. A wrong or expired code throws
  `SignInRejected` with the API's reason.

## 0.30.0 (2026-10-24)

The SDK speaks only to an audience's consumer endpoint (`/graphql`) and knows nothing of staffql. Staff work lives in
StaffKit, which is built on the SDK and adds its staff endpoint itself. Breaking for staff tools that used the SDK's
staff calls directly; Hot Mess never should (a member's token at staffql signed new accounts out in Hot Mess 2.3).

- Swift: `GraphQLEndpoint` is a struct with only `.consumer`; a package adds others as
  `extension GraphQLEndpoint { static let staff = GraphQLEndpoint(rawValue: "staffql") }`. `allCases` is gone.
- Kotlin: `GraphQLEndpoint` is a data class with only `GraphQLEndpoint.CONSUMER`; a package adds others as extensions
  on `GraphQLEndpoint.Companion`. `entries` is gone.
- Swift: removed `doorVenues()`, `door(venueID:night:)`, `scanAdmission(venueID:code:)` and `Credential.isStaff`.
  StaffKit has its own door calls. The `DoorVenue`, `DoorNight` and `ScanResult` models stay.
- Both cables still name any endpoint but the consumer one in the subscription identifier.

## 0.29.1 (2026-10-24)

- Android: `AudienceKitClient.graphQL` checks `errors` before it decodes `data`. A refused mutation comes back as
  `{"errors":[…],"data":{"field":null}}`, and decoding that `data` into a non-null type used to throw
  `AudienceKitException.Decoding` and hide the refusal (Hot Mess Android Quickie, terms not yet agreed).

## 0.29.0 (2026-10-23)

Server-driven cards, for the API's `layout` query (audience_kit_api #45, #53, #62; on production since 2026-10-22). The
server ranks the cards of Now, Venues and People; the app draws them in that order and falls back to its own order when
the layout can't be had.

- `LayoutClient` fetches a screen's `CardLayout` with a 2 second timeout and returns the app's built-in order
  (`CardLayout.fallback`) offline, on an error or past the timeout. Kinds the app didn't list are left out.
- `CardRegistry` maps each card kind the app draws to what it renders; its `kinds` go to the server as `cardKinds`, and
  it skips any kind it doesn't know.
- `LayoutCard` carries the ids of the records it's about (venue, event, locale, venues, events, people), a web card's
  `CardContent`, or a promo slot's `PromoCard` candidates. A card or candidate that doesn't decode is dropped, not the
  layout.
- `CardFilter` picks a promo slot's first candidate whose category the viewer hasn't turned off; categories the
  audience publishes as not hideable (venues, events, announcements) are always shown.
- `CardPreferences` keeps the hidden categories on the device: iCloud key-value store with a `UserDefaults` fallback on
  Apple platforms, private shared preferences on Android (`audiencekit-android`, include it in Auto Backup). Never sent
  to the server.
- `cardCategories()` reads the published categories in the audience's words; `recordCardViews(promoIds, layoutId)`
  and `PromoViewRecorder` report promo cards on screen for a second or more, once per layout, signed in only.

## 0.28.0 (2026-10-22)

Karaoke only on karaoke nights, for the API's `Venue.karaoke.tonight` (audience_kit_api). Deploy that API first: the
lineup query asks for it.

- `VenueKaraoke.tonight` says whether tonight is one of the venue's karaoke nights (nil from an API that doesn't say),
  and `isPartnerSessionTonight` whether a partner's session (KaraFun) is the one to show tonight.
- AudienceKitUI's `KaraokeQueue` shows a partner's Join link and QR code only on karaoke nights. AudienceKit's own
  signups already follow `KaraokeWindow.permitted`, which the API now turns off on the venue's other nights.

## 0.27.0 (2026-10-22)

Show control, for the API's 2026-10-22 release (segments, scenes, curtain calls and group trivia). It's a separate
call from the lineup, so an older API only fails that call.

- `AudienceSession.show(venueID:)` returns a `VenueShow`. It has one `ShowEntry` per lineup entry, with:
  - its kind (`ACT`, `INTERMISSION` or `SEGMENT`) and activity (`TRIVIA`, `PROMPTS`)
  - curtain call minutes
  - scenes (each number of a set, with its performer and length)
  - estimated length, projected start and end, and minutes late

  `VenueShow` also has the next curtain call's readiness counts (`CurtainReadiness`, counts only) and tonight's
  latest trivia round.
- `TriviaRound` is a collaborative "Myth or Legend" round posted in the venue's chat. It carries the counts, the
  user's vote, and, once revealed, the answer and the room's call. `voteTrivia(roundID:choice:)` votes or changes a
  vote.
- AudienceKitUI adds `TriviaRoundCard`, the round as a chat card. Each choice shows how the room is split, and the
  card shows the answer once it's revealed.
- `graphql/schema.graphql` is the API's consumer schema with show control.

## 0.26.0 (2026-10-22)

- Kotlin: the Action Cable client moves into the SDK from the Hot Mess app, so the consumer and staff apps share it.
  `CableConnection` is the one socket every GraphQL subscription rides on, with reconnects and the silence watchdog;
  `GraphQLCable` builds and reads the frames. `subscribe(endpoint = GraphQLEndpoint.STAFF)` runs an operation in the
  staff view (`"endpoint": "staffql"` in its identifier, as on iOS). The handshake carries the token, the contract
  version, the client and, for staging builds, the environment header (`CableConnection(configuration, token, factory)`).
  The SDK has no websocket of its own: the app passes a `CableSocketFactory` on its HTTP stack (OkHttp's `newWebSocket`).

## 0.25.1 (2026-10-21)

- Kotlin: Sign in with Apple's URL encoding uses the `String` charset overloads of `URLEncoder`/`URLDecoder`. The
  `Charset` ones are Android 13+ only, so older devices crashed with `NoSuchMethodError`.

## 0.25.0 (2026-10-20)

GraphQL operations can be followed in an app's monitoring (New Relic, say), by name, over HTTP and over the cable.

- Every GraphQL request carries `X-APOLLO-OPERATION-TYPE` (`query`, `mutation`, `subscription`) and
  `X-APOLLO-OPERATION-NAME` (the `operationName` passed, else the name in the document). New Relic's mobile agents
  record both with each network request, so HTTP operations show up by name with no app changes.
- `GraphQLMonitor`, an optional hook the app hands the SDK: Swift `AudienceSession(..., monitor:)`, Kotlin
  `AudienceKitClient(..., monitor =)`. It hears about each HTTP operation (`GraphQLOperationEvent`: name, type, endpoint,
  duration, error).
- Swift: the session's cables report to the same monitor. Operations multiplexed over the one WebSocket get their own
  events (subscribed, result with time to first result, ended, rejected), and the socket gets `CableSocketEvent`s
  (connected, disconnected with the reason and whether it reconnects). The agents can't see inside the socket, so
  this is the only record of those operations.
- `GraphQLOperationEvent.describe(query:operationName:)` reads an operation's type and name from its document.
- Swift `APIRequest` and Kotlin `APIRequest` take extra `headers`.

## 0.24.0 (2026-10-20)

The Swift and Kotlin SDKs now live in one repository, lwm-luminx/audience-kit-sdk (formerly audience-kit-sdk-swift;
audience-kit-sdk-android is merged in with its history), laid out as `swift/`, `core/` (Kotlin Multiplatform) and
`android/`, and share one version. Kotlin jumps from 0.19.0 to 0.24.0 to
meet Swift (0.23.0); there are no API changes on either side beyond the fix below.

### Breaking (for builds, not code)

- Swift Package Manager: the package's URL is now `https://github.com/lwm-luminx/audience-kit-sdk.git` (the old URL
  redirects) and its identity is `audience-kit-sdk`, so `.product(name:package:)` references change to
  `package: "audience-kit-sdk"`. The sources moved to `swift/Sources`.
- Gradle: the build is the repository root (`audiencekit-core` in `core/`, `audiencekit` and `audiencekit-android` in
  `android/`), so composite builds point at the checkout itself.

### Fixed

- Swift: `tribes()` asks for `tags(tribes: true)`, as the Kotlin SDK does; `Audience.tribes` is no longer in the API's
  schema.

### Added

- `graphql/schema.graphql`, and CI checks both SDKs' GraphQL documents against it (Swift's weren't checked before).
