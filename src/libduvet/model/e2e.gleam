//// End-to-end encryption: the objects `http/e2e`'s routes send and answer,
//// and the gateway's encryption events. Binary fields are standard base64,
//// padded, as the API sends them and the core takes them.
////
//// A conversation's group ([conversation.ConversationGroup]) and a history
//// share's notice ([conversation.ShareNotice]) are in `model/conversation`,
//// beside the conversation and the message that carry them, as this module
//// imports that one.

import gleam/dict.{type Dict}
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}
import libduvet/model/conversation
import libduvet/model/decoding
import libduvet/model/encoding
import libduvet/model/message

// ---------------------------------------------------------------------------
// The configuration
// ---------------------------------------------------------------------------

/// What a client needs of end-to-end encryption before it reads or writes a
/// conversation (`GET /api/e2e`).
pub type E2eConfig {
  E2eConfig(
    /// The public key the API signs its proposals to remove a device from a
    /// group with: the engine keeps the first it sees. None on an API without
    /// one, which makes no group.
    external_sender: Option(String),
    /// When the conversations from before end-to-end encryption lost their
    /// messages; none before the cutover.
    cutover_at: Option(Timestamp),
    /// Whether the conversations' writes are paused (`error.Paused`).
    paused: Bool,
    /// The lowest version with end-to-end encryption, by platform
    /// (`android`: `1.1.0`): a platform it doesn't name has none yet.
    min_clients: Dict(String, String),
    limits: E2eLimits,
  )
}

pub fn e2e_config_from_json(object: decoding.Object) -> E2eConfig {
  E2eConfig(
    external_sender: decoding.optional_string(object, "external_sender"),
    cutover_at: decoding.optional_time(object, "cutover_at"),
    paused: decoding.bool(object, "paused"),
    min_clients: decoding.string_map_or_empty(object, "min_clients"),
    limits: e2e_limits_from_json(decoding.object(object, "limits")),
  )
}

/// The limits a client builds what it sends to: sizes in bytes, and counts.
pub type E2eLimits {
  E2eLimits(
    ciphertext_bytes: Int,
    key_packages: Int,
    last_resort_key_packages: Int,
    key_package_bytes: Int,
    inbox_message_bytes: Int,
    history_share_parts: Int,
    history_share_part_bytes: Int,
    group_members: Int,
    listed_devices: Int,
    commit_bytes: Int,
    welcome_bytes: Int,
    group_info_bytes: Int,
    encrypted_identity_bytes: Int,
    wrapped_backup_key_bytes: Int,
    wrapped_previous_backup_keys_bytes: Int,
    certificate_bytes: Int,
    device_list_bytes: Int,
    /// How many epochs behind its group a message may be made.
    epochs_behind: Int,
  )
}

pub fn e2e_limits_from_json(object: decoding.Object) -> E2eLimits {
  E2eLimits(
    ciphertext_bytes: decoding.int(object, "ciphertext_bytes"),
    key_packages: decoding.int(object, "key_packages"),
    last_resort_key_packages: decoding.int(object, "last_resort_key_packages"),
    key_package_bytes: decoding.int(object, "key_package_bytes"),
    inbox_message_bytes: decoding.int(object, "inbox_message_bytes"),
    history_share_parts: decoding.int(object, "history_share_parts"),
    history_share_part_bytes: decoding.int(object, "history_share_part_bytes"),
    group_members: decoding.int(object, "group_members"),
    listed_devices: decoding.int(object, "listed_devices"),
    commit_bytes: decoding.int(object, "commit_bytes"),
    welcome_bytes: decoding.int(object, "welcome_bytes"),
    group_info_bytes: decoding.int(object, "group_info_bytes"),
    encrypted_identity_bytes: decoding.int(object, "encrypted_identity_bytes"),
    wrapped_backup_key_bytes: decoding.int(object, "wrapped_backup_key_bytes"),
    wrapped_previous_backup_keys_bytes: decoding.int(
      object,
      "wrapped_previous_backup_keys_bytes",
    ),
    certificate_bytes: decoding.int(object, "certificate_bytes"),
    device_list_bytes: decoding.int(object, "device_list_bytes"),
    epochs_behind: decoding.int(object, "epochs_behind"),
  )
}

