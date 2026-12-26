import gleam/bit_array
import gleam/dict
import gleam/dynamic
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import libduvet/api_router
import libduvet/error.{type DuvetError}
import libduvet/http/multipart.{type FilePart}
import libduvet/http/send
import libduvet/http/session.{type Session}
import libduvet/http/transport
import libduvet/json_value
import libduvet/model/decoding

/// How long an answer may take that the API gives only once a slow step it
/// bounds itself is done, as the desktop app waits for it: a bucket checked, a
/// transfer's buckets probed, a file deleted from its storage or read from it
/// (30 s each), an email sent (40 s), or a bot's wait for an interaction
/// (20 s).
pub const slow_answer_ms = 60_000

/// How a request authenticates: a person's session, or a bot's token. A bot
/// sends `Authorization: Bot <token>` and has no session token, so a 401 ends
/// the request instead of renewing a session it doesn't have.
pub type AuthMode {
  Session
  Bot
}

/// What every request needs: where the API is, how to reach it, whose tokens
/// to send, how to authenticate them, and how long it may take.
pub type Core {
  Core(
    router: api_router.ApiRouter,
    transport: transport.Transport,
    session: Session,
    auth: AuthMode,
    timeout_ms: Int,
    /// What the app is (`android/1.1.0`), sent as `X-Duvet-Client` with every
    /// request, renewals included; none sends no header.
    duvet_client: Option(String),
  )
}

pub fn start(
  transport: transport.Transport,
  router: api_router.ApiRouter,
  token: String,
  session_token: String,
  timeout_ms: Int,
  auth: AuthMode,
  duvet_client: Option(String),
) -> Core {
  Core(
    router: router,
    transport: transport,
    session: session.start(
      transport,
      router,
      token,
      session_token,
      timeout_ms,
      duvet_client,
    ),
    auth: auth,
    timeout_ms: timeout_ms,
    duvet_client: duvet_client,
  )
}

