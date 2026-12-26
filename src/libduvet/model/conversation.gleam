import gleam/option.{type Option, None, Some}
import gleam/time/duration.{type Duration}
import gleam/time/timestamp.{type Timestamp}
import libduvet/model/attachment
import libduvet/model/client_status.{type ClientStatus}
import libduvet/model/conversation_type.{type ConversationType}
import libduvet/model/decoding
import libduvet/model/embed
import libduvet/model/message
import libduvet/model/message_type.{type MessageType}
import libduvet/model/user
import libduvet/model/user_status.{type UserStatus}

/// The user that conversation members and DMs carry: the API's public user.
pub type ConversationUser {
  ConversationUser(
    id: String,
    username: String,
    alias: Option(String),
    avatar: Option(String),
    banner: Option(String),
    badges: Option(Int),
    is_bot: Bool,
    /// The bio, none when there's none.
    bio: Option(String),
    flags: Int,
    email_verified: Option(Bool),
    /// When the account was made and last changed: None only in a user built
    /// without them, as the API always sends them.
    created_at: Option(Timestamp),
    updated_at: Option(Timestamp),
    /// When the account was deleted; None while it isn't.
    deleted_at: Option(Timestamp),
    /// The custom status, as `GatewayUser`'s `status_text` and `status_emoji`
    /// are.
    status_text: Option(String),
    status_emoji: Option(String),
    /// How their `@mention` looks, as `GatewayUser`'s `mention_style` is.
    mention_style: Option(user.MentionStyle),
  )
}

pub fn conversation_user_from_json(
  object: decoding.Object,
) -> ConversationUser {
  ConversationUser(
    id: decoding.string(object, "id"),
    username: decoding.string(object, "username"),
    alias: decoding.optional_string(object, "alias"),
    avatar: decoding.optional_string(object, "avatar"),
    banner: decoding.optional_string(object, "banner"),
    badges: decoding.optional_int(object, "badges"),
    is_bot: decoding.bool_or(object, "is_bot", False),
    bio: decoding.optional_string(object, "bio"),
    flags: decoding.int_or(object, "flags", 0),
    email_verified: decoding.optional_bool(object, "email_verified"),
    created_at: decoding.optional_time(object, "created_at"),
    updated_at: decoding.optional_time(object, "updated_at"),
    deleted_at: decoding.optional_time(object, "deleted_at"),
    status_text: decoding.optional_string(object, "status_text"),
    status_emoji: decoding.optional_string(object, "status_emoji"),
    mention_style: user.mention_style_of(object),
  )
}

pub type ConversationMember {
  ConversationMember(
    id: String,
    conversation_id: String,
    user_id: String,
    created_at: Timestamp,
    updated_at: Timestamp,
    /// The platforms the member is connected on, with their status. None
    /// while they're offline, and from a server before client statuses.
    client_status: Option(ClientStatus),
    /// None in the member that adding one answers when the conversation's
    /// list doesn't have them yet.
    user: Option(ConversationUser),
    /// The member's status when the API handed them out. None where the API
    /// leaves it out.
    status_id: Option(UserStatus),
  )
}

