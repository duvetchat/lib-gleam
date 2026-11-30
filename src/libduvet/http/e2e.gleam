//// The API's end-to-end encryption routes (Dart's `E2eApi`), for the session
//// a `client.RestClient` sends its requests with, named as the desktop's
//// `e2eApi(client)` names them so both engines read alike. Binary fields go
//// as the core makes and takes them, in standard base64; a package's parts
//// and the backup's segments go up as bytes, and come down from the signed
//// URL their routes answer ([signed_file]).
////
//// The refusals the engine tells apart are `error.Refusal`'s variants, on an
//// `error.ApiError`: `UpdateRequired` (426), `Paused` (503), `StaleMessage`,
//// `EpochTaken`, `IdentityChanged` and `DeviceListChanged` (409) and
//// `CommitRefused` (422). Any other is `Refused`, with its status and body: a
//// queue read from below its floor is a 410 with `floor_seq`, a day of the
//// backup another segment holds a 409 with `current`. A 401 and a 403 are
//// `error.AuthError`s, encryption's 403s among them, which the engine reads by
//// their body's `error`: `this session has no device`, `this device isn't on
//// your device list` (a listed device's route) and `the proof doesn't verify`
//// (a registration or a bind).
////
//// A 2xx answer that doesn't read is an `error.MalformedAnswer`: the API took
//// the request (a commit, a device list, a message), and only its answer is
//// lost.

import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import libduvet/error.{type DuvetError}
import libduvet/http/answer
import libduvet/http/client
import libduvet/http/core
import libduvet/http/multipart
import libduvet/model/conversation
import libduvet/model/decoding
import libduvet/model/e2e
import libduvet/model/message

const conversations = "/api/users/@me/conversations"

// ---------------------------------------------------------------------------
// A. The configuration
// ---------------------------------------------------------------------------

/// What a client needs of end-to-end encryption: a client below the lowest
/// version reads it too.
pub fn config(client: client.RestClient) -> Result(e2e.E2eConfig, DuvetError) {
  object_request(
    client,
    "GET",
    "/api/e2e",
    "get end-to-end encryption's configuration",
    core.NoBody,
    client.default_meta(client),
    e2e.e2e_config_from_json,
  )
}

// ---------------------------------------------------------------------------
// B. Devices, and the session's binding to one
// ---------------------------------------------------------------------------

/// A new challenge for the session, in its last one's place (a login gives
/// one: `SignIn.device_challenge`).
pub fn device_challenge(
  client: client.RestClient,
) -> Result(String, DuvetError) {
  object_request(
    client,
    "POST",
    "/api/users/@me/devices/challenge",
    "get a device challenge",
    core.NoBody,
    client.default_meta(client),
    fn(object) { decoding.string(object, "device_challenge") },
  )
}

/// Registers the device and binds the session to it: registering the same
/// device again with the same keys binds the session.
pub fn register_device(
  client: client.RestClient,
  device: e2e.DeviceRegistration,
) -> Result(e2e.Device, DuvetError) {
  object_request(
    client,
    "POST",
    "/api/users/@me/devices",
    "register device",
    core.JsonBody(e2e.device_registration_to_json(device)),
    client.default_meta(client),
    e2e.device_from_json,
  )
}

/// Binds the session to a device of the user's registered before, with its
/// [proof] over the session's challenge.
pub fn bind_device(
  client: client.RestClient,
  device_id: String,
  proof: String,
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "POST",
    "/api/users/@me/devices/" <> device_id <> "/bind",
    "bind device",
    core.JsonBody(json.object([#("proof", json.string(proof))])),
    client.default_meta(client),
  )
}

/// The user's devices, the session's `Device.current`.
pub fn devices(
  client: client.RestClient,
) -> Result(List(e2e.Device), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/users/@me/devices",
    "get devices",
    client.default_meta(client),
    e2e.device_from_json,
  )
}

/// Only one off the device list: a listed one is a 409 (`sign a device list
/// without it`).
pub fn delete_device(
  client: client.RestClient,
  device_id: String,
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "DELETE",
    "/api/users/@me/devices/" <> device_id,
    "delete device",
    core.NoBody,
    client.default_meta(client),
  )
}

// ---------------------------------------------------------------------------
// C. The identity and its device list
// ---------------------------------------------------------------------------

