// What a Velvet TV screen shows and the slides it rotates in: the port of Android's VelvetTvLogic.kt (itself
// `VenueDisplayScreen` and `VenueMarqueeBoard` on Apple TV), for screens that run JavaScript (Samsung TVs on Tizen).
// Plain logic over the API's JSON, so it's tested without a TV. Written for 2019 Samsung TVs (Chromium 63): no
// flatMap, no Array.prototype.at, no hourCycle.

import { isTonightEvent, safeWebUrl, venueZone, type Json } from "./board.js";
import { clock, parseInstant, tonightWindow, zonedParts } from "./time.js";

const obj = (value: unknown): Json => (value && typeof value === "object" && !Array.isArray(value) ? (value as Json) : {});
const str = (value: unknown): string => (typeof value === "string" ? value : value == null ? "" : String(value));
const rows = (value: unknown): Json[] => (Array.isArray(value) ? value.map(obj) : []);
const at = (value: unknown, ...path: string[]): unknown => path.reduce<unknown>((node, key) => obj(node)[key], value);
const int = (value: unknown): number | null => {
  if (typeof value === "number" && Number.isFinite(value)) return Math.trunc(value);
  if (typeof value === "string" && /^-?\d+$/.test(value.trim())) return parseInt(value, 10);
  return null;
};
const https = (value: unknown): string | null => {
  const text = str(value).trim();
  return text.startsWith("https://") && text.length > 8 ? text : null;
};

/** How long the TV shows the lineup before a slide, and how long the slide stays up, as the web sign does. */
export const BOARD_SECONDS = 45;
export const SLIDE_SECONDS = 12;
/** How far ahead the poster loop looks, and how many posters take turns. */
export const POSTER_DAYS = 14;
export const POSTER_LIMIT = 6;

/** What the TV draws. KaraFun's screen (KARAOKE) needs Bonjour, which a Tizen web app can't use, so it's never picked. */
export type TVShow =
  | "OFF"
  | "BOARD"
  | "LINEUP"
  | "CHAT"
  | "SLIDESHOW"
  | "PHOTO_WALL"
  | "LIVE"
  | "PICKUP"
  | "MENU"
  | "SONG_REQUESTS";

export type TVChatSize = "SMALL" | "MEDIUM" | "LARGE" | "EXTRA_LARGE";

/** One entry in a display's ranking (`VenueDisplayEntry`). */
export interface TVEntry {
  type: string;
  slideshowId: string | null;
  slideId: string | null;
  seconds: number | null;
  photos: boolean;
  chatSize: TVChatSize;
  layout: string | null;
  chatSide: string | null;
  layoutId: string | null;
  /** Its place in the display's ranking. */
  index: number;
}

const SCREENS = ["LIVE_ACTIVITY", "BOARD", "LINEUP", "CHAT", "SLIDESHOW", "PHOTO_WALL", "PICKUP", "MENU", "SONG_REQUESTS", "KARAOKE"];
const CHAT_SIZES: TVChatSize[] = ["SMALL", "MEDIUM", "LARGE", "EXTRA_LARGE"];

/** A display's ranking entries, leaving out types this screen doesn't know. */
export function displayEntries(display: Json | null): TVEntry[] {
  const entries: TVEntry[] = [];
  rows(display?.ranking).forEach((row, index) => {
    const type = str(row.type);
    if (SCREENS.indexOf(type) < 0) return;
    const size = str(row.chatSize) as TVChatSize;
    entries.push({
      type,
      slideshowId: str(row.slideshowId) || null,
      slideId: str(row.slideId) || null,
      seconds: int(row.seconds),
      photos: typeof row.photos === "boolean" ? row.photos : true,
      chatSize: CHAT_SIZES.indexOf(size) >= 0 ? size : "MEDIUM",
      layout: str(row.layout) || null,
      chatSide: str(row.chatSide) || null,
      layoutId: str(row.layoutId) || null,
      index,
    });
  });
  return entries;
}

const entry = (type: string, index: number, photos = true): TVEntry => ({
  type, slideshowId: null, slideId: null, seconds: null, photos, chatSize: "MEDIUM", layout: null, chatSide: null, layoutId: null, index,
});
const defaultRanking: TVEntry[] = [entry("LIVE_ACTIVITY", 0), entry("BOARD", 1)];

