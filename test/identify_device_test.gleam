//// What an identify says of the app and its device (duvet_client 3.0), and a
//// fresh session that a READY already on its way doesn't end (3.2).

import gleam/dict
import gleam/dynamic
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleeunit/should
import libduvet/api_router
import libduvet/gateway/client
import libduvet/gateway/feed.{type FeedMessage, Payload, Resumed}
import libduvet/gateway/manager
import libduvet/http/client as rest
import libduvet/http/transport
import libduvet/model/decoding
import libduvet/model/envelope
import support/cell
import support/fake_gateway
import support/recorder

const token = "secret-access-token-0123"

const device = "01977c2a-0000-7000-8000-000000000001"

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

fn identified(server: fake_gateway.Server) -> List(decoding.Object) {
  fake_gateway.identified(server)
  |> list.map(fn(text) {
    let assert Ok(object) =
      json.parse(from: text, using: decode.dict(decode.string, decode.dynamic))
    object
  })
}

fn readies(messages: List(FeedMessage)) -> List(String) {
  list.filter_map(messages, fn(message) {
    case message {
      Payload(envelope.ReadyEvent(data)) -> Ok(data.session_token)
      _ -> Error(Nil)
    }
  })
}

fn await_readies(rec: recorder.Recorder, count: Int) -> Nil {
  let _ =
    recorder.poll_until(rec, 5000, fn(messages) {
      list.length(readies(messages)) == count
    })
  Nil
}

fn await_resumed(rec: recorder.Recorder) -> Nil {
  let _ =
    recorder.poll_until(rec, 5000, fn(messages) {
      list.any(messages, fn(message) {
        case message {
          Resumed(_) -> True
          _ -> False
        }
      })
    })
  Nil
}

fn named(cell: cell.Cell(Option(String))) -> fn() -> Option(String) {
  fn() { cell.get(cell) }
}

pub fn the_client_goes_in_each_identify_and_the_device_once_named_test() {
  let server = fake_gateway.start()
  let device_cell = cell.new(None)
  let api =
    rest.new_with_duvet_client(
      transport.hackney(5000),
      router_on(server),
      token,
      "",
      20_000,
      "android/1.1.0",
    )
  let mgr =
    manager.config(api)
    |> manager.with_router(router_on(server))
    |> manager.with_identify_device(named(device_cell))
    |> manager.start
  let assert Ok(Nil) = manager.connect_all(mgr, 1)
  fake_gateway.wait_identifies(server, 1)

  // The app registers the device, then opens a new socket.
  cell.update(device_cell, fn(_) { Some(device) })
  fake_gateway.drop(server)
  fake_gateway.wait_identifies(server, 2)
  let assert [first, second] = identified(server)
  should.equal(
    #(
      decoding.optional_string(first, "client"),
      decoding.optional_string(first, "device_id"),
    ),
    #(Some("android/1.1.0"), None),
  )
  should.equal(
    #(
      decoding.optional_string(second, "client"),
      decoding.optional_string(second, "device_id"),
    ),
    #(Some("android/1.1.0"), Some(device)),
  )
  // None named before the app knew it.
  should.equal(dict.keys(first) |> list.sort(string.compare), [
    "client",
    "token",
  ])
  manager.destroy(mgr)
  fake_gateway.stop(server)
}

fn has(
  object: decoding.Object,
  pairs: List(#(String, dynamic.Dynamic)),
) -> Nil {
  should.equal(list.length(dict.keys(object)), list.length(pairs))
  list.each(pairs, fn(pair) {
    should.equal(decoding.field(object, pair.0), Some(pair.1))
  })
}

pub fn want_fresh_session_while_ready_is_on_its_way_test() {
  let server = fake_gateway.start()
  let device_cell = cell.new(None)
  let api =
    rest.new(transport.hackney(5000), router_on(server), token, "", 20_000)
  let config =
    client.config(api, feed.start())
    |> client.with_router(router_on(server))
    |> client.with_resume(True)
    |> client.with_identify_device(named(device_cell))
  let rec = recorder.start(config.feed)
  let gateway = client.start(config)
  fake_gateway.set_hold_ready(server, True)
  let assert Ok(Nil) = client.connect(gateway)
  fake_gateway.wait_identifies(server, 1)

  // The app names its device after identifying, and wants a session that
  // carries it, before that identify's READY comes.
  cell.update(device_cell, fn(_) { Some(device) })
  client.want_fresh_session(gateway)
  fake_gateway.set_hold_ready(server, False)
  await_readies(rec, 1)

  fake_gateway.drop(server)
  fake_gateway.wait_identifies(server, 2)
  await_readies(rec, 2)
  let assert [first, second] = identified(server)
  has(first, [#("token", dynamic.string(token))])
  has(second, [
    #("token", dynamic.string(token)),
    #("last_seq", dynamic.int(1)),
    #("device_id", dynamic.string(device)),
  ])

  // The new session's READY ends the wish: it's the one resumed now.
  fake_gateway.drop(server)
  await_resumed(rec)
  let assert Ok(last) = list.last(identified(server))
  has(last, [
    #("token", dynamic.string(token)),
    #("last_seq", dynamic.int(1)),
    #("session_token", dynamic.string("session-2")),
    #("device_id", dynamic.string(device)),
  ])
  should.equal(readies(recorder.messages(rec)), ["session-1", "session-2"])
  client.destroy(gateway)
  fake_gateway.stop(server)
}
