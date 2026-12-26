//// The models of duvet_client 2.5 to 3.2: a custom status, a space's default
//// notifications, bans and their events, subcommands, a reaction's emoji,
//// voice moderation and its events. And of 4.1, how a user's mention looks.

import gleam/dict
import gleam/dynamic
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleeunit/should
import libduvet/model/command_option_type
import libduvet/model/conversation
import libduvet/model/decoding
import libduvet/model/envelope
import libduvet/model/event
import libduvet/model/notification_level
import libduvet/model/ready
import libduvet/model/rest
import libduvet/model/space
import libduvet/model/user
import support/api_client
import support/events
import support/fixtures

fn status_of(
  text: Option(String),
  emoji: Option(String),
) -> #(Option(String), Option(String)) {
  #(text, emoji)
}

pub fn a_custom_status_its_text_and_emoji_or_none_test() {
  let reads = [
    #("user", fn(object) {
      let u = user.from_json(object)
      status_of(u.status_text, u.status_emoji)
    }),
    #("user_me", fn(object) {
      let u = user.user_me_from_json(object)
      status_of(u.status_text, u.status_emoji)
    }),
    #("user_update_event", fn(object) {
      let u = event.user_update_from_json(object)
      status_of(u.status_text, u.status_emoji)
    }),
    #("ready_event", fn(object) {
      let u = ready.ready_data_from_json(object).user
      status_of(u.status_text, u.status_emoji)
    }),
    #("space_member", fn(object) {
      let u = rest.space_member_with_user_from_json(object).user
      status_of(u.status_text, u.status_emoji)
    }),
    #("conversation_member_row", fn(object) {
      let assert Some(u) =
        conversation.conversation_member_from_json(object).user
      status_of(u.status_text, u.status_emoji)
    }),
    #("friend", fn(object) {
      let assert Some(u) = conversation.friend_from_json(object).user
      status_of(u.status_text, u.status_emoji)
    }),
  ]
  list.each(reads, fn(row) {
    let #(name, read) = row
    should.equal(read(fixtures.load(name, "full")), #(
      Some("s-string"),
      Some("s-string"),
    ))
    should.equal(read(fixtures.load(name, "nulls")), #(None, None))
  })
  // An API from before custom statuses leaves both out: none.
  list.each(list.take(reads, 3), fn(row) {
    let #(name, read) = row
    let older =
      fixtures.load(name, "full")
      |> fixtures.without("status_text")
      |> fixtures.without("status_emoji")
    should.equal(read(older), #(None, None))
  })
}

pub fn how_a_mention_looks_or_none_test() {
  // A user as each answer and event carries one, READY's own among them, and
  // CONVERSATION_MEMBER_ADD, which has it beside the member's name.
  let reads = [
    #("user", fn(object) { user.from_json(object).mention_style }),
    #("user_me", fn(object) { user.user_me_from_json(object).mention_style }),
    #("user_update_event", fn(object) {
      event.user_update_from_json(object).mention_style
    }),
    #("space_member", fn(object) {
      rest.space_member_with_user_from_json(object).user.mention_style
    }),
    #("friend", fn(object) {
      let assert Some(u) = conversation.friend_from_json(object).user
      u.mention_style
    }),
    #("conversation_member_row", fn(object) {
      let assert Some(u) =
        conversation.conversation_member_from_json(object).user
      u.mention_style
    }),
    #("conversation_member_add_event", fn(object) {
      event.conversation_member_add_from_json(object).mention_style
    }),
    #("ready_event", fn(object) {
      ready.ready_data_from_json(object).user.mention_style
    }),
  ]
  list.each(reads, fn(row) {
    let #(name, read) = row
    should.equal(#(name, read(fixtures.load(name, "full"))), #(
      name,
      Some(user.MentionStyle(colors: ["s-string"], emoji: Some("s-string"))),
    ))
    should.equal(#(name, read(fixtures.load(name, "nulls"))), #(name, None))
  })
  // An API from before mention styles leaves it out: none.
  list.each(list.take(reads, 3), fn(row) {
    let #(name, read) = row
    let older = fixtures.load(name, "full") |> fixtures.without("mention_style")
    should.equal(read(older), None)
  })
}

pub fn a_mention_style_with_no_emoji_reads_and_goes_back_test() {
  let text = "{\"colors\":[\"#ff0000\",\"#00ff00\"],\"emoji\":null}"
  let plain = user.mention_style_from_json(api_client.parse(text))
  should.equal(
    plain,
    user.MentionStyle(colors: ["#ff0000", "#00ff00"], emoji: None),
  )
  should.equal(json.to_string(user.mention_style_to_json(plain)), text)
}