const ranking = (display: Json): TVEntry[] => {
  const entries = displayEntries(display);
  return entries.length ? entries : defaultRanking;
};

export interface TVShowing {
  show: TVShow;
  entry: TVEntry | null;
}

export interface TVShowingInput {
  /** Whether the device code may read the room's chat. */
  chatAllowed: boolean;
  /** Whether the photo wall has recent photos. */
  hasPhotos?: boolean;
  /** The venue's upcoming posters (a slideshow's upcoming-posters slide shows them). */
  posters?: TVEventPoster[];
  /** Whether the lineup on now has a game, round or song up. */
  live?: boolean;
  /** Whether the room takes song requests, or has some queued. */
  requests?: boolean;
}

/**
 * What the TV shows for its `display` record (null: an API without displays, or not registered yet): off shows the
 * logo, otherwise the first entry in its ranking with something to show, as Apple TV and Google TV do. A live activity
 * with nothing up, a slideshow with nothing showing today, an empty photo wall or KaraFun passes to the next; with
 * nothing left it shows the board.
 */
export function tvShowing(display: Json | null, input: TVShowingInput): TVShowing {
  const board: TVShow = input.chatAllowed ? "BOARD" : "LINEUP";
  if (!display) return { show: board, entry: null };
  if (display.off === true) return { show: "OFF", entry: null };
  const entries = ranking(display);
  const posters = input.posters ?? [];
  for (const item of entries) {
    let show: TVShow | null = null;
    switch (item.type) {
      case "BOARD": show = board; break;
      case "LINEUP": show = "LINEUP"; break;
      case "CHAT": show = input.chatAllowed ? "CHAT" : null; break;
      case "SLIDESHOW": show = hasSlides(slideshowFor(display, item), posters) ? "SLIDESHOW" : null; break;
      case "PHOTO_WALL": show = input.hasPhotos ? "PHOTO_WALL" : null; break;
      case "LIVE_ACTIVITY": show = input.live ? "LIVE" : null; break;
      case "PICKUP": show = "PICKUP"; break;
      case "MENU": show = "MENU"; break;
      case "SONG_REQUESTS": show = input.requests ? "SONG_REQUESTS" : null; break;
      default: show = null;
    }
    if (show) return { show, entry: item };
  }
  return { show: board, entry: entries.filter((item) => item.type === "BOARD")[0] ?? null };
}

/** An entry's slideshow from the display record: the one it names, else the venue's default. */
export function slideshowFor(display: Json | null, item: TVEntry | null): Json | null {
  if (!display || !item) return null;
  const slideshows = rows(display.slideshows);
  const named = item.slideshowId ? slideshows.filter((show) => str(show.id) === item.slideshowId)[0] : undefined;
  return named ?? slideshows.filter((show) => show.default === true)[0] ?? null;
}

/** One thing a slideshow puts up: a still, a video, or one of the venue's upcoming event posters. */
export type TVFrame =
  | { kind: "still"; key: string; url: string }
  | { kind: "video"; key: string; url: string; muted: boolean }
  | { kind: "poster"; key: string; poster: TVEventPoster };

/**
 * A slideshow's frames in order: its slides showing today, only `slideId` when the entry is fixed on one, the
 * upcoming-posters slide standing for each of `posters` in turn. A slide with nothing to load is left out.
 */
export function slideshowFrames(slideshow: Json | null, posters: TVEventPoster[], slideId: string | null = null): TVFrame[] {
  const frames: TVFrame[] = [];
  rows(slideshow?.slides)
    .filter((slide) => slide.current !== false && (slideId === null || str(slide.id) === slideId))
    .forEach((slide) => {
      const id = str(slide.id);
      const kind = str(slide.kind);
      if (kind === "VIDEO") {
        const url = https(slide.videoUrl);
        if (url) frames.push({ kind: "video", key: id, url, muted: slide.muted !== false });
      } else if (kind === "UPCOMING_POSTERS") {
        posters.forEach((poster) => frames.push({ kind: "poster", key: `poster:${poster.id}`, poster }));
      } else {
        const url = https(slide.imageUrl);
        if (url) frames.push({ kind: "still", key: id, url });
      }
    });
  return frames;
}

