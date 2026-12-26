import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// One HTTP exchange, as the transport sees it: everything already encoded,
/// with no interpretation of the answer.
pub type Request {
  Request(
    method: String,
    url: String,
    headers: List(#(String, String)),
    /// The body, in pieces of at most 64 KiB: [] for none.
    body: List(BitArray),
    /// How long the answer may take to start once the body went, the longest
    /// the exchange goes without progress. The caller counts it too, and kills
    /// the exchange past it, or past the client's timeout while the body goes
    /// out; a transport that gives up by itself waits this long at least, as
    /// some requests wait longer for their answer than the client's timeout.
    timeout_ms: Int,
  )
}

pub type Response {
  Response(status: Int, headers: List(#(String, String)), body: BitArray)
}

/// Why an exchange didn't finish.
pub type ExchangeError {
  /// No progress for the transport's timeout.
  Timeout
  /// The connection failed, was closed, or something else went wrong. The
  /// string is the lower-level reason, for logs.
  Network(String)
}

/// Performs one exchange. Reports the bytes of the request body sent so far
/// through the first callback, and the answer's bytes received so far with
/// its length (-1 when it doesn't say) through the second, once its head
/// comes and after each piece: that's how the caller's idle timeout follows
/// progress, and how a download reports its own.
///
/// The real transport blocks: the caller runs it in a process it can kill to
/// abort the exchange, which closes the connection.
pub type Transport =
  fn(Request, fn(Int) -> Nil, fn(Int, Int) -> Nil) ->
    Result(Response, ExchangeError)

/// The bytes of the request body sent so far.
/// Any progress at all, response bytes included: it resets the idle
/// timeout without being reported as sent bytes.
/// The body of [response] as a string, when it's valid UTF-8.
pub fn response_text(response: Response) -> String {
  let assert Ok(text) = bit_array.to_string(response.body)
  text
}

/// A header's value, case-insensitively, as HTTP has them.
pub fn header(response: Response, name: String) -> Result(String, Nil) {
  let wanted = string.lowercase(name)
  response.headers
  |> list.find(fn(pair) { string.lowercase(pair.0) == wanted })
  |> result.map(fn(pair) { pair.1 })
}

/// The transport the library ships: hackney, through duvet_network_ffi.
///
/// [timeout_ms], or the request's own when that's longer, bounds each wait for
/// progress at the socket level as well as the caller's own timer, so a stuck
/// exchange can't outlive it if the caller is killed at an awkward moment.
pub fn hackney(timeout_ms: Int) -> Transport {
  fn(
    request: Request,
    on_progress: fn(Int) -> Nil,
    on_activity: fn(Int, Int) -> Nil,
  ) {
    ffi_request(
      request.method,
      request.url,
      request.headers,
      request.body,
      int.max(timeout_ms, request.timeout_ms),
      on_progress,
      on_activity,
    )
    |> result.map(fn(answer) {
      let #(status, headers, body) = answer
      Response(status: status, headers: headers, body: body)
    })
  }
}

@external(erlang, "duvet_network_ffi", "request")
fn ffi_request(
  method: String,
  url: String,
  headers: List(#(String, String)),
  pieces: List(BitArray),
  timeout: Int,
  on_progress: fn(Int) -> Nil,
  on_activity: fn(Int, Int) -> Nil,
) -> Result(#(Int, List(#(String, String)), BitArray), ExchangeError)
