// The gateway client against a fake gateway on loopback, with the rules the
// BEAM's gateway and resume suites check.
import { afterAll, afterEach, expect, test } from "bun:test";
import { join } from "node:path";
import {
  type ClientOptions,
  type GatewayClient,
  DuvetClient,
  GatewayConnectError,
  type GatewayEvents,
  VoiceStates,
  WebRTCController,
  reconnectDelay,
} from "../ts/index";

const fixtures = join(import.meta.dir, "../../test/fixtures");

type Data = { url: URL };
type Socket = Bun.ServerWebSocket<Data>;
const sockets: Socket[] = [];
const received: any[][] = [];
let onFrame: (socket: Socket, frame: any, index: number) => void = () => {};
let refuse = false;

const server = Bun.serve<Data>({
  port: 0,
  fetch(request, srv) {
    if (refuse) return new Response("no", { status: 401 });
    const url = new URL(request.url);
    if (url.pathname === "/api/auth/refresh") return Response.json({ token: "new", session_token: "ses2" });
    if (srv.upgrade(request, { data: { url } })) return undefined;
    return new Response("not a socket", { status: 400 });
  },
  websocket: {
    open(socket: Socket) {
      sockets.push(socket);
      received.push([]);
    },
    message(socket: Socket, text) {
      const index = sockets.indexOf(socket);
      const frame = JSON.parse(String(text));
      // A socket from an earlier test may still be talking.
      if (index < 0) return;
      received[index]!.push(frame);
      onFrame(socket, frame, index);
    },
  },
});
afterAll(() => server.stop(true));

const clients: GatewayClient[] = [];
afterEach(() => {
  for (const client of clients.splice(0)) client.destroy();
  sockets.length = 0;
  received.length = 0;
  onFrame = () => {};
  refuse = false;
});

const rest = (token = "tok", options: ClientOptions = {}) =>
  new DuvetClient({
    ws: `localhost:${server.port}`,
    api: `localhost:${server.port}`,
    secure: false,
    token,
    sessionToken: "ses",
    ...options,
  });

function gateway(options: Parameters<DuvetClient["gateway"]>[0] = {}, client = rest()) {
  const made = client.gateway({ heartbeatIntervalMs: 60_000, ...options });
  clients.push(made);
  return made;
}

function next<K extends keyof GatewayEvents>(
  source: { on: GatewayClient["on"] },
  kind: K,
  matches: (value: GatewayEvents[K]) => boolean = () => true,
): Promise<GatewayEvents[K]> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`no ${kind} in time`)), 4000);
    const stop = source.on(kind, (value) => {
      if (!matches(value)) return;
      clearTimeout(timer);
      stop();
      resolve(value);
    });
  });
}

const until = async (condition: () => boolean, ms = 4000) => {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error("the condition never held");
    await Bun.sleep(5);
  }
};

const readyFrame = async (s = 1) =>
  JSON.stringify({
    event: "READY",
    s,
    d: { type: "READY", data: await Bun.file(join(fixtures, "ready_event.full.json")).json() },
  });

test("connecting authenticates and identifies", async () => {
  const client = gateway({ platform: "desktop" });
  const states: string[] = [];
  client.on("state", (state) => states.push(state));

  await client.connect();
  await until(() => received[0]?.length === 1);

  expect(states).toEqual(["connecting", "connected"]);
  expect(client.connection).toBe(1);
  expect(sockets[0]!.data.url.searchParams.get("token")).toBe("tok");
  expect(received[0]![0]).toEqual({ type: "identify", data: { token: "tok", platform: "desktop" } });
});

test("a bot's upgrade carries its token", async () => {
  const bot = DuvetClient.bot("bot-token", { ws: `localhost:${server.port}`, secure: false });
  const client = bot.gateway();
  clients.push(client);
  await client.connect();
  expect(sockets[0]!.data.url.searchParams.get("token")).toBe("bot-token");
});

test("READY arrives decoded, with the raw frame beside it", async () => {
  const client = gateway();
  const raw = next(client, "raw");
  const event = next(client, "event");
  await client.connect();
  const frame = await readyFrame();
  sockets[0]!.send(frame);

  expect(await raw).toBe(frame);
  const payload = await event;
  expect(payload.tag).toBe("ReadyEvent");
  if (payload.tag === "ReadyEvent") {
    expect(typeof payload.data.sessionToken).toBe("string");
    expect(typeof payload.data.user.username).toBe("string");
    expect(Array.isArray(payload.data.iceServers)).toBe(true);
  }
});