/** Whether a slideshow has anything to put up. */
export function hasSlides(slideshow: Json | null, posters: TVEventPoster[]): boolean {
  return slideshowFrames(slideshow, posters).length > 0;
}

/** How many of the venue's newest photos the TV reads, how often, how far back one still counts and how many show. */
export const PHOTO_LIMIT = 40;
export const PHOTO_REFRESH_SECONDS = 600;
export const PHOTO_RECENT_DAYS = 90;
export const PHOTO_TILES = 5;

/** The photo wall's photos, newest first: the visible ones with an https preview, each once, taken in the last 90 days. */
export function photoWall(photos: Json[], now: Date = new Date()): Json[] {
  const since = now.getTime() - PHOTO_RECENT_DAYS * 86_400_000;
  const seen: Record<string, boolean> = {};
  return photos
    .filter((photo) => {
      const url = str(photo.url);
      if (photo.isHidden === true || !url.startsWith("https://") || seen[url]) return false;
      const taken = parseInstant(photo.takenAt);
      if (!taken) return false;
      if (taken.getTime() < since || taken.getTime() > now.getTime() + 86_400_000) return false;
      seen[url] = true;
      return true;
    })
    .slice(0, PHOTO_LIMIT);
}

/** What one photo says under it: its caption, else its event's name. */
export function photoWords(photo: Json): string | null {
  return str(photo.caption).trim() || str(at(photo, "event", "name")).trim() || null;
}

/** Whether the display's ranking has a live activity, so the TV follows the venue's games (the default ranking does). */
export function ranksLive(display: Json | null): boolean {
  return !!display && display.off !== true && ranking(display).some((item) => item.type === "LIVE_ACTIVITY");
}

/** Whether the song playing goes over what it shows (the display's choice; on without a display). */
export function showsNowPlaying(display: Json | null): boolean {
  return display?.nowPlaying !== false;
}

/** How much bigger (or smaller) the chat is drawn than usual. */
export function chatScale(size: TVChatSize | null | undefined): number {
  switch (size) {
    case "SMALL": return 0.85;
    case "LARGE": return 1.2;
    case "EXTRA_LARGE": return 1.45;
    default: return 1;
  }
}

/**
 * The picture behind a slide with type over it (the follow-us slide, an event poster without its own banner) from the
 * venue's `screenBackdrops`: its own Instagram posts first, then its other pictures, never one that's mostly text.
 */
export function slideBackdrop(backdrops: Json[]): string | null {
  const usable = backdrops.filter((backdrop) => backdrop.hasText !== true && https(backdrop.url) !== null);
  const pick = usable.filter((backdrop) => backdrop.source === "instagram")[0] ?? usable[0];
  return pick ? https(pick.url) : null;
}

/** An upcoming event's full-screen poster. */
export interface TVEventPoster {
  id: string;
  name: string;
  /** "Tonight · 9 PM", "Tomorrow · 9:30 PM" or "Fri, Dec 5 · 9 PM", at the venue. */
  when: string;
  /** "with Anya · Darcy", or "" with nobody billed. */
  billing: string;
  /** "Free" or "$10 cover"; null for the venue's usual cover. */
  cover: string | null;
  /** The event's banner (https only), or null to draw the poster from its words. */
  image: string | null;
  /** Its page on hotmess.social, which opens the event in Hot Mess. */
  link: string;
}

const upcoming = (venue: Json): Json[] => rows(at(venue, "upcomingEvents", "upcoming", "nodes"));

/** Tonight's events at the venue that aren't canceled. */
export function tonightsEvents(venue: Json, now: Date = new Date()): Json[] {
  const zone = venueZone(venue);
  return upcoming(venue).filter((event) => isTonightEvent(event, zone, now));
}

const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/** The day number (days since 1970) a clock in `zone` reads at `date`, and its weekday. */
function zonedDay(date: Date, zone: string): { day: number; weekday: number; month: number; dayOfMonth: number; hour: number; minute: number } {
  const parts = zonedParts(date, zone);
  const utc = Date.UTC(parts.year, parts.month - 1, parts.day);
  return {
    day: Math.round(utc / 86_400_000),
    weekday: new Date(utc).getUTCDay(),
    month: parts.month,
    dayOfMonth: parts.day,
    hour: parts.hour,
    minute: parts.minute,
  };
}