// ---------------------------------------------------------------------------
// Devices
// ---------------------------------------------------------------------------

/// A device of the user's, as DEVICE_ADD gives it to every session of theirs.
pub type UserDevice {
  UserDevice(
    id: String,
    name: String,
    /// What registered it, as its `X-Duvet-Client` said (`android/1.1.0`).
    client: String,
    /// On the user's signed device list.
    listed: Bool,
    created_at: Timestamp,
    last_seen_at: Timestamp,
  )
}

pub fn user_device_from_json(object: decoding.Object) -> UserDevice {
  UserDevice(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    client: decoding.string(object, "client"),
    listed: decoding.bool(object, "listed"),
    created_at: decoding.time(object, "created_at"),
    last_seen_at: decoding.time(object, "last_seen_at"),
  )
}

/// A device of the user's as the list of them gives it: a [UserDevice]'s
/// fields, and [current] when it's the one the request's session is bound to.
pub type Device {
  Device(
    id: String,
    name: String,
    /// What registered it, as its `X-Duvet-Client` said (`android/1.1.0`).
    client: String,
    /// On the user's signed device list.
    listed: Bool,
    created_at: Timestamp,
    last_seen_at: Timestamp,
    current: Bool,
  )
}

pub fn device_from_json(object: decoding.Object) -> Device {
  Device(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    client: decoding.string(object, "client"),
    listed: decoding.bool(object, "listed"),
    created_at: decoding.time(object, "created_at"),
    last_seen_at: decoding.time(object, "last_seen_at"),
    current: decoding.bool_or(object, "current", False),
  )
}

/// A device's registration: its ID (the core's), its name (64 characters at
/// most), its keys and its proof, which its signature key signs over the
/// session's challenge.
pub type DeviceRegistration {
  DeviceRegistration(
    device_id: String,
    name: String,
    signature_key: String,
    hpke_key: String,
    proof: String,
  )
}

pub fn device_registration_to_json(device: DeviceRegistration) -> json.Json {
  json.object([
    #("device_id", json.string(device.device_id)),
    #("name", json.string(device.name)),
    #("signature_key", json.string(device.signature_key)),
    #("hpke_key", json.string(device.hpke_key)),
    #("proof", json.string(device.proof)),
  ])
}

// ---------------------------------------------------------------------------
// The identity and its device list
// ---------------------------------------------------------------------------

/// What `PUT …/identity` publishes: the identity, its device list and this
/// device's certificate, both signed by it, and what the API keeps for the
/// user's recovery. [replaces] is the identity key it replaces, none for the
/// first; a rotation brings a [transfers] for each other device that stays,
/// and starting over sets [reset]. [identity_upload] makes one with none of
/// the optional parts.
pub type IdentityUpload {
  IdentityUpload(
    identity_key: String,
    device_list: String,
    certificate: String,
    encrypted_identity: String,
    wrapped_backup_key: String,
    wrapped_previous_backup_keys: Option(String),
    replaces: Option(String),
    reset: Bool,
    transfers: List(IdentityTransfer),
  )
}

/// An [IdentityUpload] with no previous backup keys, nothing it replaces, no
/// reset and no transfers: a user's first identity.
pub fn identity_upload(
  identity_key identity_key: String,
  device_list device_list: String,
  certificate certificate: String,
  encrypted_identity encrypted_identity: String,
  wrapped_backup_key wrapped_backup_key: String,
) -> IdentityUpload {
  IdentityUpload(
    identity_key: identity_key,
    device_list: device_list,
    certificate: certificate,
    encrypted_identity: encrypted_identity,
    wrapped_backup_key: wrapped_backup_key,
    wrapped_previous_backup_keys: None,
    replaces: None,
    reset: False,
    transfers: [],
  )
}

