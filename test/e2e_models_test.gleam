// End-to-end encryption's models: the answers of `http/e2e`'s routes, the
// gateway's encryption events, and the encryption fields of a conversation,
// a message and an attachment, as models_test.dart's groups
// "end-to-end encryption's answers" and "end-to-end encryption" check them.

import gleam/dict
import gleam/dynamic
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import gleeunit/should
import libduvet/gateway/events
import libduvet/gateway/feed
import libduvet/model/attachment
import libduvet/model/attachment_kind
import libduvet/model/conversation
import libduvet/model/decoding
import libduvet/model/e2e
import libduvet/model/envelope
import libduvet/model/message_type
import support/fixtures

const id = "11020202-0202-7002-8002-020202020202"

/// A message's end-to-end encryption fields, which a notice, or a message of
/// an API from before encryption, doesn't have.
const encrypted_fields = [
  "ciphertext", "seq", "sent_at", "generation", "epoch", "sender_device_id",
  "edited_at", "mentions", "history_share",
]

/// DM_MESSAGE_UPDATE's data as an API before end-to-end encryption sends it:
/// the edited message, which no fixture holds.
fn message_before_encryption() -> decoding.Object {
  parse(
    "{\"id\": \"10020202-0202-7002-8002-020202020202\",
      \"conversation_id\": \"11020202-0202-7002-8002-020202020202\",
      \"author_id\": \"11020202-0202-7002-8002-020202020202\",
      \"content\": \"edited\", \"type\": 0,
      \"created_at\": \"2026-10-22T10:00:00.123456789Z\",
      \"updated_at\": \"2026-10-22T10:00:00.123456789Z\",
      \"sticker_attachment_id\": null, \"embeds\": [],
      \"user\": {\"id\": \"11020202-0202-7002-8002-020202020202\",
        \"username\": \"ana\", \"email_verified\": false, \"alias\": null,
        \"avatar\": null, \"banner\": null, \"custom\": \"\",
        \"created_at\": \"2026-10-22T10:00:00.123456789Z\",
        \"updated_at\": \"2026-10-22T10:00:00.123456789Z\",
        \"deleted_at\": null, \"is_bot\": false, \"flags\": 0, \"badges\": 0}}",
  )
}

fn parse(text: String) -> decoding.Object {
  let assert Ok(object) =
    json.parse(text, decode.dict(decode.string, decode.dynamic))
  object
}

fn fixture_time() -> timestamp.Timestamp {
  decoding.parse_time("2026-10-22T10:00:00.123456Z", "test")
}

fn dispatch(
  type_: String,
  data: decoding.Object,
) -> envelope.GatewayEventPayload {
  let frame =
    dict.from_list([
      #("event", dynamic.string("payload")),
      #("op", dynamic.int(1)),
      #(
        "d",
        object_value(
          dict.from_list([
            #("type", dynamic.string(type_)),
            #("data", object_value(data)),
          ]),
        ),
      ),
      #("s", dynamic.int(7)),
    ])
  let assert Some(payload) = envelope.from_json(frame).d
  payload
}

