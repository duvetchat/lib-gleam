//// Push registration, notification levels and a space's default, a custom
//// status, how a user's mention looks, a subcommand's use, and the conversation calls that may no longer
//// send in the clear.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import libduvet/error
import libduvet/http/methods
import libduvet/json_value
import libduvet/model/command_option_type
import libduvet/model/decoding
import libduvet/model/notification_level
import libduvet/model/notification_target
import libduvet/model/rest
import libduvet/model/user
import support/api_client
import support/fixtures
import support/mock_transport

fn no_body(request) -> Bool {
  mock_transport.body_text(request) == ""
  && !mock_transport.has_header(request, "Content-Type")
}

pub fn set_push_registration_puts_the_phones_fid_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(methods.set_push_registration(api, "f1"), Ok(Nil))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), ["PUT /api/users/@me/push-registration"])
  should.equal(mock_transport.body_text(sent), "{\"fid\":\"f1\"}")
}

pub fn delete_push_registration_deletes_the_sessions_with_no_body_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(methods.delete_push_registration(api), Ok(Nil))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), [
    "DELETE /api/users/@me/push-registration",
  ])
  should.be_true(no_body(sent))
}

pub fn a_bots_403_is_an_auth_error_test() {
  let #(api, _) =
    api_client.with(fn(_) {
      Ok(
        api_client.answer(
          403,
          "{\"error\":\"bots cannot access this endpoint\"}",
          [],
        ),
      )
    })
  let assert Error(error.AuthError(_)) =
    methods.set_push_registration(api, "f1")
}

fn setting() -> decoding.Object {
  fixtures.load("notification_setting", "full")
}

fn setting_json() -> json.Json {
  json_value.to_json(json_value.from_object(setting()))
}

pub fn get_notification_settings_lists_the_levels_the_user_chose_test() {
  let #(api, mock) =
    api_client.answering(json.preprocessed_array([setting_json()]))
  let assert Ok([level]) = methods.get_notification_settings(api)
  should.equal(api_client.routes(mock), [
    "GET /api/users/@me/notification-settings",
  ])
  should.equal(#(level.target_id, level.level), #(
    decoding.string(setting(), "target_id"),
    notification_level.nothing,
  ))
}

pub fn set_notification_level_puts_the_places_kind_and_level_test() {
  let #(api, mock) = api_client.answering(setting_json())
  let assert Ok(saved) =
    methods.set_notification_level(
      api,
      "r1",
      notification_target.room,
      notification_level.nothing,
    )
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), [
    "PUT /api/users/@me/notification-settings/r1",
  ])
  should.equal(
    mock_transport.body_text(sent),
    "{\"target_type\":1,\"level\":2}",
  )
  should.equal(saved.target_type, notification_target.conversation)
}

pub fn clear_notification_level_deletes_the_places_level_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(methods.clear_notification_level(api, "r1"), Ok(Nil))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), [
    "DELETE /api/users/@me/notification-settings/r1",
  ])
  should.be_true(no_body(sent))
}

