# Compatibility with the Dart package

`libduvet` follows `duvet-client`'s wire behaviour: the same paths, query
parameters, JSON documents, multipart forms, WebSocket frames and state
machines, checked by the same fixtures and the same fake gateway. The API shape
differs where Gleam does, deliberately. This is the list.

## Errors

Dart throws; Gleam answers `Result(a, DuvetError)` ([`libduvet/error`](src/libduvet/error.gleam)).

- `DuvetApiException` → `DuvetError.ApiError`, `DuvetAuthException` →
  `DuvetError.AuthError` (401 and 403).
- `TimeoutException` → `DuvetError.RequestTimeout` (the request's method, path
  and idle timeout).
- `http.RequestAbortedException` → `DuvetError.RequestAborted`.
- `DuvetMalformedMessageException` → `DuvetError.MalformedMessage`.
- Network failures below HTTP → `DuvetError.NetworkError`.
- `ArgumentError`, thrown by `setStatus` for offline and by `sendVoiceNote` for
  an unsupported format, → `DuvetError.InvalidArgument`; nothing is sent, as in
  Dart.
- `DuvetApiException.reasonPhrase` has no counterpart: the transport reports a
  status, not a status line.
- `DuvetApiException.retryAfter` → `ApiFailure.retry_after` and
  `AuthFailure.retry_after`, in whole seconds (`error.retry_after`);
  `retryAfterOf` → `error.retry_after_of`.
- The subtypes of `DuvetApiException` that end-to-end encryption and an
  account's deletion tell apart are the failure's `refusal`
  (`error.refusal`): `DuvetUpdateRequiredException` → `UpdateRequired`,
  `DuvetPausedException` → `Paused` (its wait in `retry_after`, 60 when the
  answer didn't say), `DuvetStaleMessageException` → `StaleMessage`,
  `DuvetEpochTakenException` → `EpochTaken`, `DuvetIdentityChangedException`
  → `IdentityChanged`, `DuvetDeviceListChangedException` →
  `DeviceListChanged`, `DuvetCommitRefusedException` → `CommitRefused`,
  `DuvetAccountOwnsPlacesException` → `AccountOwnsPlaces` (`OwnedPlace`s),
  `DuvetStatementsNeededException` → `StatementsNeeded` and
  `DuvetLeaveRefusedException` → `LeaveRefused`. So is a storage transfer's:
  `DuvetNotEnoughRoomException` → `NotEnoughRoom`. Any other refusal is
  `Refused`. A `LeaveRefused` from a 403 is an `ApiError`, as Dart's exception
  isn't a `DuvetAuthException`.
- `DuvetMalformedAnswerException` → `DuvetError.MalformedAnswer`, its `cause`
  a string: the decoder's panic, which [`http/answer`](src/libduvet/http/answer.gleam)
  catches, or that the answer isn't JSON.
- Dart's debug-only asserts are checks here, with nothing sent:
  `update_space`'s `default_notifications` other than all or mentions,
  `set_member_voice` with a room and a disconnect, and an encrypted message
  with both stickers are `InvalidArgument`s, as Dart's `ArgumentError`s are. A
  room message with both stickers is sent, and the API refuses it with a 400,
  as a release build of Dart does; so is a `CommandUse` naming a group without
  its subcommand (`rest.command_use_is_whole` says whether one is whole).

## Bots

`duvet-client` is a person's client: it has no bot-token mode and no bot-side
endpoints. `libduvet` adds them, and a person's calls are unchanged.

- `client.new_bot` sends `Authorization: Bot <token>`, no session token, and
  never tries to renew a session (a bot has none). `client.is_bot` and
  `client.auth_mode` say which mode a client is in.
- [`libduvet/http/bot`](src/libduvet/http/bot.gleam) has the bot-side routes:
  the application (`get_application`), interactions (`next_interaction`,
  `respond`, `follow_up`, `get_message`, `edit_message`, `delete_message`), room
  messages (`send_message`, `edit_message_in_room`, `delete_message_in_room`)
  and commands (`list_commands`, `overwrite_commands`, `create_command`,
  `get_command`, `update_command`, `delete_command`).
- Bodies and answers are `json.Json`, not modelled: a bot's components and an
  interaction's data are passed through as the API sends them.
- `FeedMessage.RawFrame(text)` publishes each gateway frame as it came, before
  decoding. A bot reads events this package doesn't model (`INTERACTION_CREATE`
  and the rest of the interaction payloads) there without losing fields.

## Streams and events

Dart's broadcast streams become a `Feed` of ordered messages
([`libduvet/gateway/feed`](src/libduvet/gateway/feed.gleam)): a client or a
manager publishes onto it, and each listener subscribes with its own subject
before the events it needs.