fn object_value(object: decoding.Object) -> dynamic.Dynamic {
  dynamic.properties(
    dict.to_list(object)
    |> list.map(fn(pair) { #(dynamic.string(pair.0), pair.1) }),
  )
}

fn full(name: String) -> decoding.Object {
  fixtures.load(name, "full")
}

fn parses_checked(
  name: String,
  parse: fn(decoding.Object) -> a,
  check: fn(a, String) -> Nil,
) -> Nil {
  list.each(fixtures.variants(name, []), fn(pair) {
    check(parse(pair.1), pair.0)
  })
}

fn parses(name: String, parse: fn(decoding.Object) -> a) -> Nil {
  parses_checked(name, parse, fn(_, _) { Nil })
}

// ---------------------------------------------------------------------------
// End-to-end encryption's answers
// ---------------------------------------------------------------------------

fn whole_entry(entry: e2e.MlsEntry) -> Nil {
  list.each(
    [
      entry.data,
      entry.message_id,
      entry.sender_user,
      entry.sender_device,
      entry.statement,
      entry.reply_to,
    ],
    fn(field) { should.be_true(option.is_some(field)) },
  )
  should.equal(#(entry.deleted, list.length(entry.mentions)), #(True, 1))
}

pub fn e2e_config_parses_test() {
  parses_checked("e2e_config", e2e.e2e_config_from_json, fn(config, variant) {
    let object = fixtures.load("e2e_config", variant)
    should.equal(
      config.external_sender,
      decoding.optional_string(object, "external_sender"),
    )
    should.equal(
      config.min_clients,
      decoding.string_map_or_empty(object, "min_clients"),
    )
    case variant {
      "full" -> {
        should.equal(config.cutover_at, Some(fixture_time()))
        should.be_false(dict.is_empty(config.min_clients))
      }
      _ -> Nil
    }
  })
}

pub fn device_parses_test() {
  parses_checked("device", e2e.device_from_json, fn(device, variant) {
    should.equal(device.current, variant == "full")
  })
}

pub fn identity_parses_test() {
  parses_checked("identity", e2e.identity_from_json, fn(identity, variant) {
    case variant {
      "full" -> should.equal(list.length(identity.certificates), 1)
      _ -> Nil
    }
  })
}

pub fn identity_backup_parses_test() {
  parses_checked(
    "identity_backup",
    e2e.identity_backup_from_json,
    fn(backup, variant) {
      case variant {
        "full" -> {
          should.be_true(option.is_some(backup.wrapped_previous_backup_keys))
          let assert [replaced] = backup.replaced
          should.not_equal(replaced.identity_id, "")
          should.equal(replaced.replaced_at, Some(fixture_time()))
        }
        _ -> Nil
      }
    },
  )
}

pub fn mls_queue_page_parses_test() {
  parses_checked("mls_queue_page", e2e.queue_page_from_json, fn(page, variant) {
    case variant {
      "full" -> {
        let assert [entry] = page.entries
        whole_entry(entry)
      }
      _ -> Nil
    }
  })
}

pub fn member_added_parses_test() {
  parses_checked("member_added", e2e.member_added_from_json, fn(added, variant) {
    case variant {
      "full" -> {
        should.be_true(option.is_some(added.member.user))
        should.be_true(option.is_some(added.member.status_id))
        should.be_true(option.is_some(added.member.client_status))
        should.be_true(option.is_some(added.commit.welcome_seq))
      }
      _ -> Nil
    }
  })
}

pub fn edited_and_deleted_messages_parse_test() {
  parses_checked(
    "edited_message",
    e2e.message_edited_from_json,
    fn(edited, variant) {
      case variant {
        "full" -> whole_entry(edited.entry)
        _ -> Nil
      }
    },
  )
  parses_checked(
    "deleted_message",
    e2e.message_deleted_from_json,
    fn(deleted, variant) {
      case variant {
        "full" -> whole_entry(deleted.entry)
        _ -> Nil
      }
    },
  )
}

pub fn inbox_backup_and_failure_rows_parse_test() {
  parses("inbox_message_row", e2e.inbox_message_from_json)
  parses("backup_segment_row", e2e.backup_segment_from_json)
  parses("decrypt_failure_row", e2e.decrypt_failure_count_from_json)
}

// ---------------------------------------------------------------------------
// End-to-end encryption
// ---------------------------------------------------------------------------

pub fn each_event_is_its_own_with_its_data_test() {
  let assert envelope.MlsCommitPayloadEvent(commit) =
    dispatch("MLS_COMMIT", full("mls_commit_event"))
  should.equal(#(commit.conversation_id, commit.generation, commit.epoch), #(
    "10020202-0202-7002-8002-020202020202",
    2,
    2,
  ))
  let entry = commit.entry
  should.equal(
    #(
      entry.seq,
      entry.kind,
      entry.data,
      entry.sent_at,
      entry.generation,
      entry.epoch,
    ),
    #(2, "s-string", Some("Ag=="), 2, 2, 2),
  )
  should.equal(
    #(
      entry.message_id,
      entry.sender_user,
      entry.sender_device,
      entry.statement,
      entry.deleted,
      entry.reply_to,
    ),
    #(Some(id), Some(id), Some(id), Some("Ag=="), True, Some(id)),
  )
  should.equal(entry.mentions, [id])

  let assert envelope.MlsProposalPayloadEvent(proposal) =
    dispatch("MLS_PROPOSAL", full("mls_commit_event"))
  should.equal(proposal.entry.seq, 2)

  let assert envelope.MlsWelcomePayloadEvent(welcome) =
    dispatch("MLS_WELCOME", full("mls_welcome_event"))
  should.equal(welcome.devices, [id])
  should.equal(welcome.entry.data, Some("Ag=="))

  let assert envelope.DeviceMessagePayloadEvent(device_message) =
    dispatch("DEVICE_MESSAGE", full("device_message_event"))
  should.equal(#(device_message.device_id, device_message.id), #(
    "10020202-0202-7002-8002-020202020202",
    "10020202-0202-7002-8002-020202020202",
  ))

  let assert envelope.KeyPackagesLowPayloadEvent(low) =
    dispatch("KEY_PACKAGES_LOW", full("key_packages_low_event"))
  should.equal(low.remaining, 2)

  let assert envelope.DeviceAddedEvent(added) =
    dispatch("DEVICE_ADD", full("device_add_event"))
  let at = fixture_time()
  should.equal(
    #(
      added.name,
      added.client,
      added.listed,
      added.created_at,
      added.last_seen_at,
    ),
    #("s-string", "s-string", True, at, at),
  )

  let assert envelope.DeviceRemovedEvent(removed) =
    dispatch("DEVICE_REMOVE", full("device_remove_event"))
  should.equal(removed.device_id, "10020202-0202-7002-8002-020202020202")

  let assert envelope.IdentityUpdatedEvent(identity) =
    dispatch("IDENTITY_UPDATE", full("identity_update_event"))
  should.equal(#(identity.identity_key, identity.device_list_version), #(
    "Ag==",
    2,
  ))

  let assert envelope.HistoryShareCreatedEvent(share) =
    dispatch("HISTORY_SHARE_CREATE", full("history_share_create_event"))
  should.equal(
    #(share.kind, share.range, share.starts_at, share.size, share.parts),
    #("s-string", Some("s-string"), at, 2, 2),
  )
  // A catch-up has no range.
  let assert envelope.HistoryShareCreatedEvent(catch_up) =
    dispatch(
      "HISTORY_SHARE_CREATE",
      fixtures.load("history_share_create_event", "nulls"),
    )
  should.equal(catch_up.range, None)
}

