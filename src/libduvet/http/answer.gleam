//// Reading the answers of `http/e2e`'s routes: an answer the API gave with a
//// 2xx that doesn't read is an `error.MalformedAnswer`, as the API took the
//// request (a commit, a device list, a message), and only its answer is lost.
//// Not JSON, JSON of another shape, and a field missing or of the wrong type
//// are all one: the model's decoder's panic is caught here, as Dart's
//// `_reading` catches whatever its reader throws.

import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import libduvet/error.{type DuvetError}
import libduvet/http/core
import libduvet/http/transport
import libduvet/model/decoding

/// The answer's object, as [read] reads it.
pub fn object(
  response: transport.Response,
  read: fn(decoding.Object) -> a,
) -> Result(a, DuvetError) {
  reading(response, fn(value) { read(decoding.object_value(value, "answer")) })
}

/// The answer's list of objects, as [read] reads each; null reads as none.
pub fn objects(
  response: transport.Response,
  read: fn(decoding.Object) -> a,
) -> Result(List(a), DuvetError) {
  reading(response, fn(value) {
    case present(value) {
      False -> []
      True ->
        case decode.run(value, decode.list(decode.dynamic)) {
          Ok(items) ->
            list.map(items, fn(item) {
              read(decoding.object_value(item, "answer"))
            })
          Error(_) -> panic as "the answer isn't a list"
        }
    }
  })
}

/// The answer's JSON as [read] reads it.
pub fn reading(
  response: transport.Response,
  read: fn(Dynamic) -> a,
) -> Result(a, DuvetError) {
  let body = core.body_text(response)
  let malformed = fn(cause) {
    error.MalformedAnswer(status_code: response.status, body: body, cause:)
  }
  case json.parse(from: body, using: decode.dynamic) {
    Error(_) -> Error(malformed("the answer isn't JSON"))
    Ok(value) ->
      case rescue(fn() { read(value) }) {
        Ok(read) -> Ok(read)
        Error(cause) -> Error(malformed(cause))
      }
  }
}

/// Whether [value] is anything but JSON's null.
fn present(value: Dynamic) -> Bool {
  case decoding.field(dict.from_list([#("value", value)]), "value") {
    Some(_) -> True
    None -> False
  }
}

@external(erlang, "duvet_answer_ffi", "rescue")
@external(javascript, "../../duvet_answer_ffi.mjs", "rescue")
fn rescue(read: fn() -> a) -> Result(a, String)
