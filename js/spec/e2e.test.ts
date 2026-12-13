// The end-to-end encryption routes (`client.e2e`) against a fake API: their
// bodies as they go, their answers as they read, and the signed downloads,
// which go with none of the app's headers.
import { afterAll, beforeEach, expect, test } from "bun:test";
import { DuvetClient, DuvetError } from "../ts/index";

type Seen = { method: string; path: string; search: string; headers: Headers; body: Uint8Array };
const seen: Seen[] = [];
let answer: (seen: Seen) => Response | Promise<Response> = () => Response.json({});

const server = Bun.serve({
  port: 0,
  async fetch(request) {
    const url = new URL(request.url);
    const entry = {
      method: request.method,
      path: url.pathname,
      search: url.search,
      headers: request.headers,
      body: new Uint8Array(await request.arrayBuffer()),
    };
    seen.push(entry);
    return answer(entry);
  },
});
afterAll(() => server.stop(true));
beforeEach(() => {
  seen.length = 0;
  answer = () => Response.json({});
});

const options = { api: `localhost:${server.port}`, secure: false, timeoutMs: 2000, duvetClient: "web/1.2.0" };
const client = () => new DuvetClient({ ...options, token: "tok", sessionToken: "ses" });
const textOf = (entry: Seen) => new TextDecoder().decode(entry.body);
const time = "2026-10-22T10:00:00.123456Z";

test("the configuration, asked for as the app that has encryption", async () => {
  answer = () =>
    Response.json({
      external_sender: null,
      cutover_at: "2026-12-01T00:00:00Z",
      paused: false,
      min_clients: { web: "1.2.0" },
      limits: Object.fromEntries(
        [
          "ciphertext_bytes",
          "key_packages",
          "last_resort_key_packages",
          "key_package_bytes",
          "inbox_message_bytes",
          "history_share_parts",
          "history_share_part_bytes",
          "group_members",
          "listed_devices",
          "commit_bytes",
          "welcome_bytes",
          "group_info_bytes",
          "encrypted_identity_bytes",
          "wrapped_backup_key_bytes",
          "wrapped_previous_backup_keys_bytes",
          "certificate_bytes",
          "device_list_bytes",
          "epochs_behind",
        ].map((key) => [key, 5]),
      ),
    });

  const config = await client().e2e.config();

  expect(seen[0]!.path).toBe("/api/e2e");
  expect(seen[0]!.headers.get("x-duvet-client")).toBe("web/1.2.0");
  expect(config.externalSender).toBeNull();
  expect(config.cutoverAt).toEqual(new Date("2026-12-01T00:00:00Z"));
  expect(config.minClients).toEqual({ web: "1.2.0" });
  expect(config.limits.epochsBehind).toBe(5);
});

test("a queue's page, its query with a limit left out and given", async () => {
  answer = () =>
    Response.json({
      entries: [{ seq: 5, kind: "edit", data: "AQID", sent_at: 1764000000000, generation: 0, epoch: 2 }],
      last_seq: 5,
      floor_seq: 1,
      generation: 0,
      epoch: 2,
    });
  const e2e = client().e2e;

  const page = await e2e.queue("c1", 4, 50);
  await e2e.queue("c1", 0);

  expect(seen[0]!.path).toBe("/api/users/@me/conversations/c1/mls/queue");
  expect(seen[0]!.search).toBe("?after=4&limit=50");
  expect(seen[1]!.search).toBe("?after=0");
  expect(page.entries[0]!.data).toBe("AQID");
  expect(page.entries[0]!.mentions).toEqual([]);
});

test("an encrypted message with files goes as a form, its lists repeated", async () => {
  answer = () =>
    Response.json({
      id: "m1",
      conversation_id: "c1",
      author_id: "u1",
      content: null,
      type: 0,
      created_at: time,
      updated_at: time,
      ciphertext: "Y2lwaGVy",
      seq: 12,
      mentions: ["u2"],
    });

  const sent = await client().e2e.sendMessage(
    "c1",
    {
      ciphertext: "Y2lwaGVy",
      nonce: "n1",
      mentions: ["u2", "u3"],
      messageReference: { type: null, messageId: "m0", roomId: null, spaceId: null, failIfNotExists: null },
      attachmentIds: ["a1"],
    },
    [Uint8Array.of(1, 2, 3)],
  );

  const body = textOf(seen[0]!);
  const order = ['name="ciphertext"', 'name="nonce"', 'name="message_reference"', 'name="mentions"', 'name="attachment_ids"', 'name="files"; filename="file"'];
  const at = order.map((part) => body.indexOf(part));
  expect(at.every((index) => index >= 0)).toBe(true);
  expect([...at].sort((a, b) => a - b)).toEqual(at);
  expect(body.split('name="mentions"')).toHaveLength(3);
  expect(sent.ciphertext).toBe("Y2lwaGVy");
  expect(sent.seq).toBe(12);
  expect(sent.mentions).toEqual(["u2"]);
});

test("a part goes up as its bytes, and comes down from its signed URL with none of the app's headers", async () => {
  const bytes = Uint8Array.from({ length: 1000 }, (_, i) => i % 251);
  answer = (entry) => {
    if (entry.path.startsWith("/attachments/")) return new Response(bytes);
    if (entry.method === "GET") return Response.json({ url: "/attachments/a1?sig=ab%2Bc/d&exp=9" });
    return new Response(null, { status: 204 });
  };
  const e2e = client().e2e;

  await e2e.putSharePart("c1", "s1", 0, bytes);
  const progress: Array<[number, number]> = [];
  const part = await e2e.sharePart("s1", 0, (received, total) => progress.push([received, total]));

  expect(seen.map((entry) => `${entry.method} ${entry.path}`)).toEqual([
    "PUT /api/users/@me/conversations/c1/history-shares/s1/parts/0",
    "GET /api/history-shares/s1/parts/0",
    "GET /attachments/a1",
  ]);
  expect(seen[0]!.headers.get("content-type")).toBe("application/octet-stream");
  expect(seen[0]!.body).toEqual(bytes);
  // The query as the API signed it, untouched.
  expect(seen[2]!.search).toBe("?sig=ab%2Bc/d&exp=9");
  for (const name of ["authorization", "x-session-token", "x-duvet-client", "cookie"]) {
    expect(seen[2]!.headers.get(name)).toBeNull();
  }
  expect(part).toEqual(bytes);
  expect(progress.at(-1)).toEqual([1000, 1000]);
});

test("a refused download is the storage's, not the session's", async () => {
  answer = () => new Response("expired", { status: 403, headers: { "retry-after": "12" } });
  const failure: any = await client()
    .e2e.signedFile("/attachments/a1?sig=x&exp=1")
    .catch((e) => e);
  expect(failure.detail.tag).toBe("ApiError");
  expect(failure.status).toBe(403);
  expect(failure.detail.failure.retryAfter).toBe(12);
  expect(seen).toHaveLength(1);
});

test("a 2xx answer that doesn't read is a malformed answer: the API took the request", async () => {
  for (const body of ["<html>", '"taken"', '{"seq": "eight"}']) {
    answer = () => new Response(body, { status: 200 });
    const failure: any = await client()
      .e2e.commit("c1", { generation: 0, epoch: 3, commit: "Y29tbWl0", groupInfo: "aW5mbw==" })
      .catch((e) => e);
    expect(failure).toBeInstanceOf(DuvetError);
    expect(failure.detail.tag).toBe("MalformedAnswer");
    expect(failure.detail.statusCode).toBe(200);
    expect(failure.detail.body).toBe(body);
  }
});
