import { describe, expect, it } from "vitest";
import { Velvet } from "../src/index.js";

type Json = Velvet.Json;

// The cases are the Google TV's (staff-kit VelvetTvLogicTest.kt, VelvetTvStageTest.kt, VelvetTvLiveTest.kt), so a
// Samsung TV decides what to show the same way.
const now = new Date("2026-11-21T04:00:00Z"); // 8 PM Friday in Los Angeles
const zone = "America/Los_Angeles";

const event = (id: string, startAt: string, extra: Json = {}): Json => ({ id, name: id, startAt, ...extra });
const venue = (...events: Json[]): Json => ({
  id: "11111111-1111-4111-8111-111111111111",
  name: "Kremwerk",
  tickets: { cover: { timeZone: zone } },
  upcomingEvents: { upcoming: { nodes: events } },
});
const photo = (id: string, extra: Json = {}): Json => ({
  id, url: `https://img/${id}.jpg`, takenAt: "2026-11-20T04:00:00Z", photographer: { name: "Ana" }, ...extra,
});

describe("what the TV shows", () => {
  it("shows the board without a display, the lineup without the chat", () => {
    expect(Velvet.tvShowing(null, { chatAllowed: true }).show).toBe("BOARD");
    expect(Velvet.tvShowing(null, { chatAllowed: false }).show).toBe("LINEUP");
    expect(Velvet.tvShowing({ off: true, ranking: [{ type: "CHAT" }] }, { chatAllowed: true }).show).toBe("OFF");
  });

  it("takes the first ranked entry with something to show", () => {
    const ranked = { ranking: [{ type: "LIVE_ACTIVITY" }, { type: "CHAT", chatSize: "LARGE" }, { type: "BOARD" }] };
    const showing = Velvet.tvShowing(ranked, { chatAllowed: true });
    expect(showing.show).toBe("CHAT");
    expect(Velvet.chatScale(showing.entry?.chatSize)).toBe(1.2);
    expect(showing.entry?.index).toBe(1);
    expect(Velvet.tvShowing(ranked, { chatAllowed: true, live: true }).show).toBe("LIVE");
    // Without the chat, the chat wall passes to the board, which is the lineup alone.
    expect(Velvet.tvShowing(ranked, { chatAllowed: false }).show).toBe("LINEUP");
    // An empty ranking is the default: a live activity, then the board.
    expect(Velvet.tvShowing({ ranking: [] }, { chatAllowed: true, live: true }).show).toBe("LIVE");
    expect(Velvet.tvShowing({ ranking: [] }, { chatAllowed: true }).show).toBe("BOARD");
    expect(Velvet.ranksLive({ ranking: [] })).toBe(true);
    expect(Velvet.ranksLive({ ranking: [{ type: "BOARD" }] })).toBe(false);
    expect(Velvet.ranksLive({ off: true, ranking: [{ type: "LIVE_ACTIVITY" }] })).toBe(false);
  });

  it("passes over a photo wall, song requests and KaraFun with nothing to show, and falls back to the board", () => {
    const record = { ranking: [{ type: "KARAOKE" }, { type: "PHOTO_WALL" }, { type: "SONG_REQUESTS" }, { type: "CHAT" }] };
    expect(Velvet.tvShowing(record, { chatAllowed: true }).show).toBe("CHAT");
    expect(Velvet.tvShowing(record, { chatAllowed: true, hasPhotos: true }).show).toBe("PHOTO_WALL");
    expect(Velvet.tvShowing({ ranking: [{ type: "SONG_REQUESTS" }] }, { chatAllowed: true, requests: true }).show).toBe("SONG_REQUESTS");
    expect(Velvet.tvShowing({ ranking: [{ type: "SONG_REQUESTS" }] }, { chatAllowed: true }).show).toBe("BOARD");
    expect(Velvet.tvShowing({ ranking: [{ type: "PICKUP" }] }, { chatAllowed: true }).show).toBe("PICKUP");
    expect(Velvet.tvShowing({ ranking: [{ type: "MENU" }] }, { chatAllowed: true }).show).toBe("MENU");
    expect(Velvet.tvShowing({ ranking: [{ type: "HOLOGRAM" }] }, { chatAllowed: true }).show).toBe("BOARD");
    expect(Velvet.showsNowPlaying(null)).toBe(true);
    expect(Velvet.showsNowPlaying({ nowPlaying: false })).toBe(false);
    expect(Velvet.chatScale("SMALL")).toBe(0.85);
    expect(Velvet.chatScale("EXTRA_LARGE")).toBe(1.45);
    expect(Velvet.chatScale(null)).toBe(1);
  });

  it("plays a slideshow's slides showing today, a video or the upcoming posters", () => {
    const record: Json = {
      ranking: [{ type: "SLIDESHOW", slideshowId: "s-1", seconds: 8 }, { type: "LINEUP" }],
      slideshows: [
        { id: "s-0", default: true, slides: [{ id: "x", kind: "UPCOMING_POSTERS" }] },
        { id: "s-1", slides: [
          { id: "still", kind: "STILL", imageUrl: "https://img/still.jpg" },
          { id: "old", kind: "STILL", imageUrl: "https://img/old.jpg", current: false },
          { id: "bad", kind: "STILL", imageUrl: "http://img/plain.jpg" },
          { id: "vid", kind: "VIDEO", videoUrl: "https://img/v.mp4", muted: false },
        ] },
      ],
    };
    const entry = Velvet.displayEntries(record)[0]!;
    expect(entry.seconds).toBe(8);
    expect(Velvet.slideshowFrames(Velvet.slideshowFor(record, entry), [])).toEqual([
      { kind: "still", key: "still", url: "https://img/still.jpg" },
      { kind: "video", key: "vid", url: "https://img/v.mp4", muted: false },
    ]);
    expect(Velvet.slideshowFrames(Velvet.slideshowFor(record, entry), [], "vid").map((frame) => frame.key)).toEqual(["vid"]);
    expect(Velvet.tvShowing(record, { chatAllowed: true }).show).toBe("SLIDESHOW");
    // The default poster list has nothing without events, so the lineup shows; with one, its poster.
    const posterShow: Json = { ...record, ranking: [{ type: "SLIDESHOW" }, { type: "LINEUP" }] };
    expect(Velvet.tvShowing(posterShow, { chatAllowed: true }).show).toBe("LINEUP");
    const posters = Velvet.eventPosters(venue(event("one", "2026-11-21T05:00:00Z")), now);
    expect(Velvet.tvShowing(posterShow, { chatAllowed: true, posters }).show).toBe("SLIDESHOW");
    expect(Velvet.slideshowFrames(Velvet.slideshowFor(posterShow, Velvet.displayEntries(posterShow)[0]!), posters).map((frame) => frame.key))
      .toEqual(["poster:one"]);
    expect(Velvet.slideshowFor(null, entry)).toBeNull();
  });
});

