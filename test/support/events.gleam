//// Gateway frames for the model tests: an event's data dispatched as the
//// gateway sends it.

import gleam/dict
import gleam/dynamic
import gleam/option.{Some}
import libduvet/model/decoding
import libduvet/model/envelope

/// The payload [data] reads as, sent as a [type_] event.
pub fn dispatch(
  type_: String,
  data: decoding.Object,
) -> envelope.GatewayEventPayload {
  let frame =
    envelope.from_json(
      dict.from_list([
        #("event", dynamic.string("payload")),
        #("op", dynamic.int(1)),
        #(
          "d",
          object(
            dict.from_list([
              #("type", dynamic.string(type_)),
              #("data", object(data)),
            ]),
          ),
        ),
        #("s", dynamic.int(7)),
      ]),
    )
  let assert Some(payload) = frame.d
  payload
}

/// [data] with [key] set to [value].
pub fn with(
  data: decoding.Object,
  key: String,
  value: dynamic.Dynamic,
) -> decoding.Object {
  dict.insert(data, key, value)
}

fn object(pairs: decoding.Object) -> dynamic.Dynamic {
  pairs
  |> dict.to_list
  |> list_map(fn(pair) { #(dynamic.string(pair.0), pair.1) })
  |> dynamic.properties
}

fn list_map(items: List(a), with: fn(a) -> b) -> List(b) {
  case items {
    [] -> []
    [first, ..rest] -> [with(first), ..list_map(rest, with)]
  }
}
