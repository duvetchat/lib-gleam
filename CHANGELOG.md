# Changelog

libduvet carries duvet_client's version numbers: libduvet X.Y.Z has what the
Dart package's X.Y.Z has, so a version names the same features in both. What
duvet_client hasn't released yet is under "Unreleased" here too, and gets its
version when the Dart package does.

## 4.1.0 – 2026-12-26

What duvet_client has at 4.1.0. What's marked (4.0.0) it had at 4.0.0, which was
never published on its own here, so it comes with this one.

### Breaking changes

- **The bio is `bio`** (4.0.0), as the API names it now. It sends and reads
  `custom` no more: every user read with an empty bio, and
  `update_user(custom:)` set nothing.
  - `custom` gives way to `bio` on `GatewayUser`, `ConversationUser`,
    `UserMeResult` and `UserUpdateEvent` (USER_UPDATE): an `Option(String)`,
    `None` when the user has none, where `custom` was an empty string. A
    `UserUpdateEvent.bio` of `None` is a bio cleared, no longer an API that
    left it out.
  - `update_user(custom:)` gives way to `update_user(bio:)`: `None` leaves it
    as it is, and an empty one clears it, as `status_text` does.
- New labelled arguments (4.0.0): `get_my_attachments` and
  `get_space_attachments` take `bucket`, and `delete_my_bucket` and
  `delete_space_bucket` take `delete_files` (see "Added").
- `Refusal` has `NotEnoughRoom` (see "Added"): a `case` over it without a
  default has to handle it.
- Two variants join `GatewayEventPayload`, `FavouriteAddedEvent` and
  `FavouriteRemovedEvent` (see "Added"): a `case` over it without a catch-all
  has to handle them, and they no longer come as `UnknownEvent`s.
- `update_user` takes `mention_style` and `clear_mention_style`, and
  `mention_style` joins the records of a user (see "Added"): code that
  constructs them changes.
- `transport.Request` has `timeout_ms`, the longest the exchange may go without
  progress, which its answer may take once its body went. A transport of your
  own that gives up by itself has to wait that long, as some requests outwait
  the client's timeout; `transport.hackney` does.

### Added

- **Storage transfers, a storage's files, and a bucket deleted with its files**
  (4.0.0). A bot gets a 403 from the user's.
  - `methods.create_my_transfer` and `methods.create_space_transfer` start
    moving an owner's files from one of its storages to another, as a
    `rest.CreateTransferPayload` says: its `source` and `target`, each
    `"default"` (a user's default storage; a space has none) or a bucket's ID,
    the `attachment_ids` (1000 at most) or the `kinds`
    (`rest.StorageTransferKind`) to move, with neither every file in the
    source, and `keep_source`. They answer the `StorageTransfer`, queued, whose
    STORAGE_TRANSFER_UPDATEs follow it, and wait up to 60 s for it (the
    client's timeout when longer), as the API probes the buckets first.
  - A transfer whose files don't fit in its target is a refusal,
    `error.NotEnoughRoom`, with the bytes it's short: nothing is made.
  - `get_my_transfers` and `get_space_transfers` list the latest 20, newest
    first, `get_my_transfer` and `get_space_transfer` read one, and
    `cancel_my_transfer` and `cancel_space_transfer` stop one after the file
    it's on.
  - `get_my_transfer_files` and `get_space_transfer_files` page through a
    transfer's files by attachment ID: `rest.StorageTransferFile`s, each with
    its name, its size, its `status` (a `storage_transfer_file_status` value)
    and, skipped or failed, its `error`.
  - `get_my_attachments(bucket:)` and `get_space_attachments(bucket:)` list one
    storage's files: `"default"` or a bucket's ID for a user, a bucket's ID for
    a space.
  - `delete_my_bucket(delete_files: True)` and
    `delete_space_bucket(delete_files: True)` delete a bucket with its files,
    which the API refuses without it (a 409, `bucket has files`). The API
    answers once each file is deleted, and they wait for it as long as that
    takes.

- **Forwards**, which the API has now.
  - `forwarded_from` on `GatewayMessage` (and `Message`) is a
    `message.ForwardOrigin`: the message a forward copies, its room and space,
    and who wrote it, its author or, for a webhook's, its webhook (`None` when
    it has neither). `None` on every other message, and in MESSAGE_UPDATE, which
    leaves it out.
  - `methods.forward_message` forwards a room's message to another room, and
    answers the copy it posts. The API takes nothing else with a forward but its
    nonce, so it isn't one of `SendMessageOptions`.
- **The user's calls**: `methods.get_call_history` pages through the call
  notices of every conversation the user is in, each since they joined it,
  newest first (`GET /api/users/@me/calls`), as `DirectMessage`s with their
  `call`.
- **READY's `last_msg_convs`**, on `ready.GatewayReadyData`: each conversation's
  newest message by conversation ID, but for one without messages or whose
  newest is over 90 days old. `None` in a bot's READY and from a gateway before
  it.
- **Favourite emojis and stickers**, which the user's account keeps. An API
  from before them answers the three calls with a 404, and a bot gets a 403.
  - `methods.get_favourites` (`GET /api/users/@me/favourites`) lists the
    user's, in the order they added them, as `favourite.Favourite`s: `kind` (a
    `favourite_kind`: `unicode_emoji`, `custom_emoji`, `sticker` for a space's
    or `default_sticker`), `target`, which names it as its kind says,
    `created_at`, and the custom `emoji` or the space's `sticker` as it is now,
    `None` once it's deleted. A space's sticker is named by its own ID, not by
    the `attachment_id` a message carries.
  - `methods.add_favourite` and `methods.remove_favourite` (`PUT` and `DELETE
    /api/users/@me/favourites/:kind/:target`) take a kind and a target. A user
    has 200 emojis and 100 stickers at most, and one past either is a 400; an
    emoji or a sticker that isn't there is a 404, and one of a space they
    aren't in a 403. Adding one they have, or removing one they don't, changes
    nothing.
  - FAVOURITE_ADD (`FavouriteAddedEvent`, a `Favourite`) and FAVOURITE_REMOVE
    (`FavouriteRemovedEvent`, its `kind` and `target`) go to every session of
    the user. Neither comes when a favourite's emoji or sticker is renamed or
    deleted.