pub fn update_space_sends_the_spaces_default_in_json_and_in_a_form_test() {
  let #(api, mock) =
    api_client.answering(json.object([#("id", json.string("s1"))]))
  let update = fn(remove_icon, level) {
    methods.update_space(
      api,
      "s1",
      name: None,
      description: None,
      locale: None,
      banner: None,
      icon: None,
      remove_banner: False,
      remove_icon: remove_icon,
      default_notifications: Some(level),
      on_progress: None,
    )
  }
  let _ = update(False, notification_level.all)
  let _ = update(True, notification_level.mentions)
  let assert [plain, form] = mock_transport.sent(mock)
  should.equal(mock_transport.body_text(plain), "{\"default_notifications\":0}")
  should.be_true(string.contains(
    mock_transport.body_text(form),
    "name=\"default_notifications\"\r\n\r\n1",
  ))
  // Nothing isn't a default: nothing is sent.
  let assert Error(error.InvalidArgument(_)) =
    update(False, notification_level.nothing)
  should.equal(list.length(mock_transport.sent(mock)), 2)
}

fn user_me_json() -> json.Json {
  json.object([
    #("id", json.string("u1")),
    #("username", json.string("me")),
    #("email_verified", json.bool(True)),
    #("bio", json.null()),
    #("status_text", json.string("Shipping")),
    #("status_emoji", json.string("🚀")),
    #("created_at", json.string(api_client.time)),
    #("updated_at", json.string(api_client.time)),
  ])
}

pub fn update_user_sends_the_custom_status_an_empty_one_clearing_it_test() {
  let #(api, mock) = api_client.answering(user_me_json())
  let update = fn(text, emoji) {
    methods.update_user(
      api,
      username: None,
      alias: None,
      clear_alias: False,
      avatar: None,
      clear_avatar: False,
      banner: None,
      clear_banner: False,
      bio: None,
      status_text: text,
      status_emoji: emoji,
      mention_style: None,
      clear_mention_style: False,
    )
  }
  let assert Ok(me) = update(Some("Shipping"), Some("🚀"))
  let _ = update(None, Some(""))
  should.equal(list.map(mock_transport.sent(mock), mock_transport.body_text), [
    "{\"status_text\":\"Shipping\",\"status_emoji\":\"🚀\"}",
    "{\"status_emoji\":\"\"}",
  ])
  should.equal(#(me.status_text, me.status_emoji), #(
    Some("Shipping"),
    Some("🚀"),
  ))
}

pub fn update_user_sends_the_mention_style_whole_and_null_clears_it_test() {
  let #(api, mock) = api_client.answering(user_me_json())
  let update = fn(style, clear) {
    methods.update_user(
      api,
      username: None,
      alias: None,
      clear_alias: False,
      avatar: None,
      clear_avatar: False,
      banner: None,
      clear_banner: False,
      bio: None,
      status_text: None,
      status_emoji: None,
      mention_style: style,
      clear_mention_style: clear,
    )
  }
  let style =
    user.MentionStyle(colors: ["#7c5cff", "#ff5c8a"], emoji: Some("🚀"))
  let _ = update(Some(style), False)
  let _ = update(Some(user.MentionStyle(..style, emoji: None)), True)
  let _ = update(None, True)
  let _ = update(None, False)
  should.equal(list.map(mock_transport.sent(mock), mock_transport.body_text), [
    "{\"mention_style\":{\"colors\":[\"#7c5cff\",\"#ff5c8a\"],\"emoji\":\"🚀\"}}",
    "{\"mention_style\":{\"colors\":[\"#7c5cff\",\"#ff5c8a\"],\"emoji\":null}}",
    "{\"mention_style\":null}",
    "{}",
  ])
}

pub fn a_subcommands_use_in_its_group_or_not_test() {
  let #(api, mock) = api_client.answering(json.object([#("type", json.int(4))]))
  let _ =
    methods.use_command(
      api,
      "r1",
      "app1",
      rest.CommandUse(
        id: "cmd1",
        name: "permissions",
        subcommand_group: Some("user"),
        subcommand: Some("get"),
        options: [
          rest.UsedOption(
            name: "user",
            type_: command_option_type.user,
            value: json_value.JsonString("u1"),
          ),
        ],
      ),
    )
  let _ =
    methods.use_command(
      api,
      "r1",
      "app1",
      rest.CommandUse(
        id: "cmd1",
        name: "permissions",
        subcommand_group: None,
        subcommand: Some("reset"),
        options: [],
      ),
    )
  let data = fn(request) {
    let text = mock_transport.body_text(request)
    let assert [_, after] = string.split(text, "\"data\":")
    after
  }
  let assert [grouped, alone] = mock_transport.sent(mock)
  should.be_true(string.starts_with(
    data(grouped),
    "{\"id\":\"cmd1\",\"name\":\"permissions\",\"type\":1,\"options\":[{\"name\":\"user\",\"type\":2,\"options\":[{\"name\":\"get\",\"type\":1,\"options\":[{\"name\":\"user\",\"type\":6,\"value\":\"u1\"}]}]}]}",
  ))
  should.be_true(string.starts_with(
    data(alone),
    "{\"id\":\"cmd1\",\"name\":\"permissions\",\"type\":1,\"options\":[{\"name\":\"reset\",\"type\":1,\"options\":[]}]}",
  ))
}

pub fn a_group_without_its_subcommand_isnt_whole_test() {
  should.be_false(
    rest.command_use_is_whole(
      rest.CommandUse(
        id: "cmd1",
        name: "permissions",
        subcommand_group: Some("user"),
        subcommand: None,
        options: [],
      ),
    ),
  )
  should.be_true(rest.command_use_is_whole(rest.command_use("c", "x", [])))
}

/// The conversation calls that sent a message's text, a recording or a change
/// of members without its group's commit are gone (duvet_client 3.0): none of
/// `http/methods` posts a conversation's message or changes its members.
pub fn no_call_sends_a_conversations_text_in_the_clear_test() {
  let source = fixtures.read_text("src/libduvet/http/methods.gleam")
  let functions = string.split(source, "\npub fn ")
  let offending =
    list.filter_map(functions, fn(function) {
      let to_conversation =
        string.contains(function, "\"/api/users/@me/conversations/\"")
      let sends =
        string.contains(function, "request_message(")
        || string.contains(function, "request_voice_note(")
        || string.contains(function, "\"/members\"")
        || string.contains(function, "<> \"/members/\" <>")
      case to_conversation && sends {
        True -> {
          let assert [name, ..] = string.split(function, "(")
          Ok(name)
        }
        False -> Error(Nil)
      }
    })
  should.equal(offending, [])
}
