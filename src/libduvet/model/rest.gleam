import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import libduvet/json_value.{type JsonValue}
import libduvet/model/command_option_type
import libduvet/model/decoding
import libduvet/model/encoding
import libduvet/model/interaction_callback_type
import libduvet/model/notification_level.{type NotificationLevel}
import libduvet/model/notification_target.{type NotificationTarget}
import libduvet/model/room_type.{type RoomType}
import libduvet/model/space
import libduvet/model/user

/// What creating a space answers: the space, and the rooms the API makes with
/// it (a text and a voice room).
pub type CreatedSpace {
  CreatedSpace(
    space: space.GatewaySpace,
    /// Its text room, then its voice room.
    rooms: List(space.GatewayRoom),
  )
}

pub fn created_space_from_json(object: decoding.Object) -> CreatedSpace {
  CreatedSpace(
    space: decoding.object(object, "space")
      |> space.space_from_json,
    rooms: list.flatten([
      case decoding.optional_object(object, "text_room") {
        Some(room) -> [space.room_from_json(room)]
        None -> []
      },
      case decoding.optional_object(object, "voice_room") {
        Some(room) -> [space.room_from_json(room)]
        None -> []
      },
    ]),
  )
}

/// The space's ID.
pub fn created_space_id(created: CreatedSpace) -> String {
  created.space.id
}

pub type SpaceMemberWithUser {
  SpaceMemberWithUser(
    id: String,
    space_id: String,
    user_id: String,
    alias: Option(String),
    created_at: Timestamp,
    updated_at: Timestamp,
    deleted_at: Option(Timestamp),
    user: user.GatewayUser,
    /// The position of the member's highest role: the members list's cursor,
    /// with the member's ID.
    max_pos: Option(Int),
    /// A moderator's mute and deafen, as `GatewayMember`'s.
    voice_muted: Bool,
    voice_deafened: Bool,
  )
}

pub fn space_member_with_user_from_json(
  object: decoding.Object,
) -> SpaceMemberWithUser {
  let member = space.member_from_json(object)
  SpaceMemberWithUser(
    id: member.id,
    space_id: member.space_id,
    user_id: member.user_id,
    alias: member.alias,
    created_at: member.created_at,
    updated_at: member.updated_at,
    deleted_at: member.deleted_at,
    user: decoding.object(object, "user")
      |> user.from_json,
    max_pos: decoding.optional_int(object, "max_pos"),
    voice_muted: member.voice_muted,
    voice_deafened: member.voice_deafened,
  )
}

// ---------------------------------------------------------------------------
// Bans
// ---------------------------------------------------------------------------

/// One of a space's bans: the banned user, why, who banned them and when. The
/// space's list of bans (`methods.get_space_bans`) gives them, a ban
/// (`methods.ban_user`) answers one, and SPACE_BAN_ADD carries one.
pub type SpaceBan {
  SpaceBan(
    space_id: String,
    user_id: String,
    /// The banned user's public profile, the user object the API gives any
    /// user. It carries no status, so its `status_id` reads offline.
    user: user.GatewayUser,
    /// Why, as the API keeps it: trimmed, and none without one.
    reason: Option(String),
    /// Who banned them: a person or a bot.
    banned_by: String,
    created_at: Timestamp,
  )
}

pub fn space_ban_from_json(object: decoding.Object) -> SpaceBan {
  SpaceBan(
    space_id: decoding.string(object, "space_id"),
    user_id: decoding.string(object, "user_id"),
    user: decoding.object(object, "user")
      |> user.from_json,
    reason: decoding.optional_string(object, "reason"),
    banned_by: decoding.string(object, "banned_by"),
    created_at: decoding.time(object, "created_at"),
  )
}

// ---------------------------------------------------------------------------
// Notification levels
// ---------------------------------------------------------------------------

/// A notification level the user chose for a place: their list of them
/// (`methods.get_notification_settings`) gives them, and setting one
/// (`methods.set_notification_level`) answers it.
pub type NotificationSetting {
  NotificationSetting(
    /// The place: a space's, a room's or a conversation's ID, as
    /// [target_type] says.
    target_id: String,
    target_type: NotificationTarget,
    level: NotificationLevel,
  )
}