- **How a user's mention looks**: `mention_style` on `GatewayUser`, READY's own
  among them, `ConversationUser`, `UserMeResult`, `UserUpdateEvent` and
  `ConversationMemberAddEvent` is a `user.MentionStyle`, its `colors` (one, or
  a gradient's stops, each `#rrggbb`) and the `emoji` patterned over them, or
  `None` for the client's own look, and from an API or a gateway from before
  it. `update_user(mention_style:)` sets it whole and `clear_mention_style`
  clears it; `multipart.max_mention_colors` is how many colors it takes.
- **For JavaScript, a `clear…` left out clears nothing**: `updateUser`,
  `updateRoom` and `updateRole` can stop at the last argument they need.
- **For JavaScript, what the gateway client lacked**:
  - Voice and call signalling: `WebRTCController`, on a gateway client or a
    manager, with every message of `gateway/webrtc`, and `VoiceStates`.
  - `client.gateway({ identifyDevice })` names the user's device in each
    identify, which names the app too when the client has a `duvetClient`: the
    gateway hands encryption's events only to connections that do.
  - `silenceBeforeReady`, on a gateway client and a manager.
  - `connect({ socket })` takes on a socket the page opened before the package
    had loaded, so its handshake doesn't wait for the JavaScript.
- **The JavaScript package in a browser**, a desktop app's webview included,
  checked in Chromium and WebKit: `filePart` makes a form's part of a `File` or
  a `Blob`, and `onProgress` follows an upload as it goes there.

### Fixed

- **A message's embeds sent with files** (4.0.0): `send_message` with `files`
  sent a multipart form that left its `embeds` out, so the message was posted
  without them, and nothing failed. Each embed goes in an `embeds` field of the
  form, as JSON, the way the API binds a form's embeds.
- **An event the models can't read ends nothing** on the BEAM: a gateway frame
  with a field missing or of the wrong type crashed the gateway client's
  process, and the app's with it as they're linked. It's a
  `FeedMessage.Malformed` now, which names the event, as Dart reports it on
  `errors` and the JavaScript package on `malformed`, and the socket goes on.
  `RawFrame` still has the frame as it came.
- **In a browser, the JavaScript package reaches the gateway**: it handed its
  socket headers, which a browser refuses, so `connect` never opened one. The
  token goes in the URL alone now, where the gateway looks for it first.
- **In a browser, an answer reads in any WebKit**: before Safari 27 (and the
  webview of a macOS before 27) every call failed, as its streams can't be
  iterated.
- **The routes the API answers slowly** are waited for as long as the desktop
  waits for them. They failed after the client's timeout with a
  `RequestTimeout`, while the API went on and did what was asked.
  - A minute: a bucket created or updated, a file deleted, an email sent
    (`methods.sign_in`, `forgot_password`, `send_verification_email`,
    `send_reset_password_email`, `send_change_email`), and each part of an
    encrypted file read back (`e2e.signed_file`).
  - Two and a half: `methods.delete_account`. As long as it takes (a day):
    `methods.delete_all_my_attachments` and `delete_all_space_attachments`.
  - An upload, once it's all sent: a minute a file, and 2 s more per 256 KiB.
    While it's being sent, the client's timeout still ends one that stalls.
  - `bot.next_interaction`: a minute. The API holds it 20 seconds, the client's
    usual timeout, so one that found nothing failed instead of answering `None`.

  A longer timeout of the client's still applies to all of them, and one
  aborted ends at once.
- **An upload in JavaScript isn't cut while it goes on**: one that took longer
  than the client's timeout was given up halfway. In a browser its progress
  counts, and under Bun and Node it gets the time it takes at 128 KB a second
  besides.
- **`wantFreshSession` while a READY is on its way**, for JavaScript, keeps
  asking until a session that started after it, as the BEAM's does: the READY
  already on its way ended the wish.
- **A socket the client closes ends within a second** on the BEAM, when the
  gateway doesn't answer its close (one gone quiet, whose heartbeats aren't
  answered either): it stayed open for 15 seconds beside the one that replaced
  it.