pub fn a_spaces_default_notifications_only_mentions_without_them_test() {
  let full = fixtures.load("space", "full")
  should.equal(
    space.space_from_json(events.with(
      full,
      "default_notifications",
      dynamic.int(0),
    )).default_notifications,
    notification_level.all,
  )
  // A server from before them leaves the field out.
  should.equal(
    space.space_from_json(fixtures.without(full, "default_notifications")).default_notifications,
    notification_level.mentions,
  )
}

fn user_with_id(object: decoding.Object, id: String) -> dynamic.Dynamic {
  let assert Some(user) = decoding.optional_object(object, "user")
  dict.insert(user, "id", dynamic.string(id))
  |> dict.to_list
  |> list.map(fn(pair) { #(dynamic.string(pair.0), pair.1) })
  |> dynamic.properties
}

pub fn a_ban_whose_where_who_banned_them_and_why_test() {
  let json = fixtures.load("space_ban", "full")
  let ban =
    json
    |> events.with("space_id", dynamic.string("s1"))
    |> events.with("user_id", dynamic.string("u2"))
    |> events.with("user", user_with_id(json, "u2"))
    |> events.with("reason", dynamic.string("spam"))
    |> events.with("banned_by", dynamic.string("u1"))
    |> rest.space_ban_from_json
  should.equal(
    #(ban.space_id, ban.user_id, ban.user.id, ban.banned_by, ban.reason),
    #("s1", "u2", "u2", "u1", Some("spam")),
  )
}

pub fn a_command_with_subcommands_as_the_members_list_has_it_test() {
  let json = fixtures.load("space_commands", "full")
  let assert Some([command]) =
    decoding.optional_list(json, "commands", fn(value) {
      decoding.object_value(value, "commands")
    })
  let group = fixtures.load("command_option_group", "full")
  let reset =
    dict.from_list([
      #("type", dynamic.int(1)),
      #("name", dynamic.string("reset")),
      #("description", dynamic.string("Resets")),
    ])
  let as_dynamic = fn(object: decoding.Object) {
    object
    |> dict.to_list
    |> list.map(fn(pair) { #(dynamic.string(pair.0), pair.1) })
    |> dynamic.properties
  }
  let command =
    events.with(
      command,
      "options",
      dynamic.list([as_dynamic(group), as_dynamic(reset)]),
    )
  let commands =
    rest.space_commands_from_json(events.with(
      json,
      "commands",
      dynamic.list([as_dynamic(command)]),
    ))
  let assert [listed] = commands.commands
  let assert [user_group, reset_option] = listed.options
  should.equal(user_group.type_, command_option_type.subcommand_group)
  let assert Some([subcommand]) = user_group.options
  let assert Some([option]) = subcommand.options
  should.equal(option.name, "s-string")
  // A subcommand without options: the API leaves them out.
  should.equal(#(reset_option.type_, reset_option.options), #(
    command_option_type.subcommand,
    None,
  ))
}

pub fn space_ban_add_the_ban_and_space_ban_remove_whose_ban_where_test() {
  let json = fixtures.load("space_ban", "full")
  let assert envelope.SpaceBanAddedEvent(added) =
    events.dispatch(
      "SPACE_BAN_ADD",
      json
        |> events.with("space_id", dynamic.string("s1"))
        |> events.with("user_id", dynamic.string("u2"))
        |> events.with("banned_by", dynamic.string("u1")),
    )
  should.equal(
    #(added.space_id, added.user_id, added.banned_by, added.reason),
    #("s1", "u2", "u1", decoding.optional_string(json, "reason")),
  )
  let assert Some(user) = decoding.optional_object(json, "user")
  should.equal(added.user.id, decoding.string(user, "id"))
  // Without a reason.
  let assert envelope.SpaceBanAddedEvent(bare) =
    events.dispatch("SPACE_BAN_ADD", fixtures.load("space_ban", "nulls"))
  should.equal(bare.reason, None)
  let assert envelope.SpaceBanRemovedEvent(removed) =
    events.dispatch(
      "SPACE_BAN_REMOVE",
      dict.from_list([
        #("space_id", dynamic.string("s1")),
        #("user_id", dynamic.string("u2")),
      ]),
    )
  should.equal(#(removed.space_id, removed.user_id), #("s1", "u2"))
}

pub fn a_reaction_taken_back_names_its_custom_emoji_by_its_id_test() {
  list.each(["reaction_remove_event", "dm_reaction_remove_event"], fn(name) {
    let full = fixtures.load(name, "full")
    let assert Some(id) = decoding.optional_string(full, "emoji_id")
    should.equal(event.reaction_remove_from_json(full).emoji_id, Some(id))
    should.equal(
      event.reaction_remove_from_json(fixtures.load(name, "partial")).emoji_id,
      None,
    )
  })
}

pub fn voice_moderation_who_is_muted_and_deafened_moves_disconnects_test() {
  // The member as a moderator's change leaves them, and as listed.
  let assert envelope.SpaceMemberUpdatedEvent(muted) =
    events.dispatch(
      "SPACE_MEMBER_UPDATE",
      fixtures.load("space_member_update_event", "full"),
    )
  should.equal(#(muted.voice_muted, muted.voice_deafened), #(True, True))
  let assert envelope.SpaceMemberUpdatedEvent(lifted) =
    events.dispatch(
      "SPACE_MEMBER_UPDATE",
      fixtures.load("space_member_update_event", "nulls"),
    )
  should.equal(#(lifted.voice_muted, lifted.voice_deafened), #(False, False))
  let listed =
    rest.space_member_with_user_from_json(fixtures.load("space_member", "full"))
  should.equal(#(listed.voice_muted, listed.voice_deafened), #(True, True))

  // SPACE_CREATE's members and voice states; none listed while nobody is.
  let assert envelope.SpaceCreateEvent(created) =
    events.dispatch("SPACE_CREATE", fixtures.load("space_create_event", "full"))
  should.equal(created.voice_muted, ["s-string"])
  should.equal(created.voice_deafened, ["s-string"])
  let assert Some([state]) = created.voice_states
  should.equal(#(state.server_muted, state.server_deafened), #(True, True))
  let assert envelope.SpaceCreateEvent(none) =
    events.dispatch(
      "SPACE_CREATE",
      fixtures.load("space_create_event", "nulls"),
    )
  should.equal(#(none.voice_muted, none.voice_deafened), #([], []))
  let assert envelope.VoiceStateUpdatedEvent(update) =
    events.dispatch(
      "VOICE_STATE_UPDATE",
      fixtures.load("voice_state_update_event", "full"),
    )
  should.equal(#(update.server_muted, update.server_deafened), #(True, True))

  // From a server before voice moderation: nobody is.
  let older_member =
    fixtures.load("space_member_update_event", "full")
    |> fixtures.without("voice_muted")
    |> fixtures.without("voice_deafened")
    |> space.member_from_json
  should.equal(#(older_member.voice_muted, older_member.voice_deafened), #(
    False,
    False,
  ))
  let older_state =
    fixtures.load("voice_state_update_event", "full")
    |> fixtures.without("server_muted")
    |> fixtures.without("server_deafened")
    |> event.voice_state_update_from_json
  should.equal(#(older_state.server_muted, older_state.server_deafened), #(
    False,
    False,
  ))

  let assert envelope.VoiceMovedEvent(move) =
    events.dispatch(
      "VOICE_MOVE",
      dict.from_list([
        #("from_room_id", dynamic.string("r1")),
        #("room_id", dynamic.string("r2")),
      ]),
    )
  should.equal(#(move.from_room_id, move.room_id), #("r1", "r2"))
  let assert envelope.VoiceSessionReplacedPayloadEvent(disconnected) =
    events.dispatch(
      "VOICE_SESSION_REPLACED",
      dict.from_list([
        #("room_id", dynamic.string("r1")),
        #("reason", dynamic.string("disconnected")),
      ]),
    )
  should.equal(disconnected.reason, Some("disconnected"))
}

pub fn notification_settings_update_its_place_and_level_or_none_test() {
  let assert envelope.NotificationSettingsUpdatedEvent(set) =
    events.dispatch(
      "NOTIFICATION_SETTINGS_UPDATE",
      fixtures.load("notification_settings_update_event", "full"),
    )
  should.be_true(set.level != None)
  let assert envelope.NotificationSettingsUpdatedEvent(cleared) =
    events.dispatch(
      "NOTIFICATION_SETTINGS_UPDATE",
      fixtures.load("notification_settings_update_event", "nulls"),
    )
  should.equal(cleared.level, None)
}

pub fn team_update_is_the_team_as_it_is_now_test() {
  let json = fixtures.load("team", "full")
  let assert envelope.TeamUpdatedEvent(team) =
    events.dispatch("TEAM_UPDATE", json)
  should.equal(team.owner_id, decoding.string(json, "owner_id"))
}
