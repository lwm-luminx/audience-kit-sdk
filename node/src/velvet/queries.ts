// The GraphQL a Velvet TV screen sends, on its venue device's staff endpoint (/v1/audience/:id/staffql and the cable's
// "staffql" view): only what the board reads. Android's Google TV sends the same fields (VelvetQueries in staff-kit).

const messageFields = `
  id message body name avatarUrl endsAt sentAt role kind title photoUrl pinned postedAsVenue automatic
  postedAsAudience prompt { id kind text number total }
`;

const appearanceFields = `
  id kind role title position startTiming state startsAt endsAt
  person { id name avatarUrl } people { nodes { id name avatarUrl } }
  songRequest { id title }
`;

/** The venue: its name, photos, time zone and upcoming events (tonight's are on the board). */
export const venue = `query VelvetTvVenue($id: ID!) { venues { venue(id: $id) {
  id name photoUrl bannerUrl
  tickets { cover { timeZone } }
  upcomingEvents: events { upcoming { nodes { id name startAt endAt isCanceled } } }
} } }`;

/** The night's running order, in the venue's service night. */
export const night = `query VelvetTvNight($id: ID!, $night: ISO8601Date) { venues { venue(id: $id) {
  people { runningOrder(night: $night) { nodes { ${appearanceFields} } } }
} } }`;

/** The venue's TV slogan settings, with its audience's posters and the ones it turned off. */
export const marqueePosters = `query VelvetTvMarqueePosters($id: ID!) { venues { venue(id: $id) {
  marqueeSlogans adultVenue marqueeHiddenSlogans marqueePosters { id image adult }
} } }`;

/**
 * The venue's screen theme and each display's board style, asked on its own so a server from before themes only
 * fails this query (the board then draws as it always has). Swift's `venueScreenLook` asks the same.
 */
export const screenLook = `query VelvetTvScreenLook($id: ID!) { venues { venue(id: $id) {
  screenTheme { accentColor secondColor backgroundColor font logoUrl logoCorner overlayUrl }
  displays { id ranking { type chatSide } }
} } }`;

/**
 * Whether the venue has an unanswered (open) safety alert right now, asked on its own so a server from before the
 * field leaves the display and theme working.
 */
export const openSafetyAlert = `query VelvetTvSafetyAlert($id: ID!) { venues { venue(id: $id) { openSafetyAlert } } }`;

const displayFields = `id name kind off nowPlaying lastSeenAt
  ranking { type slideshowId slideId seconds photos chatSize layout chatSide layoutId }
  slideshows { id name default slides { id kind current imageUrl videoUrl muted } }`;

/** This screen's display, made the first time with the default ranking. */
export const registerDisplay = `mutation VelvetTvDisplayRegister($name: String, $kind: VenueDisplayKind) {
  registerVenueDisplay(input: { name: $name, kind: $kind }) { display { ${displayFields} } }
}`;

/** Every change to this screen's display. */
export const displaySubscription = `subscription VelvetTvDisplay($id: ID!) { venueDisplay(id: $id) { ${displayFields} } }`;

/** The venue's chat room as the TV follows it. */
export const chatSubscription = `subscription VelvetTvChat($id: ID!) {
  venueChat(venueId: $id) {
    __typename
    ... on ChatJoined {
      expiresBefore
      history { message { ... on VenueMessage { ${messageFields} } } }
      pinnedPost: pinnedMessage { message { ... on VenueMessage { ${messageFields} } } }
    }
    ... on ChatMessagePosted { message { ... on VenueMessage { ${messageFields} } } }
    ... on ChatMessageUpdated { message { ... on VenueMessage { ${messageFields} } } }
    ... on ChatMessageRemoved { messageId }
    ... on ChatPinChanged { messageId isPinned: pinned announcement { ... on VenueMessage { ${messageFields} } } }
    ... on ChatRoomCleared { clearedAt expired }
    ... on ChatLeft { reason }
  }
}`;

const tipFields = `tipping { options { name handle url isInApp } }`;

/**
 * The venue with what the board's extras read: each event's banner, cover, karaoke night and billed people (with
 * their tip links), and the venue's social profiles. Asked first; a server that refuses it gets `venue`.
 */
export const venueDetails = `query VelvetTvVenueDetails($id: ID!) { venues { venue(id: $id) {
  id name photoUrl bannerUrl
  tickets { cover { timeZone } }
  profile { socialLinks { nodes { provider handle url } } }
  upcomingEvents: events { upcoming { nodes {
    id name startAt endAt isCanceled bannerUrl
    eventSeries { id }
    karaoke { providerName sessionCode joinUrl scanUrl }
    tickets { cover { cents minCents maxCents } }
    people { lineup { nodes { id name avatarUrl ${tipFields} } } hosts { nodes { id name avatarUrl ${tipFields} } } }
  } } }
} } }`;