/// Publishes the user's identity, or puts a new one in the current one's
/// place. A 409 is `error.IdentityChanged`.
pub fn put_identity(
  client: client.RestClient,
  identity: e2e.IdentityUpload,
) -> Result(e2e.IdentityPublished, DuvetError) {
  object_request(
    client,
    "PUT",
    "/api/users/@me/identity",
    "put identity",
    core.JsonBody(e2e.identity_upload_to_json(identity)),
    client.default_meta(client),
    e2e.identity_published_from_json,
  )
}

/// Puts a new device list in the current one's place, by compare-and-set,
/// and answers its version. A 409 is `error.DeviceListChanged`.
pub fn put_device_list(
  client: client.RestClient,
  list: e2e.DeviceListUpload,
) -> Result(Int, DuvetError) {
  object_request(
    client,
    "PUT",
    "/api/users/@me/device-list",
    "put device list",
    core.JsonBody(e2e.device_list_upload_to_json(list)),
    client.default_meta(client),
    fn(object) { decoding.int(object, "version") },
  )
}

/// A user's identity: a 404 (`no identity`) for one without.
pub fn identity(
  client: client.RestClient,
  user_id: String,
) -> Result(e2e.Identity, DuvetError) {
  object_request(
    client,
    "GET",
    "/api/users/" <> user_id <> "/identity",
    "get identity",
    core.NoBody,
    client.default_meta(client),
    e2e.identity_from_json,
  )
}

