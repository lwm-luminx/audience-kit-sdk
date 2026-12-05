// The live activity on a Velvet TV: what the lineup on now has set (Venue.liveActivity): the room's drawing, bingo's
// board, tonight's trivia round, or the sing-along's lyrics. The port of Android's VelvetTvLive.kt
// (`MarqueeGamesScreen` on Apple TV). Plain logic over the API's JSON.

import type { Json } from "./board.js";
import { parseInstant } from "./time.js";

const obj = (value: unknown): Json => (value && typeof value === "object" && !Array.isArray(value) ? (value as Json) : {});
const str = (value: unknown): string => (typeof value === "string" ? value : value == null ? "" : String(value));
const rows = (value: unknown): Json[] => (Array.isArray(value) ? value.map(obj) : []);
const at = (value: unknown, ...path: string[]): unknown => path.reduce<unknown>((node, key) => obj(node)[key], value);
const int = (value: unknown): number | null => {
  if (typeof value === "number" && Number.isFinite(value)) return Math.trunc(value);
  if (typeof value === "string" && /^-?\d+$/.test(value.trim())) return parseInt(value, 10);
  return null;
};
const num = (value: unknown): number | null => {
  if (typeof value === "number") return Number.isFinite(value) ? value : null;
  if (typeof value === "string" && value.trim() !== "") {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
};

/** What goes up. */
export type TVLive =
  | { kind: "drawing"; drawing: Json }
  | { kind: "bingo"; game: Json }
  | { kind: "trivia"; round: Json }
  | { kind: "singAlong"; song: Json }
  | { kind: "nothing" };

export const NOTHING_LIVE: TVLive = { kind: "nothing" };

/**
 * What goes up: an open room drawing first, then whatever the lineup on now has set (its game, its round, its song),
 * nothing when it sets none. `activity` is undefined when the API couldn't say (an API from before liveActivity): then
 * a running bingo game first, then tonight's trivia round, then the last board. `activity` null means it sets nothing.
 */
export function liveShowing(bingo: Json | null, trivia: Json | null, activity: Json | null | undefined, drawing: Json | null = null): TVLive {
  if (drawing && str(drawing.state) !== "CLOSED") return { kind: "drawing", drawing };
  if (activity !== undefined) {
    if (!activity) return NOTHING_LIVE;
    switch (str(activity.kind)) {
      case "BINGO": return bingo ? { kind: "bingo", game: bingo } : NOTHING_LIVE;
      case "TRIVIA": return trivia ? { kind: "trivia", round: trivia } : NOTHING_LIVE;
      case "SING_ALONG": {
        const song = obj(activity.song);
        return Object.keys(song).length ? { kind: "singAlong", song } : NOTHING_LIVE;
      }
      default: return NOTHING_LIVE;
    }
  }
  if (bingo && bingo.running === true) return { kind: "bingo", game: bingo };
  if (trivia) return { kind: "trivia", round: trivia };
  if (bingo) return { kind: "bingo", game: bingo };
  return NOTHING_LIVE;
}

// Bingo.

/** One number called: its number, letter (75-ball) and how the host reads it out ("B-12", or "12" in 90-ball). */
export interface TVBingoCall {
  number: number;
  letter: string | null;
  label: string;
}

export function bingoCall(json: unknown): TVBingoCall | null {
  if (!json || typeof json !== "object") return null;
  const call = obj(json);
  const number = int(call.number);
  if (number === null) return null;
  const letter = str(call.letter).trim() || null;
  return { number, letter, label: str(call.label).trim() || (letter ? `${letter}-${number}` : `${number}`) };
}

export function bingoCalls(game: Json): TVBingoCall[] {
  const calls: TVBingoCall[] = [];
  rows(game.calls).forEach((row) => {
    const call = bingoCall(row);
    if (call) calls.push(call);
  });
  return calls;
}

export function isSeventyFive(game: Json): boolean {
  return game.style !== "NINETY";
}

/** The board's rows: B to O with 15 numbers each in 75-ball, nine rows of ten (1-10 … 81-90) in 90-ball. */
export function bingoRows(game: Json): { label: string | null; numbers: number[] }[] {
  const range = (from: number, count: number) => Array.from({ length: count }, (_, index) => from + index);
  if (isSeventyFive(game)) return ["B", "I", "N", "G", "O"].map((label, index) => ({ label, numbers: range(index * 15 + 1, 15) }));
  return range(0, 9).map((row) => ({ label: null, numbers: range(row * 10 + 1, 10) }));
}

/** The calls before the latest, newest first. */
export function bingoPrevious(game: Json, count = 5): TVBingoCall[] {
  return bingoCalls(game).slice(0, -1).slice(-count).reverse();
}

/** "12 called · 63 to go". */
export function bingoCount(game: Json): string {
  const called = bingoCalls(game).length;
  const highest = int(game.highest) ?? (isSeventyFive(game) ? 75 : 90);
  const remaining = int(game.remaining) ?? highest - called;
  return `${called} called · ${remaining} to go`;
}

// Trivia.

export function isFillBlank(round: Json): boolean {
  return round.format === "FILL_BLANK" || rows(round.choices).length === 0;
}

/** The statement, its blank written in once revealed. */
export function triviaStatement(round: Json): string {
  const statement = str(round.statement);
  const answer = str(round.answer);
  return isFillBlank(round) && answer.trim() && statement.indexOf("___") >= 0 ? statement.split("___").join(answer) : statement;
}

/** "Question 2 of 5", or null with no rounds. */
export function triviaProgress(round: Json): string | null {
  const number = int(round.questionNumber);
  if (number === null) return null;
  const size = int(round.roundSize);
  return size !== null ? `Question ${number} of ${size}` : `Question ${number}`;
}

/** A, B, C … for the choice at `index`. */
export function choiceLetter(index: number): string {
  return String.fromCharCode(65 + (index % 26));
}

/** Each choice's share of the room's votes, in whole percent; null before anyone votes. */
export function triviaShares(round: Json): number[] | null {
  const counts = rows(round.choices).map((choice) => int(choice.count) ?? 0);
  const total = counts.reduce((sum, count) => sum + count, 0);
  return total === 0 ? null : counts.map((count) => Math.floor((count * 100) / total));
}

/** What goes under the round: the story once revealed, the vote's countdown, or that answers come at the end. */
export function triviaFooter(round: Json, now: Date): string | null {
  if (str(round.answer).trim()) return str(round.reveal).trim() || null;
  if (round.voting === true && !isFillBlank(round)) {
    const closes = parseInstant(round.closesAt);
    return closes ? `Vote in the venue chat · ${Math.max(0, Math.floor((closes.getTime() - now.getTime()) / 1000))}s` : "Vote in the venue chat";
  }
  if (round.revealsAtEnd === true) return "Answers at the end of the round";
  return null;
}

// Sing-along.

/** A song's lines with when each starts, from its timing (LiveSong.timing.syncedLines), in time order. */
export function songLines(song: Json): { t: number; text: string }[] {
  const lines: { t: number; text: string }[] = [];
  rows(at(song, "timing", "syncedLines")).forEach((line) => {
    const t = num(line.time);
    if (t !== null) lines.push({ t, text: str(line.text) });
  });
  return lines.sort((a, b) => a.t - b.t);
}

/** Where a song is: seconds in when read, and whether it's running on. */
export interface TVSongClock {
  position: number;
  readAt: Date;
  playing: boolean;
}

/** Seconds into the song at `now`: still where it was when held or paused, else running on. */
export function songPosition(songClock: TVSongClock, now: Date): number {
  return songClock.playing ? songClock.position + Math.max(0, (now.getTime() - songClock.readAt.getTime()) / 1000) : songClock.position;
}

/**
 * Where the song is: held partway into its held line (so the line shows half sung), else where the venue's player last
 * said it was, else running on from when it started. Null when none is known. `now` is the server's time.
 */
export function songClock(song: Json, now: Date, lines: { t: number; text: string }[] = songLines(song)): TVSongClock | null {
  const held = int(song.line);
  if (held !== null && held >= 0 && held < lines.length) {
    const start = lines[held]!.t;
    const end = held + 1 < lines.length ? lines[held + 1]!.t : start + 4;
    return { position: start + (end - start) * 0.55, readAt: now, playing: false };
  }
  const position = num(song.position);
  const positionAt = parseInstant(song.positionAt);
  if (position !== null && positionAt) return { position, readAt: positionAt, playing: song.playing !== false };
  const started = parseInstant(song.startedAt);
  if (!started) return null;
  return { position: Math.max(0, (now.getTime() - started.getTime()) / 1000), readAt: now, playing: true };
}

/**
 * How far the server's clock is ahead of the TV's, in milliseconds, from one read of `/v1/status`'s `api.time` sent at
 * `sent` and answered at `received`: the server read its clock about halfway through the round trip.
 */
export function serverOffset(serverTime: Date, sent: number, received: number): number {
  return serverTime.getTime() - (sent + (received - sent) / 2);
}
