//// Forwarding a room's message to another room, and where a forward says it
//// came from.

import gleam/dynamic
import gleam/list
import gleam/option.{None, Some}
import gleeunit/should
import libduvet/http/methods
import libduvet/model/decoding
import libduvet/model/message
import libduvet/model/rest
import support/api_client
import support/fixtures
import support/mock_transport

pub fn forward_message_names_the_message_and_nothing_else_test() {
  let #(api, mock) =
    api_client.with(fn(_) {
      Ok(mock_transport.response(200, fixtures.text("message_response", "full")))
    })
  let assert Ok(forward) =
    methods.forward_message(
      api,
      "r1",
      from_room_id: "r0",
      message_id: "m0",
      nonce: Some("n1"),
    )
  let assert Ok(_) =
    methods.forward_message(
      api,
      "r1",
      from_room_id: "r0",
      message_id: "m0",
      nonce: None,
    )
  should.equal(api_client.routes(mock), [
    "POST /api/rooms/r1/messages",
    "POST /api/rooms/r1/messages",
  ])
  // Any content, an empty one aside, is a 400 from the API.
  should.equal(list.map(mock_transport.sent(mock), mock_transport.body_text), [
    "{\"forward\":{\"room_id\":\"r0\",\"message_id\":\"m0\"},\"nonce\":\"n1\"}",
    "{\"forward\":{\"room_id\":\"r0\",\"message_id\":\"m0\"}}",
  ])
  should.be_true(option.is_some(forward.forwarded_from))
}

pub fn a_forward_says_where_it_came_from_test() {
  list.each(
    ["message_response", "message_create", "thread_message", "message_model"],
    fn(name) {
      let assert [full, nulls, partial] = fixtures.variants(name, ["room_id"])
      let sent = decoding.object(full.1, "forwarded_from")
      should.equal(
        message.from_json(full.1).forwarded_from,
        Some(message.ForwardOrigin(
          message_id: decoding.string(sent, "message_id"),
          room_id: decoding.string(sent, "room_id"),
          space_id: decoding.string(sent, "space_id"),
          author_id: Some(decoding.string(sent, "author_id")),
        )),
      )
      // A message whose author the API doesn't know.
      let assert Some(unknown) = message.from_json(partial.1).forwarded_from
      should.equal(unknown.author_id, None)
      // The API leaves it out of every other message.
      should.equal(message.from_json(nulls.1).forwarded_from, None)
    },
  )
  let update = message.from_json(fixtures.load("message_update", "full"))
  should.equal(update.forwarded_from, None)
  let found =
    rest.message_search_response_from_json(
      fixtures.load("message_search", "full"),
      message.from_json,
    )
  let assert [first, ..] = found.messages
  should.be_true(option.is_some(first.forwarded_from))
  let named =
    fixtures.load("message_model", "full")
    |> fixtures.with("author_name", dynamic.string("ana"))
    |> message.message_from_json
  should.be_true(option.is_some(named.forwarded_from))
}