/** The venue's screens, for this one's place among those showing the board (their breaks come in turn). */
export const displays = `query VelvetTvDisplays($id: ID!) { venues { venue(id: $id) {
  displays { id off lastSeenAt ranking { type } }
} } }`;

/** The venue's photos, for the photo wall and the board's breaks. */
export const photos = `query VelvetTvPhotos($id: ID!) { venues { venue(id: $id) {
  photography { photos(first: 100) { nodes {
    id url caption altText takenAt width height isHidden photographer { name } event { id name }
  } } }
} } }`;

const musicFields = `title artist artworkUrl positionMs reportedAt playing expiresAt`;

/** The song playing at the venue, as its Mac or music equipment reports it. */
export const nowPlaying = `query VelvetTvNowPlaying($id: ID!) { venues { venue(id: $id) {
  music { nowPlaying { ${musicFields} } }
} } }`;

/** Every change to the song playing. */
export const musicSubscription = `subscription VelvetTvMusic($id: ID!) {
  venueMusic(venueId: $id) { kind nowPlaying { ${musicFields} } }
}`;

const pickupOrderFields = `id number label items pickupPoint status readyAt`;

/** The venue's pickup board: orders ready, being made, and the ones that just came ready. */
export const pickup = `query VelvetTvPickup($id: ID!) { venues { venue(id: $id) {
  pickupBoard { active orderUrl pickupPoint ready { ${pickupOrderFields} } making { ${pickupOrderFields} } banners { ${pickupOrderFields} } }
} } }`;

/** Tonight's menu. */
export const menu = `query VelvetTvMenu($id: ID!) { venues { venue(id: $id) {
  menuItems { id name description price position hidden }
} } }`;

/** The room's song requests: whether it takes them and the DJ's queue. */
export const requests = `query VelvetTvRequests($id: ID!) { venues { venue(id: $id) {
  requests { song { open catalog queue { nodes { id title artist requesterName state serviceQueued } } } }
} } }`;

/** The room drawing showing. */
export const drawing = `query VelvetTvDrawing($id: ID!) { venues { venue(id: $id) {
  drawing { showing { id prize claimNote drawsAt state entryCount winnerName enterUrl } }
} } }`;

/** Tonight's bingo game. */
export const bingo = `query VelvetTvBingo($id: ID!) { venues { venue(id: $id) {
  bingo { current { id style pattern running highest remaining calls { number letter label } lastCall { number letter label } } }
} } }`;

const triviaFields = `id statement choices { label count } voting closesAt answer reveal revealsAtEnd format roundTitle questionNumber roundSize`;

/** Tonight's trivia round. */
export const trivia = `query VelvetTvTrivia($id: ID!) { venues { venue(id: $id) {
  trivia { current { ${triviaFields} } }
} } }`;

/** The round with team mode's lock-ins (a server from before team trivia refuses it, so `trivia` asks without). */
export const teamTrivia = `query VelvetTvTeamTrivia($id: ID!) { venues { venue(id: $id) {
  trivia { current { ${triviaFields} teams lockIns { team { id name } locked correct } } }
} } }`;

/** Tonight's team standings (team names only), for after a team round. */
export const triviaStandings = `query VelvetTvTriviaStandings($id: ID!) { venues { venue(id: $id) {
  trivia { standings { rounds teams { team { id name } rank previousRank total roundScores } } }
} } }`;

/** What the lineup on now has set for the screens, with where the venue's player is in a sing-along's song. */
export const liveActivity = `query VelvetTvLiveActivity($id: ID!) { venues { venue(id: $id) {
  liveActivity { kind song { title artist line startedAt position positionAt playing } }
} } }`;

/** The sing-along song's lines and timing, read once a song (they don't change while it plays). */
export const liveSongContent = `query VelvetTvLiveSongContent($id: ID!) { venues { venue(id: $id) {
  liveActivity { song { title artist startedAt timing { syncedLines { time text } } } }
} } }`;

/** The pictures the venue's screens may show behind a slide's type. */
export const screenBackdrops = `query VelvetTvScreenBackdrops($id: ID!) { venues { venue(id: $id) {
  screenBackdrops { url source hasText }
} } }`;

/** A person's banner for behind their tip poster. */
export const tipBanner = `query VelvetTvTipBanner($id: ID!) { node(id: $id) { ... on Person { screenBannerUrl } } }`;

/** The venue's safety poster link, once a manager has printed the poster (its TV then shows the safety screen). */
export const safetyPoster = `query VelvetTvSafetyPoster($id: ID!) { venues { venue(id: $id) { safetyPoster { url } } } }`;
