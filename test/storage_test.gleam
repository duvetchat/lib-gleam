//// Storage transfers, one storage's files, and a bucket deleted with its
//// files (duvet_client 4.0.0).

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import libduvet/api_router
import libduvet/error
import libduvet/http/client
import libduvet/http/methods
import libduvet/http/transport
import libduvet/model/decoding
import libduvet/model/rest
import libduvet/model/storage_transfer_file_status
import support/api_client
import support/fixtures
import support/mock_transport
import support/silent_server

/// A transfer's routes answer it, a list of them or a page of its files, as
/// the API's own types write them.
fn api() -> #(client.RestClient, mock_transport.Mock) {
  api_client.with(fn(request) {
    let assert Ok(last) =
      list.last(string.split(mock_transport.path(request), "/"))
    Ok(
      mock_transport.response(200, case mock_transport.method(request), last {
        "GET", "files" ->
          "[" <> fixtures.text("storage_transfer_file_row", "full") <> "]"
        "GET", "transfers" ->
          "[" <> fixtures.text("storage_transfer_update_event", "full") <> "]"
        "GET", "attachments" -> "[]"
        _, _ -> fixtures.text("storage_transfer_update_event", "full")
      }),
    )
  })
}

const to_bucket =
  rest.CreateTransferPayload(
    source: "default",
    target: "b1",
    attachment_ids: [],
    kinds: [],
    keep_source: False,
  )

