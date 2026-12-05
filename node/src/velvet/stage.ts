// What a Velvet TV puts on the board from the TV mock review (Rick, 2026-11-30): who's on stage, intermissions, the
// board's one code, the chat's tags and mixer question, the play-along code and team trivia. The port of Android's
// VelvetTvStage.kt (`MarqueeStage`, `MarqueeBoardCode`, `MarqueePlayAlongCode` and `MarqueeTriviaCard` on Apple TV).

import { lineupName, safeWebUrl, type Json } from "./board.js";
import type { TVLive } from "./live.js";
import { clock, parseInstant } from "./time.js";
import { tonightsEvents, type TVTipPoster } from "./tv.js";

const obj = (value: unknown): Json => (value && typeof value === "object" && !Array.isArray(value) ? (value as Json) : {});
const str = (value: unknown): string => (typeof value === "string" ? value : value == null ? "" : String(value));
const rows = (value: unknown): Json[] => (Array.isArray(value) ? value.map(obj) : []);
const at = (value: unknown, ...path: string[]): unknown => path.reduce<unknown>((node, key) => obj(node)[key], value);
const int = (value: unknown): number | null => {
  if (typeof value === "number" && Number.isFinite(value)) return Math.trunc(value);
  if (typeof value === "string" && /^-?\d+$/.test(value.trim())) return parseInt(value, 10);
  return null;
};

/** What's on stage, read from tonight's running order. */
export type TVSpotlight =
  /** An act on stage, and their tip poster when they have a tip link. */
  | { kind: "act"; name: string; images: string[]; tip: TVTipPoster | null }
  /** A break, with when it ends (null: when the host says) and the act after it. */
  | { kind: "intermission"; start: Date | null; end: Date | null; next: string | null };

const isIntermission = (entry: Json) => entry.kind === "INTERMISSION";
const kindOf = (entry: Json) => str(entry.kind) || "ACT";
/** A host or MC covering: the board doesn't spotlight them. */
const isHost = (entry: Json) => kindOf(entry) === "ACT" && (entry.role === "HOST" || entry.role === "MC");

function people(entry: Json): Json[] {
  const list = rows(at(entry, "people", "nodes"));
  if (list.length) return list;
  return entry.person && typeof entry.person === "object" ? [obj(entry.person)] : [];
}

/**
 * A tip poster's one code: a single tip link's own; with several, the performer's tip page, which opens them in Hot
 * Mess where it's installed and lists all their tip links where it isn't.
 */
export function tipLink(poster: TVTipPoster): string | null {
  if (poster.links.length === 1) return poster.links[0]!.url.trim() || null;
  if (!poster.links.length || !poster.id.trim()) return null;
  return `https://hotmess.social/people/${poster.id}/tip`;
}

/** What the tip code opens, under it: "Cash App · $anya", or the apps when it opens the performer. */
export function tipCaption(poster: TVTipPoster): string {
  if (poster.links.length === 1) {
    const only = poster.links[0]!;
    return only.handle ? `${only.provider} · ${only.handle}` : only.provider;
  }
  return poster.links.map((link) => link.provider).join(" · ");
}

/**
 * The spotlight for `order` (the night's `runningOrder.nodes`): the act on now (not a host covering, not a segment),
 * with the first of `tips` that is one of them, or the intermission on now with the next act after it; null when
 * nothing is.
 */