/** "Tonight · 9 PM", "Tomorrow · 9 PM", else "Fri, Dec 5 · 9 PM". */
export function posterWhen(start: Date, tonightEnd: Date, zone: string): string {
  const time = clock(start, zone);
  let day: string;
  if (start < tonightEnd) day = "Tonight";
  else if (start.getTime() < tonightEnd.getTime() + 24 * 3600_000) day = "Tomorrow";
  else {
    const local = zonedDay(start, zone);
    day = `${WEEKDAYS[local.weekday]!.slice(0, 3)}, ${MONTHS[local.month - 1]!.slice(0, 3)} ${local.dayOfMonth}`;
  }
  return `${day} · ${time}`;
}

const dollars = (cents: number): string =>
  cents % 100 === 0 ? `$${cents / 100}` : `$${Math.floor(cents / 100)}.${String(cents % 100).padStart(2, "0")}`;

/**
 * The venue's posters: events from tonight's (not yet over) through the next 14 days, soonest first, at most six,
 * leaving out canceled ones.
 */
export function eventPosters(venue: Json, now: Date = new Date()): TVEventPoster[] {
  const zone = venueZone(venue);
  const [tonightStart, tonightEnd] = tonightWindow(zone, now);
  const horizon = tonightEnd.getTime() + (POSTER_DAYS - 1) * 24 * 3600_000;
  const found: { event: Json; start: Date }[] = [];
  upcoming(venue).forEach((event) => {
    if (event.isCanceled === true) return;
    const start = parseInstant(event.startAt);
    if (!start) return;
    const end = parseInstant(event.endAt) ?? new Date(start.getTime() + 4 * 3600_000);
    if (start.getTime() >= horizon || end <= now || end <= tonightStart) return;
    found.push({ event, start });
  });
  return found
    .sort((a, b) => a.start.getTime() - b.start.getTime())
    .slice(0, POSTER_LIMIT)
    .map(({ event, start }) => {
      const names = rows(at(event, "people", "lineup", "nodes")).map((person) => str(person.name)).filter((name) => name.trim() !== "");
      const cover = obj(at(event, "tickets", "cover"));
      const cents = int(cover.cents);
      const min = int(cover.minCents);
      const max = int(cover.maxCents);
      let coverText: string | null = null;
      if (cents === 0) coverText = "Free";
      else if (cents !== null && min !== null && max !== null) coverText = `${dollars(min)}–${dollars(max)} cover, pay what you can`;
      else if (cents !== null) coverText = `${dollars(cents)} cover`;
      const id = str(event.id);
      return {
        id,
        name: str(event.name).trim() || "Event",
        when: posterWhen(start, tonightEnd, zone),
        billing: names.length ? "with " + names.slice(0, 4).join(" · ") : "",
        cover: coverText,
        image: https(event.bannerUrl),
        link: `https://hotmess.social/events/${id}`,
      };
    });
}

/**
 * The board's Coming up list: events after tonight's (not canceled, still to start), soonest first, each series once
 * (its next night), at most `limit`, with when each starts.
 */
export function comingUp(venue: Json, now: Date, limit: number): { event: Json; start: Date }[] {
  const zone = venueZone(venue);
  const seen: Record<string, boolean> = {};
  const found: { event: Json; start: Date }[] = [];
  upcoming(venue).forEach((event) => {
    if (event.isCanceled === true || isTonightEvent(event, zone, now)) return;
    const start = parseInstant(event.startAt);
    if (start && start > now) found.push({ event, start });
  });
  return found
    .sort((a, b) => a.start.getTime() - b.start.getTime())
    .filter(({ event }) => {
      const key = str(at(event, "eventSeries", "id")) || str(event.id);
      if (seen[key]) return false;
      seen[key] = true;
      return true;
    })
    .slice(0, limit);
}