test("a favourite added and one removed are events of their own", async () => {
  const client = gateway();
  const favourite = await Bun.file(join(fixtures, "favourite.full.json")).json();
  const send = (s: number, type: string, data: unknown) =>
    sockets[0]!.send(JSON.stringify({ event: "payload", op: 1, s, d: { type, data } }));
  await client.connect();

  const added = next(client, "event", (event) => event.tag === "FavouriteAddedEvent");
  send(1, "FAVOURITE_ADD", favourite);
  expect(await added).toMatchObject({
    data: { kind: 2, target: "s-string", sticker: { attachmentId: favourite.sticker.attachment_id } },
  });
  const removed = next(client, "event", (event) => event.tag === "FavouriteRemovedEvent");
  send(2, "FAVOURITE_REMOVE", { kind: 3, target: "ghost/wave" });
  expect((await removed) as unknown).toEqual({ tag: "FavouriteRemovedEvent", data: { kind: 3, target: "ghost/wave" } });
});

test("an event the models can't read is reported, and the socket goes on", async () => {
  const client = gateway();
  await client.connect();
  const malformed = next(client, "malformed");
  sockets[0]!.send("not json");
  expect(await malformed).toContain("isn't JSON");
  const bad = next(client, "malformed");
  sockets[0]!.send(JSON.stringify({ event: "READY", s: 1, d: { type: "READY", data: { user: 3 } } }));
  expect(await bad).toBe("a READY event couldn't be read: a model field has the wrong type");
  const unnamed = next(client, "malformed");
  sockets[0]!.send(JSON.stringify({ event: 3, s: "two" }));
  expect(await unnamed).toContain("couldn't be read");
  const close = next(client, "malformed");
  sockets[0]!.send(JSON.stringify({ event: "close-with-reason", code: "x" }));
  expect(await close).toContain("a close reason couldn't be read");
  expect(client.state).toBe("connected");
});

test("heartbeats go out and an ack keeps the socket", async () => {
  onFrame = (socket, frame) => {
    if (frame.type === "heartbeat") socket.send(JSON.stringify({ event: "HEARTBEAT_ACK" }));
  };
  const client = gateway({ heartbeatIntervalMs: 20 });
  await client.connect();
  await until(() => (received[0] ?? []).filter((f) => f.type === "heartbeat").length >= 3);
  expect(client.connection).toBe(1);
});

test("a missed ack drops the socket and another opens", async () => {
  const client = gateway({ heartbeatIntervalMs: 20, heartbeatAckTimeoutMs: 1000 });
  await client.connect();
  await next(client, "state", (state) => state === "reconnecting");
  await next(client, "state", (state) => state === "connected");
  expect(client.connection).toBe(2);
});

test("after a drop it resumes with its session and sequence", async () => {
  const client = gateway({ resume: true });
  const ready = next(client, "event");
  await client.connect();
  sockets[0]!.send(await readyFrame(7));
  await ready;

  onFrame = (socket, f) => {
    if (f.type === "heartbeat") socket.send(JSON.stringify({ event: "HEARTBEAT_ACK" }));
  };
  const resumed = next(client, "resumed");
  sockets[0]!.close();

  expect(await resumed).toBe(0);
  const identify = received[1]![0];
  expect(identify.data.last_seq).toBe(7);
  expect(typeof identify.data.session_token).toBe("string");
  // The heartbeat that probes the resume doesn't count as one awaiting its ack.
  expect(received[1]![1].type).toBe("heartbeat");
});

test("without resume it still tells the sequence, but no session", async () => {
  const client = gateway();
  const ready = next(client, "event");
  await client.connect();
  sockets[0]!.send(await readyFrame(3));
  await ready;
  const connected = next(client, "state", (state) => state === "connected");
  sockets[0]!.close();
  await connected;
  await until(() => received[1]?.length === 1);
  expect(received[1]![0].data.last_seq).toBe(3);
  expect(received[1]![0].data.session_token).toBeUndefined();
});

test("a fresh session is asked for when wanted", async () => {
  const client = gateway({ resume: true });
  const ready = next(client, "event");
  await client.connect();
  sockets[0]!.send(await readyFrame(3));
  await ready;
  client.wantFreshSession();
  const connected = next(client, "state", (state) => state === "connected");
  sockets[0]!.close();
  await connected;
  await until(() => received[1]?.length === 1);
  expect(received[1]![0].data.session_token).toBeUndefined();
});

