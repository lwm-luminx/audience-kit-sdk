import { describe, expect, it } from "vitest";
import { AudienceKitClient, AudienceKitError, Browser, InMemoryTokenStore } from "../src/index.js";
import { BASE_URL, StubTransport, json, type RecordedRequest, type Reply } from "./stubTransport.js";

const AUDIENCE = { name: "Fabric Wonk", subdomain: "fabricwonk", url: "https://audiencekit.com/browse/?a=fabricwonk" };

function session(token: string, expiresAt = new Date(Date.now() + 3_600_000).toISOString()) {
  return { token, userId: null, audienceId: "a1", role: "service", expiresAt, scopes: ["public:read"], browser: AUDIENCE };
}

function browser(respond: (request: RecordedRequest) => Reply) {
  const stub = new StubTransport(respond);
  const client = new AudienceKitClient({ configuration: { baseUrl: BASE_URL }, tokenStore: new InMemoryTokenStore(), transport: stub });
  return { browse: new Browser.AudienceBrowserClient(client, " FabricWonk "), stub };
}

const shop = { kind: "venue", id: "v1", path: "/venues/v1", visibility: "public", title: "Quilt Shop", locale: "Salt Lake City" };

describe("AudienceBrowserClient", () => {
  it("opens with the audience's own session, without signing in", async () => {
    const { browse, stub } = browser(() => json(200, session("jwt-1")));
    const opened = await browse.open();
    expect(opened.browser).toEqual(AUDIENCE);
    expect(stub.last.method).toBe("POST");
    expect(stub.last.path).toBe("/v1/public/browser/fabricwonk/token");
    expect(stub.last.header("Authorization")).toBeUndefined();
  });

  it("is NOT_FOUND when the audience's browser is off", async () => {
    const { browse } = browser(() => json(404, { errors: [{ message: "This audience has no browser", extensions: { code: "NOT_FOUND" } }] }));
    await expect(browse.open()).rejects.toMatchObject({ code: "NOT_FOUND" });
  });

  it("reads catalog pages with the session, searching by name", async () => {
    const { browse, stub } = browser((request) =>
      request.path.endsWith("/token") ? json(200, session("jwt-1")) : json(200, { items: [shop], page: 2, next_page: 3 }),
    );
    expect(await browse.catalog("venues", { search: "  quilt ", page: 2 })).toEqual({ items: [shop], page: 2, nextPage: 3 });
    expect(stub.last.path).toBe("/v1/public/browser/catalog");
    expect(Object.fromEntries(stub.last.url.searchParams)).toEqual({ kind: "venues", page: "2", q: "quilt" });
    expect(stub.last.header("Authorization")).toBe("Bearer jwt-1");
    expect(stub.requests.filter((r) => r.path.endsWith("/token"))).toHaveLength(1);

    await browse.catalog("events");
    expect(Object.fromEntries(stub.last.url.searchParams)).toEqual({ kind: "events", page: "1" });
    expect(stub.requests.filter((r) => r.path.endsWith("/token"))).toHaveLength(1);
  });

  it("reads one item, and null for one it doesn't show", async () => {
    const { browse, stub } = browser((request) => {
      if (request.path.endsWith("/token")) return json(200, session("jwt-1"));
      if (request.path.endsWith("/v1")) return json(200, shop);
      return json(404, { errors: [{ message: "Not found", extensions: { code: "NOT_FOUND" } }] });
    });
    expect(await browse.item("venues", "v1")).toEqual(shop);
    expect(stub.last.path).toBe("/v1/public/browser/venues/v1");
    expect(await browse.item("people", "nobody")).toBeNull();
  });

  it("opens a new session when the old one runs out or is refused", async () => {
    let tokens = 0;
    let refused = false;
    const { browse, stub } = browser((request) => {
      if (request.path.endsWith("/token")) {
        tokens += 1;
        return json(200, session(`jwt-${tokens}`, tokens === 1 ? new Date(Date.now() + 1_000).toISOString() : undefined));
      }
      if (request.header("Authorization") === "Bearer jwt-2" && !refused) {
        refused = true;
        return json(401, { errors: [{ message: "Unauthenticated", extensions: { code: "UNAUTHENTICATED" } }] });
      }
      return json(200, { items: [], page: 1, next_page: null });
    });
    await browse.open();
    expect((await browse.catalog("people")).nextPage).toBeNull();
    expect(tokens).toBe(3);
    expect(stub.last.header("Authorization")).toBe("Bearer jwt-3");
  });

  it("passes other errors through", async () => {
    const { browse } = browser((request) =>
      request.path.endsWith("/token") ? json(200, session("jwt-1")) : json(500, "boom"),
    );
    const error = await browse.catalog("venues").catch((e: unknown) => e);
    expect(error).toBeInstanceOf(AudienceKitError);
    expect((error as AudienceKitError).code).not.toBe("UNAUTHORIZED");
  });

  it("refuses a session answer without a token", async () => {
    const { browse } = browser(() => json(200, { browser: AUDIENCE }));
    await expect(browse.open()).rejects.toMatchObject({ code: "DECODING" });
  });
});
