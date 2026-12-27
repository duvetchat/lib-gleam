//// The user's favourite emojis and stickers: their list, one added and one
//// removed, and the events that keep the list current.

import gleam/dict
import gleam/dynamic
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleeunit/should
import libduvet/error
import libduvet/http/methods
import libduvet/json_value
import libduvet/model/decoding
import libduvet/model/envelope
import libduvet/model/favourite
import libduvet/model/favourite_kind
import support/api_client
import support/events
import support/fixtures
import support/mock_transport

fn full() -> decoding.Object {
  fixtures.load("favourite", "full")
}

fn to_json(object: decoding.Object) -> json.Json {
  json_value.to_json(json_value.from_object(object))
}

pub fn a_favourite_its_emoji_and_sticker_none_once_deleted_test() {
  list.each(["full", "nulls", "partial"], fn(variant) {
    let read = favourite.from_json(fixtures.load("favourite", variant))
    should.equal(#(read.kind, read.target, read.created_at), #(
      favourite_kind.sticker,
      "s-string",
      decoding.parse_time(api_client.time, "test"),
    ))
    // None too for the kinds that have neither.
    should.equal(
      #(
        option.map(read.emoji, fn(emoji) { emoji.name }),
        option.map(read.sticker, fn(sticker) { sticker.name }),
      ),
      case variant {
        "nulls" -> #(None, None)
        _ -> #(Some("s-string"), Some("s-string"))
      },
    )
  })
}

pub fn a_favourites_kinds_are_numbered_as_the_api_does_test() {
  [
    favourite_kind.unicode_emoji,
    favourite_kind.custom_emoji,
    favourite_kind.sticker,
    favourite_kind.default_sticker,
  ]
  |> list.map(favourite_kind.value)
  |> should.equal([0, 1, 2, 3])
}

pub fn get_favourites_lists_the_users_in_the_order_they_come_test() {
  let fire =
    full()
    |> fixtures.with("kind", dynamic.int(0))
    |> fixtures.with("target", dynamic.string("🔥"))
  let #(api, mock) =
    api_client.answering(
      json.preprocessed_array([to_json(full()), to_json(fire)]),
    )
  let assert Ok(favourites) = methods.get_favourites(api)
  should.equal(api_client.routes(mock), ["GET /api/users/@me/favourites"])
  should.equal(list.map(favourites, fn(one) { #(one.kind, one.target) }), [
    #(favourite_kind.sticker, "s-string"),
    #(favourite_kind.unicode_emoji, "🔥"),
  ])
}

pub fn add_favourite_puts_it_by_its_kind_and_its_target_encoded_test() {
  let #(api, mock) = api_client.answering(to_json(full()))
  let assert Ok(added) =
    methods.add_favourite(api, favourite_kind.sticker, "s1")
  let _ = methods.add_favourite(api, favourite_kind.unicode_emoji, "#️⃣")
  let _ = methods.add_favourite(api, favourite_kind.custom_emoji, "e1")
  let _ =
    methods.add_favourite(api, favourite_kind.default_sticker, "ghost/wave")
  let assert Some(sticker) = decoding.optional_object(full(), "sticker")
  should.equal(
    option.map(added.sticker, fn(sticker) { sticker.id }),
    Some(decoding.string(sticker, "id")),
  )
  should.equal(api_client.routes(mock), [
    "PUT /api/users/@me/favourites/2/s1",
    // A bare # would end the path.
    "PUT /api/users/@me/favourites/0/%23%EF%B8%8F%E2%83%A3",
    "PUT /api/users/@me/favourites/1/e1",
    "PUT /api/users/@me/favourites/3/ghost%2Fwave",
  ])
  let assert [first, ..] = mock_transport.sent(mock)
  should.equal(mock_transport.body_text(first), "")
  should.be_false(mock_transport.has_header(first, "Content-Type"))
}

pub fn remove_favourite_deletes_it_the_same_way_test() {
  let #(api, mock) =
    api_client.with(fn(_) { Ok(api_client.answer(204, "", [])) })
  should.equal(
    methods.remove_favourite(api, favourite_kind.unicode_emoji, "🔥"),
    Ok(Nil),
  )
  should.equal(
    methods.remove_favourite(api, favourite_kind.default_sticker, "ghost/wave"),
    Ok(Nil),
  )
  should.equal(api_client.routes(mock), [
    "DELETE /api/users/@me/favourites/0/%F0%9F%94%A5",
    "DELETE /api/users/@me/favourites/3/ghost%2Fwave",
  ])
}

pub fn an_api_without_favourites_answers_a_404_test() {
  let #(api, _) =
    api_client.with(fn(_) {
      Ok(api_client.answer(404, "404 page not found", []))
    })
  let assert Error(error.ApiError(failure)) = methods.get_favourites(api)
  should.equal(failure.status_code, 404)
}

pub fn favourite_add_and_remove_the_favourite_and_what_names_it_test() {
  let assert envelope.FavouriteAddedEvent(added) =
    events.dispatch("FAVOURITE_ADD", full())
  let assert Some(sticker) = decoding.optional_object(full(), "sticker")
  should.equal(
    #(
      added.kind,
      added.target,
      option.map(added.sticker, fn(sticker) { sticker.attachment_id }),
    ),
    #(
      favourite_kind.sticker,
      "s-string",
      Some(decoding.string(sticker, "attachment_id")),
    ),
  )
  let assert envelope.FavouriteRemovedEvent(removed) =
    events.dispatch(
      "FAVOURITE_REMOVE",
      dict.from_list([
        #("kind", dynamic.int(3)),
        #("target", dynamic.string("ghost/wave")),
      ]),
    )
  should.equal(#(removed.kind, removed.target), #(
    favourite_kind.default_sticker,
    "ghost/wave",
  ))
}
