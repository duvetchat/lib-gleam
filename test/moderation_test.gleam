//// Kicks and bans, voice moderation, ownership transfers and deleting the
//// account.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import libduvet/error
import libduvet/http/methods
import libduvet/json_value
import libduvet/model/decoding
import libduvet/model/rest
import support/api_client
import support/fixtures
import support/mock_transport

fn ban_fixture() -> decoding.Object {
  fixtures.load("space_ban", "full")
}

fn ban_answer(status: Int) {
  let body =
    json.to_string(json_value.to_json(json_value.from_object(ban_fixture())))
  fn(_) { Ok(api_client.answer(status, body, [])) }
}

fn has_no_body(request) -> Bool {
  mock_transport.body_text(request) == ""
  && !mock_transport.has_header(request, "Content-Type")
}

pub fn kick_member_deletes_the_member_by_member_id_with_no_body_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(methods.kick_member(api, "s1", "mem1"), Ok(Nil))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), ["DELETE /api/spaces/s1/members/mem1"])
  should.be_true(has_no_body(sent))
}

pub fn kick_member_a_refusal_keeps_its_status_and_body_test() {
  let body =
    "{\"error\":\"you can only kick or ban members whose highest role is below your highest role\"}"
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(403, body, [])) })
  let assert Error(error.AuthError(failure)) =
    methods.kick_member(api, "s1", "mem1")
  should.equal(#(failure.status_code, failure.body), #(403, Some(body)))
}

pub fn ban_user_sends_the_reason_as_json_and_no_body_without_one_test() {
  let #(api, mock) = api_client.with(ban_answer(201))
  let _ = methods.ban_user(api, "s1", "u2", reason: Some("spamming"))
  let _ = methods.ban_user(api, "s1", "u2", reason: None)
  let _ = methods.ban_user(api, "s1", "u2", reason: Some(""))
  should.equal(
    api_client.routes(mock),
    list.repeat("PUT /api/spaces/s1/bans/u2", 3),
  )
  let assert [with_reason, ..without] = mock_transport.sent(mock)
  should.equal(
    mock_transport.body_text(with_reason),
    "{\"reason\":\"spamming\"}",
  )
  should.equal(
    mock_transport.header(with_reason, "Content-Type"),
    Ok("application/json"),
  )
  // No body: the API reads it as no reason.
  list.each(without, fn(request) { should.be_true(has_no_body(request)) })
}

pub fn ban_user_answers_the_ban_and_whether_it_is_new_test() {
  let ban = ban_fixture()
  let #(api, _) = api_client.with(ban_answer(201))
  let assert Ok(banned) =
    methods.ban_user(api, "s1", "u2", reason: Some("spamming"))
  should.be_true(banned.created)
  should.equal(
    #(banned.ban.user_id, banned.ban.reason, banned.ban.user.username),
    #(
      decoding.string(ban, "user_id"),
      decoding.optional_string(ban, "reason"),
      "s-string",
    ),
  )
  // Banned already: the ban as it was, its reason included.
  let #(again_api, _) = api_client.with(ban_answer(200))
  let assert Ok(again) =
    methods.ban_user(again_api, "s1", "u2", reason: Some("again"))
  should.equal(#(again.created, again.ban.reason), #(
    False,
    decoding.optional_string(ban, "reason"),
  ))
}

pub fn unban_user_deletes_the_ban_and_one_that_isnt_there_is_a_404_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(methods.unban_user(api, "s1", "u2"), Ok(Nil))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), ["DELETE /api/spaces/s1/bans/u2"])
  should.be_true(has_no_body(sent))
  let body = "{\"error\":\"ban not found\"}"
  let #(missing, _) =
    api_client.with(fn(_) { Ok(api_client.answer(404, body, [])) })
  let assert Error(error.ApiError(failure)) =
    methods.unban_user(missing, "s1", "u2")
  should.equal(#(failure.status_code, failure.body), #(404, Some(body)))
}