- `onEvent` → `FeedMessage.Payload`.
- `errors` → `FeedMessage.Malformed`.
- `onConnectionState` → `FeedMessage.StateChanged`.
- `onResume` → `FeedMessage.Resumed`.
- `onCloseReason` → `FeedMessage.Closed`.
- `onConnectFailure` → `FeedMessage.ConnectFailed`.
- Destroying a client or manager publishes `FeedMessage.FeedClosed` and no
  other message.
- The typed `GatewayEvents` getters (`onMessageCreate`, `onReady`, …) become
  typed awaits in [`libduvet/gateway/events`](src/libduvet/gateway/events.gleam)
  (`await_ready`, `await_message_delete`, `await_state`, `await_resumed`,
  `await_close`, `await_failure`, `await_call_*`, `await_voice_*`), or a
  listener plus `feed.subscribe` for anything else. An await drops the messages
  it isn't waiting for, so use one listener per kind (the gateway and voice
  tests do).

## Duvet's desktop app

The desktop has a gateway client of its own
(`desktop-electrobun/src/mainview/src/lib/api/ws/connection.ts`), whose tests
say what the app counts on. libduvet's clients, the BEAM's and `js/`'s, keep the
same rules, checked on the fake gateway: `test/desktop_test.gleam`, with
`gateway_test`, `resume_test` and `voice_test`, and `js/spec/gateway.test.ts`.
The timings are the same too (a heartbeat every 45 s, 15 s for its ack, 1 s
before the first reconnect and twice as long each time up to 30 s, with up to a
second at random). What differs, deliberately:

- **`last_seq` goes in every identify once an event came**, as in Dart, and
  `session_token` only when resuming. The desktop sends neither when it wants a
  new session. The gateway resumes only with both.
- **A resume starts from READY's own `s`** while nothing came after it. The
  desktop counts from 0 there, and so asks for a new session when its socket
  goes right after READY.
- **A socket that goes in the middle of a replay starts a new session**, as in
  Dart. The app may have taken only part of what an event it got changes, and
  READY has the state whole. The desktop asks to resume again.
- **An attempt gets 15 seconds**, as in Dart. The desktop has no limit of its
  own and waits for the browser's.
- **Asking the API whether the session is still good is the app's**, since only
  the app knows what signing out means. The desktop asks after a 4004 and every
  few failed attempts, and here `FeedMessage.Closed` and
  `FeedMessage.ConnectFailed` (how many attempts failed in a row, with the
  gateway's status) say when. Each attempt and each identify reads the session's
  token as it goes, so a token renewed meanwhile is the one sent. libduvet goes
  on trying until it's destroyed or closed with a 4000, a session signed out
  included, so an app that signs out destroys its client.
- **Sending again what a lost socket may have taken is the app's**: a
  `CALL_INITIATE`, a `CALL_ACCEPT` or a `VOICE_JOIN` with no answer yet when a
  session resumes. `connection` (which socket a message went out on) and
  `Resumed` are what it needs. So is an app's own `ACTIVITY_UPDATE`, which goes
  through `send_message`.
- **What the events mean to a screen is the app's.** The desktop's client also
  keeps its lists of members, rooms, bans and calls, its unread marks, mention
  counts and notification levels, and says who's typing. libduvet decodes every
  event those come from and hands them over in the gateway's order, one at a
  time, and keeps only who is in voice (`VoiceStates`).
- **A field the API sends as `null` and one it leaves out read the same**,
  `None`, as in Dart. The desktop tells them apart in SPACE_UPDATE and
  USER_UPDATE, for APIs from before a field; the API sends both whole.
- **An early socket is only `js/`'s**: `connect({ socket })` takes on one the
  page opened before its JavaScript had loaded. Nothing loads that late on the
  BEAM.

## End-to-end encryption

`E2eApi(api)` is the module [`libduvet/http/e2e`](src/libduvet/http/e2e.gleam),
whose functions take the `RestClient` first; its types are in
[`libduvet/model/e2e`](src/libduvet/model/e2e.gleam), but for
`ConversationGroup` and `ShareNotice`, which are `model/conversation`'s (the
module `model/e2e` imports). Dart's subclasses are flattened: a `Device` has a
`UserDevice`'s fields and `current`, and a `MemberAdded` holds its
`ConversationMember` in `member`. `identity_upload`, `encrypted_message` and
`commit_entries` build the values whose Dart constructors have defaults.

`RestClient(duvetClient:)` is `client.new_with_duvet_client`, and
`identifyDevice` is `with_identify_device` on a gateway client's or a
manager's config.

## Files and multipart