test("the app goes in each identify, and its device once it has one", async () => {
  let device: string | null = null;
  const client = gateway({ identifyDevice: () => device }, rest("tok", { duvetClient: "web/1.2.0" }));
  await client.connect();
  await until(() => received[0]?.length === 1);
  expect(received[0]![0].data).toEqual({ token: "tok", client: "web/1.2.0" });

  // The app registers the device, and connects again to name it at once.
  device = "device-1";
  client.wantFreshSession();
  await client.connect();
  await until(() => received[1]?.length === 1);
  expect(received[1]![0].data).toEqual({ token: "tok", client: "web/1.2.0", device_id: "device-1" });
  expect(client.connection).toBe(2);
  await until(() => sockets[0]!.readyState === WebSocket.CLOSED);
});

test("a fresh session wanted while READY is on its way waits for the next one", async () => {
  const client = gateway({ resume: true });
  await client.connect();
  client.wantFreshSession();
  // The READY of the identify that went out before the wish.
  const ready = next(client, "event");
  sockets[0]!.send(await readyFrame(3));
  await ready;
  const connected = next(client, "state", (state) => state === "connected");
  sockets[0]!.close();
  await connected;
  await until(() => received[1]?.length === 1);
  expect(received[1]![0].data.session_token).toBeUndefined();

  // The new session's own READY ends the wish: it's the one resumed from then on.
  const again = next(client, "event");
  sockets[1]!.send(await readyFrame(4));
  await again;
  const back = next(client, "state", (state) => state === "connected");
  sockets[1]!.close();
  await back;
  await until(() => (received[2]?.length ?? 0) > 0);
  expect(typeof received[2]![0].data.session_token).toBe("string");
});

test("a session renewed after a refusal identifies with its new token", async () => {
  const api = rest();
  const client = gateway({}, api);
  await client.connect();
  const close = next(client, "close");
  sockets[0]!.send(JSON.stringify({ event: "close-with-reason", code: 4004, reason: "session ended" }));
  sockets[0]!.close();
  expect((await close).code).toBe(4004);
  await api.refreshSession();
  await until(() => received[1]?.length === 1);
  expect(sockets[1]!.data.url.searchParams.get("token")).toBe("new");
  expect(received[1]![0].data.token).toBe("new");
});

test("silence before READY is how long the gateway had said nothing", async () => {
  const client = gateway();
  const first = next(client, "event");
  await client.connect();
  sockets[0]!.send(await readyFrame());
  await first;
  expect(client.silenceBeforeReady).toBe(0);
  await Bun.sleep(60);
  // Why it closes the socket isn't hearing from it.
  sockets[0]!.send(JSON.stringify({ event: "close-with-reason", code: 4006, reason: "superseded" }));
  const second = next(client, "event");
  await client.connect();
  sockets[1]!.send(await readyFrame());
  await second;
  expect(client.silenceBeforeReady).toBeGreaterThanOrEqual(55);
  expect(client.silenceBeforeReady).toBeLessThan(5000);
});

test("a socket the app opened already is taken on, opening or open", async () => {
  const url = `ws://localhost:${server.port}/gateway?token=tok`;
  const opening = new WebSocket(url);
  const first = gateway();
  await first.connect({ socket: opening });
  await until(() => received[0]?.length === 1);
  expect(received[0]![0].type).toBe("identify");
  expect(sockets).toHaveLength(1);
  const ready = next(first, "event");
  sockets[0]!.send(await readyFrame());
  await ready;

  const open = new WebSocket(url);
  await new Promise((resolve) => (open.onopen = resolve));
  const second = gateway();
  await second.connect({ socket: open });
  await until(() => received[1]?.length === 1);
  expect(received[1]![0].type).toBe("identify");
  expect(sockets).toHaveLength(2);
  expect(second.connection).toBe(1);
});

test("one opened for another address, or closed, gives way to the client's own", async () => {
  const other = new WebSocket(`ws://localhost:${server.port}/gateway?token=older`);
  await new Promise((resolve) => (other.onopen = resolve));
  const client = gateway();
  await client.connect({ socket: other });
  await until(() => received[1]?.length === 1);
  expect(received[0]).toEqual([]);
  expect(sockets[1]!.data.url.searchParams.get("token")).toBe("tok");
  await until(() => other.readyState === WebSocket.CLOSED);

  await client.connect({ socket: other });
  await until(() => received[2]?.length === 1);
  expect(client.connection).toBe(2);
});