pub fn an_entry_past_16_kib_comes_without_its_data_test() {
  list.each(["nulls", "partial"], fn(variant) {
    let assert envelope.MlsCommitPayloadEvent(commit) =
      dispatch("MLS_COMMIT", fixtures.load("mls_commit_event", variant))
    let entry = commit.entry
    should.equal(
      #(entry.data, entry.deleted, entry.message_id, entry.statement),
      #(None, False, None, None),
    )
    should.equal(entry.mentions, [])
  })
}

pub fn dm_message_update_an_edit_is_its_entry_a_message_as_before_test() {
  let assert envelope.DMMessageEditedEvent(edit) =
    dispatch("DM_MESSAGE_UPDATE", full("dm_message_edit_event"))
  should.equal(
    #(edit.id, edit.conversation_id, edit.edited_at, edit.entry.data),
    #(
      "10020202-0202-7002-8002-020202020202",
      "10020202-0202-7002-8002-020202020202",
      fixture_time(),
      Some("Ag=="),
    ),
  )
  // An API from before end-to-end encryption sends the message, with no
  // entry.
  let assert envelope.DMMessageUpdatedEvent(before) =
    dispatch("DM_MESSAGE_UPDATE", message_before_encryption())
  should.equal(before.content, Some("edited"))
}

pub fn dm_message_update_the_message_from_before_encryption_test() {
  let edited =
    conversation.direct_message_from_json(message_before_encryption())
  should.equal(
    #(
      edited.content,
      option.map(edited.user, fn(user) { user.username }),
      edited.ciphertext,
    ),
    #(Some("edited"), Some("ana"), None),
  )
  // Its nullable fields null, and no user.
  let bare =
    message_before_encryption()
    |> dict.insert("conversation_id", dynamic.nil())
    |> dict.insert("content", dynamic.nil())
    |> dict.delete("user")
    |> conversation.direct_message_from_json
  should.equal(#(bare.conversation_id, bare.content, bare.user), #(
    None,
    None,
    None,
  ))
}

