//// The gateway behaviours the desktop's own client has, which its suites pin
//// down (`src/lib/api/ws/*.test.ts` in duvetchat/desktop-electrobun), where no
//// other test here has them. COMPATIBILITY.md says where this client differs
//// from that one.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleeunit/should
import libduvet/api_router
import libduvet/gateway/client
import libduvet/gateway/feed.{
  type FeedMessage, Closed, Malformed, Payload, RawFrame, Reconnecting, Resumed,
  StateChanged,
}
import libduvet/http/client as rest
import libduvet/http/transport
import libduvet/model/decoding
import libduvet/model/envelope
import models_test
import support/cell
import support/fake_gateway
import support/fixtures
import support/mock_transport
import support/recorder

/// Every event the desktop's client reads (`connection.ts` and the encryption
/// engine's `e2e/events.ts`). READY is the fake gateway's own.
const desktop_events = [
  "CALL_ACCEPTED",
  "CALL_DECLINED",
  "CALL_ENDED",
  "CALL_INCOMING",
  "CALL_ONGOING",
  "CALL_OUTGOING",
  "CONVERSATION_CREATE",
  "CONVERSATION_MEMBER_ADD",
  "CONVERSATION_MEMBER_REMOVE",
  "CONVERSATION_UPDATE",
  "DEVICE_ADD",
  "DEVICE_MESSAGE",
  "DEVICE_REMOVE",
  "DM_MENTION_CREATE",
  "DM_MESSAGE_CREATE",
  "DM_MESSAGE_DELETE",
  "DM_MESSAGE_PIN_UPDATE",
  "DM_MESSAGE_UPDATE",
  "DM_REACTION_ADD",
  "DM_REACTION_REMOVE",
  "DM_RECORDING",
  "DM_TYPING",
  "FAVOURITE_ADD",
  "FAVOURITE_REMOVE",
  "FRIEND_REMOVE",
  "FRIEND_REQUEST_ACCEPT",
  "FRIEND_REQUEST_CREATE",
  "FRIEND_REQUEST_REJECT",
  "HISTORY_SHARE_CREATE",
  "IDENTITY_UPDATE",
  "KEY_PACKAGES_LOW",
  "MEMBER_ROLE_ADD",
  "MEMBER_ROLE_REMOVE",
  "MENTION_CREATE",
  "MESSAGE_CREATE",
  "MESSAGE_DELETE",
  "MESSAGE_PIN_UPDATE",
  "MESSAGE_UPDATE",
  "MLS_COMMIT",
  "MLS_PROPOSAL",
  "MLS_WELCOME",
  "NOTIFICATION_SETTINGS_UPDATE",
  "REACTION_ADD",
  "REACTION_REMOVE",
  "READY",
  "RECORDING",
  "ROLE_CREATE",
  "ROLE_DELETE",
  "ROLE_UPDATE",
  "ROOM_CREATE",
  "ROOM_DELETE",
  "ROOM_OVERWRITE_DELETE",
  "ROOM_OVERWRITE_UPDATE",
  "ROOM_REORDER",
  "ROOM_UPDATE",
  "SPACE_BAN_ADD",
  "SPACE_BAN_REMOVE",
  "SPACE_CREATE",
  "SPACE_DELETE",
  "SPACE_EMOJI_CREATE",
  "SPACE_EMOJI_DELETE",
  "SPACE_EMOJI_UPDATE",
  "SPACE_MEMBER_ADD",
  "SPACE_MEMBER_REMOVE",
  "SPACE_STICKER_CREATE",
  "SPACE_STICKER_DELETE",
  "SPACE_STICKER_UPDATE",
  "SPACE_UPDATE",
  "STORAGE_TRANSFER_UPDATE",
  "TEAM_INVITE_CREATE",
  "TEAM_UPDATE",
  "TYPING",
  "USER_ACTIVITY_UPDATE",
  "USER_STATUS_UPDATE",
  "USER_UPDATE",
  "VOICE_JOINED",
  "VOICE_MOVE",
  "VOICE_SESSION_REPLACED",
  "VOICE_STATE_UPDATE",
  "VOICE_VIDEO_REFUSED",
  "WEBRTC_ICE_CANDIDATE",
  "WEBRTC_RENEGOTIATE",
  "WEBRTC_RENEGOTIATE_ANSWER",
]