describe("the photo wall", () => {
  it("keeps recent visible photos once each", () => {
    const wall = Velvet.photoWall([
      photo("new", { event: { name: "Drag Brunch" } }),
      photo("hidden", { isHidden: true }),
      photo("old", { takenAt: "2026-01-01T00:00:00Z" }),
      photo("undated", { takenAt: null }),
      photo("plain", { url: "http://img/plain.jpg" }),
      photo("bo", { photographer: { name: "Bo" } }),
      photo("again", { url: "https://img/new.jpg" }),
    ], now);
    expect(wall.map((item) => item.id)).toEqual(["new", "bo"]);
    expect(Velvet.photoWords(wall[0]!)).toBe("Drag Brunch");
    expect(Velvet.photoWords({ ...wall[0]!, caption: " Last call " })).toBe("Last call");
    expect(Velvet.photoWords(wall[1]!)).toBeNull();
  });
});

describe("the posters", () => {
  it("lists tonight's and the coming events' posters, soonest first", () => {
    const posters = Velvet.eventPosters(venue(
      event("later", "2026-11-23T05:00:00Z"),
      event("tomorrow", "2026-11-22T05:00:00Z", { tickets: { cover: { cents: 0 } } }),
      event("tonight", "2026-11-21T05:30:00Z", {
        bannerUrl: "https://img/b.jpg",
        tickets: { cover: { cents: 1000 } },
        people: { lineup: { nodes: [{ name: "Anya" }, { name: "Darcy" }] } },
      }),
      event("canceled", "2026-11-21T05:00:00Z", { isCanceled: true }),
      event("over", "2026-11-20T05:00:00Z", { endAt: "2026-11-20T08:00:00Z" }),
      event("far", "2027-01-01T05:00:00Z"),
    ), now);
    expect(posters.map((poster) => poster.id)).toEqual(["tonight", "tomorrow", "later"]);
    expect(posters[0]).toEqual({
      id: "tonight", name: "tonight", when: "Tonight · 9:30 PM", billing: "with Anya · Darcy", cover: "$10 cover",
      image: "https://img/b.jpg", link: "https://hotmess.social/events/tonight",
    });
    expect(posters[1]!.when).toBe("Tomorrow · 9 PM");
    expect(posters[1]!.cover).toBe("Free");
    expect(posters[2]!.when).toBe("Sun, Nov 22 · 9 PM");
    const sliding = Velvet.eventPosters(venue(event("pwyc", "2026-11-21T05:00:00Z", { tickets: { cover: { cents: 1500, minCents: 500, maxCents: 3000 } } })), now);
    expect(sliding[0]!.cover).toBe("$5–$30 cover, pay what you can");
    expect(Velvet.eventPosters(venue(event("odd", "2026-11-21T05:00:00Z", { tickets: { cover: { cents: 750 } } })), now)[0]!.cover).toBe("$7.50 cover");
  });

  it("shows the venue's slogans, less adult and hidden ones", () => {
    const settings = {
      marqueeSlogans: true, adultVenue: false, marqueeHiddenSlogans: ["b"],
      marqueePosters: [{ id: "a", image: "/a.png" }, { id: "b", image: "https://x/b.png" }, { id: "c", image: "https://hotmess.social/c.png" },
        { id: "d", image: "https://x/d.png", adult: true }, { id: "e", image: "" }],
    };
    expect(Velvet.sloganPictures(settings)).toEqual(["https://hotmess.social/a.png", "https://hotmess.social/c.png"]);
    expect(Velvet.sloganPictures({ ...settings, adultVenue: true })).toHaveLength(3);
    expect(Velvet.sloganPictures({ ...settings, marqueeSlogans: false })).toEqual([]);
    expect(Velvet.sloganPictures(null)).toEqual([]);
  });

  it("says when a coming event starts as the boards do", () => {
    // Monday 23 November 2026, 6 PM in Denver.
    const today = new Date("2026-11-24T01:00:00Z");
    const denver = (iso: string) => Velvet.comingUpWhen(new Date(iso), today, "America/Denver");
    expect(denver("2026-11-25T03:00:00Z")).toBe("8pm on Tuesday");
    expect(denver("2026-11-30T04:30:00Z")).toBe("9:30pm on Sunday");
    expect(denver("2026-12-01T03:00:00Z")).toBe("8pm Next Monday");
    expect(denver("2026-12-07T02:00:00Z")).toBe("7pm Next Sunday");
    expect(denver("2026-12-08T03:00:00Z")).toBe("8pm on Monday the 7th");
    expect(denver("2026-12-13T02:00:00Z")).toBe("7pm on Saturday the 12th");
    expect(denver("2027-01-23T05:00:00Z")).toBe("10pm on Friday the 22nd of January");
    expect(Velvet.clockWords(0, 0)).toBe("12am");
    expect(Velvet.clockWords(12, 5)).toBe("12:05pm");
    expect([1, 2, 3, 4, 11, 12, 13, 21, 23, 31].map(Velvet.ordinal)).toEqual(["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "23rd", "31st"]);
    expect(Velvet.clockText(now, zone)).toBe("8:00 PM");
  });

  it("lists each coming series once, after tonight", () => {
    const place = venue(
      event("tonight", "2026-11-21T05:00:00Z"),
      event("bingo-2", "2026-11-29T05:00:00Z", { eventSeries: { id: "bingo" } }),
      event("bingo-1", "2026-11-22T05:00:00Z", { eventSeries: { id: "bingo" } }),
      event("drag", "2026-11-23T05:00:00Z"),
      event("trivia", "2026-11-24T05:00:00Z"),
      event("off", "2026-11-23T05:00:00Z", { isCanceled: true }),
    );
    expect(Velvet.comingUp(place, now, 2).map(({ event: item }) => item.id)).toEqual(["bingo-1", "drag"]);
    expect(Velvet.comingUp(place, now, 4).map(({ event: item }) => item.id)).toEqual(["bingo-1", "drag", "trivia"]);
  });

  it("says how to sign up on a KaraFun night", () => {
    const karaoke = (details: Json, hosts: string[]) => event("k", "2026-11-21T05:00:00Z", {
      karaoke: { providerName: "KaraFun", ...details }, people: { hosts: { nodes: hosts.map((name) => ({ name })) } },
    });
    expect(Velvet.karaokeSignUp(karaoke({}, ["Dalton"]))).toBe("Speak to the host Dalton to sign up");
    expect(Velvet.karaokeSignUp(karaoke({}, []))).toBe("Speak to the host to sign up");
    expect(Velvet.karaokeSignUp(karaoke({}, ["Ana", "Bo", "Cy"]))).toBe("Speak to the hosts Ana, Bo or Cy to sign up");
    expect(Velvet.karaokeSignUp(karaoke({ joinUrl: "https://www.karafun.com/123456/" }, ["Dalton"]))).toBe("Sign up to sing via KaraFun");
    expect(Velvet.karaokeSignUp(karaoke({ sessionCode: "123456" }, []))).toBe("Sign up to sing via KaraFun with code 123456");
    expect(Velvet.karaokeSignUp(event("s", "2026-11-21T05:00:00Z", { karaoke: { providerName: "Sing-along" } }))).toBeNull();
    expect(Velvet.karaokeSignUp(event("n", "2026-11-21T05:00:00Z"))).toBeNull();
    expect(Velvet.tonightsKaraokeSignUp(venue(karaoke({}, ["Dalton"])), now)).toBe("Speak to the host Dalton to sign up");
    expect(Velvet.tonightsKaraokeSignUp(venue(event("n", "2026-11-21T05:00:00Z")), now)).toBeNull();
    const scan = karaoke({ joinUrl: "https://www.karafun.com/1/", scanUrl: "https://hotmess.social/events/k/karaoke" }, []);
    expect(Velvet.tonightsKaraokeScan(venue(scan), now)).toBe("https://hotmess.social/events/k/karaoke");
    expect(Velvet.karaokeScan(karaoke({ scanUrl: "https://hotmess.social/events/k/karaoke" }, []))).toBeNull();
    expect(Velvet.karaokeScan(karaoke({ joinUrl: "https://k", scanUrl: "http://plain" }, []))).toBeNull();
  });

  it("makes tip posters for tonight's hosts and performers with a tip link", () => {
    const tips = (options: Json[]) => ({ tipping: { options } });
    const place = venue(
      event("show", "2026-11-21T05:00:00Z", { people: {
        hosts: { nodes: [{ id: "dalton", name: "Dalton", avatarUrl: "https://x/dalton.jpg", ...tips([
          { name: "Cash App", handle: "daltonkj", url: "https://cash.app/$daltonkj" },
          { name: "Venmo", handle: "@daltonkj", url: "https://venmo.com/daltonkj" },
          { name: "Hot Mess", url: "https://hotmess.social/tip", isInApp: true },
        ]) }] },
        lineup: { nodes: [
          { id: "anya", name: "Anya", avatarUrl: "http://x/plain.jpg", ...tips([{ name: "PayPal", handle: "anya", url: "https://paypal.me/anya" }]) },
          { id: "dalton", name: "Dalton", ...tips([{ name: "Venmo", handle: "d", url: "https://venmo.com/d" }]) },
          { id: "none", name: "No Links", ...tips([]) },
        ] },
      } }),
      event("tomorrow", "2026-11-22T05:00:00Z", { people: { hosts: { nodes: [{ id: "zed", name: "Zed", ...tips([{ name: "Venmo", url: "https://venmo.com/z" }]) }] } } }),
    );
    const posters = Velvet.tipPosters(place, now);
    expect(posters.map((poster) => poster.name)).toEqual(["Dalton", "Anya"]);
    expect(posters[0]!.photo).toBe("https://x/dalton.jpg");
    expect(posters[1]!.photo).toBeNull();
    expect(posters[0]!.links).toEqual([
      { provider: "Cash App", handle: "$daltonkj", url: "https://cash.app/$daltonkj" },
      { provider: "Venmo", handle: "@daltonkj", url: "https://venmo.com/daltonkj" },
    ]);
    expect(Velvet.tipHandle("PayPal", "@kiki")).toBe("kiki");
    expect(Velvet.tipHandle("Venmo", " ")).toBe("");
    // One link: its own code; several: the performer's tip page.
    expect(Velvet.tipLink(posters[1]!)).toBe("https://paypal.me/anya");
    expect(Velvet.tipCaption(posters[1]!)).toBe("PayPal · anya");
    expect(Velvet.tipLink(posters[0]!)).toBe("https://hotmess.social/people/dalton/tip");
    expect(Velvet.tipCaption(posters[0]!)).toBe("Cash App · Venmo");
    expect(Velvet.tipLink({ id: "x", name: "X", photo: null, links: [] })).toBeNull();
  });

  it("lists the venue's follow-us profiles in order", () => {
    const place = { profile: { socialLinks: { nodes: [
      { provider: "linktree", handle: "kremwerk", url: "https://linktr.ee/kremwerk" },
      { provider: "tiktok", handle: "@kremwerk", url: "https://tiktok.com/@kremwerk" },
      { provider: "Instagram", handle: "kremwerk", url: "https://instagram.com/kremwerk" },
      { provider: "instagram", handle: "second", url: "https://instagram.com/second" },
      { provider: "venmo", handle: "kremwerk", url: "https://venmo.com/kremwerk" },
      { provider: "twitter", handle: "kw", url: "http://x.com/kw" },
      { provider: "youtube", handle: "", url: "https://youtube.com/kw" },
    ] } } };
    const profiles = Velvet.socialProfiles(place);
    expect(profiles.map((profile) => profile.network)).toEqual(["Instagram", "TikTok", "Linktree"]);
    expect(profiles.map((profile) => profile.handle)).toEqual(["@kremwerk", "@kremwerk", "linktr.ee/kremwerk"]);
    expect(Velvet.socialHandle("discord", "abc")).toBe("discord.gg/abc");
    expect(Velvet.socialHandle("youtube", "c/kw")).toBe("c/kw");
    expect(Velvet.socialHandle("youtube", "kw")).toBe("@kw");
    expect(Velvet.socialHandle("facebook", "kw")).toBe("kw");
  });

  it("picks the venue's own picture for behind a slide", () => {
    const all = [
      { url: "https://img/flyer.jpg", source: "instagram", hasText: true },
      { url: "https://img/banner.jpg", source: "banner" },
      { url: "https://img/post.jpg", source: "instagram" },
      { url: "http://img/plain.jpg", source: "instagram" },
    ];
    expect(Velvet.slideBackdrop(all)).toBe("https://img/post.jpg");
    expect(Velvet.slideBackdrop(all.slice(0, 2))).toBe("https://img/banner.jpg");
    expect(Velvet.slideBackdrop([])).toBeNull();
  });
});

describe("the slides between looks", () => {
  const safety = "https://hotmess.social/help/abc";

  it("puts up safety every other break and takes turns", () => {
    const rotation = new Velvet.TVRotation((list) => list);
    const posters = Velvet.eventPosters(venue(event("one", "2026-11-21T05:00:00Z"), event("two", "2026-11-22T05:00:00Z")), now);
    const slogans = ["https://s/1.png", "https://s/2.png"];
    const photos = [photo("p1"), photo("p2")];
    const slides = [1, 2, 3, 4, 5, 6].map(() => rotation.next({ safety, posters, slogans, photos }));
    // A photo, then a slogan, then an event's poster, with the safety screen every other break, as Apple TV takes them.
    expect(slides[0]).toMatchObject({ kind: "photo", photo: { id: "p1" } });
    expect(slides[1]).toEqual({ kind: "safety", link: safety });
    expect(slides[2]).toEqual({ kind: "picture", url: "https://s/1.png" });
    expect(slides[3]).toEqual({ kind: "safety", link: safety });
    expect(slides[4]).toMatchObject({ kind: "poster", poster: { id: "one" } });
    expect(slides[5]).toEqual({ kind: "safety", link: safety });
    expect(rotation.next({ safety: null, posters, slogans, photos })).toMatchObject({ kind: "photo", photo: { id: "p2" } });
    // Without photos the next in line stands in.
    expect(rotation.next({ safety: null, posters, slogans })).toEqual({ kind: "picture", url: "https://s/2.png" });
    expect(rotation.next({ safety: null, posters, slogans })).toMatchObject({ kind: "poster", poster: { id: "two" } });
  });

  it("puts up a board's slideshow frames in place of the posters", () => {
    const rotation = new Velvet.TVRotation();
    const posters = Velvet.eventPosters(venue(event("one", "2026-11-21T05:00:00Z")), now);
    const frames: Velvet.TVFrame[] = [{ kind: "still", key: "a", url: "https://x/a.jpg" }, { kind: "video", key: "b", url: "https://x/b.mp4", muted: true }];
    const shown = [1, 2, 3].map(() => {
      const slide = rotation.next({ safety: null, posters, slogans: [], frames });
      return slide && slide.kind === "show" ? slide.frame.key : null;
    });
    expect(shown).toEqual(["a", "b", "a"]);
    expect(rotation.next({ safety: null, posters, slogans: [], frames: [] })).toBeNull();
  });

  it("brings the posters round without safety or slogans", () => {
    const rotation = new Velvet.TVRotation();
    const posters = Velvet.eventPosters(venue(event("one", "2026-11-21T05:00:00Z")), now);
    for (let i = 0; i < 4; i += 1) expect(rotation.next({ safety: null, posters, slogans: [] })).toMatchObject({ kind: "poster", poster: { id: "one" } });
    expect(new Velvet.TVRotation().next({ safety: null, posters: [], slogans: [] })).toBeNull();
    // The default shuffle keeps every slogan.
    const pictures = ["https://s/1.png", "https://s/2.png", "https://s/3.png"];
    const shuffled = new Velvet.TVRotation();
    const seen = [1, 2, 3].map(() => (shuffled.next({ safety: null, posters: [], slogans: pictures }) as { url: string }).url);
    expect(seen.sort()).toEqual(pictures);
  });

  it("cycles tip posters then the follow-us slides on shoutout breaks", () => {
    const rotation = new Velvet.TVRotation((list) => list);
    const tips = [{ id: "a", name: "A", photo: null, links: [] }, { id: "b", name: "B", photo: null, links: [] }];
    const social = [{ provider: "instagram", network: "Instagram", handle: "@k", url: "https://instagram.com/k" }];
    const slides = Array.from({ length: 13 }, () => rotation.next({ safety, posters: [], slogans: ["https://s/1.png"], tips, social }));
    // Breaks 1, 5, 9, 13: A, B, follow us, A; even breaks the safety screen; the rest a slogan.
    expect(slides[0]).toEqual({ kind: "tip", poster: tips[0] });
    expect(slides[4]).toEqual({ kind: "tip", poster: tips[1] });
    expect(slides[8]).toEqual({ kind: "social", profile: social[0] });
    expect(slides[12]).toEqual({ kind: "tip", poster: tips[0] });
    expect(slides.filter((_, index) => index % 2 === 1).every((slide) => slide?.kind === "safety")).toBe(true);
    expect(slides[2]).toEqual({ kind: "picture", url: "https://s/1.png" });
  });

  it("follows the venue's break count when other screens show the board", () => {
    const poster = { id: "e1", name: "Karaoke", when: "Tonight · 9 PM", billing: "", cover: null, image: null, link: "https://x/e1" };
    const input = { posters: [poster], slogans: ["https://s/1.png"], photos: [photo("ph")] };
    // Break 3 (odd, not a shoutout): kind 3 % 3 = 0, the poster; its neighbour on break 4 takes the safety screen.
    expect(new Velvet.TVRotation().next({ ...input, safety: "https://safe", venueBreak: 3 })?.kind).toBe("poster");
    expect(new Velvet.TVRotation().next({ ...input, safety: "https://safe", venueBreak: 4 })?.kind).toBe("safety");
    // Break 7: kind 1, the photo.
    expect(new Velvet.TVRotation().next({ ...input, safety: null, venueBreak: 7 })?.kind).toBe("photo");
  });
});

describe("several screens take their breaks in turn", () => {
  const at = (seconds: number) => new Date(seconds * 1000);

  it("keeps its own time alone", () => {
    expect(Velvet.TVStagger.ALONE.waitSeconds(at(1000))).toBe(45);
    expect(Velvet.TVStagger.ALONE.turn(at(1000))).toBeNull();
  });

  it("breaks two screens half a cycle apart, leaving a turn too close for the next", () => {
    const first = new Velvet.TVStagger(0, 2);
    const second = new Velvet.TVStagger(1, 2);
    expect(first.waitSeconds(at(57_000))).toBeCloseTo(57, 3);
    expect(second.waitSeconds(at(57_000))).toBeCloseTo(28.5, 3);
    expect(first.waitSeconds(at(57_047))).toBeCloseTo(67, 3);
    expect(first.waitSeconds(at(57_013))).toBeCloseTo(44, 3);
  });

  it("counts different breaks for neighbours, each moving on a cycle", () => {
    const first = new Velvet.TVStagger(0, 2);
    const second = new Velvet.TVStagger(1, 2);
    const start = 57_000;
    expect(first.turn(at(start))).toBe(1000);
    expect(second.turn(at(start + 28.5))).toBe(1001);
    expect(first.turn(at(start + 57))).toBe(1001);
    expect(first.turn(at(start + 1.5))).toBe(1000);
    expect(first.turn(at(start - 1.5))).toBe(1000);
  });

  it("places connected board screens in ID order", () => {
    const moment = new Date(1_800_000_000_000);
    const display = (id: string, types: string[] = ["BOARD"], off = false, seen = 30): Json => ({
      id, off, lastSeenAt: new Date(moment.getTime() - seen * 1000).toISOString(), ranking: types.map((type) => ({ type })),
    });
    const displays = [
      display("c"), display("a"),
      display("b", ["BOARD"], false, 3600), // not connected
      display("d", ["CHAT"]), // no board
      display("e", ["BOARD"], true), // off
      display("f", ["LIVE_ACTIVITY", "LINEUP"]),
    ];
    const place = (id: string) => { const stagger = Velvet.TVStagger.of(id, displays, moment); return [stagger.index, stagger.count]; };
    expect(place("a")).toEqual([0, 3]);
    expect(place("c")).toEqual([1, 3]);
    expect(place("f")).toEqual([2, 3]);
    // This screen counts itself even before its own mark is fresh.
    expect(place("b")).toEqual([1, 4]);
    expect(place("d")).toEqual([0, 1]);
    expect(place("zz")).toEqual([0, 1]);
  });
});

describe("who's on stage", () => {
  const act = (id: string, state: string, extra: Json = {}): Json => ({
    id, kind: "ACT", role: "PERFORMER", state, people: { nodes: [{ id: `p-${id}`, name: id, avatarUrl: `https://x/${id}.jpg` }] }, ...extra,
  });
  const tip = (id: string): Velvet.TVTipPoster => ({ id, name: id, photo: null, links: [{ provider: "Venmo", handle: "@v", url: "https://venmo.com/v" }] });

  it("spotlights the act on now with their tip code", () => {
    const stage = Velvet.spotlight([act("anya", "DONE"), act("darcy", "ON"), act("zed", "UPCOMING")], [tip("p-zed"), tip("p-darcy")]);
    expect(stage).toEqual({ kind: "act", name: "darcy", images: ["https://x/darcy.jpg"], tip: tip("p-darcy") });
    const code = Velvet.boardCode(stage, "https://hotmess.social/events/e/karaoke", "https://hotmess.social/events/e/request", "https://hotmess.social/v/abc");
    expect(code).toMatchObject({ kind: "tip", link: "https://venmo.com/v" });
    // A host covering, a segment, or nothing on: no spotlight.
    expect(Velvet.spotlight([act("host", "ON", { role: "HOST" })], [])).toBeNull();
    expect(Velvet.spotlight([act("game", "ON", { kind: "SEGMENT" })], [])).toBeNull();
    expect(Velvet.spotlight([act("anya", "DONE")], [])).toBeNull();
    expect(Velvet.spotlight([{ id: "solo", state: "ON", person: { id: "p", name: "Solo" } }], [])).toMatchObject({ kind: "act", name: "Solo", tip: null });
  });

  it("counts an intermission down to the next act", () => {
    const start = new Date("2026-11-21T04:00:00Z");
    const end = new Date("2026-11-21T04:20:00Z");
    const order = [
      act("anya", "DONE"),
      { id: "break", kind: "INTERMISSION", state: "ON", startsAt: start.toISOString(), endsAt: end.toISOString() },
      { id: "break-2", kind: "INTERMISSION", state: "UPCOMING" },
      act("darcy", "UPCOMING"),
    ];
    const stage = Velvet.spotlight(order, []);
    expect(stage).toEqual({ kind: "intermission", start, end, next: "darcy" });
    if (stage?.kind !== "intermission") throw new Error("not an intermission");
    const during = new Date("2026-11-21T04:05:30Z");
    expect(Velvet.backLine(stage, during, zone)).toBe("Back at 8:20 PM");
    expect(Velvet.countdown(stage, during)).toEqual({ minutes: 15, share: 0.725 });
    expect(Velvet.backLine(stage, new Date("2026-11-21T04:30:00Z"), zone)).toBe("darcy is next");
    expect(Velvet.countdown(stage, new Date("2026-11-21T04:30:00Z"))).toBeNull();
    expect(Velvet.backLine({ end: null, next: null }, during, zone)).toBe("Back soon");
    expect(Velvet.countdown({ start: null, end }, during)).toEqual({ minutes: 15, share: 1 });
  });

  it("picks the board's one code, most specific first", () => {
    const join = "https://hotmess.social/v/abc";
    expect(Velvet.boardCode(null, "https://k", "https://r", join)).toEqual({ kind: "karaoke", link: "https://k" });
    expect(Velvet.boardCode(null, null, "https://r", join)).toEqual({ kind: "requests", link: "https://r" });
    expect(Velvet.boardCode(null, null, null, join)).toEqual({ kind: "join", link: join });
    const place = venue(event("show", "2026-11-21T05:00:00Z"));
    expect(Velvet.requestLink(place, { open: true }, now)).toBe("https://hotmess.social/events/show/request");
    expect(Velvet.requestLink(venue(), { open: true }, now)).toBe("https://hotmess.social/venues/11111111-1111-4111-8111-111111111111/request");
    expect(Velvet.requestLink(place, { open: false }, now)).toBeNull();
    expect(Velvet.requestLink(place, null, now)).toBeNull();
    expect(Velvet.requestedBy({ queue: { nodes: [{ state: "QUEUED", requesterName: "Bo" }, { state: "UP", requesterName: "Ada L." }] } })).toBe("Ada L.");
    expect(Velvet.requestedBy(null)).toBeNull();
    expect(Velvet.tonightsEventId(place, now)).toBe("show");
    expect(Velvet.playAlongLink("show", join)).toBe("https://hotmess.social/events/show/live");
    expect(Velvet.playAlongLink(null, join)).toBe(join);
    expect(Velvet.playAlongTitle({ kind: "bingo", game: { running: true } })).toBe("Play bingo");
    expect(Velvet.playAlongTitle({ kind: "bingo", game: { running: false } })).toBeNull();
    expect(Velvet.playAlongTitle({ kind: "trivia", round: {} })).toBe("Join trivia");
    expect(Velvet.playAlongTitle(Velvet.NOTHING_LIVE)).toBeNull();
  });

  it("tags the venue's, the host's and staff's messages and finds the mixer question", () => {
    expect(Velvet.chatTag({ kind: "ANNOUNCEMENT", postedAsVenue: true, title: "Glam (AI host)" })).toBe("HOST");
    expect(Velvet.chatTag({ postedAsVenue: true })).toBe("VENUE");
    expect(Velvet.chatTag({ postedAsAudience: true, role: "STAFF" })).toBeNull();
    expect(Velvet.chatTag({ role: "STAFF" })).toBe("STAFF");
    expect(Velvet.chatTag({ role: "MEMBER" })).toBeNull();
    const messages = [
      { id: "1", prompt: { kind: "MIXER", text: "First concert?", number: 2, total: 6 } },
      { id: "2", prompt: { kind: "TRIVIA", text: "Who sang it?" } },
      { id: "3", message: "hi" },
    ];
    expect(Velvet.mixer(messages)).toEqual({ text: "First concert?", progress: "2 of 6" });
    expect(Velvet.mixer([{ id: "1", prompt: { kind: "MIXER", text: "Go-to order?", number: 1 } }])).toEqual({ text: "Go-to order?", progress: "1" });
    expect(Velvet.mixer([{ id: "1", prompt: { kind: "MIXER", text: "Hm?" } }])).toEqual({ text: "Hm?", progress: null });
    expect(Velvet.mixer([{ id: "3", message: "hi" }])).toBeNull();
    // The room's mixer questions stay on the wall though they're automatic, with the tags and the card on the board.
    const room = Velvet.applyChatEvent(Velvet.emptyRoom, { __typename: "ChatJoined", history: [
      { message: { id: "m-1", message: "First concert?", automatic: true, sentAt: "2026-11-21T03:00:00Z", prompt: { kind: "MIXER", text: "First concert?", number: 1, total: 3 } } },
      { message: { id: "m-2", message: "Doors are open", automatic: true, sentAt: "2026-11-21T03:01:00Z" } },
      { message: { id: "m-3", message: "Welcome in", postedAsVenue: true, sentAt: "2026-11-21T03:02:00Z" } },
    ] });
    const board = Velvet.tvBoard(venue(), null, room, now);
    const chat = board.chat as Json;
    expect(chat.mixer).toEqual({ text: "First concert?", progress: "1 of 3" });
    expect((chat.messages as Json[]).map((message) => message.tag)).toEqual([undefined, "VENUE"]);
  });

  it("marks a break on the lineup", () => {
    const night = { people: { runningOrder: { nodes: [{ id: "b", kind: "INTERMISSION", state: "ON" }, { id: "a", kind: "ACT", state: "UPCOMING", title: "Anya" }] } } };
    const lineup = Velvet.tvBoard(venue(), night, null, now).lineup as Json[];
    expect(lineup[0]).toMatchObject({ name: "Intermission", state: "on", intermission: true });
    expect(lineup[1]!.intermission).toBeUndefined();
  });
});

describe("team trivia", () => {
  const round: Json = {
    teams: true, answer: "", questionNumber: 5, roundSize: 5,
    lockIns: [{ team: { name: "Quizzly Bears" }, locked: true, correct: true }, { team: { name: "Les Quizerables" }, locked: false }],
  };

  it("counts lock-ins, then who got it", () => {
    const list = Velvet.lockIns(round);
    expect(list).toEqual([{ team: "Quizzly Bears", locked: true, correct: true }, { team: "Les Quizerables", locked: false, correct: null }]);
    expect(Velvet.lockInHeading(list, false)).toBe("1 of 2 locked in");
    expect(Velvet.lockInHeading(list, true)).toBe("1 of 2 got it");
    expect(Velvet.isTeams(round)).toBe(true);
    expect(Velvet.isTeams({ lockIns: [] })).toBe(false);
  });

  it("shows the standings after a team round's last answer", () => {
    const table = { rounds: ["Divas", "Disco"], teams: [
      { team: { name: "Quizzly Bears" }, rank: 1, previousRank: 2, total: 9, roundScores: [4, 5] },
      { team: { name: "Les Quizerables" }, rank: 2, total: 7, roundScores: [4, "3", null] },
    ] };
    expect(Velvet.standings(table)).toEqual({ rounds: ["Divas", "Disco"], rows: [
      { rank: 1, movement: 1, team: "Quizzly Bears", rounds: [4, 5], total: 9 },
      { rank: 2, movement: 0, team: "Les Quizerables", rounds: [4, 3], total: 7 },
    ] });
    expect(Velvet.standings({ teams: [] })).toBeNull();
    expect(Velvet.showsStandings(round, table)).toBe(false);
    expect(Velvet.showsStandings({ ...round, answer: "Cher" }, table)).toBe(true);
    expect(Velvet.showsStandings({ ...round, answer: "Cher", questionNumber: 2 }, table)).toBe(false);
    expect(Velvet.showsStandings({ ...round, answer: "Cher", questionNumber: null }, table)).toBe(true);
    expect(Velvet.showsStandings({ ...round, answer: "Cher" }, null)).toBe(false);
  });

  it("counts the vote down on the server's clock", () => {
    const voting = { voting: true, closesAt: "2026-11-21T04:00:20Z" };
    expect(Velvet.voteCountdown(voting, now)).toEqual({ seconds: 20, share: 20 / 30 });
    expect(Velvet.voteCountdown(voting, new Date("2026-11-21T04:01:00Z"))).toEqual({ seconds: 0, share: 0 });
    expect(Velvet.voteCountdown({ ...voting, voting: false }, now)).toBeNull();
    expect(Velvet.voteCountdown({ voting: true }, now)).toBeNull();
  });
});

describe("the live activity", () => {
  const bingo: Json = { id: "b", running: true, calls: [{ number: 12, letter: "B" }, { number: 33, letter: "N", label: "N 33" }, { number: 70, letter: "O" }] };
  const trivia: Json = { id: "t", statement: "Cher was born in ___.", choices: [], answer: "" };

  it("shows what the lineup on now has set", () => {
    expect(Velvet.liveShowing(bingo, trivia, { kind: "TRIVIA" })).toEqual({ kind: "trivia", round: trivia });
    expect(Velvet.liveShowing(bingo, trivia, { kind: "BINGO" })).toEqual({ kind: "bingo", game: bingo });
    expect(Velvet.liveShowing(null, trivia, { kind: "BINGO" })).toEqual(Velvet.NOTHING_LIVE);
    expect(Velvet.liveShowing(bingo, null, { kind: "TRIVIA" })).toEqual(Velvet.NOTHING_LIVE);
    expect(Velvet.liveShowing(bingo, trivia, { kind: "SING_ALONG", song: { title: "Believe" } })).toEqual({ kind: "singAlong", song: { title: "Believe" } });
    expect(Velvet.liveShowing(bingo, trivia, { kind: "SING_ALONG", song: null })).toEqual(Velvet.NOTHING_LIVE);
    expect(Velvet.liveShowing(bingo, trivia, { kind: "WATCH" })).toEqual(Velvet.NOTHING_LIVE);
    expect(Velvet.liveShowing(bingo, trivia, null)).toEqual(Velvet.NOTHING_LIVE);
    // An API that can't say: a running game, then the round, then the last board.
    expect(Velvet.liveShowing(bingo, trivia, undefined).kind).toBe("bingo");
    expect(Velvet.liveShowing({ ...bingo, running: false }, trivia, undefined).kind).toBe("trivia");
    expect(Velvet.liveShowing({ ...bingo, running: false }, null, undefined).kind).toBe("bingo");
    expect(Velvet.liveShowing(null, null, undefined)).toEqual(Velvet.NOTHING_LIVE);
    // An open drawing goes over everything; a closed one doesn't.
    expect(Velvet.liveShowing(bingo, trivia, { kind: "BINGO" }, { state: "OPEN" }).kind).toBe("drawing");
    expect(Velvet.liveShowing(bingo, trivia, { kind: "BINGO" }, { state: "CLOSED" }).kind).toBe("bingo");
  });

  it("reads bingo's calls and board", () => {
    expect(Velvet.bingoCalls(bingo).map((call) => call.label)).toEqual(["B-12", "N 33", "O-70"]);
    expect(Velvet.bingoPrevious(bingo).map((call) => call.number)).toEqual([33, 12]);
    expect(Velvet.bingoCount(bingo)).toBe("3 called · 72 to go");
    expect(Velvet.bingoCount({ style: "NINETY", calls: [{ number: 5 }], remaining: 80 })).toBe("1 called · 80 to go");
    expect(Velvet.bingoCall({ number: "9" })).toEqual({ number: 9, letter: null, label: "9" });
    expect(Velvet.bingoCall(null)).toBeNull();
    expect(Velvet.bingoCall({ letter: "B" })).toBeNull();
    const rows = Velvet.bingoRows(bingo);
    expect(rows.map((row) => row.label)).toEqual(["B", "I", "N", "G", "O"]);
    expect(rows[4]!.numbers[14]).toBe(75);
    const ninety = Velvet.bingoRows({ style: "NINETY" });
    expect(ninety).toHaveLength(9);
    expect(ninety[8]!.numbers).toEqual([81, 82, 83, 84, 85, 86, 87, 88, 89, 90]);
    expect(ninety[0]!.label).toBeNull();
  });

  it("reads a trivia round", () => {
    expect(Velvet.isFillBlank(trivia)).toBe(true);
    expect(Velvet.triviaStatement(trivia)).toBe("Cher was born in ___.");
    expect(Velvet.triviaStatement({ ...trivia, answer: "1946" })).toBe("Cher was born in 1946.");
    const choice: Json = { statement: "Who sang Believe?", choices: [{ label: "Cher", count: 3 }, { label: "Madonna", count: 1 }, { label: "Kylie" }], questionNumber: 2, roundSize: 5 };
    expect(Velvet.isFillBlank(choice)).toBe(false);
    expect(Velvet.triviaShares(choice)).toEqual([75, 25, 0]);
    expect(Velvet.triviaShares({ choices: [{ label: "a" }] })).toBeNull();
    expect(Velvet.triviaProgress(choice)).toBe("Question 2 of 5");
    expect(Velvet.triviaProgress({ questionNumber: 2 })).toBe("Question 2");
    expect(Velvet.triviaProgress({})).toBeNull();
    expect([0, 1, 2].map(Velvet.choiceLetter)).toEqual(["A", "B", "C"]);
    expect(Velvet.triviaFooter({ ...choice, answer: "Cher", reveal: "It topped 23 charts." }, now)).toBe("It topped 23 charts.");
    expect(Velvet.triviaFooter({ ...choice, answer: "Cher" }, now)).toBeNull();
    expect(Velvet.triviaFooter({ ...choice, voting: true, closesAt: "2026-11-21T04:00:12Z" }, now)).toBe("Vote in the venue chat · 12s");
    expect(Velvet.triviaFooter({ ...choice, voting: true }, now)).toBe("Vote in the venue chat");
    expect(Velvet.triviaFooter({ ...choice, revealsAtEnd: true }, now)).toBe("Answers at the end of the round");
    expect(Velvet.triviaFooter(choice, now)).toBeNull();
  });

  it("runs a sing-along's lyrics on the server's clock", () => {
    const song: Json = { title: "Believe", timing: { syncedLines: [{ time: 12, text: "Do you believe" }, { time: "4.5", text: "No matter how hard I try" }, { text: "untimed" }] } };
    const lines = Velvet.songLines(song);
    expect(lines).toEqual([{ t: 4.5, text: "No matter how hard I try" }, { t: 12, text: "Do you believe" }]);
    // Held on a line: partway into it, still.
    const held = Velvet.songClock({ ...song, line: 0 }, now)!;
    expect(held).toEqual({ position: 4.5 + 7.5 * 0.55, readAt: now, playing: false });
    expect(Velvet.songPosition(held, new Date(now.getTime() + 60_000))).toBe(held.position);
    expect(Velvet.songClock({ ...song, line: 1 }, now)!.position).toBeCloseTo(12 + 4 * 0.55);
    // The venue's player says where it is.
    const reported = Velvet.songClock({ ...song, position: 30, positionAt: "2026-11-21T03:59:50Z", playing: true }, now)!;
    expect(Velvet.songPosition(reported, now)).toBe(40);
    expect(Velvet.songClock({ ...song, position: 30, positionAt: "2026-11-21T03:59:50Z", playing: false }, now)!.playing).toBe(false);
    // Else it runs on from when it started.
    expect(Velvet.songClock({ ...song, startedAt: "2026-11-21T03:59:00Z" }, now)).toEqual({ position: 60, readAt: now, playing: true });
    expect(Velvet.songClock(song, now)).toBeNull();
    expect(Velvet.serverOffset(new Date(10_500), 9_000, 10_000)).toBe(1_000);
  });
});
