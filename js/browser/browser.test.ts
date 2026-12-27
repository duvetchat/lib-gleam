// The package in real browsers, bundled by Vite as an app bundles it: Chromium's engine, which
// CEF embeds, and WebKit, as macOS's WKWebView. The rules themselves are the specs'. Here is
// what only a browser has: another origin's CORS, its own fetch, WebSocket, Blob and timers,
// and no Node or Bun to lean on.
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, test } from "bun:test";
import { cp, mkdtemp, rm } from "node:fs/promises";
import { isBuiltin } from "node:module";
import { createConnection, createServer, type AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { $ } from "bun";
import { type Browser, type BrowserContext, type Page, chromium, webkit } from "playwright";
import { build } from "vite";
import type {} from "./page";

const here = import.meta.dir;
const fixture = (name: string) => Bun.file(join(here, "../../test/fixtures", `${name}.json`)).json();

// ---------------------------------------------------------------------------
// The API and the gateway, on an origin that isn't the page's
// ---------------------------------------------------------------------------

type Seen = { method: string; path: string; headers: Headers; body: Uint8Array };
let seen: Seen[] = [];
let answer: (request: Seen) => Response | Promise<Response>;

type Socket = import("bun").ServerWebSocket<undefined>;
let sockets: Socket[] = [];
let received: any[][] = [];
let acks = true;

/** The API's own rules (cmd/duvet-api/main.go): a header it doesn't list fails the request here too. */
const cors = (origin: string) => ({
  "access-control-allow-origin": origin,
  "access-control-allow-credentials": "true",
  "access-control-allow-headers": "Content-Type, Content-Length, Authorization, X-Session-Token, X-Duvet-Client",
  "access-control-allow-methods": "POST, OPTIONS, GET, PUT, PATCH, DELETE, HEAD",
  "access-control-expose-headers": "X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Reset, X-RateLimit-Reset-After, Retry-After",
});

const api = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  async fetch(request, server) {
    const url = new URL(request.url);
    if (url.pathname === "/gateway") {
      return server.upgrade(request) ? undefined : new Response("no", { status: 400 });
    }
    const headers = cors(request.headers.get("origin") ?? "");
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
    const body = new Uint8Array(await request.arrayBuffer());
    const one = { method: request.method, path: url.pathname, headers: request.headers, body };
    seen.push(one);
    if (url.pathname.endsWith("/hangs")) return new Promise<Response>(() => {});
    const response = await answer(one);
    for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
    return response;
  },
  websocket: {
    open(ws: Socket) {
      sockets.push(ws);
      received.push([]);
    },
    message(ws: Socket, text) {
      const message = JSON.parse(String(text));
      received[sockets.indexOf(ws)]!.push(message);
      if (message.type === "heartbeat" && acks) ws.send(JSON.stringify({ event: "HEARTBEAT_ACK" }));
    },
  },
});

/** The same API over a line that takes 4 MB a second. */
const slowLine = createServer((client) => {
  const line = createConnection({ host: "127.0.0.1", port: api.port! });
  line.pipe(client);
  client.on("data", (chunk) => {
    line.write(chunk);
    client.pause();
    setTimeout(() => client.resume(), chunk.length / 4000);
  });
  client.on("end", () => line.end());
  client.on("error", () => line.destroy());
  line.on("error", () => client.destroy());
});

const host = `127.0.0.1:${api.port}`;

const readyEvent = () => fixture("ready_event.full");
const ready = async (nth: number) =>
  sockets[nth]!.send(JSON.stringify({ event: "READY", s: 1, d: { type: "READY", data: await readyEvent() } }));

const until = async (holds: () => boolean, what: string) => {
  for (let tries = 0; !holds(); tries++) {
    if (tries === 1000) throw new Error(`never: ${what}`);
    await Bun.sleep(10);
  }
};

// ---------------------------------------------------------------------------
// The page, built once
// ---------------------------------------------------------------------------

/** Vite swaps a Node module for an empty one with a warning, and the page breaks once it's used: here it ends the build. */
const noServerImports = {
  name: "no-server-imports",
  enforce: "pre" as const,
  resolveId(source: string, importer?: string) {
    if (isBuiltin(source) || /^(node|bun)(:|$)/.test(source)) {
      throw new Error(`${importer} imports ${source}, which no browser has`);
    }
  },
};