- **A space deleted, or left**, takes its rooms' voice states with it: they
  stayed until the next READY, as the gateway sends no update for the people in
  them. `voice_states.forget_space` does it, and `voice_states.room_created`
  tells it of a room made since the space's SPACE_CREATE; the
  `WebRTCController` calls both.
- **Idle and invisible**, the statuses the API takes and the gateway shows
  besides online and do not disturb: `user_status.idle` (3) and
  `user_status.invisible` (4), which `set_status` refused with an
  `InvalidArgument`. `to_label` read an idle user as `offline`; an invisible one
  does read so, as everyone sees them offline.

## 3.3.0 – 2026-12-13

The first version since 1.1.0 on Hex: 3.2.0 was never published on its own, so
coming from 1.1.0, its changes below come with this one.

### Added

- **Default stickers**: the packs the API ships, which anyone may send
  anywhere, in a room or a conversation, whatever Space they're in.
  - `methods.list_default_stickers` (`GET /api/stickers/default`, no session
    needed) answers a `default_sticker.DefaultStickerManifest`: its packs, and
    each sticker's `id` (`<pack>/<sticker>`, what a message names it by),
    `name`, `tags` and `files`, for a light and a dark background each: `svg`,
    `webp` and `still`. `default_sticker.sticker` finds one by its ID.
  - `methods.default_sticker_url` is a file's URL
    (`/stickers/<pack>/<sticker>/<file>?v=…`, which never changes), and
    `methods.fetch_default_sticker` its bytes.
  - `default_sticker_id` on `GatewayMessage`, `Message` and `DirectMessage`,
    beside `sticker_attachment_id`: a message has one sticker at most.
  - `SendMessageOptions`'s `default_sticker_id`, and `EncryptedMessage`'s, send
    one. In a conversation it goes in the clear beside the empty envelope, as
    a Space's sticker does.

## 3.2.0 – 2026-11-29

libduvet goes from 1.1.0 to 3.2.0, to carry duvet_client's version numbers
from now on. 1.1.0 had what duvet_client had at 2.3.0, with the application
command routes of 2.4.0 and the screen-share watching of 2.8.0; this version
has everything up to duvet_client 3.2.0.

### Breaking changes

