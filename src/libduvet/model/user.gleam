import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}
import libduvet/model/decoding
import libduvet/model/user_status.{type UserStatus}

/// How clients draw a user's `@mention`: what's behind their name, which each
/// client draws in its own way, the name's color over it included.
pub type MentionStyle {
  MentionStyle(
    /// One color for a solid background, and two or more for a gradient's
    /// stops, in order and evenly spaced: `multipart.max_mention_colors` at
    /// most, each `#rrggbb`.
    colors: List(String),
    /// The pattern over the background: a Unicode emoji or a custom emoji's
    /// ID. None for none.
    emoji: Option(String),
  )
}

pub fn mention_style_from_json(object: decoding.Object) -> MentionStyle {
  MentionStyle(
    colors: decoding.string_list(object, "colors"),
    emoji: decoding.optional_string(object, "emoji"),
  )
}

pub fn mention_style_to_json(style: MentionStyle) -> json.Json {
  json.object([
    #("colors", json.array(style.colors, json.string)),
    #("emoji", json.nullable(style.emoji, json.string)),
  ])
}

/// The style in [object]'s `mention_style`, or none.
@internal
pub fn mention_style_of(object: decoding.Object) -> Option(MentionStyle) {
  decoding.optional_object(object, "mention_style")
  |> option_map(mention_style_from_json)
}

pub type GatewayUser {
  GatewayUser(
    id: String,
    username: String,
    email_verified: Option(Bool),
    alias: Option(String),
    avatar: Option(String),
    banner: Option(String),
    /// The bio, none when there's none.
    bio: Option(String),
    flags: Int,
    badges: Int,
    is_bot: Bool,
    status_id: UserStatus,
    /// The status the user chose ([online], [dnd], [idle] or [invisible]): only
    /// on their own user, in READY. None elsewhere, for a bot, and from a
    /// gateway from before statuses.
    status: Option(UserStatus),
    /// The user's custom status, which clients show beside their name, the
    /// emoji before it: a line of `max_status_text_length` characters at most,
    /// and a Unicode emoji or a custom emoji's ID. Each none when they have
    /// none, and from an API from before custom statuses.
    status_text: Option(String),
    status_emoji: Option(String),
    /// How clients draw the user's `@mention`, none for the client's own look:
    /// when they chose none, and from an API or a gateway from before mention
    /// styles. A message's quote (`ReferencedMessage`) carries none.
    mention_style: Option(MentionStyle),
    created_at: Timestamp,
    updated_at: Timestamp,
    deleted_at: Option(Timestamp),
  )
}

pub fn from_json(object: decoding.Object) -> GatewayUser {
  GatewayUser(
    id: decoding.string(object, "id"),
    username: decoding.string(object, "username"),
    email_verified: decoding.optional_bool(object, "email_verified"),
    alias: decoding.optional_string(object, "alias"),
    avatar: decoding.optional_string(object, "avatar"),
    banner: decoding.optional_string(object, "banner"),
    bio: decoding.optional_string(object, "bio"),
    flags: decoding.int_or(object, "flags", 0),
    badges: decoding.int_or(object, "badges", 0),
    is_bot: decoding.bool_or(object, "is_bot", False),
    status_id: user_status.from_int(decoding.int_or(object, "status_id", 0)),
    status: decoding.optional_int(object, "status")
      |> option_map(user_status.from_int),
    status_text: decoding.optional_string(object, "status_text"),
    status_emoji: decoding.optional_string(object, "status_emoji"),
    mention_style: mention_style_of(object),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    deleted_at: decoding.optional_time(object, "deleted_at"),
  )
}

/// The user's own profile: the public user plus the fields hidden from
/// everyone else. The API doesn't send the email.
pub type UserMeResult {
  UserMeResult(
    id: String,
    username: String,
    email_verified: Bool,
    alias: Option(String),
    birthdate: Option(Timestamp),
    phone: Option(String),
    avatar: Option(String),
    banner: Option(String),
    /// The bio, none when there's none.
    bio: Option(String),
    flags: Int,
    badges: Int,
    is_bot: Bool,
    created_at: Timestamp,
    updated_at: Timestamp,
    /// The status the user chose: [online], [dnd], [idle] or [invisible]. None
    /// for a bot, and from an API from before statuses.
    status: Option(UserStatus),
    /// The custom status, as `GatewayUser`'s `status_text` and `status_emoji`
    /// are.
    status_text: Option(String),
    status_emoji: Option(String),
    /// How their `@mention` looks, as `GatewayUser`'s `mention_style` is: what
    /// `methods.update_user` sets.
    mention_style: Option(MentionStyle),
  )
}

pub fn user_me_from_json(object: decoding.Object) -> UserMeResult {
  UserMeResult(
    id: decoding.string(object, "id"),
    username: decoding.string(object, "username"),
    email_verified: decoding.bool_or(object, "email_verified", False),
    alias: decoding.optional_string(object, "alias"),
    birthdate: decoding.optional_time(object, "birthdate"),
    phone: decoding.optional_string(object, "phone"),
    avatar: decoding.optional_string(object, "avatar"),
    banner: decoding.optional_string(object, "banner"),
    bio: decoding.optional_string(object, "bio"),
    flags: decoding.int_or(object, "flags", 0),
    badges: decoding.int_or(object, "badges", 0),
    is_bot: decoding.bool_or(object, "is_bot", False),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    status: decoding.optional_int(object, "status")
      |> option_map(user_status.from_int),
    status_text: decoding.optional_string(object, "status_text"),
    status_emoji: decoding.optional_string(object, "status_emoji"),
    mention_style: mention_style_of(object),
  )
}

pub type BotUser {
  BotUser(
    id: String,
    username: String,
    alias: Option(String),
    avatar: Option(String),
    banner: Option(String),
    is_bot: Bool,
  )
}

pub fn bot_user_from_json(object: decoding.Object) -> BotUser {
  BotUser(
    id: decoding.string(object, "id"),
    username: decoding.string(object, "username"),
    alias: decoding.optional_string(object, "alias"),
    avatar: decoding.optional_string(object, "avatar"),
    banner: decoding.optional_string(object, "banner"),
    is_bot: decoding.bool_or(object, "is_bot", False),
  )
}

/// The short form of a user that interactions and command lists carry.
pub type InteractionUser {
  InteractionUser(
    id: String,
    username: String,
    alias: Option(String),
    avatar: Option(String),
  )
}

pub fn interaction_user_from_json(object: decoding.Object) -> InteractionUser {
  InteractionUser(
    id: decoding.string(object, "id"),
    username: decoding.string(object, "username"),
    alias: decoding.optional_string(object, "alias"),
    avatar: decoding.optional_string(object, "avatar"),
  )
}

fn option_map(value: Option(a), with: fn(a) -> b) -> Option(b) {
  case value {
    Some(inner) -> Some(with(inner))
    None -> None
  }
}