/** "8pm", "8:30pm", "12am". */
export function clockWords(hour: number, minute: number): string {
  const twelve = hour % 12 === 0 ? 12 : hour % 12;
  const suffix = hour < 12 ? "am" : "pm";
  return minute === 0 ? `${twelve}${suffix}` : `${twelve}:${String(minute).padStart(2, "0")}${suffix}`;
}

/** "1st", "2nd", "3rd", "4th", "11th", "22nd". */
export function ordinal(day: number): string {
  const teens = day % 100 >= 11 && day % 100 <= 13;
  const suffix = teens ? "th" : day % 10 === 1 ? "st" : day % 10 === 2 ? "nd" : day % 10 === 3 ? "rd" : "th";
  return `${day}${suffix}`;
}

/**
 * When a coming event starts on the board's Coming up list: the time first, then the weekday alone for the next six
 * days ("8pm on Tuesday"), "Next" and the weekday the week after ("8pm Next Tuesday"), and the day of the month from
 * two weeks out ("8pm on Tuesday the 12th"), with the month more than four weeks out. Days are counted in the venue's
 * time zone.
 */
export function comingUpWhen(start: Date, now: Date, zone: string): string {
  const local = zonedDay(start, zone);
  const days = local.day - zonedDay(now, zone).day;
  const weekday = WEEKDAYS[local.weekday]!;
  const time = clockWords(local.hour, local.minute);
  if (days >= 0 && days <= 6) return `${time} on ${weekday}`;
  if (days >= 7 && days <= 13) return `${time} Next ${weekday}`;
  return `${time} on ${weekday} the ${ordinal(local.dayOfMonth)}` + (days < 0 || days > 28 ? ` of ${MONTHS[local.month - 1]}` : "");
}

/** The venue's time in big type on the board: "9:41 PM". */
export function clockText(now: Date, zone: string): string {
  const { hour, minute } = zonedParts(now, zone);
  const twelve = hour % 12 === 0 ? 12 : hour % 12;
  return `${twelve}:${String(minute).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"}`;
}

/**
 * What the screens say about singing at a KaraFun karaoke night: where to join its session when it has one, else
 * which host to ask, by name. Never "search KaraFun". Null for any other event, a sing-along night included.
 */
export function karaokeSignUp(event: Json): string | null {
  const karaoke = event.karaoke;
  if (!karaoke || typeof karaoke !== "object") return null;
  const details = obj(karaoke);
  if (str(details.providerName).toLowerCase().indexOf("karafun") < 0) return null;
  // No URL on the line, and it says singing is via KaraFun.
  if (str(details.joinUrl).trim()) return "Sign up to sing via KaraFun";
  const code = str(details.sessionCode).trim();
  if (code) return `Sign up to sing via KaraFun with code ${code}`;
  const names = rows(at(event, "people", "hosts", "nodes")).map((host) => str(host.name).trim()).filter(Boolean);
  const host = names.length === 0 ? "the host"
    : names.length === 1 ? `the host ${names[0]}`
    : `the hosts ${names.slice(0, -1).join(", ")} or ${names[names.length - 1]}`;
  return `Speak to ${host} to sign up`;
}

/** Tonight's KaraFun sign-up line at the venue, from the first of tonight's events that has one. */
export function tonightsKaraokeSignUp(venue: Json, now: Date = new Date()): string | null {
  for (const event of tonightsEvents(venue, now)) {
    const line = karaokeSignUp(event);
    if (line) return line;
  }
  return null;
}

/** One way to tip them: `provider` "Cash App", `handle` as fans type it ("$daltonkj", "@daltonkj", or ""). */
export interface TVTipLink {
  provider: string;
  handle: string;
  url: string;
}

/** One of tonight's hosts or performers who takes tips by link, full screen between looks. */
export interface TVTipPoster {
  id: string;
  name: string;
  photo: string | null;
  links: TVTipLink[];
}

export const TIP_POSTER_LIMIT = 6;
export const TIP_LINKS_PER_POSTER = 3;

/** "$handle" for Cash App, "@handle" for Venmo, the handle as given otherwise; "" without one. */
export function tipHandle(provider: string, handle: string): string {
  const bare = handle.trim().replace(/^[$@]+/, "");
  if (!bare) return "";
  const lower = provider.toLowerCase();
  if (lower.indexOf("cash") >= 0) return `$${bare}`;
  if (lower.indexOf("venmo") >= 0) return `@${bare}`;
  return bare;
}