let work: string;
let site: ReturnType<typeof Bun.serve>;

beforeAll(async () => {
  await new Promise<void>((resolve) => slowLine.listen(0, "127.0.0.1", resolve));
  // From the package as it's published, so its exports and its files are the ones bundled.
  work = await mkdtemp(join(tmpdir(), "libduvet-browser-"));
  await $`bun pm pack --destination ${work}`.cwd(join(here, "..")).quiet();
  const [tarball] = [...new Bun.Glob("*.tgz").scanSync(work)];
  await $`mkdir -p node_modules/libduvet && tar -xzf ${tarball} -C node_modules/libduvet --strip-components 1`.cwd(work);
  for (const file of ["index.html", "page.ts"]) await cp(join(here, file), join(work, file));
  // Vite makes an empty object of process.env, which would hide one from the check below.
  const define = { "process.env": "process.env" };
  await build({ root: work, configFile: false, logLevel: "warn", define, plugins: [noServerImports] });
  site = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    fetch(request) {
      const { pathname } = new URL(request.url);
      return new Response(Bun.file(join(work, "dist", pathname === "/" ? "index.html" : pathname)));
    },
  });
}, 60_000);

afterAll(async () => {
  site?.stop(true);
  api.stop(true);
  slowLine.close();
  await rm(work, { recursive: true, force: true });
});