test("close code 4000 stops it reconnecting", async () => {
  const client = gateway();
  await client.connect();
  const close = next(client, "close");
  sockets[0]!.send(JSON.stringify({ event: "close-with-reason", code: 4000, reason: "refused" }));
  expect(await close).toEqual({ code: 4000, reason: "refused", shardId: 0 });
  const down = next(client, "state", (state) => state === "disconnected");
  sockets[0]!.close();
  await down;
  await Bun.sleep(1100);
  expect(sockets).toHaveLength(1);
});

test("another close code does not", async () => {
  const client = gateway();
  await client.connect();
  const close = next(client, "close");
  sockets[0]!.send(JSON.stringify({ event: "close-with-reason", code: 4004, reason: "session ended" }));
  await close;
  const back = next(client, "state", (state) => state === "connected");
  sockets[0]!.close();
  await back;
  expect(sockets).toHaveLength(2);
});

test("a refused upgrade fails connect with the failure", async () => {
  refuse = true;
  const client = gateway();
  const announced = next(client, "connectFailed");
  const failure = await client.connect().catch((e) => e);
  expect(failure).toBeInstanceOf(GatewayConnectError);
  expect((await announced).failures).toBe(1);
  expect(failure.failure.shardId).toBe(0);
  expect(client.state).toBe("disconnected");
});

test("reconnect keeps trying until a socket opens, and retryNow skips the wait", async () => {
  refuse = true;
  const client = gateway();
  await client.connect().catch(() => {});
  const opened = client.reconnect();
  await until(() => client.state === "reconnecting");
  refuse = false;
  expect(client.retryNow()).toBe(true);
  expect(await opened).toBe(true);
  expect(client.connection).toBe(1);
});

test("the token never reaches the log", async () => {
  const lines: string[] = [];
  refuse = true;
  const client = gateway({ log: (line) => lines.push(line) }, rest("sec ret/token"));
  await client.connect().catch(() => {});
  expect(lines.length).toBeGreaterThan(0);
  expect(lines.join("\n")).not.toContain("sec ret");
  expect(lines.join("\n")).not.toContain("sec%20ret");
});

test("destroying ends everything and is final", async () => {
  const client = gateway();
  const waiting = client.waitForConnection();
  await client.connect();
  expect(await waiting).toBe(true);
  const destroyed = next(client, "destroyed");
  client.destroy();
  await destroyed;
  expect(client.state).toBe("disconnected");
  expect(client.send("x", {})).toBe(false);
  await expect(client.connect()).rejects.toBeInstanceOf(GatewayConnectError);
  await Bun.sleep(1100);
  expect(sockets).toHaveLength(1);
});

test("destroying during a retry answers those waiting", async () => {
  refuse = true;
  const client = gateway();
  await client.connect().catch(() => {});
  const opened = client.reconnect();
  client.destroy();
  expect(await opened).toBe(false);
});

test("sending goes on the socket", async () => {
  const client = gateway();
  await client.connect();
  expect(client.send("typing", { room_id: "r" })).toBe(true);
  await until(() => received[0]?.length === 2);
  expect(received[0]![1]).toEqual({ type: "typing", data: { room_id: "r" } });
});

test("a manager runs its shards with one feed", async () => {
  const manager = rest().gatewayManager({ heartbeatIntervalMs: 60_000 });
  const events: string[] = [];
  manager.on("state", (state) => events.push(state));

  await manager.connectAll(2);
  await until(() => received[1]?.length === 1);

  expect(received[0]![0].data).toMatchObject({ shard_id: 0, num_shards: 2 });
  expect(received[1]![0].data).toMatchObject({ shard_id: 1, num_shards: 2 });
  expect(events.filter((state) => state === "connected")).toHaveLength(2);
  expect(manager.connection).toBe(1);
  expect(manager.send("x", {})).toBe(true);

  manager.destroy();
  await expect(manager.connectAll(1)).rejects.toBeInstanceOf(GatewayConnectError);
});

test("the wait grows, up to a limit, as on the BEAM", () => {
  expect(reconnectDelay(0, 0)).toBe(1000);
  expect(reconnectDelay(1, 0)).toBe(2000);
  expect(reconnectDelay(4, 0)).toBe(16_000);
  expect(reconnectDelay(5, 0)).toBe(30_000);
  expect(reconnectDelay(99, 5000)).toBe(30_999);
});

