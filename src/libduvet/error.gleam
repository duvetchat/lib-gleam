import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import libduvet/http/send

/// Everything a request can fail with. Dart's package throws exceptions; here
/// every call answers a `Result`, and the failure carries what the exception
/// carried.
pub type DuvetError {
  /// The API answered 2xx-but-an-error, or any status but 401 and 403.
  ApiError(failure: ApiFailure)
  /// The API answered 401 or 403: the session is missing, expired or not
  /// allowed.
  AuthError(failure: AuthFailure)
  /// Nothing moved for the request's timeout.
  RequestTimeout(method: String, path: String, timeout_ms: Int)
  /// The caller's abort trigger completed first.
  RequestAborted
  /// The connection failed or was closed.
  NetworkError(reason: String)
  /// The API or the gateway sent something this package couldn't read.
  MalformedMessage(cause: String)
  /// The arguments themselves are wrong, and nothing was sent.
  InvalidArgument(message: String)
  /// The API took the request, with a 2xx, but its answer doesn't read
  /// (Dart's `DuvetMalformedAnswerException`, which `E2eApi` throws): what the
  /// request asked for was done, and only its answer is lost. [cause] says
  /// what didn't read.
  MalformedAnswer(status_code: Int, body: String, cause: String)
}

/// A refusal: the API answered with a status other than 401 and 403, or with
/// a 403 that end-to-end encryption tells apart ([LeaveRefused]).
/// [retry_after] is the answer's `Retry-After` in seconds, as the API sends it
/// with its 429s and 503s (see [retry_after_of]), and [refusal] which of the
/// refusals Dart throws as `DuvetApiException`'s subtypes it is.
pub type ApiFailure {
  ApiFailure(
    action: String,
    status_code: Int,
    body: Option(String),
    retry_after: Option(Int),
    refusal: Refusal,
  )
}

/// A 401 or a 403 (Dart's `DuvetAuthException`), with its `Retry-After`.
pub type AuthFailure {
  AuthFailure(
    action: String,
    status_code: Int,
    body: Option(String),
    retry_after: Option(Int),
  )
}

/// The refusals end-to-end encryption, an account's deletion and a storage
/// transfer tell apart:
/// Dart's subtypes of `DuvetApiException`, by their status and the API's
/// error. [Refused] is any other.
pub type Refusal {
  /// Any other refusal (a plain `DuvetApiException`).
  Refused
  /// The API's 426: a route of end-to-end encryption, or of a conversation,
  /// takes only a client that has it (`DuvetUpdateRequiredException`).
  /// [client] is what the API read the client as (`android/1.0.0`), and
  /// [minimum] the lowest version of its platform with encryption; each none
  /// when the API said none.
  UpdateRequired(client: Option(String), minimum: Option(String))
  /// The API's 503 while encrypted conversations are paused
  /// (`DuvetPausedException`): the write waits the failure's `retry_after`,
  /// 60 seconds when the answer didn't say, and goes again as it was.
  Paused
  /// The 409 `stale message` (`DuvetStaleMessageException`): made in another
  /// generation of the group, or too many epochs behind it, which is at
  /// [generation] and [epoch] now.
  StaleMessage(generation: Int, epoch: Int)
  /// The 409 `another commit took this epoch` (`DuvetEpochTakenException`):
  /// the group is at [generation] and [epoch] now.
  EpochTaken(generation: Int, epoch: Int)
  /// The 409 `identity changed` (`DuvetIdentityChangedException`): the
  /// user's identity now, [identity_key] (standard base64), none without one.
  IdentityChanged(identity_key: Option(String))
  /// The 409 `device list changed` (`DuvetDeviceListChangedException`): the
  /// current list (standard base64) and its version.
  DeviceListChanged(device_list: String, version: Int)
  /// The 422 `commit refused` (`DuvetCommitRefusedException`), by the core's
  /// rule it broke, or `internal` for a check that got no answer.
  CommitRefused(code: String)
  /// The 409 to `delete_account` while the account owns these Spaces or Teams
  /// (`DuvetAccountOwnsPlacesException`), to hand on or delete first.
  AccountOwnsPlaces(spaces: List(OwnedPlace), teams: List(OwnedPlace))
  /// The 409 to `delete_account` without the leave statements of these
  /// conversations' groups (`DuvetStatementsNeededException`).
  StatementsNeeded(conversations: List(String))
  /// The answer to `delete_account` when this conversation's group refused
  /// its leave statement (400), or holds no leaf of the session's device
  /// (403): `DuvetLeaveRefusedException`. Nothing was deleted.
  LeaveRefused(conversation_id: String)
  /// The 413 to a storage transfer whose files don't fit in its target
  /// (`create_my_transfer`, `create_space_transfer`), [missing_bytes] short
  /// (`DuvetNotEnoughRoomException`). No transfer was made.
  NotEnoughRoom(missing_bytes: Int)
}