test("nothing in the bundle asks for a server's globals", async () => {
  const [script] = [...new Bun.Glob("dist/assets/*.js").scanSync(work)];
  const text = await Bun.file(join(work, script!)).text();
  expect(text.match(/\b(process|Bun|Deno|Buffer|require|__dirname)\s*[.(\[]/g)).toBeNull();
});

for (const [name, engine] of [["chromium", chromium], ["webkit", webkit]] as const) {
  describe(name, () => {
    let browser: Browser;
    let context: BrowserContext;
    let failures: string[] = [];

    const open = async (): Promise<Page> => {
      const page = await context.newPage();
      page.on("pageerror", (error) => failures.push(String(error)));
      page.on("console", (message) => {
        // But a failed request's or a lost socket's own line, which the browser writes whatever the page does with it.
        const text = message.text();
        if (message.type() === "error" && !/^Failed to load resource|^WebSocket connection/.test(text)) failures.push(text);
      });
      await page.goto(`http://127.0.0.1:${site.port}/`);
      await page.waitForFunction(() => "libduvet" in window);
      return page;
    };

    beforeAll(async () => {
      browser = await engine.launch();
      // A browser's first page can take WebKit seconds on a busy machine, more than a test has.
      const page = await browser.newPage();
      await page.goto(`http://127.0.0.1:${site.port}/`);
      await page.close();
    }, 60_000);
    afterAll(() => browser?.close());

    beforeEach(async () => {
      [seen, sockets, received, acks, failures] = [[], [], [], true, []];
      answer = () => Response.json({});
      context = await browser.newContext();
      // An app on an older macOS has the system's WebKit, whose streams can't be iterated.
      await context.addInitScript(() => delete (ReadableStream.prototype as any)[Symbol.asyncIterator]);
    });
    afterEach(async () => {
      await context.close();
      expect(failures).toEqual([]);
    });

    test("calls the API from another origin, and reads what it refuses", async () => {
      const message = await fixture("message_response.full");
      answer = ({ path }) => {
        if (path === "/api/auth/login") return Response.json({ token: "tok", session_token: "ses" });
        if (path.endsWith("/messages")) return Response.json(message);
        return Response.json({ error: "slow down" }, { status: 429, headers: { "retry-after": "7" } });
      };
      const page = await open();
      const got = await page.evaluate(async (host) => {
        const { DuvetClient, DuvetError } = window.libduvet;
        const client = new DuvetClient({ api: host, secure: false, duvetClient: "web/1.2.0" });
        await client.logIn("me@example.com", "password");
        const sent = await client.sendMessage("room-1", "hello");
        const refused = await client.getFriends().catch((cause) => cause);
        return {
          id: sent.id,
          dated: sent.createdAt instanceof Date,
          status: refused instanceof DuvetError && refused.status,
          detail: refused instanceof DuvetError && JSON.stringify(refused.detail),
        };
      }, host);
      expect(got).toMatchObject({ id: message.id, dated: true, status: 429 });
      expect(got.detail).toContain('"retryAfter":7');
      const sent = seen.find((one) => one.path.endsWith("/messages"))!;
      expect(sent.headers.get("authorization")).toBe("Bearer tok");
      expect(sent.headers.get("x-session-token")).toBe("ses");
      expect(sent.headers.get("x-duvet-client")).toBe("web/1.2.0");
      expect(JSON.parse(new TextDecoder().decode(sent.body))).toEqual({ content: "hello" });
    });

    test("a File and a recording's Blob go up whole, with how much went", async () => {
      const message = await fixture("message_response.full");
      answer = () => Response.json(message);
      const page = await open();
      const progress = await page.evaluate(async (host) => {
        const { DuvetClient, filePart } = window.libduvet;
        const client = new DuvetClient({ api: host, secure: false, token: "tok" });
        const bytes = Uint8Array.from({ length: 300_000 }, (_, i) => i % 251);
        const went: Array<[number, number]> = [];
        await client.sendMessage("room-1", "a file", {
          files: [await filePart(new File([bytes], "cat.png", { type: "image/png" }))],
          onProgress: (sent, total) => went.push([sent, total]),
        });
        const recording = new Blob([bytes], { type: "audio/webm;codecs=opus" });
        await client.sendVoiceNote("room-1", new Uint8Array(await recording.arrayBuffer()), null, "webm");
        const unnamed = await filePart(recording).catch((cause) => cause instanceof TypeError);
        return { went, unnamed };
      }, host);
      expect(progress.unnamed).toBe(true);
      const total = seen[0]!.body.length;
      expect(progress.went.at(-1)).toEqual([total, total]);
      const bytes = Uint8Array.from({ length: 300_000 }, (_, i) => i % 251);
      for (const [n, filename] of [[0, "cat.png"], [1, "voice-note.webm"]] as const) {
        const { headers, body } = seen[n]!;
        const type = { "content-type": headers.get("content-type")! };
        const form = await new Response(body as BodyInit, { headers: type }).formData();
        const file = form.get("files") as unknown as File;
        expect(file.name).toBe(filename);
        expect(Buffer.from(await file.arrayBuffer()).equals(bytes)).toBe(true);
      }
    });

    test("an upload still going up isn't taken for one that hangs, and one that hangs is", async () => {
      const message = await fixture("message_response.full");
      answer = async ({ path }) => {
        if (path.includes("/late/")) await Bun.sleep(1500);
        return Response.json(message);
      };
      const page = await open();
      const { port } = slowLine.address() as AddressInfo;
      const got = await page.evaluate(async ([slow, host]) => {
        const { DuvetClient, DuvetError } = window.libduvet;
        const options = { secure: false, token: "tok", timeoutMs: 4000 };
        // More than the connection's buffers hold, which take what they can at once.
        const bytes = new Uint8Array(24_000_000);
        const began = performance.now();
        const sent = await new DuvetClient({ ...options, api: slow }).sendMessage("room-1", "a big one", {
          files: [{ field: "files", bytes, filename: "big.bin" }],
        });
        const took = performance.now() - began;
        const hasty = new DuvetClient({ ...options, timeoutMs: 500, api: host });
        // The API stores a file before it answers.
        const stored = await hasty.sendMessage("late", "a small one", {
          files: [{ field: "files", bytes: new Uint8Array(3), filename: "small.bin" }],
        });
        const hung = await hasty.updateMessage("hangs", "text", "room-1").catch((cause) => cause);
        return { sent: sent.id, took, stored: stored.id, hung: hung instanceof DuvetError && hung.detail.tag };
      }, [`127.0.0.1:${port}`, host] as const);
      expect(got.sent).toBe(message.id);
      expect(got.took).toBeGreaterThan(4000);
      expect(got.stored).toBe(message.id);
      expect(got.hung).toBe("RequestTimeout");
    }, 40_000);

    test("a file comes down whole, with how much came", async () => {
      const bytes = crypto.getRandomValues(new Uint8Array(65_536));
      const parts = Array.from({ length: 8 }, () => bytes);
      answer = () => new Response(new Blob(parts), { headers: { "content-type": "application/octet-stream" } });
      const page = await open();
      const got = await page.evaluate(async (host) => {
        const client = new window.libduvet.DuvetClient({ api: host, secure: false, token: "tok" });
        const came: Array<[number, number]> = [];
        const file = await client.e2e.signedFile(`http://${host}/media/signed`, (got, total) => came.push([got, total]));
        const hash = await crypto.subtle.digest("SHA-256", file as Uint8Array<ArrayBuffer>);
        return { last: came.at(-1), hash: [...new Uint8Array(hash)] };
      }, host);
      expect(got.last).toEqual([524_288, 524_288]);
      const hash = new Bun.CryptoHasher("sha256");
      for (const part of parts) hash.update(part);
      expect(got.hash).toEqual([...hash.digest()]);
      // None of the app's headers go with it.
      expect(seen[0]!.headers.get("authorization")).toBeNull();
    });

    test("connects to the gateway, whose events and signalling go through", async () => {
      const page = await open();
      const connected = page.evaluate(async (host) => {
        const { DuvetClient, WebRTCController } = window.libduvet;
        const gateway = new DuvetClient({ ws: host, secure: false, token: "tok" }).gateway({ platform: "web" });
        const voice = new WebRTCController(gateway);
        const event = new Promise<string>((resolve) => gateway.on("event", (event) => resolve(event.tag)));
        // One the page opened before the package loaded.
        await gateway.connect({ socket: new WebSocket(`ws://${host}/gateway?token=tok`) });
        const heard = await event;
        // Playwright's WebKit has no WebRTC: its place is taken by what a peer connection gives.
        let offer: { type: string; sdp?: string } = { type: "offer", sdp: "v=0" };
        if (typeof RTCPeerConnection === "function") {
          const peer = new RTCPeerConnection();
          peer.addTransceiver("audio");
          offer = await peer.createOffer();
        }
        voice.joinVoice("room-1", offer);
        return { state: gateway.state, heard, offer: { type: offer.type, sdp: offer.sdp } };
      }, host);
      await until(() => received[0]?.length === 1, "an identify");
      expect(received[0]![0]).toEqual({ type: "identify", data: { token: "tok", platform: "web" } });
      await ready(0);
      const { state, heard, offer } = await connected;
      expect([state, heard]).toEqual(["connected", "ReadyEvent"]);
      await until(() => received[0]!.length === 2, "a VOICE_JOIN");
      expect(received[0]![1]).toEqual({ type: "VOICE_JOIN", data: { room_id: "room-1", offer, video_off: false } });
      expect(sockets).toHaveLength(1);
    });

    // A hidden window's timers wait for the next whole second, in every engine.
    for (const [window_, hidden] of [["a window on screen", false], ["a hidden window", true]] as const) {
      test(`${window_}: heartbeats keep the socket, and an unanswered one brings the next, which resumes`, async () => {
        if (hidden) {
          await context.addInitScript(() => {
            const late = (ms = 0) => Math.ceil((Date.now() + ms) / 1000) * 1000 - Date.now();
            const { setTimeout: timeout, setInterval: interval } = window;
            window.setTimeout = ((run: () => void, ms?: number) => timeout(run, late(ms))) as typeof setTimeout;
            window.setInterval = ((run: () => void, ms = 0) => interval(run, Math.max(ms, 1000))) as typeof setInterval;
          });
        }
        const page = await open();
        await page.evaluate(async (host) => {
          const client = new window.libduvet.DuvetClient({ ws: host, secure: false, token: "tok" });
          const options = { resume: true, heartbeatIntervalMs: 200, heartbeatAckTimeoutMs: 300 };
          const gateway = client.gateway(options);
          Object.assign(window, { resumed: new Promise((resolve) => gateway.on("resumed", resolve)) });
          await gateway.connect();
        }, host);
        await until(() => received[0]?.length === 1, "an identify");
        await ready(0);
        await until(() => received[0]!.length >= 4, "three heartbeats");
        expect(sockets).toHaveLength(1);

        acks = false;
        await until(() => received[1]?.length === 2, "a second socket's identify and heartbeat");
        acks = true;
        expect(received[1]![0].data).toMatchObject({ session_token: (await readyEvent()).sessionToken, last_seq: 1 });
        sockets[1]!.send(JSON.stringify({ event: "HEARTBEAT_ACK" }));
        expect(await page.evaluate(() => (window as any).resumed)).toBe(0);
        expect(sockets[0]!.readyState).toBe(WebSocket.CLOSED);
      }, 30_000);
    }
  });
}
