# libduvet for JavaScript

A client for the [Duvet](https://duvet.chat) chat platform, for Bun, Node 24 and browsers
(a desktop app's webview too): the REST API and the WebSocket gateway, with TypeScript
types. It needs no Erlang.
The models and requests are `libduvet`'s Gleam, compiled to JavaScript; the types
are generated from the same source.

## Install

From a GitHub release, not npm:

```sh
bun add https://github.com/duvetchat/lib-gleam/releases/download/v4.1.0/libduvet-4.1.0.tgz
```

## Call the API

Everything takes and returns plain values: `string | null`, arrays, `Date`,
`Uint8Array`. A failed call throws a `DuvetError`.

```ts
import { DuvetClient, DuvetError } from "libduvet";

const client = new DuvetClient();
await client.logIn("me@example.com", "password");

const page = await client.getMessages("some-room-id", null, 50);
console.log(page[0]?.content);

try {
  await client.sendMessage("some-room-id", "hello", {
    files: [{ field: "files", bytes: await Bun.file("cat.png").bytes(), filename: "cat.png" }],
  });
} catch (failure) {
  if (failure instanceof DuvetError) console.error(failure.status, failure.detail);
  else throw failure;
}
```

A session's tokens are `client.token` and `client.sessionToken`; pass them to
`new DuvetClient({ token, sessionToken })` to resume it. A 401 renews the session and
resends the request once. For a local server, say
`new DuvetClient({ api: "localhost:8080", ws: "localhost:8081", secure: false })`.

The methods are the Gleam package's in camelCase, 175 of them, documented in the types.

## In a browser

Bundle it as any package (Vite needs no settings for it). The API answers only the pages
whose origin it knows, its `CORS_ORIGINS`. `filePart` takes a `File` the user picked, or any
`Blob` with a `filename`, and `onProgress` follows the upload:

```ts
import { filePart } from "libduvet";

await client.sendMessage(roomId, "", {
  files: await Promise.all([...input.files!].map((file) => filePart(file))),
  onProgress: (sent, total) => (bar.value = sent / total),
});
```

A window that's hidden, or a laptop back from sleep, may run its timers late. The gateway
client goes on through that, and `gateway.retryNow()` ends its wait before the next attempt
when the page shows again.

## End-to-end encryption

The API's encryption routes are on `.e2e`, as `http/e2e` has them: devices, identities,
key packages, a conversation's group and queue, encrypted messages, the inbox between
devices, shared history, the backup, and `signedFile` for a signed URL's bytes, fetched
with none of the app's headers. The API takes them only from an app whose version has
encryption, which `duvetClient` names:

```ts
const client = new DuvetClient({ token, sessionToken, duvetClient: "web/1.2.0" });
const config = await client.e2e.config();
const page = await client.e2e.queue("some-conversation-id", 0);
```

A 2xx answer that doesn't read throws a `DuvetError` whose `detail.tag` is
`MalformedAnswer`: the API took the request, and only its answer is lost.

## The gateway

```ts
const gateway = client.gateway({ resume: true });

gateway.on("event", (event) => {
  // A union on `tag`: `event.data` narrows with it.
  if (event.tag === "MessageCreateEvent") console.log(event.data.content);
});
gateway.on("state", (state) => console.log(state));

await gateway.connect();
```

It keeps one socket, heartbeats it and reconnects by itself. Besides `event` it
reports `raw` (a frame as it came), `malformed`, `state`, `resumed`, `close`,
`connectFailed` and `destroyed`. `client.gatewayManager().connectAll(shards)` runs one
socket per shard with one set of listeners.

An app with end-to-end encryption names itself with `duvetClient` and the user's device with
`identifyDevice`, read at each identify; the gateway hands it encryption's events then. One
that opens its socket before its JavaScript has loaded hands it over with
`gateway.connect({ socket })`.

## Voice and calls

`WebRTCController` sends the messages a peer connection and a call need, and keeps who is in
voice where. The media stays yours: the offers and answers are the `RTCPeerConnection`'s.

```ts
const voice = new WebRTCController(gateway);
voice.onVoiceStateUpdate((update) => console.log(voice.voiceStates.participantsIn(update.roomId)));

const offer = await peer.createOffer();
await peer.setLocalDescription(offer);
voice.joinVoice(roomId, offer);
gateway.on("event", async (event) => {
  if (event.tag === "VoiceJoinedPayloadEvent" && event.data.answer) {
    await peer.setRemoteDescription(event.data.answer as RTCSessionDescriptionInit);
  }
});
```

## Bots

A bot authenticates with its token alone. Its endpoints are on `.bot`, and their bodies
and answers stay JSON. Events the models don't cover, like `INTERACTION_CREATE`, arrive
through `raw`.

```ts
const bot = DuvetClient.bot(token);
const application = await bot.bot.getApplication();

const gateway = bot.gateway({ resume: true });
gateway.on("raw", (text) => {
  const frame = JSON.parse(text);
  if (frame.event === "INTERACTION_CREATE") console.log(frame.d);
});
await gateway.connect();
```

## What differs from the Gleam package

- Voice and call events come as the gateway client's `event`s, not through the controller,
  which passes on only the voice updates that changed `voiceStates`.
- Requests can't be aborted, only time out. Under Bun and Node `onProgress` reports only that
  the whole body went, because `fetch` doesn't report uploads; an upload there gets a minute a
  file and the time it takes at 128 KB a second, which count from its start. A browser reports it
  as it goes, and that time counts from when it's all sent.
- The gateway's upgrade carries the token in its URL alone, as a browser's socket takes no
  headers. The gateway reads it there first.
- A refused gateway upgrade has no HTTP status (`httpStatus` is null): `WebSocket` hides it.

## Development

The Gleam in `src/` holds what's hand-written for JavaScript (`rest.gleam`); everything
generated comes from the sources in `../src`, so a new endpoint or model needs no change
here.

```sh
bun install
bun run build        # tool/gen.ts, then gleam build, then tsc into dist/
bun run check
bun test spec
sh tool/smoke.sh     # packs it, and uses it as a consumer under Bun, Node and tsc
bunx playwright install --with-deps chromium webkit
bun run browser      # bundles the package with Vite, and uses it in both engines
```