pub fn dm_message_delete_an_encrypted_messages_tombstone_test() {
  let assert envelope.DMMessageDeletedEvent(tombstone) =
    dispatch(
      "DM_MESSAGE_DELETE",
      parse(
        "{\"id\": \"m1\", \"conversation_id\": \"c1\",
          \"entry\": {\"seq\": 9, \"kind\": \"delete\", \"data\": \"AQI=\",
            \"sent_at\": 1764000000000, \"generation\": 0, \"epoch\": 3,
            \"message_id\": \"m1\", \"sender_user\": \"u1\",
            \"sender_device\": \"d1\"}}",
      ),
    )
  let assert Some(entry) = tombstone.entry
  should.equal(#(entry.kind, entry.seq, entry.message_id), #(
    "delete",
    9,
    Some("m1"),
  ))
  // A notice's deletion has none.
  let assert envelope.DMMessageDeletedEvent(notice) =
    dispatch(
      "DM_MESSAGE_DELETE",
      dict.delete(full("dm_message_delete_event"), "entry"),
    )
  should.equal(notice.entry, None)
}

/// A message of DM_MESSAGE_CREATE and of a conversation's history.
fn encrypted() -> decoding.Object {
  let nulls = fixtures.load("dm_message_create", "nulls")
  dict.merge(
    nulls,
    parse(
      "{\"author_id\": \"u1\", \"content\": null, \"ciphertext\": \"AAEC\",
        \"seq\": 12, \"sent_at\": 1764000000123, \"generation\": 1,
        \"epoch\": 4, \"sender_device_id\": \"d1\",
        \"edited_at\": \"2026-11-25T10:00:00.5Z\",
        \"mentions\": [\"u2\", \"u3\"], \"nonce\": \"n1\"}",
    ),
  )
}

pub fn an_encrypted_messages_fields_a_notice_has_none_test() {
  let message = conversation.direct_message_from_json(encrypted())
  should.equal(
    #(
      message.ciphertext,
      message.seq,
      message.sent_at,
      message.generation,
      message.epoch,
      message.sender_device_id,
      message.edited_at,
      message.nonce,
    ),
    #(
      Some("AAEC"),
      Some(12),
      Some(1_764_000_000_123),
      Some(1),
      Some(4),
      Some("d1"),
      Some(decoding.parse_time("2026-11-25T10:00:00.500Z", "test")),
      Some("n1"),
    ),
  )
  should.equal(message.mentions, ["u2", "u3"])
  // The API leaves them out of a notice, as an API from before them does.
  let notice =
    list.fold(
      encrypted_fields,
      dict.insert(full("dm_message_create"), "type", dynamic.int(2)),
      dict.delete,
    )
    |> conversation.direct_message_from_json
  should.equal(
    #(
      notice.ciphertext,
      notice.seq,
      notice.sent_at,
      notice.generation,
      notice.epoch,
      notice.sender_device_id,
      notice.edited_at,
      notice.history_share,
    ),
    #(None, None, None, None, None, None, None, None),
  )
  should.equal(notice.mentions, [])
}

pub fn a_history_shares_notice_with_whom_and_how_far_back_test() {
  let notice =
    fixtures.load("dm_message_create", "nulls")
    |> dict.merge(parse(
      "{\"author_id\": \"u1\", \"type\": 4,
        \"history_share\": {\"to_user_id\": \"u2\", \"range\": \"week\"}}",
    ))
    |> conversation.direct_message_from_json
  should.equal(notice.type_, message_type.history_share)
  should.equal(
    notice.history_share,
    Some(conversation.ShareNotice(to_user_id: "u2", range: "week")),
  )
}

