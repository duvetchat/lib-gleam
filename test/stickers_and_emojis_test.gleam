//// Default stickers, every Space's emojis and stickers, a custom emoji's
//// image, reactions taken back by emoji, and a new link to an attachment.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import libduvet/api_router
import libduvet/error
import libduvet/http/client
import libduvet/http/methods
import libduvet/http/multipart
import libduvet/http/transport
import libduvet/json_value
import libduvet/model/default_sticker
import libduvet/model/message
import support/api_client
import support/fixtures
import support/mock_transport

fn sticker_message(
  sticker: String,
  files: List(multipart.FilePart),
) -> methods.SendMessageOptions(a) {
  methods.SendMessageOptions(
    ..methods.send_message_options(),
    default_sticker_id: Some(sticker),
    files: files,
  )
}

pub fn send_message_sends_a_default_sticker_by_its_id_test() {
  let #(api, mock) = api_client.answering(api_client.message_json())
  let _ = methods.send_message(api, "r1", "", sticker_message("ghost/wave", []))
  let assert [sent] = mock_transport.sent(mock)
  should.equal(
    mock_transport.body_text(sent),
    "{\"content\":\"\",\"default_sticker_id\":\"ghost/wave\"}",
  )
}

pub fn send_message_with_files_carries_its_sticker_in_the_form_test() {
  let #(api, mock) = api_client.answering(api_client.message_json())
  let cat =
    multipart.FilePart(field: "files", bytes: <<1, 2, 3>>, filename: "cat.png")
  let _ =
    methods.send_message(api, "r1", "", sticker_message("ghost/wave", [cat]))
  let _ =
    methods.send_message(
      api,
      "r1",
      "",
      methods.SendMessageOptions(
        ..methods.send_message_options(),
        sticker_attachment_id: Some("a9"),
        files: [cat],
      ),
    )
  let assert [default, space] = mock_transport.sent(mock)
  should.be_true(string.contains(
    mock_transport.body_text(default),
    "name=\"default_sticker_id\"\r\n\r\nghost/wave",
  ))
  should.be_true(string.contains(
    mock_transport.body_text(space),
    "name=\"sticker_attachment_id\"\r\n\r\na9",
  ))
}

pub fn a_messages_default_sticker_none_without_one_test() {
  list.each(fixtures.variants("message_create", ["room_id"]), fn(pair) {
    let #(variant, object) = pair
    let expected = case variant {
      "full" -> Some("s-string")
      _ -> None
    }
    should.equal(message.from_json(object).default_sticker_id, expected)
  })
}

pub fn resign_attachment_posts_outside_api_and_answers_the_new_link_test() {
  list.each(["full", "nulls", "partial"], fn(variant) {
    let answer =
      json_value.to_json(
        json_value.from_object(fixtures.load("attachment_resign", variant)),
      )
    let #(api, mock) = api_client.answering(answer)
    should.equal(methods.resign_attachment(api, "a1"), Ok("s-string"))
    let assert [sent] = mock_transport.sent(mock)
    should.equal(sent.url, "https://api.duvet.chat/attachments/a1/resign")
    should.equal(mock_transport.method(sent), "POST")
  })
}

