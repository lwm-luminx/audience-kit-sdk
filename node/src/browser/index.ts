// The audience browser (api doc/AUDIENCE_BROWSER.md): a ready-made catalog of an audience's venues, upcoming events
// and people, for an audience that has no app of its own yet. `import { Browser } from "audience-kit"`, then
// `new Browser.AudienceBrowserClient(client, "fabricwonk")`. It trades the subdomain for the audience's own public:read
// session (no sign-in, no secret on the page) and reads only what the audience's public website would show.

import type { AudienceKitClient } from "../client.js";
import { AudienceKitError } from "../errors.js";

/** What the browser lists. */
export type CatalogKind = "venues" | "events" | "people";

/** The audience whose browser is open, for the page's heading. */
export interface BrowserAudience {
  name: string;
  subdomain: string;
  /** The page's own address, audiencekit.com/browse/?a=<subdomain>. */
  url: string;
}

/** The session the page reads with: the audience's own public:read key's JWT. */
export interface BrowserSession {
  token: string;
  audienceId: string;
  /** ISO 8601: when to ask again. */
  expiresAt: string | null;
  browser: BrowserAudience;
}

/**
 * One venue, event or person as the browser shows it: the anonymous projection (PublicContent). A Community listing
 * has only its name (and, for a venue, its address, phone and website); a Public one has its details too.
 */
export interface CatalogItem {
  kind: "venue" | "event" | "person";
  id: string;
  /** Its path on an audience website, e.g. `/venues/<id>`. */
  path: string;
  visibility: "public" | "community";
  title: string;
  description?: string;
  image?: string | null;
  /** Venues: where it is. */
  address?: string | null;
  phone?: string | null;
  website?: string | null;
  /** Venues: its locale's name. */
  locale?: string | null;
  /** Venues: false for a community space that hosts events rather than a venue to go out to. */
  listed?: boolean;
  /** Public events. */
  start_at?: string | null;
  end_at?: string | null;
  venue_name?: string | null;
  ticket_url?: string | null;
  is_canceled?: boolean;
  cover_cents?: number | null;
}

export interface CatalogPage {
  items: CatalogItem[];
  page: number;
  /** The next page's number, or null on the last. */
  nextPage: number | null;
}

/** Renew the session this long before it runs out. */
const RENEW_BEFORE_MS = 60_000;

/** Reads one audience's catalog for its browser page. */
export class AudienceBrowserClient {
  private session: BrowserSession | null = null;
  private opening: Promise<BrowserSession> | null = null;

  constructor(
    readonly client: AudienceKitClient,
    readonly subdomain: string,
  ) {}

  /**
   * Opens the browser: the audience's name and its session. Throws `NOT_FOUND` when the audience has no browser (it's
   * off, or there's no such audience).
   */
  async open(): Promise<BrowserSession> {
    this.opening ??= this.trade().finally(() => {
      this.opening = null;
    });
    return this.opening;
  }

  /** One page (from 1) of venues, upcoming events or people, optionally those whose name contains `search`. */
  async catalog(kind: CatalogKind, options: { search?: string | null; page?: number } = {}): Promise<CatalogPage> {
    const query: Record<string, string> = { kind, page: String(Math.max(1, Math.floor(options.page ?? 1))) };
    const search = options.search?.trim();
    if (search) query.q = search;
    const json = (await this.read("/v1/public/browser/catalog", query)) as {
      items?: CatalogItem[] | null;
      page?: number | null;
      next_page?: number | null;
    } | null;
    return {
      items: Array.isArray(json?.items) ? json.items : [],
      page: typeof json?.page === "number" ? json.page : 1,
      nextPage: typeof json?.next_page === "number" ? json.next_page : null,
    };
  }

  /** One venue, event or person, or null when the browser doesn't show it. */
  async item(kind: CatalogKind, id: string): Promise<CatalogItem | null> {
    try {
      return (await this.read(`/v1/public/browser/${kind}/${encodeURIComponent(id)}`)) as CatalogItem;
    } catch (error) {
      if (error instanceof AudienceKitError && error.code === "NOT_FOUND") return null;
      throw error;
    }
  }

  private async trade(): Promise<BrowserSession> {
    const text = await this.client.data({
      method: "POST",
      path: `/v1/public/browser/${encodeURIComponent(this.subdomain.trim().toLowerCase())}/token`,
      authenticated: false,
    });
    const session = parse(text) as BrowserSession;
    if (!session?.token || !session.browser) throw AudienceKitError.decoding("The browser session had no token.");
    await this.client.useBearerToken(session.token);
    this.session = session;
    return session;
  }

  private stale(): boolean {
    if (this.session === null) return true;
    const expires = this.session.expiresAt ? Date.parse(this.session.expiresAt) : NaN;
    return Number.isFinite(expires) && Date.now() >= expires - RENEW_BEFORE_MS;
  }

  /** Reads with the session, opening it first, and once more when the API refused it (the key was rotated). */
  private async read(path: string, query?: Record<string, string>): Promise<unknown> {
    if (this.stale()) await this.open();
    try {
      return parse(await this.client.data({ path, query }));
    } catch (error) {
      if (!(error instanceof AudienceKitError) || (error.code !== "UNAUTHORIZED" && error.code !== "NOT_SIGNED_IN")) throw error;
      this.session = null;
      await this.open();
      return parse(await this.client.data({ path, query }));
    }
  }
}

function parse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch (error) {
    throw AudienceKitError.decoding(error instanceof Error ? error.message : "The body wasn't JSON.");
  }
}