/**
 * Tonight's tip posters: the hosts, then the performers, of tonight's events that aren't canceled, once each, who
 * have a tip link (never the in-app payment, which a screen can't take).
 */
export function tipPosters(venue: Json, now: Date = new Date()): TVTipPoster[] {
  const seen: Record<string, boolean> = {};
  const posters: TVTipPoster[] = [];
  tonightsEvents(venue, now).forEach((event) => {
    const people = rows(at(event, "people", "hosts", "nodes")).concat(rows(at(event, "people", "lineup", "nodes")));
    people.forEach((person) => {
      const links = rows(at(person, "tipping", "options"))
        .filter((option) => option.isInApp !== true && str(option.url).trim() !== "")
        .slice(0, TIP_LINKS_PER_POSTER)
        .map((option) => ({ provider: str(option.name), handle: tipHandle(str(option.name), str(option.handle)), url: str(option.url) }));
      const id = str(person.id);
      if (!links.length || seen[id]) return;
      seen[id] = true;
      posters.push({ id, name: str(person.name).trim() || "the performer", photo: https(person.avatarUrl), links });
    });
  });
  return posters.slice(0, TIP_POSTER_LIMIT);
}

/** One of the venue's social profiles on the "follow us" slide. */
export interface TVSocialProfile {
  provider: string;
  network: string;
  handle: string;
  url: string;
}

/** The networks the follow-us slide shows, in order, with their names. */
export const SOCIAL_ORDER: [string, string][] = [
  ["instagram", "Instagram"], ["tiktok", "TikTok"], ["facebook", "Facebook"], ["x", "X"], ["threads", "Threads"],
  ["bluesky", "Bluesky"], ["youtube", "YouTube"], ["linktree", "Linktree"], ["discord", "Discord"],
];
export const SOCIAL_LIMIT = 4;
const AT_NETWORKS = ["instagram", "tiktok", "x", "threads", "bluesky"];

/** The handle as people look for it: "@kiki", "linktr.ee/kiki", "discord.gg/abc". */
export function socialHandle(provider: string, handle: string): string {
  const bare = handle.trim().replace(/^@+/, "");
  if (!bare) return "";
  if (AT_NETWORKS.indexOf(provider) >= 0) return `@${bare}`;
  if (provider === "youtube") return bare.indexOf("/") >= 0 ? bare : `@${bare}`;
  if (provider === "linktree") return `linktr.ee/${bare}`;
  if (provider === "discord") return `discord.gg/${bare}`;
  return bare;
}

/**
 * The venue's follow-us profiles: known social networks only (never tip links), https profile links, one per network,
 * in order, at most four.
 */
export function socialProfiles(venue: Json): TVSocialProfile[] {
  const found: Record<string, TVSocialProfile> = {};
  rows(at(venue, "profile", "socialLinks", "nodes")).forEach((link) => {
    const given = str(link.provider).toLowerCase();
    const provider = given === "twitter" ? "x" : given;
    const network = SOCIAL_ORDER.filter(([key]) => key === provider)[0];
    const url = str(link.url);
    if (!network || found[provider] || !url.startsWith("https://")) return;
    const handle = socialHandle(provider, str(link.handle));
    if (!handle) return;
    found[provider] = { provider, network: network[1], handle, url };
  });
  return SOCIAL_ORDER.map(([key]) => found[key]).filter((profile): profile is TVSocialProfile => !!profile).slice(0, SOCIAL_LIMIT);
}

/**
 * The standard posters' pictures the venue's TV shows: none with slogans off, the adult ones only where the venue is
 * flagged, none it turned off. `slogans` is the marqueePosters query's venue.
 */
export function sloganPictures(slogans: Json | null): string[] {
  if (!slogans || slogans.marqueeSlogans !== true) return [];
  const adult = slogans.adultVenue === true;
  const hidden = (Array.isArray(slogans.marqueeHiddenSlogans) ? slogans.marqueeHiddenSlogans : []).map(str);
  const pictures: string[] = [];
  rows(slogans.marqueePosters)
    .filter((poster) => (adult || poster.adult !== true) && hidden.indexOf(str(poster.id)) < 0)
    .forEach((poster) => {
      const url = sloganUrl(str(poster.image));
      if (url) pictures.push(url);
    });
  return pictures;
}