pub fn the_attachment_lists_narrow_to_one_storage_test() {
  let #(api, mock) = api()
  let assert Ok([]) = methods.get_my_attachments(api, bucket: None)
  let assert Ok([]) = methods.get_my_attachments(api, bucket: Some("default"))
  let assert Ok([]) = methods.get_space_attachments(api, "s1", bucket: None)
  let assert Ok([]) =
    methods.get_space_attachments(api, "s1", bucket: Some("b2"))
  should.equal(list.map(mock_transport.sent(mock), mock_transport.query), [
    [],
    [#("bucket", "default")],
    [],
    [#("bucket", "b2")],
  ])
}

pub fn a_buckets_deletion_takes_its_files_only_when_asked_test() {
  let #(api, mock) = api_client.empty()
  let assert Ok(Nil) = methods.delete_my_bucket(api, "b1", delete_files: False)
  let assert Ok(Nil) = methods.delete_my_bucket(api, "b1", delete_files: True)
  let assert Ok(Nil) =
    methods.delete_space_bucket(api, "s1", "b2", delete_files: False)
  let assert Ok(Nil) =
    methods.delete_space_bucket(api, "s1", "b2", delete_files: True)
  should.equal(api_client.routes(mock), [
    "DELETE /api/users/@me/buckets/b1",
    "DELETE /api/users/@me/buckets/b1",
    "DELETE /api/spaces/s1/buckets/b2",
    "DELETE /api/spaces/s1/buckets/b2",
  ])
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, mock_transport.query), [
    [],
    [#("delete_files", "true")],
    [],
    [#("delete_files", "true")],
  ])
  should.equal(list.map(sent, mock_transport.body_text), ["", "", "", ""])
}

pub fn a_users_transfers_started_listed_read_paged_and_cancelled_test() {
  let #(api, mock) = api()
  let transfer = fixtures.load("storage_transfer_update_event", "full")
  let id = decoding.string(transfer, "id")
  let assert Ok(started) =
    methods.create_my_transfer(
      api,
      rest.CreateTransferPayload(..to_bucket, kinds: [
        rest.Image,
        rest.Video,
        rest.Audio,
        rest.Other,
      ]),
    )
  let assert Ok([latest]) = methods.get_my_transfers(api)
  let assert Ok(one) = methods.get_my_transfer(api, "t1")
  let assert Ok([file]) =
    methods.get_my_transfer_files(api, "t1", None, None, None)
  let assert Ok([_]) =
    methods.get_my_transfer_files(
      api,
      "t1",
      status: Some(storage_transfer_file_status.failed),
      after: Some("a1"),
      limit: Some(1000),
    )
  let assert Ok(Nil) = methods.cancel_my_transfer(api, "t1")
  should.equal(api_client.routes(mock), [
    "POST /api/users/@me/storage/transfers",
    "GET /api/users/@me/storage/transfers",
    "GET /api/users/@me/storage/transfers/t1",
    "GET /api/users/@me/storage/transfers/t1/files",
    "GET /api/users/@me/storage/transfers/t1/files",
    "POST /api/users/@me/storage/transfers/t1/cancel",
  ])
  let assert [create, _, _, first_page, later_page, cancel] =
    mock_transport.sent(mock)
  should.equal(
    mock_transport.body_text(create),
    "{\"source\":\"default\",\"target\":\"b1\",\"kinds\":[\"image\",\"video\",\"audio\",\"other\"],\"keep_source\":false}",
  )
  // The API's page unless told: 100 files from the first, in any status.
  should.equal(mock_transport.query(first_page), [])
  should.equal(mock_transport.query(later_page), [
    #("status", "4"),
    #("after", "a1"),
    #("limit", "1000"),
  ])
  should.equal(mock_transport.body_text(cancel), "")
  should.equal([started.id, latest.id, one.id], [id, id, id])
  let row = fixtures.load("storage_transfer_file_row", "full")
  should.equal(#(file.attachment_id, file.filename, file.error), #(
    decoding.string(row, "attachment_id"),
    decoding.string(row, "filename"),
    Some(decoding.string(row, "error")),
  ))
}

pub fn a_spaces_transfers_started_listed_read_paged_and_cancelled_test() {
  let #(api, mock) = api()
  let assert Ok(started) =
    methods.create_space_transfer(
      api,
      "s1",
      rest.CreateTransferPayload(
        source: "b1",
        target: "b2",
        attachment_ids: ["a1", "a2"],
        kinds: [],
        keep_source: True,
      ),
    )
  let assert Ok([latest]) = methods.get_space_transfers(api, "s1")
  let assert Ok(one) = methods.get_space_transfer(api, "s1", "t1")
  let assert Ok([_]) =
    methods.get_space_transfer_files(api, "s1", "t1", None, None, None)
  let assert Ok([_]) =
    methods.get_space_transfer_files(
      api,
      "s1",
      "t1",
      status: Some(storage_transfer_file_status.skipped),
      after: Some("a1"),
      limit: Some(10),
    )
  let assert Ok(Nil) = methods.cancel_space_transfer(api, "s1", "t1")
  should.equal(api_client.routes(mock), [
    "POST /api/spaces/s1/storage/transfers",
    "GET /api/spaces/s1/storage/transfers",
    "GET /api/spaces/s1/storage/transfers/t1",
    "GET /api/spaces/s1/storage/transfers/t1/files",
    "GET /api/spaces/s1/storage/transfers/t1/files",
    "POST /api/spaces/s1/storage/transfers/t1/cancel",
  ])
  let assert [create, _, _, first_page, later_page, _] =
    mock_transport.sent(mock)
  should.equal(
    mock_transport.body_text(create),
    "{\"source\":\"b1\",\"target\":\"b2\",\"attachment_ids\":[\"a1\",\"a2\"],\"keep_source\":true}",
  )
  should.equal(mock_transport.query(first_page), [])
  should.equal(mock_transport.query(later_page), [
    #("status", "3"),
    #("after", "a1"),
    #("limit", "10"),
  ])
  should.equal(started.id, latest.id)
  should.equal(started.id, one.id)
}

pub fn a_file_that_moved_has_no_error_test() {
  let file =
    rest.storage_transfer_file_from_json(fixtures.load(
      "storage_transfer_file_row",
      "nulls",
    ))
  should.equal(file.error, None)
  should.equal(
    [
      storage_transfer_file_status.pending,
      storage_transfer_file_status.copying,
      storage_transfer_file_status.moved,
      storage_transfer_file_status.skipped,
      storage_transfer_file_status.failed,
    ],
    [0, 1, 2, 3, 4],
  )
}

pub fn a_transfer_that_does_not_fit_says_how_much_is_missing_test() {
  let body = fixtures.text("not_enough_room", "full")
  let #(api, _) =
    api_client.with(fn(_) { Ok(api_client.answer(413, body, [])) })
  let assert Error(error.ApiError(failure)) =
    methods.create_my_transfer(api, to_bucket)
  should.equal(failure.refusal, error.NotEnoughRoom(missing_bytes: 2))
  should.equal(#(failure.status_code, failure.body), #(413, Some(body)))
  // Any other 413, a body over the API's limit, reads as before.
  let #(api, _) =
    api_client.with(fn(_) {
      Ok(
        api_client.answer(
          413,
          "{\"error\":\"the request body is over 32 MiB\"}",
          [],
        ),
      )
    })
  let assert Error(error.ApiError(failure)) =
    methods.create_space_transfer(api, "s1", to_bucket)
  should.equal(failure.refusal, error.Refused)
}

/// The API probes a transfer's buckets before it answers, and answers a
/// bucket's deletion once its files are gone: both wait past the client's
/// timeout, over the shipped transport too, which has one of its own.
pub fn a_transfers_start_and_a_buckets_files_wait_past_the_timeout_test() {
  let late = fn(call: fn(client.RestClient) -> answer) -> answer {
    let server =
      silent_server.start_late(
        fixtures.text("storage_transfer_update_event", "full"),
        600,
      )
    let api =
      client.new(
        transport.hackney(200),
        api_router.ApiRouter(
          api: "127.0.0.1:" <> int.to_string(silent_server.port(server)),
          ws: "ws.duvet.chat",
          base: "duvet.chat",
          cdn: "none",
          secure: False,
        ),
        "tok",
        "",
        200,
      )
    let answer = call(api)
    silent_server.stop(server)
    answer
  }
  let assert Ok(_) = late(methods.create_my_transfer(_, to_bucket))
  let assert Ok(_) = late(methods.create_space_transfer(_, "s1", to_bucket))
  let assert Ok(Nil) = late(methods.delete_my_bucket(_, "b1", True))
  let assert Ok(Nil) = late(methods.delete_space_bucket(_, "s1", "b2", True))
  let assert Error(error.RequestTimeout(timeout_ms: 200, ..)) =
    late(methods.delete_my_bucket(_, "b1", False))
  let assert Error(error.RequestTimeout(timeout_ms: 200, ..)) =
    late(methods.get_my_transfer(_, "t1"))
}