fn router_on(server: fake_gateway.Server) -> api_router.ApiRouter {
  let port = int.to_string(fake_gateway.port(server))
  api_router.ApiRouter(
    api: "127.0.0.1:" <> port,
    ws: "127.0.0.1:" <> port,
    base: "127.0.0.1:" <> port,
    cdn: "none",
    secure: False,
  )
}

fn config_on(
  server: fake_gateway.Server,
  transport: transport.Transport,
) -> client.Config {
  rest.new(transport, router_on(server), "tok", "sess", 20_000)
  |> client.config(feed.start())
  |> client.with_router(router_on(server))
  |> client.with_resume(True)
}

fn connected(
  config: client.Config,
) -> #(client.GatewayClient, recorder.Recorder) {
  let rec = recorder.start(config.feed)
  let gateway = client.start(config)
  let assert Ok(Nil) = client.connect(gateway)
  await_readies(rec, 1)
  #(gateway, rec)
}

fn await_readies(rec: recorder.Recorder, count: Int) -> Nil {
  let messages =
    recorder.poll_until(rec, 10_000, fn(messages) {
      list.count(messages, is_ready) >= count
    })
  should.equal(list.count(messages, is_ready), count)
}

fn is_ready(message: FeedMessage) -> Bool {
  case message {
    Payload(envelope.ReadyEvent(_)) -> True
    _ -> False
  }
}

fn await(rec: recorder.Recorder, wanted: fn(FeedMessage) -> Bool) -> Nil {
  let messages = recorder.until(rec, 10_000, wanted)
  should.be_true(list.any(messages, wanted))
}

fn object(text: String) -> decoding.Object {
  let assert Ok(object) =
    json.parse(from: text, using: decode.dict(decode.string, decode.dynamic))
  object
}

/// Each identify's token, device and session, in order.
fn identified(
  server: fake_gateway.Server,
) -> List(#(Option(String), Option(String), Option(String))) {
  fake_gateway.identified(server)
  |> list.map(fn(text) {
    let data = object(text)
    #(
      decoding.optional_string(data, "token"),
      decoding.optional_string(data, "device_id"),
      decoding.optional_string(data, "session_token"),
    )
  })
}