/** A poster's picture: the API gives it whole; a path is read on hotmess.social, as older slides had. */
export function sloganUrl(image: string): string | null {
  if (!image.trim()) return null;
  if (image.startsWith("/")) return `https://hotmess.social${image}`;
  return safeWebUrl(image);
}

/** A slide between looks at the lineup. */
export type TVSlide =
  | { kind: "safety"; link: string }
  | { kind: "poster"; poster: TVEventPoster }
  /** A standard poster (slogan slide): a 16:9 picture. */
  | { kind: "picture"; url: string }
  /** A photographer's photo. */
  | { kind: "photo"; photo: Json }
  /** A frame of the board's slideshow: a still, a video (which stays to its end) or an event's poster. */
  | { kind: "show"; frame: TVFrame }
  /** One of tonight's tip posters. */
  | { kind: "tip"; poster: TVTipPoster }
  /** The venue's follow-us slide, one network a slide. */
  | { kind: "social"; profile: TVSocialProfile };

const positive = (value: number, modulo: number): number => {
  const rest = value % modulo;
  return rest < 0 ? rest + modulo : rest;
};

/** A display counts as connected when it was last seen within this many seconds. */
export const CONNECTED_SECONDS = 180;

/**
 * This TV's place among the venue's screens showing the board, so they take their breaks in turn rather than all at
 * once (the same rule as Apple TV and Google TV, so every kind of screen at one venue takes turns together). Alone, a
 * screen keeps its own time. With others, the cycle (board + slide) is laid on the clock and each screen starts its
 * break `index / count` of a cycle after the first.
 */
export class TVStagger {
  readonly count: number;
  readonly index: number;

  constructor(index: number, count: number) {
    this.count = Math.max(1, count);
    this.index = Math.min(Math.max(0, index), this.count - 1);
  }

  static readonly ALONE = new TVStagger(0, 1);

  /**
   * The place of display `id` among `displays` (`Venue.displays`): those not off that rank the board or the lineup and
   * are connected now (this one always counts), in ID order. Alone when it isn't one of them.
   */
  static of(id: string, displays: Json[], now: Date = new Date()): TVStagger {
    const boards: string[] = [];
    displays.forEach((display) => {
      if (display.off === true) return;
      if (!rows(display.ranking).some((item) => item.type === "BOARD" || item.type === "LINEUP")) return;
      const seen = parseInstant(display.lastSeenAt);
      const connected = !!seen && now.getTime() < seen.getTime() + CONNECTED_SECONDS * 1000;
      const displayId = str(display.id);
      if ((displayId === id || connected) && boards.indexOf(displayId) < 0) boards.push(displayId);
    });
    boards.sort();
    const index = boards.indexOf(id);
    return index < 0 ? TVStagger.ALONE : new TVStagger(index, boards.length);
  }

  /** Seconds to look at the lineup from `now` before the next break; a turn under half a look away waits a cycle. */
  waitSeconds(now: Date, board: number = BOARD_SECONDS, slide: number = SLIDE_SECONDS): number {
    if (this.count <= 1) return board;
    const cycle = board + slide;
    const wait = cycle - positive(now.getTime() / 1000 - this.offset(cycle), cycle);
    return wait < board / 2 ? wait + cycle : wait;
  }

  /**
   * Which break of the venue's this is for this screen at `now` (the one starting nearest it), one apart from the
   * screen before, so neighbours start on different kinds of slide. Alone, null: the screen counts its own.
   */
  turn(now: Date, board: number = BOARD_SECONDS, slide: number = SLIDE_SECONDS): number | null {
    if (this.count <= 1) return null;
    const cycle = board + slide;
    const slot = Math.round((now.getTime() / 1000 - this.offset(cycle)) / cycle);
    return Math.trunc(positive(slot + this.index, 1_000_000));
  }

  private offset(cycle: number): number {
    return (this.index * cycle) / this.count;
  }
}