/// A request's body.
pub type Body {
  NoBody
  JsonBody(value: json.Json)
  MultipartBody(fields: List(#(String, String)), files: List(FilePart))
  /// A multipart form whose [values] are lists' values, each field repeated
  /// (see `multipart.encode_with_values`), between its fields and its files.
  FormBody(
    fields: List(#(String, String)),
    values: List(#(String, String)),
    files: List(FilePart),
  )
  /// The bytes as they are, `application/octet-stream`: a history package's
  /// parts, the backup's segments.
  BytesBody(bytes: BitArray)
}

/// What a request may say beyond its method, path and body.
pub type Meta(a) {
  Meta(
    query: List(#(String, String)),
    /// Whether a 401 renews the session and sends the request once more.
    renew: Bool,
    timeout: Int,
    on_progress: Option(fn(Int, Int) -> Nil),
    abort: Option(Subject(a)),
    /// Whether the path is taken as it is, outside `/api`, as the API serves
    /// its attachments and its default stickers' files.
    root: Bool,
  )
}

/// The defaults: no query, renewal on, the client's timeout, no progress, no
/// abort, a path under `/api`.
pub fn default_meta(core: Core) -> Meta(a) {
  Meta(
    query: [],
    renew: True,
    timeout: core.timeout_ms,
    on_progress: None,
    abort: None,
    root: False,
  )
}

pub fn with_query(meta: Meta(a), query: List(#(String, String))) -> Meta(a) {
  Meta(
    query: query,
    renew: meta.renew,
    timeout: meta.timeout,
    on_progress: meta.on_progress,
    abort: meta.abort,
    root: meta.root,
  )
}

pub fn with_renew(meta: Meta(a), renew: Bool) -> Meta(a) {
  Meta(
    query: meta.query,
    renew: renew,
    timeout: meta.timeout,
    on_progress: meta.on_progress,
    abort: meta.abort,
    root: meta.root,
  )
}

pub fn with_timeout(meta: Meta(a), timeout: Int) -> Meta(a) {
  Meta(
    query: meta.query,
    renew: meta.renew,
    timeout: timeout,
    on_progress: meta.on_progress,
    abort: meta.abort,
    root: meta.root,
  )
}

/// The meta for a request the API answers late: its timeout, or [timeout_ms]
/// when that's longer.
pub fn patient(meta: Meta(a), timeout_ms: Int) -> Meta(a) {
  with_timeout(meta, int.max(meta.timeout, timeout_ms))
}

pub fn with_progress(
  meta: Meta(a),
  on_progress: fn(Int, Int) -> Nil,
) -> Meta(a) {
  Meta(
    query: meta.query,
    renew: meta.renew,
    timeout: meta.timeout,
    on_progress: Some(on_progress),
    abort: meta.abort,
    root: meta.root,
  )
}

pub fn with_abort(meta: Meta(a), abort: Subject(b)) -> Meta(b) {
  Meta(
    query: meta.query,
    renew: meta.renew,
    timeout: meta.timeout,
    on_progress: meta.on_progress,
    abort: Some(abort),
    root: meta.root,
  )
}

/// The meta with its path taken as it is, outside `/api`.
pub fn with_root(meta: Meta(a)) -> Meta(a) {
  Meta(..meta, root: True)
}

/// Sends a request to the API with the session's headers, and fails unless it
/// succeeds. Unless renewal is off, a 401 renews the session and sends the
/// request once more, as does a 401 to a request sent before a renewal that
/// has finished since.
pub fn request(
  core: Core,
  method: String,
  path: String,
  action: String,
  body: Body,
  meta: Meta(a),
) -> Result(transport.Response, DuvetError) {
  let #(token, session_token) = session.tokens(core.session)
  let sent =
    build(
      core.router,
      token,
      session_token,
      method,
      path,
      body,
      meta.query,
      core.auth,
      root: meta.root,
      duvet_client: core.duvet_client,
    )
  case send_once(core, sent, body, meta) {
    Error(failure) -> Error(failure)
    Ok(response) ->
      case meta.renew && core.auth == Session && response.status == 401 {
        False -> assert_ok(response, action)
        True -> {
          let #(current_token, _) = session.tokens(core.session)
          let renewed = case current_token != token {
            True -> Ok(Nil)
            False -> session.renew(core.session, token)
          }
          case renewed {
            Error(_) -> assert_ok(response, action)
            Ok(_) -> {
              let #(new_token, new_session_token) = session.tokens(core.session)
              let resent =
                build(
                  core.router,
                  new_token,
                  new_session_token,
                  method,
                  path,
                  body,
                  meta.query,
                  core.auth,
                  root: meta.root,
                  duvet_client: core.duvet_client,
                )
              case send_once(core, resent, body, meta) {
                Error(failure) -> Error(failure)
                Ok(second) -> assert_ok(second, action)
              }
            }
          }
        }
      }
  }
}

/// A request ready for a transport: what a transport needs, on any target.
pub type Built {
  Built(
    method: String,
    url: String,
    headers: List(#(String, String)),
    pieces: List(BitArray),
  )
}

pub fn build(
  router: api_router.ApiRouter,
  token: String,
  session_token: String,
  method: String,
  path: String,
  body: Body,
  query: List(#(String, String)),
  mode: AuthMode,
  root root: Bool,
  duvet_client duvet_client: Option(String),
) -> Built {
  let url = case root {
    True -> api_router.root_url(router, path, query)
    False -> api_router.url_from_path(router, path, query)
  }
  let auth =
    list.append(
      auth_headers(token, session_token, mode),
      client_header(duvet_client),
    )
  case body {
    NoBody -> Built(method: method, url: url, headers: auth, pieces: [])
    JsonBody(value) -> {
      let pieces = [bit_array.from_string(json.to_string(value))]
      Built(
        method: method,
        url: url,
        headers: with_length(
          list.append(auth, [#("Content-Type", "application/json")]),
          pieces,
        ),
        pieces: pieces,
      )
    }
    BytesBody(bytes) -> {
      let pieces = multipart.pieces(bytes)
      Built(
        method: method,
        url: url,
        headers: with_length(
          list.append(auth, [#("Content-Type", "application/octet-stream")]),
          pieces,
        ),
        pieces: pieces,
      )
    }
    FormBody(fields:, values:, files:) -> {
      let form = multipart.encode_with_values(fields, values, files)
      let pieces = multipart.pieces(form.body)
      Built(
        method: method,
        url: url,
        headers: with_length(
          list.append(auth, [#("Content-Type", form.content_type)]),
          pieces,
        ),
        pieces: pieces,
      )
    }
    MultipartBody(fields:, files:) -> {
      let form = multipart.encode(fields, files)
      let pieces = multipart.pieces(form.body)
      Built(
        method: method,
        url: url,
        headers: with_length(
          list.append(auth, [#("Content-Type", form.content_type)]),
          pieces,
        ),
        pieces: pieces,
      )
    }
  }
}

/// A streamed body needs its length said: the server would otherwise take it
/// as chunked, and some servers don't read that.
fn with_length(
  headers: List(#(String, String)),
  pieces: List(BitArray),
) -> List(#(String, String)) {
  list.append(headers, [#("content-length", int.to_string(size(pieces)))])
}

/// The file at [url], a URL the API signed (a history part's, a backup
/// segment's, an encrypted attachment's); one without a host is the API's.
/// It goes with none of the app's headers, no `Authorization`,
/// `X-Session-Token` or `X-Duvet-Client`: a redirect would carry them to the
/// storage's host. [on_receive] hears the bytes received so far and their
/// total, -1 when the answer doesn't say, and it fails with a timeout when a
/// minute (the client's timeout when longer) passes without progress, as the
/// API gives the storage it reads the file from 30 s. A refusal (a signature
/// expired) is an [error.ApiError] with its `Retry-After`, never an
/// [error.AuthError]: it says nothing of the session (Dart's
/// `E2eApi.signedFile`).
pub fn signed_file(
  core: Core,
  url: String,
  on_receive: Option(send.Progress),
  abort: Option(Subject(a)),
) -> Result(BitArray, DuvetError) {
  let timeout_ms = int.max(core.timeout_ms, slow_answer_ms)
  let request =
    transport.Request(
      method: "GET",
      url: signed_url(core.router, url),
      headers: [],
      body: [],
      timeout_ms: timeout_ms,
    )
  case
    send.send_receiving(
      core.transport,
      request,
      timeout_ms,
      abort,
      None,
      on_receive,
    )
    |> map_send_error
  {
    Error(failure) -> Error(failure)
    Ok(response) if response.status >= 200 && response.status < 300 ->
      Ok(response.body)
    Ok(response) ->
      Error(
        error.ApiError(error.ApiFailure(
          action: "download a signed file",
          status_code: response.status,
          body: Some(body_text(response)),
          retry_after: error.retry_after_of(response.headers),
          refusal: error.Refused,
        )),
      )
  }
}

/// [url] resolved against the API's root, as Dart's `Uri.resolve` does: an
/// absolute URL stays as it is.
pub fn signed_url(router: api_router.ApiRouter, url: String) -> String {
  case
    string.starts_with(url, "http://") || string.starts_with(url, "https://")
  {
    True -> url
    False ->
      case string.starts_with(url, "/") {
        True -> api_router.root_url(router, url, [])
        False -> api_router.root_url(router, "/" <> url, [])
      }
  }
}

/// `X-Duvet-Client`, what the app is, when it says.
pub fn client_header(duvet_client: Option(String)) -> List(#(String, String)) {
  case duvet_client {
    Some(name) -> [#("X-Duvet-Client", name)]
    None -> []
  }
}

/// The session's headers: the access token as a bearer token, and the session
/// token, each only when there is one; or a bot's token, as the API reads it,
/// with no session token.
pub fn auth_headers(
  token: String,
  session_token: String,
  mode: AuthMode,
) -> List(#(String, String)) {
  case mode {
    Bot ->
      case token == "" {
        True -> []
        False -> [#("Authorization", "Bot " <> token)]
      }
    Session -> {
      let bearer = case token == "" {
        True -> []
        False -> [#("Authorization", "Bearer " <> token)]
      }
      case session_token == "" {
        True -> bearer
        False -> list.append(bearer, [#("X-Session-Token", session_token)])
      }
    }
  }
}

/// How long the answer to [body], sent as [pieces], may take once the last of
/// it went: [timeout_ms], or, for a form or bytes, as long as the API may take
/// to store what came when that's longer. It stores a request's files one after
/// another, each for 30 s and 1 s more per 256 KiB at most, then has 30 s to
/// record them. This is a minute for each, as the desktop has it, and 2 s per
/// 256 KiB, the second one for what was still on its way as the last piece
/// left.
pub fn answer_timeout(
  body: Body,
  pieces: List(BitArray),
  timeout_ms: Int,
) -> Int {
  let stored = fn(files) {
    let parts = { size(pieces) + 262_143 } / 262_144
    int.max(timeout_ms, 60_000 * int.max(1, files) + 2000 * parts)
  }
  case body {
    NoBody | JsonBody(_) -> timeout_ms
    BytesBody(_) -> stored(1)
    FormBody(files:, ..) | MultipartBody(files:, ..) ->
      stored(list.length(files))
  }
}

fn size(pieces: List(BitArray)) -> Int {
  list.fold(pieces, 0, fn(total, piece) { total + bit_array.byte_size(piece) })
}

fn send_once(
  core: Core,
  built: Built,
  body: Body,
  meta: Meta(a),
) -> Result(transport.Response, DuvetError) {
  let request =
    transport.Request(
      method: built.method,
      url: built.url,
      headers: built.headers,
      body: built.pieces,
      timeout_ms: answer_timeout(body, built.pieces, meta.timeout),
    )
  send.send_within(
    core.transport,
    request,
    meta.timeout,
    meta.abort,
    meta.on_progress,
  )
  |> map_send_error
}

fn map_send_error(value: Result(a, send.SendError)) -> Result(a, DuvetError) {
  case value {
    Ok(inner) -> Ok(inner)
    Error(failure) -> Error(error.from_send_error(failure))
  }
}

/// Answers the response when it succeeded, and the failure the status means
/// otherwise: a 401 or 403 is an auth error, anything else an API error.
pub fn assert_ok(
  response: transport.Response,
  action: String,
) -> Result(transport.Response, DuvetError) {
  let body = body_text(response)
  let retry_after = error.retry_after_of(response.headers)
  case response.status {
    status if status >= 200 && status < 300 -> Ok(response)
    401 | 403 ->
      Error(
        error.AuthError(error.AuthFailure(
          action: action,
          status_code: response.status,
          body: Some(body),
          retry_after: retry_after,
        )),
      )
    status -> Error(refusal(action, status, body, retry_after))
  }
}

/// The refusal a status and a body are: those end-to-end encryption, an
/// account's deletion and a storage transfer tell apart, with what each
/// carries, as Dart's `_refusal` reads them; any other an [error.Refused]. A body without what its
/// error carries reads as any other.
pub fn refusal(
  action: String,
  status: Int,
  body: String,
  retry_after: Option(Int),
) -> DuvetError {
  let object = case
    json.parse(from: body, using: decode.dict(decode.string, decode.dynamic))
  {
    Ok(object) -> Some(object)
    Error(_) -> None
  }
  let text = fn(key) {
    case object {
      Some(object) -> field_string(object, key)
      None -> None
    }
  }
  let number = fn(key) {
    case object {
      Some(object) -> field_int(object, key)
      None -> None
    }
  }
  let has = fn(key) {
    case object {
      Some(object) -> dict.has_key(object, key)
      None -> False
    }
  }
  let error_text = text("error")
  let #(refusal, retry_after) = case status, error_text {
    426, _ -> #(
      error.UpdateRequired(client: text("client"), minimum: text("minimum")),
      retry_after,
    )
    503, Some("encrypted conversations are paused") -> #(
      error.Paused,
      Some(option.unwrap(retry_after, 60)),
    )
    409, Some("stale message") ->
      case number("generation"), number("epoch") {
        Some(generation), Some(epoch) -> #(
          error.StaleMessage(generation:, epoch:),
          retry_after,
        )
        _, _ -> #(error.Refused, retry_after)
      }
    409, Some("another commit took this epoch") ->
      case number("generation"), number("epoch") {
        Some(generation), Some(epoch) -> #(
          error.EpochTaken(generation:, epoch:),
          retry_after,
        )
        _, _ -> #(error.Refused, retry_after)
      }
    409, Some("identity changed") ->
      case has("identity_key") {
        True -> #(
          error.IdentityChanged(identity_key: text("identity_key")),
          retry_after,
        )
        False -> #(error.Refused, retry_after)
      }
    409, Some("device list changed") ->
      case text("device_list"), number("version") {
        Some(device_list), Some(version) -> #(
          error.DeviceListChanged(device_list:, version:),
          retry_after,
        )
        _, _ -> #(error.Refused, retry_after)
      }
    422, Some("commit refused") ->
      case text("code") {
        Some(code) -> #(error.CommitRefused(code:), retry_after)
        None -> #(error.Refused, retry_after)
      }
    413, _ ->
      case number("missing_bytes") {
        Some(missing_bytes) -> #(
          error.NotEnoughRoom(missing_bytes:),
          retry_after,
        )
        None -> #(error.Refused, retry_after)
      }
    _, _ ->
      case status, object {
        409, Some(object) ->
          case
            dict.has_key(object, "spaces") && dict.has_key(object, "teams"),
            dict.has_key(object, "conversations")
          {
            True, _ -> #(
              error.AccountOwnsPlaces(
                spaces: owned_places(object, "spaces"),
                teams: owned_places(object, "teams"),
              ),
              retry_after,
            )
            False, True -> #(
              error.StatementsNeeded(conversations: strings(
                object,
                "conversations",
              )),
              retry_after,
            )
            False, False -> #(error.Refused, retry_after)
          }
        400, Some(object) ->
          case field_string(object, "conversation_id") {
            Some(conversation_id) -> #(
              error.LeaveRefused(conversation_id:),
              retry_after,
            )
            None -> #(error.Refused, retry_after)
          }
        _, _ -> #(error.Refused, retry_after)
      }
  }
  error.ApiError(error.ApiFailure(
    action: action,
    status_code: status,
    body: Some(body),
    retry_after: retry_after,
    refusal: refusal,
  ))
}

fn field_string(object: decoding.Object, key: String) -> Option(String) {
  case dict.get(object, key) {
    Ok(value) ->
      case decode.run(value, decode.string) {
        Ok(text) -> Some(text)
        Error(_) -> None
      }
    Error(Nil) -> None
  }
}

fn field_int(object: decoding.Object, key: String) -> Option(Int) {
  case dict.get(object, key) {
    Ok(value) ->
      case decode.run(value, decode.int) {
        Ok(number) -> Some(number)
        Error(_) -> None
      }
    Error(Nil) -> None
  }
}

/// A list of strings at [key], leaving out what isn't one; Go writes an empty
/// list as null.
fn strings(object: decoding.Object, key: String) -> List(String) {
  case dict.get(object, key) {
    Ok(value) ->
      case decode.run(value, decode.list(decode.dynamic)) {
        Ok(items) ->
          list.filter_map(items, fn(item) {
            decode.run(item, decode.string) |> result_map_error(fn(_) { Nil })
          })
        Error(_) -> []
      }
    Error(Nil) -> []
  }
}

/// The Spaces or Teams a deletion's 409 lists, each an `{id, name}`.
fn owned_places(
  object: decoding.Object,
  key: String,
) -> List(error.OwnedPlace) {
  case dict.get(object, key) {
    Ok(value) ->
      case decode.run(value, decode.list(decode.dynamic)) {
        Ok(items) ->
          list.filter_map(items, fn(item) {
            case decode.run(item, decode.dict(decode.string, decode.dynamic)) {
              Ok(place) ->
                case field_string(place, "id"), field_string(place, "name") {
                  Some(id), Some(name) -> Ok(error.OwnedPlace(id:, name:))
                  _, _ -> Error(Nil)
                }
              Error(_) -> Error(Nil)
            }
          })
        Error(_) -> []
      }
    Error(Nil) -> []
  }
}

pub fn body_text(response: transport.Response) -> String {
  case bit_array.to_string(response.body) {
    Ok(text) -> text
    Error(Nil) -> ""
  }
}

/// The response's body as a JSON object.
pub fn decode_map(
  response: transport.Response,
) -> Result(decoding.Object, DuvetError) {
  json.parse(
    from: body_text(response),
    using: decode.dict(decode.string, decode.dynamic),
  )
  |> result_map_error(fn(_) {
    error.MalformedMessage("the API's answer isn't a JSON object")
  })
}

/// The response's body as a list, null counting as none.
pub fn decode_list(
  response: transport.Response,
  read: fn(decoding.Object) -> item,
) -> Result(List(item), DuvetError) {
  case json.parse(from: body_text(response), using: decode.dynamic) {
    Error(_) -> Error(error.MalformedMessage("the API's answer isn't JSON"))
    Ok(value) ->
      case decoding.objects_value(value) {
        [] -> Ok([])
        items -> Ok(list.map(items, read))
      }
  }
}

/// The response's body as any JSON value.
pub fn decode_json(
  response: transport.Response,
) -> Result(json.Json, DuvetError) {
  case json.parse(from: body_text(response), using: decode.dynamic) {
    Ok(value) -> Ok(json_value_from_dynamic(value))
    Error(_) -> Error(error.MalformedMessage("the API's answer isn't JSON"))
  }
}

fn json_value_from_dynamic(value: dynamic.Dynamic) -> json.Json {
  json_value.to_json(json_value.from_dynamic(value))
}

fn result_map_error(value: Result(a, b), f: fn(b) -> c) -> Result(a, c) {
  case value {
    Ok(inner) -> Ok(inner)
    Error(failure) -> Error(f(failure))
  }
}