pub fn notification_setting_from_json(
  object: decoding.Object,
) -> NotificationSetting {
  NotificationSetting(
    target_id: decoding.string(object, "target_id"),
    target_type: notification_target.from_int(decoding.int(
      object,
      "target_type",
    )),
    level: notification_level.from_int(decoding.int(object, "level")),
  )
}

/// A group's leave statement in an account's deletion
/// (`methods.delete_account`): its conversation, and the statement, signed by
/// the session's device, in standard base64, as `e2e.leave` takes one.
pub type AccountLeaveStatement {
  AccountLeaveStatement(conversation_id: String, statement: String)
}

/// A message search. The values of each list are alternatives; different
/// filters must all match.
pub type MessageSearch {
  MessageSearch(
    query: Option(String),
    author_ids: List(String),
    mentions: List(String),
    room_ids: List(String),
    has: List(String),
    /// Only the pinned messages (Some(True)) or only the others (Some(False)).
    pinned: Option(Bool),
    before: Option(Timestamp),
    after: Option(Timestamp),
    /// The ID of the previous page's last message.
    cursor: Option(String),
  )
}

pub fn empty_message_search() -> MessageSearch {
  MessageSearch(
    query: None,
    author_ids: [],
    mentions: [],
    room_ids: [],
    has: [],
    pinned: None,
    before: None,
    after: None,
    cursor: None,
  )
}