- **The conversation calls that sent in the clear are gone**, as the API with
  end-to-end encryption refuses them: `send_direct_message`,
  `send_dm_voice_note` and `update_direct_message` (`e2e.send_message` and
  `e2e.edit_message` instead), and `add_conversation_member` and
  `remove_conversation_member` (`e2e.add_member` and `e2e.remove_member`, with
  the owner's commit).
- `ApiFailure` has `retry_after` and `refusal`, and `AuthFailure`
  `retry_after`; `DuvetError` has `MalformedAnswer`. Code that builds them,
  or matches every variant, changes.
- New labelled arguments: `reset_password(remove_devices:)`,
  `update_space(default_notifications:)`, `update_user(status_text:,
  status_emoji:)`. `SendMessageOptions` has `default_sticker_id`, and
  `CommandOption` `options`; `CommandUse` has `subcommand_group` and
  `subcommand` (`rest.command_use` builds one without them).
- `remove_room_reaction` and `remove_conversation_reaction` take the emoji
  (`emoji`, a custom emoji's ID or a Unicode emoji) rather than its name; a
  name still works with the API.
- A `transport.Transport`'s second callback hears the answer's bytes received
  so far and its length (`fn(Int, Int) -> Nil`), not just that something
  moved: a transport of your own changes.
- Variants join `GatewayEventPayload` (see "Added"): a `case` over it without
  a catch-all has to handle them, and they no longer come as `UnknownEvent`s.
- Fields join many records (`GatewayUser`, `GatewayMember`, `GatewaySpace`,
  `GatewayVoiceState`, `VoiceStateEvent`, `ReactionRemoveEvent`,
  `Conversation`, `DirectMessage`, `Attachment`, `SignIn`, …): code that
  constructs them changes.

### Added

- **End-to-end encryption** (duvet_client 3.0.0): its routes,
  [`libduvet/http/e2e`](src/libduvet/http/e2e.gleam), and its models,
  [`libduvet/model/e2e`](src/libduvet/model/e2e.gleam): devices, the identity
  and its device list, key packages, a conversation's group, its commits and
  queue, members, messages, the inbox between devices, shared history, the
  backup and decryption failures. `e2e.signed_file` downloads a signed URL
  with none of the app's headers, with its progress. Encryption's events:
  MLS_COMMIT, MLS_WELCOME, MLS_PROPOSAL, DEVICE_MESSAGE, KEY_PACKAGES_LOW,
  DEVICE_ADD, DEVICE_REMOVE, IDENTITY_UPDATE, HISTORY_SHARE_CREATE, and
  DM_MESSAGE_UPDATE of an encrypted message (`DMMessageEditedEvent`). The
  fields: `Conversation`'s `legacy` and `mls`, an encrypted `DirectMessage`'s
  `ciphertext`, `seq`, `sent_at`, `generation`, `epoch`, `sender_device_id`,
  `edited_at` and `mentions`, a history share's notice, `Attachment.kind`,
  `DMMessageDeleteEvent.entry` and `SignIn.device_challenge`.
- **What the app is**: `client.new_with_duvet_client` sends `X-Duvet-Client`
  with every request, renewals included, and `client` in each identify;
  `with_identify_device` on a gateway client's or a manager's config names the
  user's device in each identify.
- **The refusals encryption and an account's deletion tell apart**, as
  `ApiFailure.refusal`, and **how long a refusal asks to wait**, as
  `retry_after` (`error.retry_after_of` reads it).
- **Raw bodies** (`core.BytesBody`), forms whose lists repeat their field
  (`core.FormBody`) and paths outside `/api` (`core.with_root`).
- **Deleting the account** (3.1.0): `methods.delete_account`.
- **Ownership transfers** (3.1.0): `transfer_space_ownership` and
  `transfer_team_ownership`, and TEAM_UPDATE.
- **A custom status** (3.2.0): `status_text` and `status_emoji` on
  `GatewayUser`, `ConversationUser`, `UserMeResult` and `UserUpdateEvent`, and
  `update_user(status_text:, status_emoji:)`; `multipart.max_status_text_length`.
- **Voice moderation** (3.2.0): `set_member_voice`, `GatewayMember`'s
  `voice_muted` and `voice_deafened`, SPACE_CREATE's `voice_muted` and
  `voice_deafened`, `server_muted` and `server_deafened` on the voice states
  (which `VoiceStates` keeps), SPACE_MEMBER_UPDATE and VOICE_MOVE.
- **Every Space's emojis and stickers** (2.10.0): `list_my_emojis`,
  `list_my_stickers`, `emoji_image_url`, and `ReactionRemoveEvent.emoji_id`.
- **Push registration** (2.9.0): `set_push_registration` and
  `delete_push_registration`.
- **Notification levels** (2.7.0): `get_notification_settings`,
  `set_notification_level`, `clear_notification_level`, a space's
  `default_notifications`, and NOTIFICATION_SETTINGS_UPDATE.
- **Kicks and bans** (2.6.0): `kick_member`, `ban_user` (a `BanAnswer`),
  `unban_user`, `get_space_bans`, SPACE_BAN_ADD and SPACE_BAN_REMOVE.
- **A new link to an attachment** (2.5.0): `resign_attachment`.
- **Subcommands** (2.4.0): a command option's `options`, and a use's
  `subcommand` and `subcommand_group`.
- The JavaScript package has all of it, end-to-end encryption on `client.e2e`,
  and a `duvetClient` option.

### Fixed

- **`want_fresh_session` lost to a READY already on its way** (3.2.0): only
  the READY of an identify sent after the call ends it now.

## 1.1.0 – 2026-11-04

The first release: duvet_client 2.3.0, with the application command routes,
bot auth and the bot-side API, and the JavaScript package.