pub fn get_space_bans_pages_by_user_id_test() {
  let ban = ban_fixture()
  let #(api, mock) =
    api_client.answering(
      json.preprocessed_array([json_value.to_json(json_value.from_object(ban))]),
    )
  let assert Ok([first]) =
    methods.get_space_bans(api, "s1", after: None, count: 50)
  let _ = methods.get_space_bans(api, "s1", after: Some("u2"), count: 100)
  should.equal(first.user_id, decoding.string(ban, "user_id"))
  should.equal(
    api_client.routes(mock),
    list.repeat("GET /api/spaces/s1/bans", 2),
  )
  let assert [page, next] = mock_transport.sent(mock)
  should.equal(mock_transport.query(page), [#("count", "50")])
  should.equal(mock_transport.query(next), [
    #("count", "100"),
    #("after", "u2"),
  ])
}

pub fn set_member_voice_sends_what_is_given_a_disconnect_as_a_null_room_test() {
  // The member the API answers, as SPACE_MEMBER_UPDATE carries it too.
  let member = fixtures.load("space_member_update_event", "full")
  let #(api, mock) =
    api_client.answering(json_value.to_json(json_value.from_object(member)))
  let voice = fn(muted, deafened, room_id, disconnect) {
    methods.set_member_voice(
      api,
      "s1",
      "mem1",
      muted: muted,
      deafened: deafened,
      room_id: room_id,
      disconnect: disconnect,
    )
  }
  let assert Ok(muted) = voice(Some(True), None, None, False)
  let _ = voice(None, Some(False), None, False)
  let _ = voice(Some(True), None, Some("r2"), False)
  let _ = voice(None, None, None, True)
  should.equal(
    api_client.routes(mock),
    list.repeat("PATCH /api/spaces/s1/members/mem1/voice", 4),
  )
  // Left out, the room stays: no move.
  should.equal(list.map(mock_transport.sent(mock), mock_transport.body_text), [
    "{\"muted\":true}",
    "{\"deafened\":false}",
    "{\"muted\":true,\"room_id\":\"r2\"}",
    "{\"room_id\":null}",
  ])
  should.equal(#(muted.id, muted.voice_muted, muted.voice_deafened), #(
    decoding.string(member, "id"),
    True,
    True,
  ))
  // A move and a disconnect at once: nothing is sent.
  let assert Error(error.InvalidArgument(_)) =
    voice(None, None, Some("r2"), True)
  should.equal(list.length(mock_transport.sent(mock)), 4)
}

fn owned(id: String) -> json.Json {
  json.object([
    #("id", json.string(id)),
    #("name", json.string("S")),
    #("owner_id", json.string("u2")),
    #("created_at", json.string(api_client.time)),
    #("updated_at", json.string(api_client.time)),
  ])
}

pub fn transfer_space_ownership_puts_the_new_owner_and_answers_the_space_test() {
  let #(api, mock) = api_client.answering(owned("s1"))
  let assert Ok(space) = methods.transfer_space_ownership(api, "s1", "u2")
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), ["PUT /api/spaces/s1/owner"])
  should.equal(mock_transport.body_text(sent), "{\"user_id\":\"u2\"}")
  should.equal(#(space.id, space.owner_id), #("s1", "u2"))
}