/// The search's query parameters: each list's values repeat its key.
pub fn message_search_query(search: MessageSearch) -> List(#(String, String)) {
  list.flatten([
    case search.query {
      Some(query) ->
        case string.is_empty(query) {
          True -> []
          False -> [#("query", query)]
        }
      None -> []
    },
    repeated("author_id", search.author_ids),
    repeated("mentions", search.mentions),
    repeated("room_id", search.room_ids),
    repeated("has", search.has),
    case search.pinned {
      Some(pinned) -> [#("pinned", bool_text(pinned))]
      None -> []
    },
    case search.before {
      Some(at) -> [#("before", decoding.format_time(at))]
      None -> []
    },
    case search.after {
      Some(at) -> [#("after", decoding.format_time(at))]
      None -> []
    },
    case search.cursor {
      Some(cursor) ->
        case string.is_empty(cursor) {
          True -> []
          False -> [#("cursor", cursor)]
        }
      None -> []
    },
  ])
}

fn repeated(key: String, values: List(String)) -> List(#(String, String)) {
  list.map(values, fn(value) { #(key, value) })
}

fn bool_text(value: Bool) -> String {
  case value {
    True -> "true"
    False -> "false"
  }
}

pub type MessageSearchResponse(t) {
  MessageSearchResponse(
    /// All the pages' messages, counted up to 1000.
    total_results: Int,
    /// This page, newest first.
    messages: List(t),
  )
}

pub fn message_search_response_from_json(
  object: decoding.Object,
  read: fn(decoding.Object) -> t,
) -> MessageSearchResponse(t) {
  MessageSearchResponse(
    total_results: decoding.int_or(object, "total_results", 0),
    messages: decoding.objects_or_empty(object, "messages", read),
  )
}

pub type StorageStatus {
  StorageStatus(
    used_bytes: Int,
    max_bytes: Int,
    upload_limit_bytes: Int,
    percentage_used: Float,
  )
}

pub fn storage_status_from_json(object: decoding.Object) -> StorageStatus {
  StorageStatus(
    used_bytes: decoding.int(object, "used_bytes"),
    max_bytes: decoding.int(object, "max_bytes"),
    upload_limit_bytes: decoding.int(object, "upload_limit_bytes"),
    percentage_used: decoding.number(object, "percentage_used"),
  )
}

/// An S3-compatible bucket a user or a space keeps its files in.
pub type StorageBucket {
  StorageBucket(
    id: String,
    owner_id: String,
    name: String,
    endpoint: String,
    region: String,
    bucket_name: String,
    access_key_id: String,
    is_active: Bool,
    is_default: Bool,
    use_path_style: Bool,
    max_bytes: Option(Int),
    upload_limit_bytes: Option(Int),
    used_bytes: Int,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

pub fn storage_bucket_from_json(object: decoding.Object) -> StorageBucket {
  StorageBucket(
    id: decoding.string(object, "id"),
    owner_id: decoding.string(object, "owner_id"),
    name: decoding.string(object, "name"),
    endpoint: decoding.string(object, "endpoint"),
    region: decoding.string_or(object, "region", ""),
    bucket_name: decoding.string(object, "bucket_name"),
    access_key_id: decoding.string(object, "access_key_id"),
    is_active: decoding.bool_or(object, "is_active", False),
    is_default: decoding.bool_or(object, "is_default", False),
    use_path_style: decoding.bool_or(object, "use_path_style", False),
    max_bytes: decoding.optional_int(object, "max_bytes"),
    upload_limit_bytes: decoding.optional_int(object, "upload_limit_bytes"),
    used_bytes: decoding.int_or(object, "used_bytes", 0),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
  )
}

/// A move of a user's or a space's files from one of its storages to another.
pub type StorageTransfer {
  StorageTransfer(
    id: String,
    /// The user or the space whose files move.
    owner_id: String,
    /// Who started it: the only one its STORAGE_TRANSFER_UPDATEs reach.
    started_by: String,
    source_bucket_id: Option(String),
    target_bucket_id: Option(String),
    /// The originals stay in the source.
    keep_source: Bool,
    /// The source and the target are one bucket under two configurations.
    same_bucket: Bool,
    /// A [storage_transfer_status] value.
    status: Int,
    /// Why it failed; None otherwise.
    error: Option(String),
    total_files: Int,
    total_bytes: Int,
    moved_files: Int,
    moved_bytes: Int,
    /// Left where they were: deleted meanwhile, moved by something else, or
    /// too large for the target.
    skipped_files: Int,
    failed_files: Int,
    created_at: Timestamp,
    started_at: Option(Timestamp),
    finished_at: Option(Timestamp),
    updated_at: Timestamp,
  )
}

pub fn storage_transfer_from_json(object: decoding.Object) -> StorageTransfer {
  StorageTransfer(
    id: decoding.string(object, "id"),
    owner_id: decoding.string(object, "owner_id"),
    started_by: decoding.string(object, "started_by"),
    source_bucket_id: decoding.optional_string(object, "source_bucket_id"),
    target_bucket_id: decoding.optional_string(object, "target_bucket_id"),
    keep_source: decoding.bool_or(object, "keep_source", False),
    same_bucket: decoding.bool_or(object, "same_bucket", False),
    status: decoding.int(object, "status"),
    error: decoding.optional_string(object, "error"),
    total_files: decoding.int_or(object, "total_files", 0),
    total_bytes: decoding.int_or(object, "total_bytes", 0),
    moved_files: decoding.int_or(object, "moved_files", 0),
    moved_bytes: decoding.int_or(object, "moved_bytes", 0),
    skipped_files: decoding.int_or(object, "skipped_files", 0),
    failed_files: decoding.int_or(object, "failed_files", 0),
    created_at: decoding.time(object, "created_at"),
    started_at: decoding.optional_time(object, "started_at"),
    finished_at: decoding.optional_time(object, "finished_at"),
    updated_at: decoding.time(object, "updated_at"),
  )
}

/// One of a storage transfer's files, as a page of them lists it
/// (`methods.get_my_transfer_files`, `methods.get_space_transfer_files`).
pub type StorageTransferFile {
  StorageTransferFile(
    attachment_id: String,
    filename: String,
    size_bytes: Int,
    /// A [storage_transfer_file_status] value.
    status: Int,
    /// Why it was skipped or failed (`deleted`, `too large for the target`);
    /// None otherwise.
    error: Option(String),
  )
}

pub fn storage_transfer_file_from_json(
  object: decoding.Object,
) -> StorageTransferFile {
  StorageTransferFile(
    attachment_id: decoding.string(object, "attachment_id"),
    filename: decoding.string(object, "filename"),
    size_bytes: decoding.int(object, "size_bytes"),
    status: decoding.int(object, "status"),
    error: decoding.optional_string(object, "error"),
  )
}

/// What a file is, by its media type, for a transfer of only some kinds.
pub type StorageTransferKind {
  Image
  Video
  Audio
  /// Anything that isn't an image, a video or audio.
  Other
}

fn storage_transfer_kind_to_json(kind: StorageTransferKind) -> json.Json {
  json.string(case kind {
    Image -> "image"
    Video -> "video"
    Audio -> "audio"
    Other -> "other"
  })
}

/// A storage transfer to start (`methods.create_my_transfer`,
/// `methods.create_space_transfer`): its owner's files move from [source] to
/// [target], each `"default"`, a user's default storage (a space has none), or
/// one of the owner's buckets, by its ID. With neither [attachment_ids] nor
/// [kinds], it takes every file in the source.
pub type CreateTransferPayload {
  CreateTransferPayload(
    source: String,
    target: String,
    /// The files to move, 1000 at most, each in the source. Not with [kinds].
    attachment_ids: List(String),
    /// The kinds of the source's files to move. Not with [attachment_ids].
    kinds: List(StorageTransferKind),
    /// The originals stay in the source, which has to be a bucket.
    keep_source: Bool,
  )
}

pub fn create_transfer_payload_to_json(
  payload: CreateTransferPayload,
) -> json.Json {
  json.object(
    list.flatten([
      [
        #("source", json.string(payload.source)),
        #("target", json.string(payload.target)),
      ],
      case payload.attachment_ids {
        [] -> []
        ids -> [#("attachment_ids", json.array(ids, json.string))]
      },
      case payload.kinds {
        [] -> []
        kinds -> [#("kinds", json.array(kinds, storage_transfer_kind_to_json))]
      },
      [#("keep_source", json.bool(payload.keep_source))],
    ]),
  )
}

/// What creating or updating a storage bucket takes.
pub type BucketPayload {
  BucketPayload(
    name: String,
    endpoint: String,
    region: Option(String),
    bucket_name: String,
    access_key_id: String,
    secret_access_key: String,
    use_path_style: Option(Bool),
    max_bytes: Option(Int),
    upload_limit_bytes: Option(Int),
  )
}

pub fn bucket_payload_to_json(payload: BucketPayload) -> json.Json {
  json.object(
    list.flatten([
      [
        #("name", json.string(payload.name)),
        #("endpoint", json.string(payload.endpoint)),
      ],
      encoding.present([
        encoding.optional_string("region", payload.region),
        encoding.optional_bool("use_path_style", payload.use_path_style),
      ]),
      [
        #("bucket_name", json.string(payload.bucket_name)),
        #("access_key_id", json.string(payload.access_key_id)),
        #("secret_access_key", json.string(payload.secret_access_key)),
        #("max_bytes", json.nullable(payload.max_bytes, json.int)),
        #(
          "upload_limit_bytes",
          json.nullable(payload.upload_limit_bytes, json.int),
        ),
      ],
    ]),
  )
}

pub type Team {
  Team(
    id: String,
    name: String,
    owner_id: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

pub fn team_from_json(object: decoding.Object) -> Team {
  Team(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    owner_id: decoding.string(object, "owner_id"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
  )
}

pub type TeamMember {
  TeamMember(
    team_id: String,
    user_id: String,
    /// A [team_role] value.
    role: Int,
    username: String,
    avatar: Option(String),
  )
}

pub fn team_member_from_json(object: decoding.Object) -> TeamMember {
  TeamMember(
    team_id: decoding.string(object, "team_id"),
    user_id: decoding.string(object, "user_id"),
    role: decoding.int(object, "role"),
    username: decoding.string(object, "username"),
    avatar: decoding.optional_string(object, "avatar"),
  )
}

pub type TeamInvite {
  TeamInvite(
    id: String,
    team_id: String,
    user_id: String,
    invited_by: String,
    created_at: Timestamp,
    team_name: String,
    invited_by_username: String,
  )
}

pub fn team_invite_from_json(object: decoding.Object) -> TeamInvite {
  TeamInvite(
    id: decoding.string(object, "id"),
    team_id: decoding.string(object, "team_id"),
    user_id: decoding.string(object, "user_id"),
    invited_by: decoding.string(object, "invited_by"),
    created_at: decoding.time(object, "created_at"),
    team_name: decoding.string(object, "team_name"),
    invited_by_username: decoding.string(object, "invited_by_username"),
  )
}

pub type Application {
  Application(
    id: String,
    team_id: String,
    name: String,
    description: Option(String),
    icon: Option(String),
    public: Bool,
    bot_user_id: Option(String),
    bot_token_hash: Option(String),
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

pub fn application_from_json(object: decoding.Object) -> Application {
  Application(
    id: decoding.string(object, "id"),
    team_id: decoding.string(object, "team_id"),
    name: decoding.string(object, "name"),
    description: decoding.optional_string(object, "description"),
    icon: decoding.optional_string(object, "icon"),
    public: decoding.bool_or(object, "public", False),
    bot_user_id: decoding.optional_string(object, "bot_user_id"),
    bot_token_hash: decoding.optional_string(object, "bot_token_hash"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
  )
}

pub type InviteInfo {
  InviteInfo(
    code: String,
    space_id: String,
    space_name: String,
    description: String,
    member_count: Int,
  )
}

pub fn invite_info_from_json(object: decoding.Object) -> InviteInfo {
  InviteInfo(
    code: decoding.string(object, "code"),
    space_id: decoding.string(object, "space_id"),
    space_name: decoding.string(object, "space_name"),
    description: decoding.string_or(object, "description", ""),
    member_count: decoding.int_or(object, "member_count", 0),
  )
}

pub type InviteLink {
  InviteLink(
    id: String,
    code: String,
    room_id: String,
    created_by: String,
    created_at: Timestamp,
    updated_at: Timestamp,
    /// When it stops working; None for one that works until it is revoked.
    expires_at: Option(Timestamp),
  )
}

pub fn invite_link_from_json(object: decoding.Object) -> InviteLink {
  InviteLink(
    id: decoding.string(object, "id"),
    code: decoding.string(object, "code"),
    room_id: decoding.string(object, "room_id"),
    created_by: decoding.string(object, "created_by"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
    expires_at: decoding.optional_time(object, "expires_at"),
  )
}

pub type Webhook {
  Webhook(
    id: String,
    room_id: String,
    username: String,
    avatar: Option(String),
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

pub fn webhook_from_json(object: decoding.Object) -> Webhook {
  Webhook(
    id: decoding.string(object, "id"),
    room_id: decoding.string(object, "room_id"),
    username: decoding.string(object, "username"),
    avatar: decoding.optional_string(object, "avatar"),
    created_at: decoding.time(object, "created_at"),
    updated_at: decoding.time(object, "updated_at"),
  )
}

pub type WebhookCreateResponse {
  WebhookCreateResponse(webhook: Webhook, token: String)
}

pub fn webhook_create_response_from_json(
  object: decoding.Object,
) -> WebhookCreateResponse {
  WebhookCreateResponse(
    webhook: decoding.object(object, "webhook")
      |> webhook_from_json,
    token: decoding.string(object, "token"),
  )
}

pub type CommandChoice {
  CommandChoice(
    name: String,
    /// A string or a number.
    value: JsonValue,
  )
}

pub fn command_choice_from_json(object: decoding.Object) -> CommandChoice {
  CommandChoice(
    name: decoding.string(object, "name"),
    value: case decoding.field(object, "value") {
      Some(value) -> json_value.from_dynamic(value)
      None -> panic as "a command choice has no value"
    },
  )
}

pub fn command_choice_to_json(choice: CommandChoice) -> json.Json {
  json.object([
    #("name", json.string(choice.name)),
    #("value", json_value.to_json(choice.value)),
  ])
}

/// What a command takes: an option that takes a value (the required ones come
/// first), or a subcommand or a group of them.
pub type CommandOption {
  CommandOption(
    /// A [command_option_type] value.
    type_: Int,
    name: String,
    description: String,
    required: Bool,
    /// The only values it takes, for string, integer and number options.
    choices: Option(List(CommandChoice)),
    min_value: Option(Float),
    max_value: Option(Float),
    min_length: Option(Int),
    max_length: Option(Int),
    room_types: Option(List(RoomType)),
    /// A subcommand's options, or a group's subcommands. None for an option
    /// that takes a value, and for a subcommand without options.
    options: Option(List(CommandOption)),
  )
}

pub fn command_option_from_json(object: decoding.Object) -> CommandOption {
  CommandOption(
    type_: decoding.int(object, "type"),
    name: decoding.string(object, "name"),
    description: decoding.string_or(object, "description", ""),
    required: decoding.bool_or(object, "required", False),
    choices: decoding.optional_objects(
      object,
      "choices",
      command_choice_from_json,
    ),
    min_value: decoding.optional_number(object, "min_value"),
    max_value: decoding.optional_number(object, "max_value"),
    min_length: decoding.optional_int(object, "min_length"),
    max_length: decoding.optional_int(object, "max_length"),
    room_types: decoding.optional_list(object, "room_types", fn(value) {
      room_type.from_int(decoding.int_value(value, "room_types"))
    }),
    options: decoding.optional_objects(
      object,
      "options",
      command_option_from_json,
    ),
  )
}

/// As the API takes it in a command to register: what's None or False is left
/// out.
pub fn command_option_to_json(option: CommandOption) -> json.Json {
  json.object(
    encoding.present([
      Some(#("type", json.int(option.type_))),
      Some(#("name", json.string(option.name))),
      Some(#("description", json.string(option.description))),
      case option.required {
        True -> Some(#("required", json.bool(True)))
        False -> None
      },
      encoding.optional_list_json(
        "choices",
        option.choices,
        command_choice_to_json,
      ),
      encoding.optional_list_json(
        "options",
        option.options,
        command_option_to_json,
      ),
      encoding.optional_json("min_value", option.min_value, json.float),
      encoding.optional_json("max_value", option.max_value, json.float),
      encoding.optional_int("min_length", option.min_length),
      encoding.optional_int("max_length", option.max_length),
      encoding.optional_list_json("room_types", option.room_types, fn(type_) {
        json.int(room_type.value(type_))
      }),
    ]),
  )
}

/// A chat command to register (`methods.create_command`,
/// `methods.overwrite_commands`).
pub type NewCommand {
  NewCommand(name: String, description: String, options: List(CommandOption))
}

pub fn new_command_to_json(command: NewCommand) -> json.Json {
  json.object([
    #("type", json.int(1)),
    #("name", json.string(command.name)),
    #("description", json.string(command.description)),
    #("options", json.array(command.options, command_option_to_json)),
  ])
}

/// A chat command an application registers.
pub type ApplicationCommand {
  ApplicationCommand(
    id: String,
    /// 1, a chat command.
    type_: Int,
    application_id: String,
    name: String,
    description: String,
    options: List(CommandOption),
    version: String,
  )
}

pub fn application_command_from_json(
  object: decoding.Object,
) -> ApplicationCommand {
  ApplicationCommand(
    id: decoding.string(object, "id"),
    type_: decoding.int_or(object, "type", 1),
    application_id: decoding.string(object, "application_id"),
    name: decoding.string(object, "name"),
    description: decoding.string_or(object, "description", ""),
    options: decoding.objects_or_empty(
      object,
      "options",
      command_option_from_json,
    ),
    version: decoding.string_or(object, "version", ""),
  )
}

pub type SpaceCommandApplication {
  SpaceCommandApplication(id: String, name: String, bot: user.InteractionUser)
}

pub fn space_command_application_from_json(
  object: decoding.Object,
) -> SpaceCommandApplication {
  SpaceCommandApplication(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    bot: decoding.object(object, "bot")
      |> user.interaction_user_from_json,
  )
}

/// The commands a member can use in a space: those of the applications whose
/// bots are in it.
pub type SpaceCommands {
  SpaceCommands(
    applications: List(SpaceCommandApplication),
    commands: List(ApplicationCommand),
  )
}

pub fn space_commands_from_json(object: decoding.Object) -> SpaceCommands {
  SpaceCommands(
    applications: decoding.objects_or_empty(
      object,
      "applications",
      space_command_application_from_json,
    ),
    commands: decoding.objects_or_empty(
      object,
      "commands",
      application_command_from_json,
    ),
  )
}

/// What a person's interaction answers: the type of the bot's first response
/// and, when the bot opened a modal, the modal and the application its submit
/// goes to.
pub type InteractionReply {
  InteractionReply(
    /// An [interaction_callback_type] value.
    type_: Int,
    /// The modal, as the API sends it: its `custom_id`, `title` and
    /// `components`.
    modal: Option(decoding.Object),
    /// The application whose bot opened the modal.
    application_id: Option(String),
  )
}

pub fn interaction_reply_from_json(
  object: decoding.Object,
) -> InteractionReply {
  InteractionReply(
    type_: decoding.int(object, "type"),
    modal: decoding.optional_object(object, "data"),
    application_id: decoding.optional_string(object, "application_id"),
  )
}

/// Whether the bot opened a modal: then `modal` and `application_id` are set.
pub fn interaction_reply_is_modal(reply: InteractionReply) -> Bool {
  reply.type_ == interaction_callback_type.modal
  && case reply.modal, reply.application_id {
    Some(_), Some(_) -> True
    _, _ -> False
  }
}

/// What a person sends about the component of a bot's message they used.
pub type ComponentUse {
  ComponentUse(
    custom_id: String,
    component_type: Int,
    /// What a select's choice was: its options' values, or the IDs of the
    /// members, roles or rooms.
    values: Option(List(String)),
  )
}

pub fn component_use_to_json(component: ComponentUse) -> json.Json {
  json.object(
    encoding.present([
      Some(#("custom_id", json.string(component.custom_id))),
      Some(#("component_type", json.int(component.component_type))),
      encoding.optional_list_json("values", component.values, json.string),
    ]),
  )
}

/// A command option's value, as it is sent.
pub type UsedOption {
  UsedOption(
    name: String,
    /// A [command_option_type] value.
    type_: Int,
    /// A string, a number or a bool.
    value: JsonValue,
  )
}

pub fn used_option_to_json(option: UsedOption) -> json.Json {
  json.object([
    #("name", json.string(option.name)),
    #("type", json.int(option.type_)),
    #("value", json_value.to_json(option.value)),
  ])
}

/// What a person sends about the command they used. A command with
/// subcommands is used through one of them: [subcommand] names it,
/// [subcommand_group] its group when it's in one, and [options] are the
/// subcommand's.
pub type CommandUse {
  CommandUse(
    id: String,
    name: String,
    /// The group of the [subcommand] used, when it's in one. A group goes
    /// with its subcommand: one without it is sent all the same, and the API
    /// refuses it with a 400 that says so (Dart's constructor asserts it in
    /// debug builds; see `command_use_is_whole`).
    subcommand_group: Option(String),
    /// The subcommand used, for a command with subcommands.
    subcommand: Option(String),
    options: List(UsedOption),
  )
}

/// A use of a command that names none of its subcommands, as before
/// subcommands.
pub fn command_use(
  id: String,
  name: String,
  options: List(UsedOption),
) -> CommandUse {
  CommandUse(
    id: id,
    name: name,
    subcommand_group: None,
    subcommand: None,
    options: options,
  )
}

/// Whether a use names a group only with one of its subcommands, as Dart's
/// assert checks.
pub fn command_use_is_whole(command: CommandUse) -> Bool {
  case command.subcommand_group, command.subcommand {
    Some(_), None -> False
    _, _ -> True
  }
}

/// The use as the API takes it: the subcommand's options under it, and the
/// subcommand under its group.
pub fn command_use_to_json(command: CommandUse) -> json.Json {
  let used = json.array(command.options, used_option_to_json)
  let used = case command.subcommand {
    Some(subcommand) ->
      json.preprocessed_array([
        json.object([
          #("name", json.string(subcommand)),
          #("type", json.int(command_option_type.subcommand)),
          #("options", used),
        ]),
      ])
    None -> used
  }
  let used = case command.subcommand_group {
    Some(group) ->
      json.preprocessed_array([
        json.object([
          #("name", json.string(group)),
          #("type", json.int(command_option_type.subcommand_group)),
          #("options", used),
        ]),
      ])
    None -> used
  }
  json.object([
    #("id", json.string(command.id)),
    #("name", json.string(command.name)),
    #("type", json.int(1)),
    #("options", used),
  ])
}