function shuffled<T>(list: T[]): T[] {
  return list.map((value) => ({ value, key: Math.random() })).sort((a, b) => a.key - b.key).map(({ value }) => value);
}

export interface TVRotationInput {
  /** The venue's safety poster link, or null until a manager prints the poster. */
  safety: string | null;
  posters: TVEventPoster[];
  /** The slogan pictures showing (`sloganPictures`). */
  slogans: string[];
  /** The photographers' photos (empty when the board leaves them out). */
  photos?: Json[];
  /** The board's slideshow (null without one). */
  frames?: TVFrame[] | null;
  tips?: TVTipPoster[];
  social?: TVSocialProfile[];
  /** This screen's `TVStagger.turn` when other screens show the board too; null alone. */
  venueBreak?: number | null;
}

/**
 * The slides in turn, as Apple TV and Google TV take them: every other break the safety screen (where the venue has
 * one); every other break that isn't (breaks 1, 5, 9...) a shoutout, tonight's tip posters then the venue's networks
 * one a slide, round again; the rest take turns, the board's slideshow (a frame a break) or, without one, an event's
 * poster, then a photographer's photo, then a slogan, the next in line standing in when one has none. Each event
 * poster and each photo once before any comes round again; the slogans every one once, in a shuffled order.
 */
export class TVRotation {
  private breaks = 0;
  private turn = 0;
  private shownPoster: string | null = null;
  private queue: string[] = [];
  private photoIndex = 0;
  private frameIndex = 0;
  private shoutoutIndex = 0;

  constructor(private readonly shuffle: (list: string[]) => string[] = shuffled) {}

  next(input: TVRotationInput): TVSlide | null {
    const venueBreak = input.venueBreak ?? null;
    this.breaks = venueBreak ?? this.breaks + 1;
    if (this.breaks % 2 === 0 && input.safety) return { kind: "safety", link: input.safety };
    if (this.breaks % 4 === 1) {
      const shoutout = this.shoutout(input.tips ?? [], input.social ?? []);
      if (shoutout) return shoutout;
    }
    this.turn = venueBreak !== null ? this.breaks % 3 : (this.turn + 1) % 3;
    for (const kind of [this.turn, (this.turn + 1) % 3, (this.turn + 2) % 3]) {
      const slide = kind === 0
        ? (input.frames != null ? this.frame(input.frames) : this.poster(input.posters))
        : kind === 1 ? this.photo(input.photos ?? []) : this.slogan(input.slogans);
      if (slide) return slide;
    }
    return null;
  }

  private shoutout(tips: TVTipPoster[], social: TVSocialProfile[]): TVSlide | null {
    const count = tips.length + social.length;
    if (count === 0) return null;
    this.shoutoutIndex %= count;
    const index = this.shoutoutIndex;
    this.shoutoutIndex += 1;
    return index < tips.length ? { kind: "tip", poster: tips[index]! } : { kind: "social", profile: social[index - tips.length]! };
  }

  private frame(frames: TVFrame[]): TVSlide | null {
    if (!frames.length) return null;
    if (this.frameIndex >= frames.length) this.frameIndex = 0;
    const frame = frames[this.frameIndex]!;
    this.frameIndex += 1;
    return { kind: "show", frame };
  }

  private photo(photos: Json[]): TVSlide | null {
    if (!photos.length) return null;
    this.photoIndex %= photos.length;
    const photo = photos[this.photoIndex]!;
    this.photoIndex += 1;
    return { kind: "photo", photo };
  }

  private poster(posters: TVEventPoster[]): TVSlide | null {
    if (!posters.length) return null;
    const shown = this.shownPoster === null ? -1 : posters.map((poster) => poster.id).indexOf(this.shownPoster);
    const poster = posters[shown >= 0 ? (shown + 1) % posters.length : 0]!;
    this.shownPoster = poster.id;
    return { kind: "poster", poster };
  }

  private slogan(slogans: string[]): TVSlide | null {
    this.queue = this.queue.filter((url) => slogans.indexOf(url) >= 0);
    if (!this.queue.length) this.queue = this.shuffle(slogans.slice());
    const url = this.queue.shift();
    return url ? { kind: "picture", url } : null;
  }
}