// ---------------------------------------------------------------------------
// Voice and calls: `voice_test.gleam`'s, in JavaScript
// ---------------------------------------------------------------------------

const voiceState = (roomId: string, userId: string, version: number, joined = true, muted = false) => ({
  roomId,
  userId,
  joined,
  muted,
  deafened: false,
  screenSharing: false,
  camera: false,
  version,
  watching: [] as string[],
  serverMuted: false,
  serverDeafened: false,
});

const callOf = (conversationId: string, ...users: Array<[string, number]>) => ({
  conversationId,
  initiatorId: "leo",
  voiceStates: users.map(([userId, version]) => {
    const { roomId: _, joined: __, serverMuted: ___, serverDeafened: ____, ...state } = voiceState("", userId, version);
    return state;
  }),
});

test("an older voice state than one applied is dropped, a leave's included", () => {
  const states = new VoiceStates();
  expect(states.apply(voiceState("r1", "maya", 5))).toBe(true);
  expect(states.apply(voiceState("r1", "maya", 7, true, true))).toBe(true);
  // A late one, from before the mute.
  expect(states.apply(voiceState("r1", "maya", 6))).toBe(false);
  expect(states.participantsIn("r1").map((p) => p.muted)).toEqual([true]);
  expect(states.apply(voiceState("r1", "maya", 7, true, true))).toBe(true);
  expect(states.apply(voiceState("r1", "maya", 9, false))).toBe(true);
  expect(states.rooms.size).toBe(0);
  // A "joined" that came after the leave doesn't bring her back.
  expect(states.apply(voiceState("r1", "maya", 8))).toBe(false);
  expect(states.participantsIn("r1")).toEqual([]);
});

test("a call going on replaces what was known of it, but not with older states", () => {
  const states = new VoiceStates();
  states.apply(voiceState("c1", "gone", 1));
  states.apply(voiceState("c1", "maya", 20, false));
  states.apply(voiceState("other", "leo", 1));
  states.ongoing(callOf("c1", ["ana", 4], ["maya", 10]));
  expect(states.participantsIn("c1").map((p) => p.userId)).toEqual(["ana"]);
  expect(states.participantsIn("c1")[0]).toMatchObject({ roomId: "c1", serverMuted: false, serverDeafened: false });
  expect(states.participantsIn("other").map((p) => p.userId)).toEqual(["leo"]);
  states.forget("c1");
  expect(states.participantsIn("c1")).toEqual([]);
});

/** A manager on the fake gateway with its voice, connected, and how to push it an event. */
async function voice() {
  const manager = rest().gatewayManager({ heartbeatIntervalMs: 60_000 });
  const controller = new WebRTCController(manager);
  let s = 0;
  const push = (type: string, data: unknown) => sockets[0]!.send(JSON.stringify({ event: type, s: ++s, d: { type, data } }));
  await manager.connectAll();
  await until(() => received[0]?.length === 1);
  return { manager, controller, push };
}

test("the controller keeps who's in voice, and passes on only fresh updates", async () => {
  const { manager, controller, push } = await voice();
  const updates: number[] = [];
  controller.onVoiceStateUpdate((update) => {
    // It's in the states by then.
    expect(controller.voiceStates.participantsIn("r1").map((p) => p.userId)).toEqual(["maya"]);
    updates.push(update.version);
  });
  const seen = next(manager, "event", (event) => event.tag === "CallEndedPayloadEvent");
  push("VOICE_STATE_UPDATE", { room_id: "r1", user_id: "maya", joined: true, version: 5, watching: ["leo"] });
  push("VOICE_STATE_UPDATE", { room_id: "r1", user_id: "maya", joined: false, version: 4 });
  push("CALL_ONGOING", { conversation_id: "c1", initiator_id: "leo", voice_states: [{ user_id: "leo", version: 1 }] });
  push("CALL_ENDED", { conversation_id: "c1" });
  await seen;
  expect(updates).toEqual([5]);
  expect(controller.voiceStates.participantsIn("r1")[0]!.watching).toEqual(["leo"]);
  // The gateway sends no leave for a call that ended.
  expect([...controller.voiceStates.rooms.keys()]).toEqual(["r1"]);
  expect(controller.connection).toBe(1);

  controller.dispose();
  const last = next(manager, "event");
  push("VOICE_STATE_UPDATE", { room_id: "r1", user_id: "maya", joined: false, version: 6 });
  await last;
  expect(updates).toEqual([5]);
  manager.destroy();
});