/// The identities of 1 to 50 users (a 400 for none, or more); those the
/// user may not read, or without one, are left out.
pub fn identities(
  client: client.RestClient,
  user_ids: List(String),
) -> Result(List(e2e.Identity), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/users/identities",
    "get identities",
    client.default_meta(client)
      |> core.with_query([#("ids", string.join(user_ids, ","))]),
    e2e.identity_from_json,
  )
}

/// What the core's recover takes of the user's identity, or of [identity],
/// one starting over replaced while its backup is kept
/// (`IdentityBackup.replaced`).
pub fn identity_backup(
  client: client.RestClient,
  identity identity: Option(String),
) -> Result(e2e.IdentityBackup, DuvetError) {
  object_request(
    client,
    "GET",
    "/api/users/@me/identity/backup",
    "get identity backup",
    core.NoBody,
    client.default_meta(client)
      |> core.with_query(query([#("identity", identity)])),
    e2e.identity_backup_from_json,
  )
}

// ---------------------------------------------------------------------------
// D. Key packages
// ---------------------------------------------------------------------------

/// The device's whole set, in place of the one it had. Answers the IDs of
/// its single-use ones the API handed out already, which the core takes as
/// spent.
pub fn put_key_packages(
  client: client.RestClient,
  key_packages: List(e2e.KeyPackageUpload),
) -> Result(List(String), DuvetError) {
  object_request(
    client,
    "PUT",
    "/api/users/@me/devices/@me/key-packages",
    "put key packages",
    core.JsonBody(
      json.object([
        #(
          "key_packages",
          json.array(key_packages, e2e.key_package_upload_to_json),
        ),
      ]),
    ),
    client.default_meta(client),
    fn(object) { decoding.string_list_or_empty(object, "handed_out") },
  )
}

/// A key package for each listed device of the user's that has one to give.
pub fn claim_key_packages(
  client: client.RestClient,
  user_id: String,
) -> Result(List(e2e.ClaimedKeyPackage), DuvetError) {
  object_request(
    client,
    "POST",
    "/api/users/" <> user_id <> "/key-packages/claim",
    "claim key packages",
    core.NoBody,
    client.default_meta(client),
    fn(object) {
      decoding.objects_or_empty(
        object,
        "key_packages",
        e2e.claimed_key_package_from_json,
      )
    },
  )
}

// ---------------------------------------------------------------------------
// E. A conversation's group
// ---------------------------------------------------------------------------

/// What a member's device joins the group by: a 404 (`no group yet`)
/// without one.
pub fn group_info(
  client: client.RestClient,
  conversation_id: String,
) -> Result(e2e.MlsGroupInfo, DuvetError) {
  object_request(
    client,
    "GET",
    conversation_path(conversation_id) <> "/mls/group-info",
    "get group info",
    core.NoBody,
    client.default_meta(client),
    e2e.mls_group_info_from_json,
  )
}

/// The same commit again gets the answer it got.
pub fn commit(
  client: client.RestClient,
  conversation_id: String,
  commit: e2e.Commit,
) -> Result(e2e.CommitTaken, DuvetError) {
  object_request(
    client,
    "POST",
    conversation_path(conversation_id) <> "/mls/commits",
    "commit",
    core.JsonBody(e2e.commit_to_json(commit)),
    client.default_meta(client),
    e2e.commit_taken_from_json,
  )
}

/// The entries numbered after [after], [limit] of them (200 by default, 500
/// at most).
pub fn queue(
  client: client.RestClient,
  conversation_id: String,
  after: Int,
  limit limit: Option(Int),
) -> Result(e2e.QueuePage, DuvetError) {
  object_request(
    client,
    "GET",
    conversation_path(conversation_id) <> "/mls/queue",
    "get queue",
    core.NoBody,
    client.default_meta(client)
      |> core.with_query(
        query([
          #("after", Some(int.to_string(after))),
          #("limit", option.map(limit, int.to_string)),
        ]),
      ),
    e2e.queue_page_from_json,
  )
}

// ---------------------------------------------------------------------------
// F. Members: an addition and a removal are the owner's commit of exactly
// that user, leaving is a statement.
// ---------------------------------------------------------------------------

pub fn add_member(
  client: client.RestClient,
  conversation_id: String,
  user_id: String,
  commit: e2e.Commit,
) -> Result(e2e.MemberAdded, DuvetError) {
  object_request(
    client,
    "POST",
    conversation_path(conversation_id) <> "/members",
    "add member",
    core.JsonBody(
      json.object([
        #("user_id", json.string(user_id)),
        ..e2e.commit_entries(commit)
      ]),
    ),
    client.default_meta(client),
    e2e.member_added_from_json,
  )
}

pub fn remove_member(
  client: client.RestClient,
  conversation_id: String,
  user_id: String,
  commit: e2e.Commit,
) -> Result(e2e.CommitTaken, DuvetError) {
  object_request(
    client,
    "DELETE",
    conversation_path(conversation_id) <> "/members/" <> user_id,
    "remove member",
    core.JsonBody(e2e.commit_to_json(commit)),
    client.default_meta(client),
    e2e.commit_taken_from_json,
  )
}

/// With the user's leave [statement] where the conversation has a group,
/// without one (and with no body) where it hasn't.
pub fn leave(
  client: client.RestClient,
  conversation_id: String,
  statement statement: Option(String),
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "DELETE",
    conversation_path(conversation_id) <> "/members/@me",
    "leave conversation",
    case statement {
      Some(statement) ->
        core.JsonBody(json.object([#("statement", json.string(statement))]))
      None -> core.NoBody
    },
    client.default_meta(client),
  )
}

// ---------------------------------------------------------------------------
// G. Messages
// ---------------------------------------------------------------------------

/// Sends an encrypted message. Its sealed [files] go in a form after its
/// fields, in the order its `EncryptedMessage.attachment_ids` name them;
/// [on_progress] and [abort] work as `methods.send_message`'s. The same nonce
/// again answers the message it sent. A message with both a Space's and a
/// default sticker is an `error.InvalidArgument`, and nothing is sent.
pub fn send_message(
  client: client.RestClient,
  conversation_id: String,
  message: e2e.EncryptedMessage,
  files files: List(BitArray),
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(conversation.DirectMessage, DuvetError) {
  case message.sticker_attachment_id, message.default_sticker_id {
    Some(_), Some(_) ->
      Error(error.InvalidArgument("a message has one sticker at most"))
    _, _ ->
      object_request(
        client,
        "POST",
        conversation_path(conversation_id) <> "/messages",
        "send encrypted message",
        case files {
          [] -> core.JsonBody(e2e.encrypted_message_to_json(message))
          files -> message_form(message, files)
        },
        transfer_meta(client, on_progress, abort),
        conversation.direct_message_from_json,
      )
  }
}

/// The same edit again answers with its entry.
pub fn edit_message(
  client: client.RestClient,
  conversation_id: String,
  message_id: String,
  ciphertext: String,
) -> Result(e2e.MessageEdited, DuvetError) {
  object_request(
    client,
    "PATCH",
    conversation_path(conversation_id) <> "/messages/" <> message_id,
    "edit encrypted message",
    core.JsonBody(json.object([#("ciphertext", json.string(ciphertext))])),
    client.default_meta(client),
    e2e.message_edited_from_json,
  )
}

/// Deletes an encrypted message with its tombstone ([ciphertext]); the same
/// deletion again answers with its entry.
pub fn delete_message(
  client: client.RestClient,
  conversation_id: String,
  message_id: String,
  ciphertext: String,
) -> Result(e2e.MessageDeleted, DuvetError) {
  object_request(
    client,
    "DELETE",
    conversation_path(conversation_id) <> "/messages/" <> message_id,
    "delete encrypted message",
    core.JsonBody(json.object([#("ciphertext", json.string(ciphertext))])),
    client.default_meta(client),
    e2e.message_deleted_from_json,
  )
}

/// The conversation's deleted encrypted messages, by ID, oldest first, after
/// [after]: [limit] of them, 1000 at most.
pub fn deleted_messages(
  client: client.RestClient,
  conversation_id: String,
  after after: Option(String),
  limit limit: Option(Int),
) -> Result(List(String), DuvetError) {
  object_request(
    client,
    "GET",
    conversation_path(conversation_id) <> "/messages/deleted",
    "get deleted messages",
    core.NoBody,
    client.default_meta(client)
      |> core.with_query(
        query([#("after", after), #("limit", option.map(limit, int.to_string))]),
      ),
    fn(object) { decoding.string_list_or_empty(object, "ids") },
  )
}

// ---------------------------------------------------------------------------
// H. The inbox between devices
// ---------------------------------------------------------------------------

/// Leaves [message] in a device's inbox; answers its ID. A full inbox is a
/// 409 (`inbox full`).
pub fn send_to_device(
  client: client.RestClient,
  device_id: String,
  message: String,
) -> Result(String, DuvetError) {
  object_request(
    client,
    "POST",
    "/api/devices/" <> device_id <> "/inbox",
    "send to device",
    core.JsonBody(json.object([#("message", json.string(message))])),
    client.default_meta(client),
    fn(object) { decoding.string(object, "id") },
  )
}

/// This device's inbox after [after], oldest first, 100 at most.
pub fn inbox(
  client: client.RestClient,
  after after: Option(String),
  limit limit: Option(Int),
) -> Result(List(e2e.InboxMessage), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/users/@me/devices/@me/inbox",
    "get inbox",
    client.default_meta(client)
      |> core.with_query(
        query([#("after", after), #("limit", option.map(limit, int.to_string))]),
      ),
    e2e.inbox_message_from_json,
  )
}

/// Deletes this device's inbox through [through], the last message it
/// handled.
pub fn clear_inbox(
  client: client.RestClient,
  through: String,
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "DELETE",
    "/api/users/@me/devices/@me/inbox",
    "clear inbox",
    core.NoBody,
    client.default_meta(client) |> core.with_query([#("through", through)]),
  )
}

// ---------------------------------------------------------------------------
// I. Shared history
// ---------------------------------------------------------------------------

/// Makes a package; the same one again answers it as it is.
pub fn put_share(
  client: client.RestClient,
  conversation_id: String,
  share_id: String,
  share: e2e.HistoryShareUpload,
) -> Result(e2e.HistoryShare, DuvetError) {
  object_request(
    client,
    "PUT",
    conversation_path(conversation_id) <> "/history-shares/" <> share_id,
    "put history share",
    core.JsonBody(e2e.history_share_upload_to_json(share)),
    client.default_meta(client),
    e2e.history_share_from_json,
  )
}

/// Uploads part [n] (from 0) as it is: 1 MiB and its tag at most.
pub fn put_share_part(
  client: client.RestClient,
  conversation_id: String,
  share_id: String,
  n: Int,
  part: BitArray,
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "PUT",
    conversation_path(conversation_id)
      <> "/history-shares/"
      <> share_id
      <> "/parts/"
      <> int.to_string(n),
    "put history share part",
    core.BytesBody(part),
    transfer_meta(client, on_progress, abort),
  )
}

/// Completes a package once all its parts are up.
pub fn complete_share(
  client: client.RestClient,
  conversation_id: String,
  share_id: String,
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "POST",
    conversation_path(conversation_id)
      <> "/history-shares/"
      <> share_id
      <> "/complete",
    "complete history share",
    core.NoBody,
    client.default_meta(client),
  )
}

/// The complete packages for the user that this device hasn't acknowledged.
pub fn shares(
  client: client.RestClient,
) -> Result(List(e2e.HistoryShare), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/users/@me/history-shares",
    "get history shares",
    client.default_meta(client),
    e2e.history_share_from_json,
  )
}

/// Part [n]'s bytes, from the signed URL its route answers.
pub fn share_part(
  client: client.RestClient,
  share_id: String,
  n: Int,
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(BitArray, DuvetError) {
  object_request(
    client,
    "GET",
    "/api/history-shares/" <> share_id <> "/parts/" <> int.to_string(n),
    "get history share part",
    core.NoBody,
    client.default_meta(client),
    signed_url,
  )
  |> result.try(fn(url) {
    signed_file(client, url, on_progress: on_progress, abort: abort)
  })
}

pub fn ack_share(
  client: client.RestClient,
  share_id: String,
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "POST",
    "/api/history-shares/" <> share_id <> "/ack",
    "ack history share",
    core.NoBody,
    client.default_meta(client),
  )
}

// ---------------------------------------------------------------------------
// J. The encrypted backup
// ---------------------------------------------------------------------------

/// The segments shown now, oldest first, 1000 at most: of a conversation or
/// of all, after [after], of the user's identity or of [identity], one
/// starting over replaced while its backup is kept.
pub fn segments(
  client: client.RestClient,
  conversation_id conversation_id: Option(String),
  after after: Option(String),
  identity identity: Option(String),
) -> Result(List(e2e.BackupSegment), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/users/@me/backup/segments",
    "get backup segments",
    client.default_meta(client)
      |> core.with_query(
        query([
          #("conversation_id", conversation_id),
          #("after", after),
          #("identity", identity),
        ]),
      ),
    e2e.backup_segment_from_json,
  )
}

/// Puts the conversation's [day] (YYYY-MM-DD, in UTC) in the place of the
/// segment [replaces] names, none when the device saw none of that day;
/// answers its ID. Another segment there is a 409 with its ID (`current`).
pub fn put_segment(
  client: client.RestClient,
  conversation_id: String,
  day: String,
  segment: BitArray,
  replaces replaces: Option(String),
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(String, DuvetError) {
  object_request(
    client,
    "PUT",
    "/api/users/@me/backup/segments/" <> conversation_id <> "/" <> day,
    "put backup segment",
    core.BytesBody(segment),
    transfer_meta(client, on_progress, abort)
      |> core.with_query([#("replaces", option.unwrap(replaces, "none"))]),
    fn(object) { decoding.string(object, "id") },
  )
}

/// A segment's bytes, from the signed URL its route answers.
pub fn segment(
  client: client.RestClient,
  segment_id: String,
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(BitArray, DuvetError) {
  object_request(
    client,
    "GET",
    "/api/users/@me/backup/segments/" <> segment_id,
    "get backup segment",
    core.NoBody,
    client.default_meta(client),
    signed_url,
  )
  |> result.try(fn(url) {
    signed_file(client, url, on_progress: on_progress, abort: abort)
  })
}

// ---------------------------------------------------------------------------
// K. Decryption failures
// ---------------------------------------------------------------------------

/// Counts a failure to decrypt by its [kind]: `message`, `envelope`,
/// `too_large`, `commit`, `welcome`, `segment`, `attachment` or `direct`,
/// anything else as `other`; [count] of them, one when none. No ID and no
/// content.
pub fn report_decrypt_failure(
  client: client.RestClient,
  kind: String,
  count count: Option(Int),
) -> Result(Nil, DuvetError) {
  void_request(
    client,
    "POST",
    "/api/e2e/decrypt-failures",
    "report decryption failure",
    core.JsonBody(
      json.object(
        list.append([#("kind", json.string(kind))], case count {
          Some(count) -> [#("count", json.int(count))]
          None -> []
        }),
      ),
    ),
    client.default_meta(client),
  )
}

/// The counts from [from] through [to] (YYYY-MM-DD), the last 30 days
/// without them. Staff only.
pub fn decrypt_failures(
  client: client.RestClient,
  from from: Option(String),
  to to: Option(String),
) -> Result(List(e2e.DecryptFailureCount), DuvetError) {
  objects_request(
    client,
    "GET",
    "/api/internal/e2e/decrypt-failures",
    "get decryption failures",
    client.default_meta(client)
      |> core.with_query(query([#("from", from), #("to", to)])),
    e2e.decrypt_failure_count_from_json,
  )
}

// ---------------------------------------------------------------------------
// Downloads from a signed URL
// ---------------------------------------------------------------------------

/// The file at [url], a URL the API signed: a part's or a segment's, as their
/// routes answer it, or an encrypted attachment's (`Attachment.url`). One
/// without a host is the API's.
///
/// It goes with none of the app's headers, no `Authorization`,
/// `X-Session-Token`, `X-Duvet-Client` or cookie: a redirect would carry them
/// to the storage's host. [on_progress] hears the bytes received so far and
/// their total, -1 when the answer doesn't say; it fails with an
/// `error.RequestTimeout` when the client's timeout passes without progress.
/// A refusal (a signature expired) is an `error.ApiError`, never an
/// `error.AuthError`: it says nothing of the session.
pub fn signed_file(
  client: client.RestClient,
  url: String,
  on_progress on_progress: Option(fn(Int, Int) -> Nil),
  abort abort: Option(Subject(a)),
) -> Result(BitArray, DuvetError) {
  client.signed_file(client, url, on_progress, abort)
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn conversation_path(conversation_id: String) -> String {
  conversations <> "/" <> conversation_id
}

/// The pairs that are set, in their order, as Dart leaves a null out of a
/// query.
fn query(pairs: List(#(String, Option(String)))) -> List(#(String, String)) {
  list.filter_map(pairs, fn(pair) {
    case pair.1 {
      Some(value) -> Ok(#(pair.0, value))
      None -> Error(Nil)
    }
  })
}

/// The client's meta with a transfer's progress and abort.
fn transfer_meta(
  client: client.RestClient,
  on_progress: Option(fn(Int, Int) -> Nil),
  abort: Option(Subject(a)),
) -> core.Meta(a) {
  let meta = client.default_meta(client)
  let meta = case on_progress {
    Some(on_progress) -> core.with_progress(meta, on_progress)
    None -> meta
  }
  case abort {
    Some(abort) -> core.with_abort(meta, abort)
    None -> meta
  }
}

/// A message with files, as a form: its fields in its JSON's order, a
/// reference and allowed mentions as JSON strings; then its lists' values,
/// each repeating its field; then its sealed files, each `files` named
/// `file`.
fn message_form(
  encrypted: e2e.EncryptedMessage,
  files: List(BitArray),
) -> core.Body {
  let fields =
    query([
      #("ciphertext", Some(encrypted.ciphertext)),
      #("nonce", Some(encrypted.nonce)),
      #(
        "message_reference",
        option.map(encrypted.message_reference, fn(reference) {
          json.to_string(message.message_reference_to_json(reference))
        }),
      ),
      #(
        "allowed_mentions",
        option.map(encrypted.allowed_mentions, fn(mentions) {
          json.to_string(message.allowed_mentions_to_json(mentions))
        }),
      ),
      #("sticker_attachment_id", encrypted.sticker_attachment_id),
      #("default_sticker_id", encrypted.default_sticker_id),
    ])
  let values =
    list.append(
      list.map(encrypted.mentions, fn(id) { #("mentions", id) }),
      list.map(encrypted.attachment_ids, fn(id) { #("attachment_ids", id) }),
    )
  core.FormBody(
    fields: fields,
    values: values,
    files: list.map(files, fn(bytes) {
      multipart.FilePart(field: "files", bytes: bytes, filename: "file")
    }),
  )
}

fn signed_url(object: decoding.Object) -> String {
  decoding.string(object, "url")
}

fn void_request(
  client: client.RestClient,
  method: String,
  path: String,
  action: String,
  body: core.Body,
  meta: core.Meta(a),
) -> Result(Nil, DuvetError) {
  client.request(client, method, path, action, body, meta)
  |> result.map(fn(_) { Nil })
}

/// The answer's object as [read] reads it, an `error.MalformedAnswer` when it
/// doesn't read.
fn object_request(
  client: client.RestClient,
  method: String,
  path: String,
  action: String,
  body: core.Body,
  meta: core.Meta(a),
  read: fn(decoding.Object) -> model,
) -> Result(model, DuvetError) {
  client.request(client, method, path, action, body, meta)
  |> result.try(fn(response) { answer.object(response, read) })
}

/// The answer's list of objects (null reading as none), each as [read] reads
/// it, an `error.MalformedAnswer` when it doesn't read.
fn objects_request(
  client: client.RestClient,
  method: String,
  path: String,
  action: String,
  meta: core.Meta(a),
  read: fn(decoding.Object) -> model,
) -> Result(List(model), DuvetError) {
  client.request(client, method, path, action, core.NoBody, meta)
  |> result.try(fn(response) { answer.objects(response, read) })
}
