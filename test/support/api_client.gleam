//// A REST client over the mock transport, and the small answers the request
//// tests share.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/json
import libduvet/api_router
import libduvet/http/client
import libduvet/http/transport
import libduvet/model/decoding
import support/mock_transport

pub const time = "2026-10-22T10:00:00.123456Z"

/// A person's client whose transport answers with [reply].
pub fn with(
  reply: fn(transport.Request) ->
    Result(transport.Response, transport.ExchangeError),
) -> #(client.RestClient, mock_transport.Mock) {
  let mock = mock_transport.start(reply)
  let api =
    client.new(
      mock_transport.transport(mock),
      api_router.default_router(),
      "tok",
      "sess",
      20_000,
    )
  #(api, mock)
}

/// A client whose transport answers every request with [value].
pub fn answering(
  value: json.Json,
) -> #(client.RestClient, mock_transport.Mock) {
  with(fn(_) { Ok(mock_transport.json_response(value)) })
}

/// A client whose transport answers every request with an empty 200.
pub fn empty() -> #(client.RestClient, mock_transport.Mock) {
  with(fn(_) { Ok(mock_transport.response(200, "")) })
}

/// An answer of [status] with [body], and its headers.
pub fn answer(
  status: Int,
  body: String,
  headers: List(#(String, String)),
) -> transport.Response {
  transport.Response(
    status: status,
    headers: [#("content-type", "application/json"), ..headers],
    body: bit_array.from_string(body),
  )
}

/// Each request as `METHOD /path`.
pub fn routes(mock: mock_transport.Mock) -> List(String) {
  let requests = mock_transport.sent(mock)
  requests
  |> map(fn(request) {
    mock_transport.method(request) <> " " <> mock_transport.path(request)
  })
}

fn map(items: List(a), with: fn(a) -> b) -> List(b) {
  case items {
    [] -> []
    [first, ..rest] -> [with(first), ..map(rest, with)]
  }
}

pub fn message_json() -> json.Json {
  json.object([
    #("id", json.string("m1")),
    #("room_id", json.string("r1")),
    #("author_id", json.string("u1")),
    #("content", json.string("hi")),
    #("type", json.int(0)),
    #("created_at", json.string(time)),
    #("updated_at", json.string(time)),
  ])
}

pub fn user_json(id: String) -> json.Json {
  json.object([
    #("id", json.string(id)),
    #("username", json.string("name-" <> id)),
    #("created_at", json.string(time)),
    #("updated_at", json.string(time)),
  ])
}

/// A JSON object's text as the decoders take it.
pub fn parse(text: String) -> decoding.Object {
  let assert Ok(object) =
    json.parse(from: text, using: decode.dict(decode.string, decode.dynamic))
  object
}
