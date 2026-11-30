//// The REST core of duvet_client 3.0: the refusals end-to-end encryption and
//// an account's deletion tell apart, how long a refusal asks to wait, the
//// app's name on every request, a login's device challenge, raw bodies and
//// paths outside /api.

import gleam/bit_array
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleeunit/should
import libduvet/api_router
import libduvet/error
import libduvet/http/client
import libduvet/http/core
import libduvet/http/methods
import libduvet/http/multipart
import libduvet/http/transport
import libduvet/json_value
import libduvet/model/decoding
import support/cell
import support/fixtures
import support/mock_transport

fn answer(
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

fn named_client(
  reply,
  duvet_client: Option(String),
) -> #(client.RestClient, mock_transport.Mock) {
  let mock = mock_transport.start(reply)
  let transport = mock_transport.transport(mock)
  let router = api_router.default_router()
  let api = case duvet_client {
    Some(name) ->
      client.new_with_duvet_client(
        transport,
        router,
        "tok",
        "sess",
        20_000,
        name,
      )
    None -> client.new(transport, router, "tok", "sess", 20_000)
  }
  #(api, mock)
}

/// A refusal of a request of encryption's (the devices' list), as the API
/// answered it.
fn refusal(
  status: Int,
  body: String,
  headers: List(#(String, String)),
) -> error.DuvetError {
  let #(api, _) =
    named_client(
      fn(_) { Ok(answer(status, body, headers)) },
      Some("android/1.0.0"),
    )
  let assert Error(failure) =
    client.request(
      api,
      "GET",
      "/api/users/@me/devices",
      "list devices",
      core.NoBody,
      client.default_meta(api),
    )
  should.equal(error.status_code(failure), Some(status))
  failure
}

fn refused(status: Int, body: json.Json) -> error.Refusal {
  refused_with(status, json.to_string(body), [])
}

fn refused_with(
  status: Int,
  body: String,
  headers: List(#(String, String)),
) -> error.Refusal {
  case refusal(status, body, headers) {
    error.ApiError(failure) -> {
      should.equal(failure.body, Some(body))
      failure.refusal
    }
    _ -> panic as "not the API's refusal"
  }
}

pub fn a_426_says_the_client_and_its_platforms_lowest_version_test() {
  refused(
    426,
    json.object([
      #("error", json.string("update Duvet")),
      #("client", json.string("android/1.0.0")),
      #("minimum", json.string("1.1.0")),
    ]),
  )
  |> should.equal(error.UpdateRequired(
    client: Some("android/1.0.0"),
    minimum: Some("1.1.0"),
  ))
  // A client the API couldn't read, of a platform with no encryption yet.
  refused(
    426,
    json.object([
      #("error", json.string("update Duvet")),
      #("client", json.null()),
      #("minimum", json.null()),
    ]),
  )
  |> should.equal(error.UpdateRequired(client: None, minimum: None))
}

pub fn a_503_while_encryption_is_paused_says_when_to_try_again_test() {
  let paused =
    json.to_string(
      json.object([
        #("error", json.string("encrypted conversations are paused")),
      ]),
    )
  let retry = fn(headers) {
    let failure = refusal(503, paused, headers)
    should.equal(error.refusal(failure), Some(error.Paused))
    error.retry_after(failure)
  }
  should.equal(retry([#("retry-after", "60")]), Some(60))
  should.equal(retry([#("retry-after", "5")]), Some(5))
  // The API's own minute, when the header doesn't read.
  should.equal(retry([]), Some(60))
}

pub fn any_other_503_reads_as_before_test() {
  let failure =
    refusal(
      503,
      json.to_string(
        json.object([
          #(
            "error",
            json.string("too many writes are waiting for their conversations"),
          ),
        ]),
      ),
      [#("retry-after", "1")],
    )
  should.equal(error.refusal(failure), Some(error.Refused))
  should.equal(error.retry_after(failure), Some(1))
}

pub fn a_refusal_says_how_long_the_api_asks_to_wait_test() {
  let limited =
    json.to_string(json.object([#("error", json.string("too many requests"))]))
  should.equal(
    error.retry_after(refusal(429, limited, [#("retry-after", "37")])),
    Some(37),
  )
  // A refusal the engine tells apart carries it too.
  let stale =
    refusal(
      409,
      json.to_string(
        json.object([
          #("error", json.string("stale message")),
          #("generation", json.int(1)),
          #("epoch", json.int(9)),
        ]),
      ),
      [#("retry-after", "2")],
    )
  should.equal(
    error.refusal(stale),
    Some(error.StaleMessage(generation: 1, epoch: 9)),
  )
  should.equal(error.retry_after(stale), Some(2))
  // None said, or none that reads as seconds: none.
  list.each(
    [
      [],
      [#("retry-after", "Wed, 21 Oct 2026 07:28:00 GMT")],
      [#("retry-after", "-1")],
      [#("retry-after", "soon")],
    ],
    fn(headers) {
      should.equal(error.retry_after(refusal(429, limited, headers)), None)
    },
  )
}

pub fn a_401_and_a_403_say_it_too_test() {
  list.each([401, 403], fn(status) {
    let failure =
      refusal(
        status,
        json.to_string(json.object([#("error", json.string("not now"))])),
        [#("retry-after", "9")],
      )
    let assert error.AuthError(auth) = failure
    should.equal(auth.retry_after, Some(9))
  })
}

pub fn the_409s_the_engine_tells_apart_test() {
  refused(
    409,
    json.object([
      #("error", json.string("stale message")),
      #("generation", json.int(1)),
      #("epoch", json.int(9)),
    ]),
  )
  |> should.equal(error.StaleMessage(generation: 1, epoch: 9))
  refused(
    409,
    json.object([
      #("error", json.string("another commit took this epoch")),
      #("generation", json.int(0)),
      #("epoch", json.int(4)),
    ]),
  )
  |> should.equal(error.EpochTaken(generation: 0, epoch: 4))
  refused(
    409,
    json.object([
      #("error", json.string("identity changed")),
      #("identity_key", json.string("a2V5")),
    ]),
  )
  |> should.equal(error.IdentityChanged(identity_key: Some("a2V5")))
  // A user who has none any more.
  refused(
    409,
    json.object([
      #("error", json.string("identity changed")),
      #("identity_key", json.null()),
    ]),
  )
  |> should.equal(error.IdentityChanged(identity_key: None))
  refused(
    409,
    json.object([
      #("error", json.string("device list changed")),
      #("device_list", json.string("bGlzdA==")),
      #("version", json.int(3)),
    ]),
  )
  |> should.equal(error.DeviceListChanged(device_list: "bGlzdA==", version: 3))
}

pub fn the_refusals_bodies_as_the_apis_own_types_write_them_test() {
  list.each(["full", "nulls", "partial"], fn(variant) {
    let body = fn(name) { fixtures.load(name, variant) }
    let text = fn(object) {
      json.to_string(json_value.to_json(json_value.from_object(object)))
    }
    let update = body("update_duvet")
    should.equal(
      refused_with(426, text(update), []),
      error.UpdateRequired(
        client: decoding.optional_string(update, "client"),
        minimum: decoding.optional_string(update, "minimum"),
      ),
    )
    let stale = body("stale_message")
    should.equal(
      refused_with(409, text(stale), []),
      error.StaleMessage(
        generation: decoding.int(stale, "generation"),
        epoch: decoding.int(stale, "epoch"),
      ),
    )
    let taken = body("epoch_taken")
    should.equal(
      refused_with(409, text(taken), []),
      error.EpochTaken(
        generation: decoding.int(taken, "generation"),
        epoch: decoding.int(taken, "epoch"),
      ),
    )
    let identity = body("identity_changed")
    should.equal(
      refused_with(409, text(identity), []),
      error.IdentityChanged(identity_key: decoding.optional_string(
        identity,
        "identity_key",
      )),
    )
    let devices = body("device_list_changed")
    should.equal(
      refused_with(409, text(devices), []),
      error.DeviceListChanged(
        device_list: decoding.string(devices, "device_list"),
        version: decoding.int(devices, "version"),
      ),
    )
  })
}

pub fn a_422_names_its_code_test() {
  refused(
    422,
    json.object([
      #("error", json.string("commit refused")),
      #("code", json.string("removes_last_member")),
    ]),
  )
  |> should.equal(error.CommitRefused(code: "removes_last_member"))
}

pub fn any_other_409_or_422_reads_as_before_test() {
  let text = fn(pairs) { json.to_string(json.object(pairs)) }
  list.each(
    [
      #(409, text([#("error", json.string("inbox full"))])),
      #(
        409,
        text([
          #("error", json.string("another segment holds this day")),
          #("current", json.string("g1")),
        ]),
      ),
      #(409, "not json"),
      #(
        422,
        text([#("error", json.string("this space has no storage bucket"))]),
      ),
      #(
        422,
        text([
          #("error", json.string("another refusal")),
          #("code", json.string("removes_last_member")),
        ]),
      ),
    ],
    fn(row) {
      let #(status, body) = row
      should.equal(refused_with(status, body, []), error.Refused)
    },
  )
}

// ---------------------------------------------------------------------------
// The session's refresh
// ---------------------------------------------------------------------------

pub fn a_rejected_refresh_says_how_long_the_api_asks_to_wait_test() {
  list.each([401, 403], fn(status) {
    let #(api, _) =
      named_client(
        fn(_) { Ok(answer(status, "", [#("retry-after", "4")])) },
        None,
      )
    let assert Error(error.AuthError(failure)) = client.refresh_session(api)
    should.equal(#(failure.status_code, failure.retry_after), #(status, Some(4)))
  })
}

pub fn a_refresh_still_limited_after_its_tries_says_the_apis_wait_test() {
  let refreshes = cell.new(0)
  let #(api, _) =
    named_client(
      fn(request) {
        case mock_transport.path(request) == "/api/auth/refresh" {
          True -> {
            cell.update(refreshes, fn(count) { count + 1 })
            let wait = case cell.get(refreshes) > 3 {
              True -> "7"
              False -> "0"
            }
            Ok(answer(429, "", [#("retry-after", wait)]))
          }
          False -> Ok(answer(401, "", []))
        }
      },
      None,
    )
  let assert Error(error.ApiError(failure)) = client.refresh_session(api)
  should.equal(#(failure.status_code, failure.retry_after), #(429, Some(7)))
  should.equal(cell.get(refreshes), 4)
}

// ---------------------------------------------------------------------------
// The client's name
// ---------------------------------------------------------------------------

fn renewing(request: transport.Request) {
  case mock_transport.path(request) {
    "/api/auth/refresh" ->
      Ok(
        mock_transport.json_response(
          json.object([#("token", json.string("new"))]),
        ),
      )
    "/api/auth/login" ->
      Ok(
        mock_transport.json_response(
          json.object([
            #("token", json.string("A")),
            #("session_token", json.string("S")),
          ]),
        ),
      )
    _ ->
      case mock_transport.header(request, "Authorization") {
        Ok("Bearer new") -> Ok(mock_transport.response(200, "[]"))
        _ -> Ok(mock_transport.response(401, ""))
      }
  }
}

pub fn every_request_sends_x_duvet_client_renewals_included_test() {
  let #(api, mock) = named_client(renewing, Some("android/1.1.0"))
  let _ = methods.get_friends(api)
  let _ = client.log_in(api, "a@b.c", "pw")
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, mock_transport.path), [
    "/api/users/@me/friends",
    "/api/auth/refresh",
    "/api/users/@me/friends",
    "/api/auth/login",
  ])
  list.each(sent, fn(request) {
    should.equal(
      mock_transport.header(request, "X-Duvet-Client"),
      Ok("android/1.1.0"),
    )
  })
  should.equal(client.duvet_client(api), Some("android/1.1.0"))
}

pub fn a_client_that_names_none_sends_none_test() {
  let #(api, mock) = named_client(renewing, None)
  let _ = methods.get_friends(api)
  list.each(mock_transport.sent(mock), fn(request) {
    should.be_false(mock_transport.has_header(request, "X-Duvet-Client"))
  })
}

fn signing_in(pairs: List(#(String, json.Json))) {
  fn(_) { Ok(mock_transport.json_response(json.object(pairs))) }
}

pub fn log_in_answers_the_sessions_device_challenge_test() {
  let #(api, _) =
    named_client(
      signing_in([
        #("token", json.string("A")),
        #("session_token", json.string("S")),
        #("device_challenge", json.string("Y2hhbGxlbmdl")),
      ]),
      None,
    )
  let assert Ok(sign_in) = client.log_in(api, "a@b.c", "pw")
  should.equal(sign_in.device_challenge, Some("Y2hhbGxlbmdl"))
  // None from an API before end-to-end encryption.
  let #(older, _) =
    named_client(
      signing_in([
        #("token", json.string("A")),
        #("session_token", json.string("S")),
      ]),
      None,
    )
  let assert Ok(sign_in) = client.log_in(older, "a@b.c", "pw")
  should.equal(sign_in.device_challenge, None)
}

pub fn reset_password_removes_the_devices_only_when_asked_test() {
  let #(api, mock) =
    named_client(fn(_) { Ok(mock_transport.response(200, "")) }, None)
  let _ = methods.reset_password(api, "t", "pw", remove_devices: False)
  let _ = methods.reset_password(api, "t", "pw", remove_devices: True)
  let assert [plain, removing] = mock_transport.sent(mock)
  should.equal(
    mock_transport.body_text(plain),
    "{\"token\":\"t\",\"password\":\"pw\"}",
  )
  should.equal(
    mock_transport.body_text(removing),
    "{\"token\":\"t\",\"password\":\"pw\",\"remove_devices\":true}",
  )
}

// ---------------------------------------------------------------------------
// Bodies and paths
// ---------------------------------------------------------------------------

pub fn raw_bytes_go_as_they_are_test() {
  let progress = cell.new([])
  let #(api, mock) =
    named_client(fn(_) { Ok(mock_transport.response(200, "{}")) }, None)
  let bytes = <<1, 2, 3, 4, 5>>
  let meta =
    client.default_meta(api)
    |> core.with_progress(fn(sent, total) {
      cell.update(progress, fn(seen) { list.append(seen, [#(sent, total)]) })
    })
  let assert Ok(_) =
    client.request(
      api,
      "PUT",
      "/api/x",
      "put bytes",
      core.BytesBody(bytes),
      meta,
    )
  let assert [request] = mock_transport.sent(mock)
  should.equal(
    mock_transport.header(request, "Content-Type"),
    Ok("application/octet-stream"),
  )
  should.equal(bit_array.concat(request.body), bytes)
  should.equal(list.last(cell.get(progress)), Ok(#(5, 5)))
}

pub fn a_forms_list_repeats_its_field_as_values_test() {
  let #(api, mock) =
    named_client(fn(_) { Ok(mock_transport.response(200, "{}")) }, None)
  let assert Ok(_) =
    client.request(
      api,
      "POST",
      "/api/x",
      "send form",
      core.FormBody(
        fields: [#("ciphertext", "Y2lwaGVy")],
        values: [#("mentions", "u2"), #("mentions", "u3")],
        files: [
          multipart.FilePart(field: "files", bytes: <<1>>, filename: "file"),
        ],
      ),
      client.default_meta(api),
    )
  let assert [request] = mock_transport.sent(mock)
  let text = mock_transport.body_text(request)
  let at = fn(part) {
    let assert [before, ..] = string.split(text, part)
    string.length(before)
  }
  should.be_true(string.contains(
    text,
    "content-type: text/plain; charset=utf-8\r\ncontent-disposition: form-data; name=\"mentions\"\r\n\r\nu2\r\n",
  ))
  should.be_true(string.contains(text, "name=\"mentions\"\r\n\r\nu3\r\n"))
  should.be_true(
    at("name=\"ciphertext\"") < at("name=\"mentions\"")
    && at("name=\"mentions\"") < at("name=\"files\""),
  )
  should.be_true(string.contains(
    text,
    "content-type: application/octet-stream\r\ncontent-disposition: form-data; name=\"files\"; filename=\"file\"",
  ))
}

pub fn a_root_path_is_outside_api_test() {
  let #(api, mock) =
    named_client(fn(_) { Ok(mock_transport.response(200, "{}")) }, None)
  let _ =
    client.request(
      api,
      "GET",
      "/stickers/ghost/wave/light.svg?v=abc",
      "fetch",
      core.NoBody,
      core.with_root(client.default_meta(api)),
    )
  let assert [request] = mock_transport.sent(mock)
  should.equal(
    request.url,
    "https://api.duvet.chat/stickers/ghost/wave/light.svg?v=abc",
  )
}