/// Its JSON: `replaces` always (null for the first identity), the previous
/// backup keys only when set, `reset` only when true, `transfers` only when
/// there are some.
pub fn identity_upload_to_json(identity: IdentityUpload) -> json.Json {
  json.object(
    encoding.present([
      Some(#("identity_key", json.string(identity.identity_key))),
      Some(#("device_list", json.string(identity.device_list))),
      Some(#("certificate", json.string(identity.certificate))),
      Some(#("encrypted_identity", json.string(identity.encrypted_identity))),
      Some(#("wrapped_backup_key", json.string(identity.wrapped_backup_key))),
      encoding.optional_string(
        "wrapped_previous_backup_keys",
        identity.wrapped_previous_backup_keys,
      ),
      Some(#("replaces", json.nullable(identity.replaces, json.string))),
      case identity.reset {
        True -> Some(#("reset", json.bool(True)))
        False -> None
      },
      case identity.transfers {
        [] -> None
        transfers ->
          Some(#("transfers", json.array(transfers, identity_transfer_to_json)))
      },
    ]),
  )
}

/// A rotation's for a device that stays: its certificate from the new
/// identity, and the transfer sealed to it, which goes to its inbox.
pub type IdentityTransfer {
  IdentityTransfer(device_id: String, certificate: String, message: String)
}

pub fn identity_transfer_to_json(transfer: IdentityTransfer) -> json.Json {
  json.object([
    #("device_id", json.string(transfer.device_id)),
    #("certificate", json.string(transfer.certificate)),
    #("message", json.string(transfer.message)),
  ])
}

/// What publishing an identity answers. Its 409 is `error.IdentityChanged`.
pub type IdentityPublished {
  IdentityPublished(identity_id: String, device_list_version: Int)
}

pub fn identity_published_from_json(
  object: decoding.Object,
) -> IdentityPublished {
  IdentityPublished(
    identity_id: decoding.string(object, "identity_id"),
    device_list_version: decoding.int(object, "device_list_version"),
  )
}

/// `PUT …/device-list`: the list, the version it was signed on top of, and
/// this device's certificate when the list brings it. Its 409 is
/// `error.DeviceListChanged`.
pub type DeviceListUpload {
  DeviceListUpload(
    device_list: String,
    base_version: Int,
    certificate: Option(String),
  )
}

pub fn device_list_upload_to_json(list: DeviceListUpload) -> json.Json {
  json.object(
    encoding.present([
      Some(#("device_list", json.string(list.device_list))),
      Some(#("base_version", json.int(list.base_version))),
      encoding.optional_string("certificate", list.certificate),
    ]),
  )
}

/// A user's identity, as the core's observe_user takes it: its key, their
/// device list and its version, and the listed devices' certificates.
pub type Identity {
  Identity(
    user_id: String,
    identity_key: String,
    device_list: String,
    device_list_version: Int,
    certificates: List(String),
    /// False when no listed device of theirs connected lately.
    active: Bool,
    /// When this identity took the place of the one before.
    changed_at: Timestamp,
  )
}

pub fn identity_from_json(object: decoding.Object) -> Identity {
  Identity(
    user_id: decoding.string(object, "user_id"),
    identity_key: decoding.string(object, "identity_key"),
    device_list: decoding.string(object, "device_list"),
    device_list_version: decoding.int(object, "device_list_version"),
    certificates: decoding.string_list_or_empty(object, "certificates"),
    active: decoding.bool(object, "active"),
    changed_at: decoding.time(object, "changed_at"),
  )
}

/// What the core's recover takes of an identity of the user's, and the
/// identities starting over replaced whose backups are still kept.
pub type IdentityBackup {
  IdentityBackup(
    identity_key: String,
    device_list: String,
    encrypted_identity: String,
    wrapped_backup_key: String,
    /// The backup keys from before a rotation; none until one.
    wrapped_previous_backup_keys: Option(String),
    /// The identities starting over replaced whose backups are still kept,
    /// the latest first: `e2e.identity_backup(identity: Some(…))` reads one's.
    replaced: List(ReplacedIdentity),
  )
}

pub fn identity_backup_from_json(object: decoding.Object) -> IdentityBackup {
  IdentityBackup(
    identity_key: decoding.string(object, "identity_key"),
    device_list: decoding.string(object, "device_list"),
    encrypted_identity: decoding.string(object, "encrypted_identity"),
    wrapped_backup_key: decoding.string(object, "wrapped_backup_key"),
    wrapped_previous_backup_keys: decoding.optional_string(
      object,
      "wrapped_previous_backup_keys",
    ),
    replaced: decoding.objects_or_empty(
      object,
      "replaced",
      replaced_identity_from_json,
    ),
  )
}

/// An identity starting over replaced, whose backup is still kept.
pub type ReplacedIdentity {
  ReplacedIdentity(identity_id: String, replaced_at: Option(Timestamp))
}

pub fn replaced_identity_from_json(
  object: decoding.Object,
) -> ReplacedIdentity {
  ReplacedIdentity(
    identity_id: decoding.string(object, "identity_id"),
    replaced_at: decoding.optional_time(object, "replaced_at"),
  )
}

// ---------------------------------------------------------------------------
// Key packages
// ---------------------------------------------------------------------------

/// A key package as the core's key_packages makes it: its ID, the key
/// package, when it expires (Unix milliseconds), and whether it's the one of
/// last resort.
pub type KeyPackageUpload {
  KeyPackageUpload(id: String, data: String, expires_at: Int, last_resort: Bool)
}

pub fn key_package_upload_to_json(key_package: KeyPackageUpload) -> json.Json {
  json.object([
    #("id", json.string(key_package.id)),
    #("data", json.string(key_package.data)),
    #("expires_at", json.int(key_package.expires_at)),
    #("last_resort", json.bool(key_package.last_resort)),
  ])
}

/// A key package a claim hands out, for one listed device of the user.
pub type ClaimedKeyPackage {
  ClaimedKeyPackage(device_id: String, data: String)
}

pub fn claimed_key_package_from_json(
  object: decoding.Object,
) -> ClaimedKeyPackage {
  ClaimedKeyPackage(
    device_id: decoding.string(object, "device_id"),
    data: decoding.string(object, "data"),
  )
}

// ---------------------------------------------------------------------------
// A conversation's group
// ---------------------------------------------------------------------------

/// What a member's device joins a conversation's group by, with an external
/// commit.
pub type MlsGroupInfo {
  MlsGroupInfo(generation: Int, epoch: Int, group_info: String)
}

pub fn mls_group_info_from_json(object: decoding.Object) -> MlsGroupInfo {
  MlsGroupInfo(
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    group_info: decoding.string(object, "group_info"),
  )
}

/// A commit as the core makes it, with the group info of the epoch it makes;
/// a group's creation adds epoch 0's group info and its welcome.
pub type Commit {
  Commit(
    generation: Int,
    epoch: Int,
    commit: String,
    group_info: String,
    initial_group_info: Option(String),
    welcome: Option(String),
  )
}

pub fn commit_to_json(commit: Commit) -> json.Json {
  json.object(commit_entries(commit))
}

/// A commit's fields, which an addition sends after the user's ID.
pub fn commit_entries(commit: Commit) -> List(#(String, json.Json)) {
  encoding.present([
    Some(#("generation", json.int(commit.generation))),
    Some(#("epoch", json.int(commit.epoch))),
    Some(#("commit", json.string(commit.commit))),
    Some(#("group_info", json.string(commit.group_info))),
    encoding.optional_string("initial_group_info", commit.initial_group_info),
    encoding.optional_string("welcome", commit.welcome),
  ])
}

/// A commit the API took: its number, the group's generation and epoch after
/// it, and its welcome's number. A commit another took the epoch of is an
/// `error.EpochTaken`; one the validator refused, an `error.CommitRefused`.
pub type CommitTaken {
  CommitTaken(seq: Int, generation: Int, epoch: Int, welcome_seq: Option(Int))
}

pub fn commit_taken_from_json(object: decoding.Object) -> CommitTaken {
  CommitTaken(
    seq: decoding.int(object, "seq"),
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    welcome_seq: decoding.optional_int(object, "welcome_seq"),
  )
}

/// An entry of a conversation's queue, what the core's apply takes: its
/// number, its [kind] (commit, welcome, proposal, message, edit or delete)
/// and its MLS message, when the API took it (Unix milliseconds), the
/// group's generation and epoch it's of, and who sent it, but for the API's
/// own proposals, which carry the [statement] of whoever left. A message's,
/// an edit's and a deletion's [message_id] is the message's; a message's also
/// says whom it [mentions] and what it replies to.
pub type MlsEntry {
  MlsEntry(
    seq: Int,
    kind: String,
    /// None in an event's entry past 16 KiB, which the queue gives whole; none
    /// or empty in one [deleted], whose bytes are gone.
    data: Option(String),
    sent_at: Int,
    generation: Int,
    epoch: Int,
    message_id: Option(String),
    sender_user: Option(String),
    sender_device: Option(String),
    statement: Option(String),
    /// A deleted message, or an edit of one: not a failure to decrypt.
    deleted: Bool,
    mentions: List(String),
    reply_to: Option(String),
  )
}

pub fn mls_entry_from_json(object: decoding.Object) -> MlsEntry {
  MlsEntry(
    seq: decoding.int(object, "seq"),
    kind: decoding.string(object, "kind"),
    data: decoding.optional_string(object, "data"),
    sent_at: decoding.int(object, "sent_at"),
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    message_id: decoding.optional_string(object, "message_id"),
    sender_user: decoding.optional_string(object, "sender_user"),
    sender_device: decoding.optional_string(object, "sender_device"),
    statement: decoding.optional_string(object, "statement"),
    deleted: decoding.bool_or(object, "deleted", False),
    mentions: decoding.string_list_or_empty(object, "mentions"),
    reply_to: decoding.optional_string(object, "reply_to"),
  )
}

/// A page of a conversation's queue, and the group as it was when its
/// entries were read. A read from below [floor_seq] is a 410 (`queue
/// expired`): the device joins again by external commit.
pub type QueuePage {
  QueuePage(
    entries: List(MlsEntry),
    last_seq: Int,
    floor_seq: Int,
    generation: Int,
    epoch: Int,
  )
}

pub fn queue_page_from_json(object: decoding.Object) -> QueuePage {
  QueuePage(
    entries: decoding.objects_or_empty(object, "entries", mls_entry_from_json),
    last_seq: decoding.int(object, "last_seq"),
    floor_seq: decoding.int(object, "floor_seq"),
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
  )
}

/// An addition's answer: the member, as the conversations list gives them,
/// and the commit that added them. (Dart's `MemberAdded` extends
/// `ConversationMember`; here the member is a field.)
pub type MemberAdded {
  MemberAdded(member: conversation.ConversationMember, commit: CommitTaken)
}

pub fn member_added_from_json(object: decoding.Object) -> MemberAdded {
  MemberAdded(
    member: conversation.conversation_member_from_json(object),
    commit: commit_taken_from_json(decoding.object(object, "commit")),
  )
}

// ---------------------------------------------------------------------------
// Messages
// ---------------------------------------------------------------------------

/// An encrypted message as a device sends it: its MLS message, its nonce (a
/// UUIDv4 in text), whom it mentions, what it replies to, its sticker (a
/// Space's, [sticker_attachment_id], or a default one, [default_sticker_id]:
/// in the clear, beside the empty envelope of a sticker's message), and the
/// IDs its files go up with, in their order. A message has one sticker at
/// most. [encrypted_message] makes one with none of the optional parts.
pub type EncryptedMessage {
  EncryptedMessage(
    ciphertext: String,
    nonce: String,
    mentions: List(String),
    message_reference: Option(message.MessageReference),
    allowed_mentions: Option(message.AllowedMentions),
    sticker_attachment_id: Option(String),
    default_sticker_id: Option(String),
    attachment_ids: List(String),
  )
}

/// An [EncryptedMessage] of [ciphertext] and [nonce] alone: no mentions,
/// reference, sticker or files.
pub fn encrypted_message(
  ciphertext ciphertext: String,
  nonce nonce: String,
) -> EncryptedMessage {
  EncryptedMessage(
    ciphertext: ciphertext,
    nonce: nonce,
    mentions: [],
    message_reference: None,
    allowed_mentions: None,
    sticker_attachment_id: None,
    default_sticker_id: None,
    attachment_ids: [],
  )
}

/// Its JSON: the lists only when they have something, the rest only when set.
pub fn encrypted_message_to_json(message: EncryptedMessage) -> json.Json {
  json.object(
    encoding.present([
      Some(#("ciphertext", json.string(message.ciphertext))),
      Some(#("nonce", json.string(message.nonce))),
      case message.mentions {
        [] -> None
        mentions -> Some(#("mentions", json.array(mentions, json.string)))
      },
      encoding.optional_json(
        "message_reference",
        message.message_reference,
        message.message_reference_to_json,
      ),
      encoding.optional_json(
        "allowed_mentions",
        message.allowed_mentions,
        message.allowed_mentions_to_json,
      ),
      encoding.optional_string(
        "sticker_attachment_id",
        message.sticker_attachment_id,
      ),
      encoding.optional_string("default_sticker_id", message.default_sticker_id),
      case message.attachment_ids {
        [] -> None
        ids -> Some(#("attachment_ids", json.array(ids, json.string)))
      },
    ]),
  )
}

/// An edit's answer: when, and its entry, which the core applies.
pub type MessageEdited {
  MessageEdited(id: String, edited_at: Timestamp, entry: MlsEntry)
}

pub fn message_edited_from_json(object: decoding.Object) -> MessageEdited {
  MessageEdited(
    id: decoding.string(object, "id"),
    edited_at: decoding.time(object, "edited_at"),
    entry: mls_entry_from_json(decoding.object(object, "entry")),
  )
}

/// A deletion's answer: its tombstone's entry.
pub type MessageDeleted {
  MessageDeleted(id: String, entry: MlsEntry)
}

pub fn message_deleted_from_json(object: decoding.Object) -> MessageDeleted {
  MessageDeleted(
    id: decoding.string(object, "id"),
    entry: mls_entry_from_json(decoding.object(object, "entry")),
  )
}

// ---------------------------------------------------------------------------
// The inbox between devices
// ---------------------------------------------------------------------------

/// A message in this device's inbox, from another device, which the API
/// never opened.
pub type InboxMessage {
  InboxMessage(
    id: String,
    from_user_id: String,
    from_device_id: String,
    message: String,
    created_at: Timestamp,
  )
}

pub fn inbox_message_from_json(object: decoding.Object) -> InboxMessage {
  InboxMessage(
    id: decoding.string(object, "id"),
    from_user_id: decoding.string(object, "from_user_id"),
    from_device_id: decoding.string(object, "from_device_id"),
    message: decoding.string(object, "message"),
    created_at: decoding.time(object, "created_at"),
  )
}

// ---------------------------------------------------------------------------
// Shared history
// ---------------------------------------------------------------------------

/// A shared history package going up: its recipient, its [kind] (share or
/// catch_up), how far back a share goes (day, week, month or all; none for a
/// catch-up), the time from which it holds every message, and its parts'
/// bytes together and how many they are, as the core cut it.
pub type HistoryShareUpload {
  HistoryShareUpload(
    to_user_id: String,
    kind: String,
    range: Option(String),
    starts_at: Timestamp,
    size: Int,
    parts: Int,
  )
}

/// Its JSON: `starts_at` in UTC as Dart writes it, `range` only when set.
pub fn history_share_upload_to_json(share: HistoryShareUpload) -> json.Json {
  json.object(
    encoding.present([
      Some(#("to_user_id", json.string(share.to_user_id))),
      Some(#("kind", json.string(share.kind))),
      encoding.optional_string("range", share.range),
      Some(#("starts_at", json.string(decoding.format_time(share.starts_at)))),
      Some(#("size", json.int(share.size))),
      Some(#("parts", json.int(share.parts))),
    ]),
  )
}

/// A shared history package as its recipient gets it (HISTORY_SHARE_CREATE,
/// `e2e.shares`), and as making it answers: from whom, its [kind] (share or
/// catch_up), how far back a share goes (none for a catch-up), the time from
/// which it holds every message, its size and its parts. Its key comes by the
/// inbox.
pub type HistoryShare {
  HistoryShare(
    id: String,
    conversation_id: String,
    from_user_id: String,
    kind: String,
    range: Option(String),
    starts_at: Timestamp,
    size: Int,
    parts: Int,
  )
}

pub fn history_share_from_json(object: decoding.Object) -> HistoryShare {
  HistoryShare(
    id: decoding.string(object, "id"),
    conversation_id: decoding.string(object, "conversation_id"),
    from_user_id: decoding.string(object, "from_user_id"),
    kind: decoding.string(object, "kind"),
    range: decoding.optional_string(object, "range"),
    starts_at: decoding.time(object, "starts_at"),
    size: decoding.int(object, "size"),
    parts: decoding.int(object, "parts"),
  )
}

// ---------------------------------------------------------------------------
// The encrypted backup
// ---------------------------------------------------------------------------

/// A day of the user's backup, as the API keeps it.
pub type BackupSegment {
  BackupSegment(
    id: String,
    conversation_id: String,
    /// YYYY-MM-DD, in UTC.
    day: String,
    complete: Bool,
    key_id: String,
    size: Int,
    created_at: Timestamp,
  )
}

pub fn backup_segment_from_json(object: decoding.Object) -> BackupSegment {
  BackupSegment(
    id: decoding.string(object, "id"),
    conversation_id: decoding.string(object, "conversation_id"),
    day: decoding.string(object, "day"),
    complete: decoding.bool(object, "complete"),
    key_id: decoding.string(object, "key_id"),
    size: decoding.int(object, "size"),
    created_at: decoding.time(object, "created_at"),
  )
}

// ---------------------------------------------------------------------------
// Decryption failures
// ---------------------------------------------------------------------------

/// A day's count of a kind of failure to decrypt, by client and version
/// (staff only).
pub type DecryptFailureCount {
  DecryptFailureCount(
    day: String,
    kind: String,
    client: String,
    version: String,
    count: Int,
  )
}

pub fn decrypt_failure_count_from_json(
  object: decoding.Object,
) -> DecryptFailureCount {
  DecryptFailureCount(
    day: decoding.string(object, "day"),
    kind: decoding.string(object, "kind"),
    client: decoding.string(object, "client"),
    version: decoding.string(object, "version"),
    count: decoding.int(object, "count"),
  )
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

/// MLS_COMMIT: a commit entered a conversation's group, to its members: the
/// group's generation and epoch after it, and its entry.
pub type MlsCommitEvent {
  MlsCommitEvent(
    conversation_id: String,
    generation: Int,
    epoch: Int,
    entry: MlsEntry,
  )
}

pub fn mls_commit_event_from_json(object: decoding.Object) -> MlsCommitEvent {
  MlsCommitEvent(
    conversation_id: decoding.string(object, "conversation_id"),
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    entry: mls_entry_from_json(decoding.object(object, "entry")),
  )
}

/// MLS_PROPOSAL: the API proposed a leaf's removal, to the group's members:
/// the generation and epoch it's of, and its entry.
pub type MlsProposalEvent =
  MlsCommitEvent

pub fn mls_proposal_event_from_json(
  object: decoding.Object,
) -> MlsProposalEvent {
  mls_commit_event_from_json(object)
}

/// MLS_WELCOME: a welcome brings [devices] into a conversation's group, to
/// each user it brings devices of: the group's generation and the epoch they
/// join at, and its entry.
pub type MlsWelcomeEvent {
  MlsWelcomeEvent(
    conversation_id: String,
    generation: Int,
    epoch: Int,
    devices: List(String),
    entry: MlsEntry,
  )
}

pub fn mls_welcome_event_from_json(object: decoding.Object) -> MlsWelcomeEvent {
  MlsWelcomeEvent(
    conversation_id: decoding.string(object, "conversation_id"),
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    devices: decoding.string_list_or_empty(object, "devices"),
    entry: mls_entry_from_json(decoding.object(object, "entry")),
  )
}

/// DM_MESSAGE_UPDATE from an API with end-to-end encryption: an encrypted
/// message was edited: when, and the edit's entry, which the core opens. No
/// text: the device's own database has it.
pub type DMMessageUpdateEvent {
  DMMessageUpdateEvent(
    id: String,
    conversation_id: String,
    edited_at: Timestamp,
    entry: MlsEntry,
  )
}

pub fn dm_message_update_event_from_json(
  object: decoding.Object,
) -> DMMessageUpdateEvent {
  DMMessageUpdateEvent(
    id: decoding.string(object, "id"),
    conversation_id: decoding.string(object, "conversation_id"),
    edited_at: decoding.time(object, "edited_at"),
    entry: mls_entry_from_json(decoding.object(object, "entry")),
  )
}

/// DEVICE_MESSAGE: a message waits in a device's inbox, to that device's
/// connections alone. Nothing of it: the engine reads it from the inbox.
pub type DeviceMessageEvent {
  DeviceMessageEvent(device_id: String, id: String)
}

pub fn device_message_event_from_json(
  object: decoding.Object,
) -> DeviceMessageEvent {
  DeviceMessageEvent(
    device_id: decoding.string(object, "device_id"),
    id: decoding.string(object, "id"),
  )
}

/// KEY_PACKAGES_LOW: a device has fewer than 20 single-use key packages left
/// to hand out, to its own connections.
pub type KeyPackagesLowEvent {
  KeyPackagesLowEvent(device_id: String, remaining: Int)
}

pub fn key_packages_low_event_from_json(
  object: decoding.Object,
) -> KeyPackagesLowEvent {
  KeyPackagesLowEvent(
    device_id: decoding.string(object, "device_id"),
    remaining: decoding.int(object, "remaining"),
  )
}

/// DEVICE_REMOVE: a device of the user's was removed.
pub type DeviceRemoveEvent {
  DeviceRemoveEvent(device_id: String)
}

pub fn device_remove_event_from_json(
  object: decoding.Object,
) -> DeviceRemoveEvent {
  DeviceRemoveEvent(device_id: decoding.string(object, "device_id"))
}

/// IDENTITY_UPDATE: a user's identity or device list changed, to them, their
/// friends and whoever shares a conversation with them, who read it again to
/// observe it.
pub type IdentityUpdateEvent {
  IdentityUpdateEvent(
    user_id: String,
    identity_key: String,
    device_list_version: Int,
  )
}

pub fn identity_update_event_from_json(
  object: decoding.Object,
) -> IdentityUpdateEvent {
  IdentityUpdateEvent(
    user_id: decoding.string(object, "user_id"),
    identity_key: decoding.string(object, "identity_key"),
    device_list_version: decoding.int(object, "device_list_version"),
  )
}