pub fn transfer_team_ownership_puts_the_new_owner_and_answers_the_team_test() {
  let #(api, mock) = api_client.answering(owned("t1"))
  let assert Ok(team) = methods.transfer_team_ownership(api, "t1", "u2")
  let assert [sent] = mock_transport.sent(mock)
  should.equal(api_client.routes(mock), ["PUT /api/users/@me/teams/t1/owner"])
  should.equal(mock_transport.body_text(sent), "{\"user_id\":\"u2\"}")
  should.equal(#(team.id, team.owner_id), #("t1", "u2"))
}

pub fn an_ownership_refusal_keeps_its_status_and_body_test() {
  let space_body = "{\"error\":\"only the space's owner can transfer it\"}"
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(403, space_body, [])) })
  let assert Error(failure) = methods.transfer_space_ownership(api, "s1", "u2")
  should.equal(error.status_code(failure), Some(403))
  let team_body = "{\"error\":\"the new owner must verify their email first\"}"
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(400, team_body, [])) })
  let assert Error(error.ApiError(failure)) =
    methods.transfer_team_ownership(api, "t1", "u2")
  should.equal(#(failure.status_code, failure.body), #(400, Some(team_body)))
}

pub fn delete_account_deletes_me_with_the_password_and_each_statement_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  let _ =
    methods.delete_account(api, "pw", statements: [
      rest.AccountLeaveStatement(conversation_id: "c1", statement: "AAEC"),
    ])
  let _ = methods.delete_account(api, "pw", statements: [])
  should.equal(api_client.routes(mock), list.repeat("DELETE /api/users/@me", 2))
  should.equal(list.map(mock_transport.sent(mock), mock_transport.body_text), [
    "{\"password\":\"pw\",\"statements\":[{\"conversation_id\":\"c1\",\"statement\":\"AAEC\"}]}",
    "{\"password\":\"pw\",\"statements\":[]}",
  ])
}

fn deleting(status: Int, body: String) -> error.DuvetError {
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(status, body, [])) })
  let assert Error(failure) = methods.delete_account(api, "pw", statements: [])
  failure
}

pub fn owned_spaces_and_teams_are_their_refusal_test() {
  let place = fn(id, name) { error.OwnedPlace(id: id, name: name) }
  should.equal(
    error.refusal(deleting(
      409,
      "{\"error\":\"transfer or delete them first\",\"spaces\":[{\"id\":\"s1\",\"name\":\"S\"}],\"teams\":[{\"id\":\"t1\",\"name\":\"T\"}]}",
    )),
    Some(
      error.AccountOwnsPlaces(spaces: [place("s1", "S")], teams: [
        place("t1", "T"),
      ]),
    ),
  )
  // Go writes an empty list as null.
  should.equal(
    error.refusal(deleting(
      409,
      "{\"error\":\"transfer or delete them first\",\"spaces\":[{\"id\":\"s1\",\"name\":\"S\"}],\"teams\":null}",
    )),
    Some(error.AccountOwnsPlaces(spaces: [place("s1", "S")], teams: [])),
  )
}

pub fn missing_statements_are_their_refusal_test() {
  should.equal(
    error.refusal(deleting(
      409,
      "{\"error\":\"sign a leave statement for each of these groups with this session's device\",\"conversations\":[\"c1\",\"c2\"]}",
    )),
    Some(error.StatementsNeeded(conversations: ["c1", "c2"])),
  )
}

pub fn a_refused_statement_names_its_group_as_a_400_or_a_403_test() {
  list.each([400, 403], fn(status) {
    let failure =
      deleting(
        status,
        "{\"error\":\"leave statement refused\",\"conversation_id\":\"c1\"}",
      )
    should.equal(error.status_code(failure), Some(status))
    should.equal(
      error.refusal(failure),
      Some(error.LeaveRefused(conversation_id: "c1")),
    )
  })
}

pub fn a_wrong_password_and_an_unlisted_device_stay_as_they_were_test() {
  let wrong = deleting(400, "{\"error\":\"invalid password\"}")
  should.equal(error.refusal(wrong), Some(error.Refused))
  should.equal(error.status_code(wrong), Some(400))
  let unlisted =
    deleting(403, "{\"error\":\"this device isn't on your device list\"}")
  should.be_true(case unlisted {
    error.AuthError(_) -> True
    _ -> False
  })
  should.be_true(string.contains(
    error.to_string(unlisted),
    "DuvetAuthException",
  ))
}