pub fn conversation_member_from_json(
  object: decoding.Object,
) -> ConversationMember {
  ConversationMember(
    id: decoding.string(object, "id"),
    conversation_id: decoding.string(object, "conversation_id"),
    user_id: decoding.string(object, "user_id"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    client_status: client_status.from_field(object, "client_status"),
    user: decoding.optional_object(object, "user")
      |> option_map(conversation_user_from_json),
    status_id: decoding.optional_int(object, "status_id")
      |> option_map(user_status.from_int),
  )
}

pub type Conversation {
  Conversation(
    id: String,
    type_: ConversationType,
    name: Option(String),
    owner_id: String,
    created_at: Timestamp,
    updated_at: Timestamp,
    deleted_at: Option(Timestamp),
    /// By the ID of their membership: the order the core's create_group takes
    /// them in.
    members: List(ConversationMember),
    /// Made before end-to-end encryption came: any member may make its group.
    /// False from an API before it.
    legacy: Bool,
    /// Its MLS group, none without one, and from an event: a new conversation
    /// has none yet.
    mls: Option(ConversationGroup),
  )
}

pub fn conversation_from_json(object: decoding.Object) -> Conversation {
  Conversation(
    id: decoding.string(object, "id"),
    type_: conversation_type.from_int(decoding.int(object, "type")),
    name: decoding.optional_string(object, "name"),
    owner_id: decoding.string(object, "owner_id"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    deleted_at: decoding.optional_time(object, "deleted_at"),
    members: decoding.objects_or_empty(
      object,
      "members",
      conversation_member_from_json,
    ),
    legacy: decoding.bool_or(object, "legacy", False),
    mls: decoding.optional_object(object, "mls")
      |> option_map(conversation_group_from_json),
  )
}

/// A conversation's MLS group as its object shows it: its generation and
/// epoch, its queue's last number and the number it's whole from, and the
/// number from which this session's device has had a leaf in it, none without
/// one. (It lives here, beside [Conversation], rather than in `model/e2e`,
/// which imports this module.)
pub type ConversationGroup {
  ConversationGroup(
    generation: Int,
    epoch: Int,
    last_seq: Int,
    floor_seq: Int,
    joined_seq: Option(Int),
  )
}

pub fn conversation_group_from_json(
  object: decoding.Object,
) -> ConversationGroup {
  ConversationGroup(
    generation: decoding.int(object, "generation"),
    epoch: decoding.int(object, "epoch"),
    last_seq: decoding.int(object, "last_seq"),
    floor_seq: decoding.int(object, "floor_seq"),
    joined_seq: decoding.optional_int(object, "joined_seq"),
  )
}

/// What a call notice ([message_type.call]) says about its call: who was in
/// it, and when.
pub type CallNotice {
  CallNotice(
    /// Who was in the call, by user ID: its caller first, whether or not they
    /// joined its voice, then each member who joined its voice, once.
    participants: List(String),
    /// When the call started: when it began to ring.
    started_at: Timestamp,
    /// When the call ended.
    ended_at: Timestamp,
  )
}

pub fn call_notice_from_json(object: decoding.Object) -> CallNotice {
  CallNotice(
    participants: decoding.string_list(object, "participants"),
    started_at: decoding.time(object, "started_at"),
    ended_at: decoding.time(object, "ended_at"),
  )
}

/// What a history share's notice ([message_type.history_share]) says: with
/// whom its author shared the conversation's history, and how far back (day,
/// week, month or all).
pub type ShareNotice {
  ShareNotice(to_user_id: String, range: String)
}

pub fn share_notice_from_json(object: decoding.Object) -> ShareNotice {
  ShareNotice(
    to_user_id: decoding.string(object, "to_user_id"),
    range: decoding.string(object, "range"),
  )
}

/// How long the call lasted, ringing included.
pub fn call_notice_duration(notice: CallNotice) -> Duration {
  timestamp_difference(notice.started_at, notice.ended_at)
}

pub type DirectMessage {
  DirectMessage(
    id: String,
    conversation_id: Option(String),
    /// Always set for a DM: the API's type allows null only because webhook
    /// room messages share the table.
    author_id: String,
    content: Option(String),
    type_: MessageType,
    created_at: Timestamp,
    updated_at: Timestamp,
    nonce: Option(String),
    user: Option(ConversationUser),
    referenced_message: Option(message.ReferencedMessage),
    embeds: Option(List(embed.Embed)),
    attachments: Option(List(attachment.Attachment)),
    reactions: Option(List(message.MessageReaction)),
    sticker_attachment_id: Option(String),
    /// The default sticker it is, by its ID (`<pack>/<sticker>`); None when it
    /// isn't one. A message has one sticker at most: this or
    /// [sticker_attachment_id].
    default_sticker_id: Option(String),
    /// When it was pinned; None while it isn't.
    pinned_at: Option(Timestamp),
    /// What a call notice says about its call; None on every other message.
    call: Option(CallNotice),
    /// What a history share's notice ([message_type.history_share]) says; None
    /// on every other message.
    history_share: Option(ShareNotice),
    // An end-to-end encrypted message's own, None on a notice and from an API
    // before encryption.
    /// Its MLS message (standard base64), which the core opens. As a queue
    /// entry, it's the entry's data, [id] its message_id, [author_id] its
    /// sender_user and [sender_device_id] its sender_device.
    ciphertext: Option(String),
    /// Its number in its conversation's queue: its entry's.
    seq: Option(Int),
    /// When the API took it (Unix milliseconds): its entry's.
    sent_at: Option(Int),
    /// The group's generation it was made in.
    generation: Option(Int),
    /// The group's epoch it was made in.
    epoch: Option(Int),
    sender_device_id: Option(String),
    /// When its author last edited it.
    edited_at: Option(Timestamp),
    /// Whom it mentions, as its sender listed them: empty when nobody.
    mentions: List(String),
  )
}

pub fn direct_message_from_json(object: decoding.Object) -> DirectMessage {
  DirectMessage(
    id: decoding.string(object, "id"),
    conversation_id: decoding.optional_string(object, "conversation_id"),
    author_id: decoding.string(object, "author_id"),
    content: decoding.optional_string(object, "content"),
    type_: message_type.from_int(decoding.int_or(object, "type", 0)),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    nonce: decoding.optional_string(object, "nonce"),
    user: decoding.optional_object(object, "user")
      |> option_map(conversation_user_from_json),
    referenced_message: decoding.optional_object(object, "referenced_message")
      |> option_map(message.referenced_message_from_json),
    embeds: decoding.optional_objects(object, "embeds", embed.from_json),
    attachments: decoding.optional_objects(
      object,
      "attachments",
      attachment.from_json,
    ),
    reactions: decoding.optional_objects(
      object,
      "reactions",
      message.message_reaction_from_json,
    ),
    sticker_attachment_id: decoding.optional_string(
      object,
      "sticker_attachment_id",
    ),
    default_sticker_id: decoding.optional_string(object, "default_sticker_id"),
    pinned_at: decoding.optional_time(object, "pinned_at"),
    call: decoding.optional_object(object, "call")
      |> option_map(call_notice_from_json),
    history_share: decoding.optional_object(object, "history_share")
      |> option_map(share_notice_from_json),
    ciphertext: decoding.optional_string(object, "ciphertext"),
    seq: decoding.optional_int(object, "seq"),
    sent_at: decoding.optional_int(object, "sent_at"),
    generation: decoding.optional_int(object, "generation"),
    epoch: decoding.optional_int(object, "epoch"),
    sender_device_id: decoding.optional_string(object, "sender_device_id"),
    edited_at: decoding.optional_time(object, "edited_at"),
    mentions: decoding.string_list_or_empty(object, "mentions"),
  )
}

/// A friend request, with the other user's details. The request that sending
/// one answers is the bare request, without them.
pub type FriendRequest {
  FriendRequest(
    id: String,
    sender_id: String,
    recipient_id: String,
    created_at: Timestamp,
    updated_at: Timestamp,
    user_username: Option(String),
    user_alias: Option(String),
    user_avatar: Option(String),
    user_banner: Option(String),
    user: Option(user.GatewayUser),
  )
}

pub fn friend_request_from_json(object: decoding.Object) -> FriendRequest {
  FriendRequest(
    id: decoding.string(object, "id"),
    sender_id: decoding.string(object, "sender_id"),
    recipient_id: decoding.string(object, "recipient_id"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    user_username: decoding.optional_string(object, "user_username"),
    user_alias: decoding.optional_string(object, "user_alias"),
    user_avatar: decoding.optional_string(object, "user_avatar"),
    user_banner: decoding.optional_string(object, "user_banner"),
    user: decoding.optional_object(object, "user")
      |> option_map(user.from_json),
  )
}

pub type Friend {
  Friend(
    id: String,
    request_id: String,
    sender_id: String,
    recipient_id: String,
    user_username: String,
    user_alias: Option(String),
    user_avatar: Option(String),
    user_banner: Option(String),
    user: Option(user.GatewayUser),
    status_id: Option(UserStatus),
    client_status: Option(ClientStatus),
  )
}

pub fn friend_from_json(object: decoding.Object) -> Friend {
  Friend(
    id: decoding.string(object, "id"),
    request_id: decoding.string(object, "request_id"),
    sender_id: decoding.string(object, "sender_id"),
    recipient_id: decoding.string(object, "recipient_id"),
    user_username: decoding.string(object, "user_username"),
    user_alias: decoding.optional_string(object, "user_alias"),
    user_avatar: decoding.optional_string(object, "user_avatar"),
    user_banner: decoding.optional_string(object, "user_banner"),
    user: decoding.optional_object(object, "user")
      |> option_map(user.from_json),
    status_id: decoding.optional_int(object, "status_id")
      |> option_map(user_status.from_int),
    client_status: client_status.from_field(object, "client_status"),
  )
}

/// FRIEND_REQUEST_CREATE: a friend request was sent. Both sides get it.
pub type FriendRequestCreateEvent {
  FriendRequestCreateEvent(
    id: String,
    sender_id: String,
    /// The user the request was sent to. None from an API before it.
    recipient_id: Option(String),
    username: String,
    alias: Option(String),
    avatar: Option(String),
    banner: Option(String),
    /// The other side's public profile.
    user: Option(user.GatewayUser),
  )
}

pub fn friend_request_create_event_from_json(
  object: decoding.Object,
) -> FriendRequestCreateEvent {
  FriendRequestCreateEvent(
    id: decoding.string(object, "id"),
    sender_id: decoding.string(object, "sender_id"),
    recipient_id: decoding.optional_string(object, "recipient_id"),
    username: decoding.string(object, "username"),
    alias: decoding.optional_string(object, "alias"),
    avatar: decoding.optional_string(object, "avatar"),
    banner: decoding.optional_string(object, "banner"),
    user: decoding.optional_object(object, "user")
      |> option_map(user.from_json),
  )
}

/// FRIEND_REQUEST_ACCEPT: the friendship the request made.
pub type FriendRequestAcceptEvent {
  FriendRequestAcceptEvent(
    id: String,
    request_id: String,
    sender_id: String,
    recipient_id: String,
    user: Option(user.GatewayUser),
    /// The status the user shows. None from an API before it.
    status_id: Option(UserStatus),
    /// The platforms the user is connected on, with their status.
    client_status: Option(ClientStatus),
  )
}

pub fn friend_request_accept_event_from_json(
  object: decoding.Object,
) -> FriendRequestAcceptEvent {
  FriendRequestAcceptEvent(
    id: decoding.string(object, "id"),
    request_id: decoding.string(object, "request_id"),
    sender_id: decoding.string(object, "sender_id"),
    recipient_id: decoding.string(object, "recipient_id"),
    user: decoding.optional_object(object, "user")
      |> option_map(user.from_json),
    status_id: decoding.optional_int(object, "status_id")
      |> option_map(user_status.from_int),
    client_status: client_status.from_field(object, "client_status"),
  )
}

fn option_map(value: Option(a), with: fn(a) -> b) -> Option(b) {
  case value {
    Some(inner) -> Some(with(inner))
    None -> None
  }
}

fn timestamp_difference(left: Timestamp, right: Timestamp) -> Duration {
  timestamp.difference(left, right)
}