pub fn a_messages_default_sticker_test() {
  let assert [#(_, full), #(_, nulls), _] =
    fixtures.variants("dm_message_create", ["author_id"])
  should.equal(
    conversation.direct_message_from_json(full).default_sticker_id,
    Some("s-string"),
  )
  should.equal(
    conversation.direct_message_from_json(nulls).default_sticker_id,
    None,
  )
}

pub fn a_conversations_group_and_whether_its_from_before_encryption_test() {
  let object =
    full("conversation")
    |> dict.merge(parse(
      "{\"legacy\": true, \"mls\": {\"generation\": 1, \"epoch\": 7,
        \"last_seq\": 40, \"floor_seq\": 2, \"joined_seq\": 31}}",
    ))
  let group = conversation.conversation_from_json(object)
  should.be_true(group.legacy)
  should.equal(
    group.mls,
    Some(conversation.ConversationGroup(
      generation: 1,
      epoch: 7,
      last_seq: 40,
      floor_seq: 2,
      joined_seq: Some(31),
    )),
  )
  // An event's: a new conversation, without a group; and a device that has
  // no leaf in it.
  let bare =
    object
    |> dict.insert("legacy", dynamic.bool(False))
    |> dict.insert("mls", dynamic.nil())
    |> conversation.conversation_from_json
  should.equal(#(bare.legacy, bare.mls), #(False, None))
  let outside =
    object
    |> dict.merge(parse(
      "{\"mls\": {\"generation\": 1, \"epoch\": 7, \"last_seq\": 40,
        \"floor_seq\": 2, \"joined_seq\": null}}",
    ))
    |> conversation.conversation_from_json
  should.equal(option.then(outside.mls, fn(mls) { mls.joined_seq }), None)
  // An API from before end-to-end encryption says neither.
  let older =
    full("conversation")
    |> dict.delete("legacy")
    |> dict.delete("mls")
    |> conversation.conversation_from_json
  should.equal(#(older.legacy, older.mls), #(False, None))
}

pub fn an_attachments_kind_an_encrypted_file_or_a_file_as_before_test() {
  let object = full("attachment")
  should.equal(
    attachment.from_json(dict.insert(object, "kind", dynamic.int(1))).kind,
    attachment_kind.encrypted_file,
  )
  should.equal(
    attachment.from_json(dict.delete(object, "kind")).kind,
    attachment_kind.file,
  )
}

pub fn the_events_come_on_their_own_waiters_test() {
  let sent = [
    dispatch("MLS_COMMIT", full("mls_commit_event")),
    dispatch("MLS_PROPOSAL", full("mls_commit_event")),
    dispatch("MLS_WELCOME", full("mls_welcome_event")),
    dispatch("DEVICE_MESSAGE", full("device_message_event")),
    dispatch("KEY_PACKAGES_LOW", full("key_packages_low_event")),
    dispatch("DEVICE_ADD", full("device_add_event")),
    dispatch("DEVICE_REMOVE", full("device_remove_event")),
    dispatch("IDENTITY_UPDATE", full("identity_update_event")),
    dispatch("HISTORY_SHARE_CREATE", full("history_share_create_event")),
    // A message from before end-to-end encryption first: it isn't an edit's
    // entry, and the edit's waiter passes it by.
    dispatch("DM_MESSAGE_UPDATE", message_before_encryption()),
    dispatch("DM_MESSAGE_UPDATE", full("dm_message_edit_event")),
  ]
  let listener = fn() {
    let subject = process.new_subject()
    list.each(sent, fn(payload) { process.send(subject, feed.Payload(payload)) })
    subject
  }
  let assert [
    envelope.MlsCommitPayloadEvent(commit),
    envelope.MlsProposalPayloadEvent(proposal),
    envelope.MlsWelcomePayloadEvent(welcome),
    envelope.DeviceMessagePayloadEvent(device_message),
    envelope.KeyPackagesLowPayloadEvent(low),
    envelope.DeviceAddedEvent(added),
    envelope.DeviceRemovedEvent(removed),
    envelope.IdentityUpdatedEvent(identity),
    envelope.HistoryShareCreatedEvent(share),
    _,
    envelope.DMMessageEditedEvent(edit),
  ] = sent
  should.equal(events.await_mls_commit(listener(), 100), Ok(commit))
  should.equal(events.await_mls_proposal(listener(), 100), Ok(proposal))
  should.equal(events.await_mls_welcome(listener(), 100), Ok(welcome))
  should.equal(events.await_device_message(listener(), 100), Ok(device_message))
  should.equal(events.await_key_packages_low(listener(), 100), Ok(low))
  should.equal(events.await_device_add(listener(), 100), Ok(added))
  should.equal(events.await_device_remove(listener(), 100), Ok(removed))
  should.equal(events.await_identity_update(listener(), 100), Ok(identity))
  should.equal(events.await_history_share_create(listener(), 100), Ok(share))
  should.equal(events.await_dm_edit(listener(), 100), Ok(edit))
}