/// A Space or a Team an [AccountOwnsPlaces] names (Dart's `OwnedPlace`).
pub type OwnedPlace {
  OwnedPlace(id: String, name: String)
}

/// An answer's `Retry-After` in [headers], in whole seconds, or none when
/// it's missing or doesn't read as seconds: a date, which the API never
/// sends, reads as none (Dart's `retryAfterOf`).
pub fn retry_after_of(headers: List(#(String, String))) -> Option(Int) {
  let value =
    list.find(headers, fn(pair) { string.lowercase(pair.0) == "retry-after" })
  case value {
    Ok(#(_, text)) ->
      case int.parse(text) {
        Ok(seconds) if seconds >= 0 -> Some(seconds)
        _ -> None
      }
    Error(Nil) -> None
  }
}

pub fn from_send_error(error: send.SendError) -> DuvetError {
  case error {
    send.TimedOut(method:, path:, timeout_ms:) ->
      RequestTimeout(method: method, path: path, timeout_ms: timeout_ms)
    send.Aborted -> RequestAborted
    send.Network(reason) -> NetworkError(reason)
  }
}

pub fn api(action: String, status_code: Int, body: String) -> DuvetError {
  ApiError(ApiFailure(
    action: action,
    status_code: status_code,
    body: Some(body),
    retry_after: None,
    refusal: Refused,
  ))
}

pub fn auth(action: String, status_code: Int, body: String) -> DuvetError {
  AuthError(AuthFailure(
    action: action,
    status_code: status_code,
    body: Some(body),
    retry_after: None,
  ))
}

/// How long the failure asked to wait before trying again, in seconds: its
/// `Retry-After`, none when it didn't say or isn't the API's refusal.
pub fn retry_after(error: DuvetError) -> Option(Int) {
  case error {
    ApiError(failure) -> failure.retry_after
    AuthError(failure) -> failure.retry_after
    _ -> None
  }
}

/// Which refusal the failure is, [Refused] for any other refusal; none for a
/// failure that isn't the API's refusal, a 401 or a 403 among them.
pub fn refusal(error: DuvetError) -> Option(Refusal) {
  case error {
    ApiError(failure) -> Some(failure.refusal)
    _ -> None
  }
}

/// The failure's message, as the Dart exception's `message` reads.
pub fn message(error: DuvetError) -> String {
  case error {
    ApiError(failure) ->
      "Failed to " <> failure.action <> ": " <> int_text(failure.status_code)
    AuthError(failure) ->
      "Failed to "
      <> failure.action
      <> ": "
      <> int_text(failure.status_code)
      <> " Unauthorized"
    RequestTimeout(method:, path:, timeout_ms:) ->
      "Failed to "
      <> method
      <> " "
      <> path
      <> ": no progress for "
      <> int_text(timeout_ms)
      <> "ms"
    RequestAborted -> "The request was aborted"
    NetworkError(reason) -> "Network error: " <> reason
    MalformedMessage(cause) -> "Received malformed message: " <> cause
    InvalidArgument(message) -> "Invalid argument: " <> message
    MalformedAnswer(..) -> "Received a malformed answer from the API"
  }
}

/// The failure's text, as the Dart exception's `toString` reads (for logs).
pub fn to_string(error: DuvetError) -> String {
  case error {
    ApiError(failure) ->
      "DuvetApiException["
      <> int_text(failure.status_code)
      <> "]: "
      <> message(error)
      <> "\n"
      <> body_text(failure.body)
    AuthError(failure) ->
      "DuvetAuthException["
      <> int_text(failure.status_code)
      <> "]: "
      <> message(error)
      <> "\n"
      <> body_text(failure.body)
    MalformedAnswer(status_code:, cause:, ..) ->
      "DuvetMalformedAnswerException["
      <> int_text(status_code)
      <> "]: "
      <> cause
    _ -> message(error)
  }
}

fn body_text(body: Option(String)) -> String {
  case body {
    Some(text) -> text
    None -> ""
  }
}

fn int_text(value: Int) -> String {
  int.to_string(value)
}

pub fn is_timeout(error: DuvetError) -> Bool {
  case error {
    RequestTimeout(..) -> True
    _ -> False
  }
}

pub fn is_aborted(error: DuvetError) -> Bool {
  case error {
    RequestAborted -> True
    _ -> False
  }
}

pub fn status_code(error: DuvetError) -> Option(Int) {
  case error {
    ApiError(failure) -> Some(failure.status_code)
    AuthError(failure) -> Some(failure.status_code)
    _ -> None
  }
}