export function spotlight(order: Json[], tips: TVTipPoster[]): TVSpotlight | null {
  const index = order.map((entry) => entry.state === "ON").indexOf(true);
  if (index < 0) return null;
  const on = order[index]!;
  if (isIntermission(on)) {
    const next = order.slice(index + 1).filter((entry) => !isIntermission(entry) && entry.state !== "DONE")[0];
    const name = next ? lineupName(next).trim() : "";
    return { kind: "intermission", start: parseInstant(on.startsAt), end: parseInstant(on.endsAt), next: name || null };
  }
  if (kindOf(on) !== "ACT" || isHost(on)) return null;
  const ids = people(on).map((person) => str(person.id)).filter(Boolean);
  const images: string[] = [];
  people(on).forEach((person) => {
    const url = safeWebUrl(person.avatarUrl);
    if (url && images.length < 2) images.push(url);
  });
  const tip = tips.filter((poster) => ids.indexOf(poster.id) >= 0 && tipLink(poster) !== null)[0] ?? null;
  return { kind: "act", name: lineupName(on), images, tip };
}

/** "Back at 11:20 PM" while the break has an end ahead, else "<next> is next", else "Back soon". */
export function backLine(stage: { end: Date | null; next: string | null }, now: Date, zone: string): string {
  if (stage.end && stage.end > now) return `Back at ${clock(stage.end, zone)}`;
  if (stage.next) return `${stage.next} is next`;
  return "Back soon";
}

/** The countdown ring: minutes left (rounded up) and the share of the break left, or null without an end ahead. */
export function countdown(stage: { start: Date | null; end: Date | null }, now: Date): { minutes: number; share: number } | null {
  if (!stage.end || stage.end <= now) return null;
  const left = stage.end.getTime() - now.getTime();
  const total = Math.max(stage.start ? stage.end.getTime() - stage.start.getTime() : left, left, 1);
  return { minutes: Math.ceil(left / 60_000), share: Math.min(1, Math.max(0, left / total)) };
}

/** The board's one code, most specific first. */
export type TVBoardCode =
  /** The act on stage's tip code, drawn in the spotlight beside them. */
  | { kind: "tip"; link: string; poster: TVTipPoster }
  /** A KaraFun night's sign-up code: our event's karaoke page (never KaraFun's own). */
  | { kind: "karaoke"; link: string }
  /** Request a song, while the room takes song requests. */
  | { kind: "requests"; link: string }
  /** The room's chat. */
  | { kind: "join"; link: string };

/** The act's tip code, then a KaraFun night's sign-up code, then Request a song while open, then the join code. */
export function boardCode(stage: TVSpotlight | null, karaoke: string | null, requestLink: string | null, join: string): TVBoardCode {
  if (stage && stage.kind === "act" && stage.tip) {
    const link = tipLink(stage.tip);
    if (link) return { kind: "tip", link, poster: stage.tip };
  }
  if (karaoke) return { kind: "karaoke", link: karaoke };
  if (requestLink) return { kind: "requests", link: requestLink };
  return { kind: "join", link: join };
}

/**
 * What a KaraFun night's sign-up code opens: the API's scanUrl (our event's /karaoke page) for a KaraFun session with
 * a join link; null otherwise.
 */
export function karaokeScan(event: Json): string | null {
  const karaoke = event.karaoke;
  if (!karaoke || typeof karaoke !== "object") return null;
  const details = obj(karaoke);
  if (str(details.providerName).toLowerCase().indexOf("karafun") < 0) return null;
  if (!str(details.joinUrl).trim()) return null;
  const scan = str(details.scanUrl).trim();
  return scan.startsWith("https://") ? scan : null;
}

/** Tonight's KaraFun sign-up code at the venue, from the first of tonight's events that has one. */
export function tonightsKaraokeScan(venue: Json, now: Date = new Date()): string | null {
  for (const event of tonightsEvents(venue, now)) {
    const scan = karaokeScan(event);
    if (scan) return scan;
  }
  return null;
}

/** Tonight's first event's ID, for the play-along code; null with no event tonight. */
export function tonightsEventId(venue: Json, now: Date = new Date()): string | null {
  const first = tonightsEvents(venue, now)[0];
  return first ? str(first.id).trim() || null : null;
}