pub fn resign_attachment_keeps_the_id_to_its_path_segment_test() {
  let #(api, mock) =
    api_client.answering(json.object([#("url", json.string("/attachments/x"))]))
  let _ = methods.resign_attachment(api, "../users/@me")
  let assert [sent] = mock_transport.sent(mock)
  should.equal(
    mock_transport.path(sent),
    "/attachments/..%2Fusers%2F%40me/resign",
  )
}

pub fn resign_attachment_an_attachment_the_user_cant_see_is_a_404_test() {
  let body = "{\"error\":\"attachment not found\"}"
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(404, body, [])) })
  let assert Error(error.ApiError(failure)) =
    methods.resign_attachment(api, "a1")
  should.equal(#(failure.status_code, failure.body), #(404, Some(body)))
}

pub fn a_custom_emojis_reaction_is_taken_back_by_its_id_test() {
  let #(api, mock) = api_client.empty()
  let id = "01920000-0000-7000-8000-0000000e4011"
  let _ = methods.remove_room_reaction(api, "r1", "m1", id)
  let _ = methods.remove_conversation_reaction(api, "c1", "m1", id)
  should.equal(api_client.routes(mock), [
    "DELETE /api/rooms/r1/messages/m1/reactions/" <> id,
    "DELETE /api/users/@me/conversations/c1/messages/m1/reactions/" <> id,
  ])
}

fn asset_json() -> json.Json {
  json.object([
    #("id", json.string("e1")),
    #("name", json.string("cat")),
    #("space_id", json.string("s1")),
    #("attachment_id", json.string("a1")),
    #("created_at", json.string(api_client.time)),
    #("updated_at", json.string(api_client.time)),
  ])
}

pub fn list_my_emojis_and_list_my_stickers_ask_for_the_users_lists_test() {
  let #(api, mock) =
    api_client.answering(json.preprocessed_array([asset_json()]))
  let assert Ok([emoji]) = methods.list_my_emojis(api)
  let assert Ok([sticker]) = methods.list_my_stickers(api)
  should.equal(#(emoji.name, sticker.space_id), #("cat", "s1"))
  should.equal(api_client.routes(mock), [
    "GET /api/users/@me/emojis",
    "GET /api/users/@me/stickers",
  ])
}

fn files_json(light: fn(String) -> String, dark: fn(String) -> String) {
  json.object(
    list.map(
      [#("svg", ".svg"), #("webp", ".webp"), #("still", ".still.webp")],
      fn(pair) {
        #(
          pair.0,
          json.object([
            #("light", json.string(light(pair.1))),
            #("dark", json.string(dark(pair.1))),
          ]),
        )
      },
    ),
  )
}

fn wave() -> default_sticker.DefaultSticker {
  default_sticker.from_json(
    api_client.parse(
      json.to_string(
        json.object([
          #("id", json.string("ghost/wave")),
          #("name", json.string("Ghost waving")),
          #("tags", json.array(["hi"], json.string)),
          #(
            "files",
            files_json(
              fn(suffix) { "/stickers/ghost/wave/light" <> suffix <> "?v=1" },
              fn(suffix) { "/stickers/ghost/wave/dark" <> suffix <> "?v=2" },
            ),
          ),
        ]),
      ),
    ),
  )
}

pub fn list_default_stickers_asks_for_the_default_packs_test() {
  let #(api, mock) =
    api_client.answering(
      json.object([
        #(
          "packs",
          json.preprocessed_array([
            json.object([
              #("id", json.string("ghost")),
              #("name", json.string("Duvet ghost")),
              #(
                "stickers",
                json.preprocessed_array([
                  json.object([
                    #("id", json.string("ghost/wave")),
                    #("name", json.string("Ghost waving")),
                    #("tags", json.array(["hi"], json.string)),
                    #("files", files_json(fn(_) { "/l" }, fn(_) { "/d" })),
                  ]),
                ]),
              ),
            ]),
          ]),
        ),
      ]),
    )
  let assert Ok(manifest) = methods.list_default_stickers(api)
  let assert Some(found) = default_sticker.sticker(manifest, "ghost/wave")
  should.equal(found.name, "Ghost waving")
  should.equal(default_sticker.sticker(manifest, "ghost/none"), None)
  should.equal(api_client.routes(mock), ["GET /api/stickers/default"])
}

pub fn default_sticker_url_is_the_file_for_the_theme_and_format_test() {
  let #(api, _) = api_client.empty()
  should.equal(
    methods.default_sticker_url(
      api,
      wave(),
      dark: True,
      format: default_sticker.Svg,
    ),
    "https://api.duvet.chat/stickers/ghost/wave/dark.svg?v=2",
  )
  should.equal(
    methods.default_sticker_url(
      api,
      wave(),
      dark: False,
      format: default_sticker.Webp,
    ),
    "https://api.duvet.chat/stickers/ghost/wave/light.webp?v=1",
  )
  should.equal(
    methods.default_sticker_url(
      api,
      wave(),
      dark: True,
      format: default_sticker.Still,
    ),
    "https://api.duvet.chat/stickers/ghost/wave/dark.still.webp?v=2",
  )
}

pub fn fetch_default_sticker_gets_the_files_bytes_test() {
  let #(api, mock) =
    api_client.with(fn(_) {
      Ok(
        transport.Response(
          status: 200,
          headers: [#("content-type", "image/svg+xml")],
          body: <<60, 115, 118, 103>>,
        ),
      )
    })
  should.equal(
    methods.fetch_default_sticker(
      api,
      wave(),
      dark: False,
      format: default_sticker.Svg,
    ),
    Ok(<<60, 115, 118, 103>>),
  )
  let assert [sent] = mock_transport.sent(mock)
  should.equal(
    sent.url,
    "https://api.duvet.chat/stickers/ghost/wave/light.svg?v=1",
  )
}

pub fn emoji_image_url_is_the_apis_emojis_id_outside_api_test() {
  let #(api, _) = api_client.empty()
  should.equal(
    methods.emoji_image_url(api, "e1"),
    "https://api.duvet.chat/emojis/e1",
  )
  let local =
    client.new(
      fn(_, _, _) { Error(transport.Network("unused")) },
      api_router.ApiRouter(
        ..api_router.default_router(),
        api: "localhost:9876",
        secure: False,
      ),
      "",
      "",
      20_000,
    )
  should.equal(
    methods.emoji_image_url(local, "e1"),
    "http://localhost:9876/emojis/e1",
  )
  should.equal(
    methods.emoji_image_url(api, "../users"),
    "https://api.duvet.chat/emojis/..%2Fusers",
  )
}

pub fn a_default_stickers_files_for_each_theme_found_by_its_id_test() {
  list.each(["full", "nulls", "partial"], fn(variant) {
    let manifest =
      default_sticker.manifest_from_json(fixtures.load(
        "default_sticker_manifest",
        variant,
      ))
    list.each(manifest.packs, fn(pack) {
      list.each(pack.stickers, fn(sticker) {
        should.equal(
          default_sticker.sticker(manifest, sticker.id),
          Some(sticker),
        )
      })
    })
  })
}