test("a Space deleted or left takes its voice, and no other's", async () => {
  const { manager, controller, push } = await voice();
  const room = (id: string, space: string) => ({
    id,
    space_id: space,
    name: id,
    type: 2,
    position: 0,
    created_at: "2026-10-23T09:00:00Z",
    updated_at: "2026-10-23T09:00:00Z",
  });
  for (const [space, id] of [["s1", "r1"], ["s2", "r2"]] as const) {
    push("SPACE_CREATE", {
      space: { id: space, name: space, owner_id: "u1", created_at: "2026-10-23T09:00:00Z", updated_at: "2026-10-23T09:00:00Z" },
      rooms: { [id]: room(id, space) },
      roles_permissions: {},
      owner_id: "u1",
      voice_states: [{ room_id: id, user_id: "maya", version: 1 }],
    });
  }
  // A room made since.
  push("ROOM_CREATE", room("r3", "s1"));
  const joined = next(manager, "event", (event) => event.tag === "VoiceStateUpdatedEvent");
  push("VOICE_STATE_UPDATE", { room_id: "r3", user_id: "leo", joined: true, version: 2 });
  await joined;
  expect([...controller.voiceStates.rooms.keys()].sort()).toEqual(["r1", "r2", "r3"]);

  const deleted = next(manager, "event", (event) => event.tag === "SpaceDeletedEvent");
  push("SPACE_DELETE", { id: "s1" });
  await deleted;
  expect([...controller.voiceStates.rooms.keys()]).toEqual(["r2"]);
  manager.destroy();
});

test("each voice and call message goes as the gateway reads it", async () => {
  const { manager, controller } = await voice();
  const offer = { type: "offer", sdp: "v=0" };
  const sent = [
    controller.joinVoice("r1", offer, { tracks: { "2": "camera" } }),
    controller.joinVoice("r1", offer, { videoOff: true }),
    controller.syncVoice("r1", {
      muted: true,
      deafened: false,
      screenSharing: true,
      camera: false,
      videoOff: false,
      watching: ["leo"],
    }),
    controller.sendIceCandidate("r1", { candidate: "candidate:1", sdpMid: "0", sdpMLineIndex: 0, usernameFragment: null }),
    controller.sendAnswer("r1", { type: "answer", sdp: "v=0" }),
    controller.sendRenegotiateOffer("r1", offer),
    controller.sendRenegotiateOffer("r1", offer, { "3": "camera" }),
    controller.leaveVoice("r1"),
    controller.initiateCall("c1", ["maya"]),
    controller.acceptCall("c1"),
    controller.declineCall("c1"),
    controller.cancelCall("c1"),
    controller.leaveCall("c1"),
  ];
  expect(sent).toEqual(sent.map(() => true));
  await until(() => received[0]?.length === 14);
  expect(received[0]!.slice(1)).toEqual([
    { type: "VOICE_JOIN", data: { room_id: "r1", offer, tracks: { "2": "camera" }, video_off: false } },
    { type: "VOICE_JOIN", data: { room_id: "r1", offer, video_off: true } },
    {
      type: "VOICE_SYNC",
      data: {
        room_id: "r1",
        muted: true,
        deafened: false,
        screen_sharing: true,
        camera: false,
        video_off: false,
        watching: ["leo"],
      },
    },
    {
      type: "WEBRTC_ICE_CANDIDATE",
      data: { room_id: "r1", candidate: { candidate: "candidate:1", sdpMid: "0", sdpMLineIndex: 0 } },
    },
    { type: "WEBRTC_ANSWER", data: { room_id: "r1", answer: { type: "answer", sdp: "v=0" } } },
    { type: "WEBRTC_RENEGOTIATE_OFFER", data: { room_id: "r1", offer } },
    { type: "WEBRTC_RENEGOTIATE_OFFER", data: { room_id: "r1", offer, tracks: { "3": "camera" } } },
    { type: "VOICE_LEAVE", data: { room_id: "r1" } },
    { type: "CALL_INITIATE", data: { conversation_id: "c1", member_ids: ["maya"] } },
    { type: "CALL_ACCEPT", data: { conversation_id: "c1" } },
    { type: "CALL_DECLINE", data: { conversation_id: "c1" } },
    { type: "CALL_CANCEL", data: { conversation_id: "c1" } },
    { type: "CALL_LEAVE", data: { conversation_id: "c1" } },
  ]);
  manager.destroy();
  expect(controller.leaveCall("c1")).toBe(false);
});