/** Request a song: tonight's event's /request page, else the venue's; null while the room takes none. */
export function requestLink(venue: Json, requests: Json | null, now: Date = new Date()): string | null {
  if (!requests || requests.open !== true) return null;
  const event = tonightsEventId(venue, now);
  return event ? `https://hotmess.social/events/${event}/request` : `https://hotmess.social/venues/${str(venue.id)}/request`;
}

/** Who asked for the song playing now ("Ada L."), for "requested by" by the song; null when nobody did. */
export function requestedBy(requests: Json | null): string | null {
  const up = rows(at(requests, "queue", "nodes")).filter((song) => song.state === "UP")[0];
  return up ? str(up.requesterName).trim() || null : null;
}

/**
 * The games' one code: tonight's event with its live activity open, so a phone opens straight into the game; the
 * room's `join` code with no event tonight.
 */
export function playAlongLink(eventId: string | null, join: string): string {
  return eventId ? `https://hotmess.social/events/${eventId}/live` : join;
}

/** What the play-along code says for what's up; null for the screens that draw their own code (or take no phone). */
export function playAlongTitle(live: TVLive): string | null {
  if (live.kind === "bingo") return live.game.running === false ? null : "Play bingo";
  if (live.kind === "trivia") return "Join trivia";
  return null;
}

export { chatTag, mixer } from "./board.js";

/** One team's lock-in: its name, whether it locked in, and once revealed whether it was right. */
export interface TVLockIn {
  team: string;
  locked: boolean;
  correct: boolean | null;
}

export function isTeams(round: Json): boolean {
  return round.teams === true || rows(round.lockIns).length > 0;
}

export function lockIns(round: Json): TVLockIn[] {
  return rows(round.lockIns).map((row) => ({
    team: str(at(row, "team", "name")),
    locked: row.locked === true,
    correct: typeof row.correct === "boolean" ? row.correct : null,
  }));
}

/** "3 of 6 locked in", then "2 of 6 got it" once the answer is out. */
export function lockInHeading(list: TVLockIn[], revealed: boolean): string {
  return revealed
    ? `${list.filter((row) => row.correct === true).length} of ${list.length} got it`
    : `${list.filter((row) => row.locked).length} of ${list.length} locked in`;
}

/** One team's row in the standings: rank, places gained since the last round, points per round and in all. */
export interface TVStanding {
  rank: number;
  movement: number;
  team: string;
  rounds: number[];
  total: number;
}

export function standings(json: Json | null): { rounds: string[]; rows: TVStanding[] } | null {
  const teams = rows(json?.teams);
  if (!teams.length) return null;
  return {
    rounds: (Array.isArray(json?.rounds) ? json!.rounds : []).map(str),
    rows: teams.map((row) => {
      const rank = int(row.rank) ?? 0;
      const previous = int(row.previousRank);
      const scores: number[] = [];
      (Array.isArray(row.roundScores) ? row.roundScores : []).forEach((score) => {
        const value = int(score);
        if (value !== null) scores.push(value);
      });
      return { rank, movement: previous === null ? 0 : previous - rank, team: str(at(row, "team", "name")), rounds: scores, total: int(row.total) ?? 0 };
    }),
  };
}

/** Whether the standings show: a team round's answered last question. */
export function showsStandings(round: Json, json: Json | null): boolean {
  if (!isTeams(round) || !str(round.answer).trim() || standings(json) === null) return false;
  const number = int(round.questionNumber);
  const size = int(round.roundSize);
  if (number === null || size === null) return true;
  return number >= size;
}

/** Seconds left in the vote and the share of it left, on the server's clock; null when it isn't counting down. */
export function voteCountdown(round: Json, now: Date, length = 30): { seconds: number; share: number } | null {
  if (round.voting !== true) return null;
  const closes = parseInstant(round.closesAt);
  if (!closes) return null;
  const left = Math.max(0, Math.floor((closes.getTime() - now.getTime()) / 1000));
  return { seconds: left, share: Math.min(1, Math.max(0, left / Math.max(length, left))) };
}