The Dart package reads files (`dart:io` `File`) and sends them. Gleam has no
file API in its standard library, and the app already has the bytes: every
endpoint that took a `File` takes a
[`multipart.FilePart`](src/libduvet/http/multipart.gleam) with the field name,
the bytes and the filename. `request(bytes:)` is a `core.BytesBody`, and a
form's list values are a `core.FormBody`'s `values`, each its field repeated as
Dart sends them. The media type is still chosen from the filename
exactly as Dart chooses it (including `voice-note.webm` being audio), and the
multipart encoding is byte-for-byte the format Dart's `http` package writes.

## Optional arguments

Gleam has no optional arguments (as of 1.19). Every named parameter that has a
default in Dart is a required labelled argument here, with `None`, `False`, `0`
or `[]` standing in for the default. Call sites spell them out.

A `CreateTransferPayload` with no `attachment_ids` or `kinds` leaves them out of
its document, which the API reads as Dart's empty list: none given.

## Models

- A Dart record is a Gleam type: `banUser`'s `({SpaceBan ban, bool created})`
  is `methods.BanAnswer`.
- `DefaultStickerFormat` is a custom type (`Svg`, `Webp`, `Still`), and
  `DefaultStickerManifest.sticker(id)` and `DefaultStickerThemeFiles.of(dark:)`
  are `default_sticker.sticker` and `default_sticker.theme_file`.
- `FavouriteKind` is the module
  [`favourite_kind`](src/libduvet/model/favourite_kind.gleam), as the API's
  other numbered enums are modules of their own.
- `StorageTransferKind` is a custom type (`Image`, `Video`, `Audio`, `Other`),
  and `StorageTransferFileStatus` the module
  [`storage_transfer_file_status`](src/libduvet/model/storage_transfer_file_status.gleam).
- `DateTime` → `gleam/time/timestamp.Timestamp`. Parsing keeps microseconds and
  drops finer precision, as Dart does; formatting matches
  `DateTime.toUtc().toIso8601String()` (three fractional digits when the
  microseconds are zero, six otherwise).
- `Map<String, dynamic>` for opaque documents (`components`, a modal data, a
  command choice's value) → `model/decoding.Object` (a
  `Dict(String, dynamic.Dynamic)`), or `json_value.JsonValue` where the value
  goes back out (an interaction's answers, a command option's value).
- `Envelope` and the event union are one Gleam custom type,
  `GatewayEventPayload`, with a variant per Dart class.

## The client and its caches

- `RestClient` is a value holding the API's session actor, the two ack
  throttles and the command cache. Its tokens are kept in a process of its own
  so that concurrent 401s share one refresh, as Dart's single-flight
  `_refreshing` does.
- The command list cache has the same 5-minute lifetime; a failed list isn't
  kept and a failed command use forgets all of them, as in Dart. Concurrent
  fetches aren't shared, because calls here are synchronous.
- `GatewayManager.withDefaultApi` isn't ported: pass the `RestClient` you have.
  (Dart's version also owns and closes an `http.Client`; the transport here
  owns its connections.)
- The default log is silent. Pass `with_log` to see what Dart prints by
  default.

## Transports

- REST: hackney. A request runs in a process of its own; the caller's idle
  timeout and abort kill it, which closes the connection. The routes the API
  answers slowly, and an upload once it's all sent, wait longer, as in Dart;
  `bot.next_interaction`, which Dart doesn't have, does too. Uploads go in
  64 KiB pieces with progress, and the body's length is sent explicitly. A
  `transport.Transport` reports the answer's bytes as they come, with its
  length (-1 when it doesn't say), which a signed download's progress passes
  on (Dart's `sendWithin(onReceiveProgress:)`).
- WebSocket: Gun, in [`src/duvet_network_ffi.erl`](src/duvet_network_ffi.erl).
  Hackney's active mode drops the frames that precede a close frame in the same
  read, which the gateway's bursts (a replay, a heartbeat ack and a close) can
  contain, so its WebSocket support isn't used. Frames are forwarded in order,
  one at a time. The connection is linked to the socket owner, so killing the
  owner (a connect timeout, a superseded attempt, `destroy`) closes it.

## Timers

Reconnect delays, the connect timeout, heartbeats and ack timeouts keep the
Dart constants (1, 2, 4, 8, 16, 30 seconds plus up to one at random; 15 s to
connect; 45 s between heartbeats; 15 s for an ack; 3 s between acks). Tests use
real time, as the Dart suite does, so a full run takes about a minute.

## JavaScript

`js/` compiles this package to JavaScript with TypeScript types. Its deliberate
differences from the BEAM's API are listed in [`js/README.md`](js/README.md).