pub fn every_event_the_desktop_reads_comes_with_its_model_in_order_test() {
  let server = fake_gateway.start()
  let #(gateway, rec) = connected(config_on(server, transport.hackney(5000)))
  let events = list.filter(desktop_events, fn(type_) { type_ != "READY" })
  list.each(events, fn(type_) {
    let assert Ok(#(_, name, _)) =
      list.find(models_test.events_table(), fn(row) { row.0 == type_ })
    fake_gateway.push(server, type_, fixtures.text(name, "full"))
  })
  let assert Ok(last) = list.last(events)
  let _ =
    recorder.poll_until(rec, 10_000, fn(messages) {
      list.count(messages, is_payload) == list.length(events) + 1
    })
  // Each event's frame, then its model: nothing unread, unknown or out of
  // place.
  let heard =
    recorder.messages(rec)
    |> list.filter_map(fn(message) {
      case message {
        RawFrame(text) -> Ok(type_of(text))
        Payload(envelope.UnknownEvent(type_, _)) -> Ok("unknown " <> type_)
        Payload(_) -> Ok("read")
        Malformed(cause) -> Ok(cause)
        _ -> Error(Nil)
      }
    })
  should.equal(
    heard,
    list.flat_map(["READY", ..events], fn(type_) { [type_, "read"] }),
  )
  should.equal(last, "WEBRTC_RENEGOTIATE_ANSWER")
  should.equal(client.connection(gateway), Some(1))
  client.destroy(gateway)
  fake_gateway.stop(server)
}

fn is_payload(message: FeedMessage) -> Bool {
  case message {
    Payload(_) | Malformed(_) -> True
    _ -> False
  }
}

fn type_of(text: String) -> String {
  let assert Some(data) = decoding.optional_object(object(text), "d")
  decoding.string(data, "type")
}

pub fn a_heartbeat_answered_keeps_the_socket_test() {
  let server = fake_gateway.start()
  let #(gateway, rec) =
    config_on(server, transport.hackney(5000))
    |> client.with_heartbeat(50, 5000)
    |> connected
  fake_gateway.wait_heartbeats(server, 4)
  should.equal(client.connection(gateway), Some(1))
  should.equal(fake_gateway.connection_count(server), 1)
  should.be_false(
    list.any(recorder.messages(rec), fn(message) {
      message == StateChanged(Reconnecting)
    }),
  )
  client.destroy(gateway)
  fake_gateway.stop(server)
}

pub fn a_heartbeat_unanswered_ends_the_socket_and_the_session_resumes_test() {
  let server = fake_gateway.start()
  let #(gateway, rec) =
    config_on(server, transport.hackney(5000))
    |> client.with_heartbeat(200, 200)
    |> connected
  // The socket stays open, as one does whose network went away: a laptop back
  // from sleep, a phone that changed networks.
  fake_gateway.set_acks(server, False)
  await(rec, fn(message) { message == StateChanged(Reconnecting) })
  fake_gateway.set_acks(server, True)
  await(rec, fn(message) { message == Resumed(0) })
  should.equal(client.connection(gateway), Some(2))
  should.equal(identified(server), [
    #(Some("tok"), None, None),
    #(Some("tok"), None, Some("session-1")),
  ])
  client.destroy(gateway)
  fake_gateway.stop(server)
}

pub fn a_session_renewed_after_a_refusal_identifies_with_its_new_token_test() {
  let server = fake_gateway.start()
  let api =
    mock_transport.always(
      200,
      "{\"token\":\"new\",\"session_token\":\"sess2\"}",
    )
  let config = config_on(server, mock_transport.transport(api))
  let #(gateway, rec) = connected(config)
  // The gateway doesn't know the token any more: the app asks the API about
  // the session, and the next socket goes by what the API said.
  fake_gateway.close_with_reason(server, 4004, "session ended")
  await(rec, fn(message) {
    case message {
      Closed(close) -> close.code == 4004
      _ -> False
    }
  })
  let assert Ok(_) = rest.refresh_session(config.api)
  fake_gateway.wait_identifies(server, 2)
  should.equal(fake_gateway.tokens(server), ["tok", "new"])
  should.equal(list.map(identified(server), fn(identify) { identify.0 }), [
    Some("tok"),
    Some("new"),
  ])
  client.destroy(gateway)
  fake_gateway.stop(server)
}

pub fn a_device_registered_later_opens_one_more_connection_that_names_it_test() {
  let server = fake_gateway.start()
  let device = cell.new(None)
  let #(gateway, rec) =
    config_on(server, transport.hackney(5000))
    |> client.with_identify_device(fn() { cell.get(device) })
    |> connected
  // The app registers the device, and connects again to name it at once.
  cell.update(device, fn(_) { Some("device-1") })
  client.want_fresh_session(gateway)
  let assert Ok(Nil) = client.connect(gateway)
  await_readies(rec, 2)
  should.equal(identified(server), [
    #(Some("tok"), None, None),
    #(Some("tok"), Some("device-1"), None),
  ])
  should.equal(client.connection(gateway), Some(2))
  // The first socket is closed, which the gateway hears a moment later.
  should.equal(open_count_soon(server, 1, 500), 1)
  client.destroy(gateway)
  fake_gateway.stop(server)
}

fn open_count_soon(
  server: fake_gateway.Server,
  wanted: Int,
  tries: Int,
) -> Int {
  case fake_gateway.open_count(server) {
    count if count == wanted || tries == 0 -> count
    _ -> {
      process.sleep(10)
      open_count_soon(server, wanted, tries - 1)
    }
  }
}
