// Every end-to-end encryption route, as the API takes and answers it, and
// the signed downloads of a part's, a segment's or an encrypted attachment's
// file: requests_test.dart's groups "end-to-end encryption" and "signed
// downloads".

import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import gleeunit/should
import libduvet/api_router
import libduvet/error
import libduvet/http/client
import libduvet/http/e2e as api
import libduvet/http/send
import libduvet/http/transport
import libduvet/model/decoding
import libduvet/model/e2e
import libduvet/model/message
import libduvet/model/message_reference_type
import libduvet/model/user_status
import support/cell
import support/mock_transport

const time = "2026-10-22T10:00:00.123456Z"

const conv = "/api/users/@me/conversations/c1"

/// The headers of the app's that a signed download never carries.
const app_headers = [
  "authorization", "x-session-token", "x-duvet-client", "cookie",
]

fn e2e_client(
  reply: fn(transport.Request) -> String,
) -> #(client.RestClient, mock_transport.Mock) {
  answering(fn(request) { Ok(mock_transport.response(200, reply(request))) })
}

fn answering(
  reply: fn(transport.Request) ->
    Result(transport.Response, transport.ExchangeError),
) -> #(client.RestClient, mock_transport.Mock) {
  let mock = mock_transport.start(reply)
  let api =
    client.new_with_duvet_client(
      mock_transport.transport(mock),
      api_router.default_router(),
      "tok",
      "sess",
      20_000,
      "android/1.1.0",
    )
  #(api, mock)
}

fn route(request: transport.Request) -> String {
  mock_transport.method(request) <> " " <> mock_transport.path(request)
}

fn parse(text: String) -> decoding.Object {
  let assert Ok(object) =
    json.parse(text, decode.dict(decode.string, decode.dynamic))
  object
}

/// The request's JSON body, to compare with [parse]'s.
fn sent_json(request: transport.Request) -> decoding.Object {
  let assert Ok(object) = mock_transport.body_json(request)
  object
}

fn content_type(request: transport.Request) -> Result(String, Nil) {
  mock_transport.header(request, "content-type")
}

fn body_bytes(request: transport.Request) -> BitArray {
  bit_array.concat(request.body)
}

fn at(time: String) -> timestamp.Timestamp {
  decoding.parse_time(time, "test")
}

const entry =
  "{\"seq\": 5, \"kind\": \"edit\", \"data\": \"AQID\",
  \"sent_at\": 1764000000000, \"generation\": 0, \"epoch\": 2,
  \"message_id\": \"m1\", \"sender_user\": \"u1\", \"sender_device\": \"d1\"}"

const device =
  "{\"id\": \"d1\", \"name\": \"Pixel 8 Pro\",
  \"client\": \"android/1.1.0\", \"listed\": false,
  \"created_at\": \"2026-10-22T10:00:00.123456Z\",
  \"last_seen_at\": \"2026-10-22T10:00:00.123456Z\", \"current\": true}"

const taken = "{\"seq\": 8, \"generation\": 0, \"epoch\": 4, \"welcome_seq\": 9}"

fn a_commit() -> e2e.Commit {
  e2e.Commit(
    generation: 0,
    epoch: 3,
    commit: "Y29tbWl0",
    group_info: "aW5mbw==",
    initial_group_info: None,
    welcome: Some("d2VsY29tZQ=="),
  )
}

fn registration() -> e2e.DeviceRegistration {
  e2e.DeviceRegistration(
    device_id: "d1",
    name: "Pixel 8 Pro",
    signature_key: "c2ln",
    hpke_key: "aHBrZQ==",
    proof: "cHJvb2Y=",
  )
}

fn first_identity() -> e2e.IdentityUpload {
  e2e.identity_upload(
    identity_key: "aWQ=",
    device_list: "bGlzdA==",
    certificate: "Y2VydA==",
    encrypted_identity: "ZW5j",
    wrapped_backup_key: "d3JhcA==",
  )
}

fn week_share(size: Int, parts: Int) -> e2e.HistoryShareUpload {
  e2e.HistoryShareUpload(
    to_user_id: "u2",
    kind: "share",
    range: Some("week"),
    starts_at: at("2026-11-18T00:00:00Z"),
    size: size,
    parts: parts,
  )
}

fn no_abort() -> Option(process.Subject(Nil)) {
  None
}

// ---------------------------------------------------------------------------
// End-to-end encryption
// ---------------------------------------------------------------------------

const limits =
  "{\"ciphertext_bytes\": 32768, \"key_packages\": 100,
  \"last_resort_key_packages\": 1, \"key_package_bytes\": 4096,
  \"inbox_message_bytes\": 65536, \"history_share_parts\": 64,
  \"history_share_part_bytes\": 1048592, \"group_members\": 20,
  \"listed_devices\": 20, \"commit_bytes\": 262144,
  \"welcome_bytes\": 1048576, \"group_info_bytes\": 1048576,
  \"encrypted_identity_bytes\": 1024, \"wrapped_backup_key_bytes\": 1024,
  \"wrapped_previous_backup_keys_bytes\": 65536, \"certificate_bytes\": 1024,
  \"device_list_bytes\": 4096, \"epochs_behind\": 5}"

pub fn the_configuration_test() {
  let #(c, mock) = e2e_client(fn(_) { "{\"external_sender\": \"c2VuZGVy\",
        \"cutover_at\": \"2026-12-01T00:00:00Z\", \"paused\": true,
        \"min_clients\": {\"android\": \"1.1.0\", \"web\": \"1.2.0\"},
        \"limits\": " <> limits <> "}" })
  let assert Ok(config) = api.config(c)
  let assert [request] = mock_transport.sent(mock)
  should.equal(route(request), "GET /api/e2e")
  should.equal(#(config.external_sender, config.cutover_at, config.paused), #(
    Some("c2VuZGVy"),
    Some(at("2026-12-01T00:00:00Z")),
    True,
  ))
  should.equal(
    config.min_clients,
    dict.from_list([#("android", "1.1.0"), #("web", "1.2.0")]),
  )
  let l = config.limits
  should.equal(
    [
      l.ciphertext_bytes,
      l.key_packages,
      l.last_resort_key_packages,
      l.key_package_bytes,
      l.inbox_message_bytes,
      l.history_share_parts,
      l.history_share_part_bytes,
      l.group_members,
      l.listed_devices,
      l.commit_bytes,
      l.welcome_bytes,
      l.group_info_bytes,
      l.encrypted_identity_bytes,
      l.wrapped_backup_key_bytes,
      l.wrapped_previous_backup_keys_bytes,
      l.certificate_bytes,
      l.device_list_bytes,
      l.epochs_behind,
    ],
    [
      32_768, 100, 1, 4096, 65_536, 64, 1_048_592, 20, 20, 262_144, 1_048_576,
      1_048_576, 1024, 1024, 65_536, 1024, 4096, 5,
    ],
  )
  // No cutover yet, and an API without its external sender's key, which
  // makes no group.
  let #(before, _) =
    e2e_client(fn(_) {
      "{\"external_sender\": null, \"cutover_at\": null, \"paused\": false,
        \"min_clients\": {}, \"limits\": " <> limits <> "}"
    })
  let assert Ok(config) = api.config(before)
  should.equal(#(config.cutover_at, config.external_sender), #(None, None))
}

pub fn devices_and_the_sessions_binding_to_one_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "POST /api/users/@me/devices/challenge" ->
          "{\"device_challenge\": \"Y2hhbGxlbmdl\"}"
        "POST /api/users/@me/devices" -> device
        "GET /api/users/@me/devices" ->
          "[" <> device <> ", {\"id\": \"d2\", \"name\": \"Pixel 8 Pro\",
            \"client\": \"android/1.1.0\", \"listed\": true,
            \"created_at\": \"2026-10-22T10:00:00.123456Z\",
            \"last_seen_at\": \"2026-10-22T10:00:00.123456Z\",
            \"current\": false}]"
        _ -> "null"
      }
    })
  should.equal(api.device_challenge(c), Ok("Y2hhbGxlbmdl"))
  let assert Ok(registered) = api.register_device(c, registration())
  should.equal(api.bind_device(c, "d1", "cHJvb2Y="), Ok(Nil))
  let assert Ok(devices) = api.devices(c)
  should.equal(api.delete_device(c, "d2"), Ok(Nil))
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "POST /api/users/@me/devices/challenge",
    "POST /api/users/@me/devices",
    "POST /api/users/@me/devices/d1/bind",
    "GET /api/users/@me/devices",
    "DELETE /api/users/@me/devices/d2",
  ])
  let assert [_, register, bind, ..] = sent
  should.equal(
    sent_json(register),
    parse(
      "{\"device_id\": \"d1\", \"name\": \"Pixel 8 Pro\",
        \"signature_key\": \"c2ln\", \"hpke_key\": \"aHBrZQ==\",
        \"proof\": \"cHJvb2Y=\"}",
    ),
  )
  should.equal(sent_json(bind), parse("{\"proof\": \"cHJvb2Y=\"}"))
  should.equal(
    registered,
    e2e.Device(
      id: "d1",
      name: "Pixel 8 Pro",
      client: "android/1.1.0",
      listed: False,
      created_at: at(time),
      last_seen_at: at(time),
      current: True,
    ),
  )
  should.equal(list.map(devices, fn(d) { #(d.id, d.listed, d.current) }), [
    #("d1", False, True),
    #("d2", True, False),
  ])
}

const identity_json =
  "{\"user_id\": \"u2\", \"identity_key\": \"aWQ=\",
  \"device_list\": \"bGlzdA==\", \"device_list_version\": 3,
  \"certificates\": [\"Y2VydA==\", \"Y2VydDI=\"], \"active\": false,
  \"changed_at\": \"2026-10-22T10:00:00.123456Z\"}"

pub fn the_identity_and_its_device_list_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "PUT /api/users/@me/identity" ->
          "{\"identity_id\": \"i1\", \"device_list_version\": 1}"
        "PUT /api/users/@me/device-list" -> "{\"version\": 4}"
        "GET /api/users/u2/identity" -> identity_json
        "GET /api/users/identities" -> "[" <> identity_json <> "]"
        _ -> {
          let replaced = case mock_transport.query(request) {
            [] ->
              "[{\"identity_id\": \"i0\",
                \"replaced_at\": \"2026-10-22T10:00:00.123456Z\"}]"
            _ -> "null"
          }
          "{\"identity_key\": \"aWQ=\", \"device_list\": \"bGlzdA==\",
            \"encrypted_identity\": \"ZW5j\",
            \"wrapped_backup_key\": \"d3JhcA==\",
            \"wrapped_previous_backup_keys\": null,
            \"replaced\": " <> replaced <> "}"
        }
      }
    })
  // The first identity, then a rotation with a transfer.
  let assert Ok(published) = api.put_identity(c, first_identity())
  let assert Ok(_) =
    api.put_identity(
      c,
      e2e.IdentityUpload(
        identity_key: "aWQy",
        device_list: "bGlzdDI=",
        certificate: "Y2VydDM=",
        encrypted_identity: "ZW5jMg==",
        wrapped_backup_key: "d3JhcDI=",
        wrapped_previous_backup_keys: Some("cHJldg=="),
        replaces: Some("aWQ="),
        reset: False,
        transfers: [
          e2e.IdentityTransfer(
            device_id: "d2",
            certificate: "Y2VydDQ=",
            message: "dHJhbnM=",
          ),
        ],
      ),
    )
  let assert Ok(_) =
    api.put_identity(
      c,
      e2e.IdentityUpload(
        ..e2e.identity_upload(
          identity_key: "aWQz",
          device_list: "bGlzdDM=",
          certificate: "Y2VydDU=",
          encrypted_identity: "ZW5jMw==",
          wrapped_backup_key: "d3JhcDM=",
        ),
        replaces: Some("aWQy"),
        reset: True,
      ),
    )
  let assert Ok(version) =
    api.put_device_list(
      c,
      e2e.DeviceListUpload(
        device_list: "bGlzdDQ=",
        base_version: 3,
        certificate: None,
      ),
    )
  let assert Ok(_) =
    api.put_device_list(
      c,
      e2e.DeviceListUpload(
        device_list: "bGlzdDU=",
        base_version: 4,
        certificate: Some("Y2VydDY="),
      ),
    )
  let assert Ok(one) = api.identity(c, "u2")
  let assert Ok(many) = api.identities(c, ["u2", "u3"])
  let assert Ok(backup) = api.identity_backup(c, identity: None)
  let assert Ok(replaced) = api.identity_backup(c, identity: Some("i0"))

  let assert [first, rotation, reset, list1, list2, _, many_request, b1, b2] =
    mock_transport.sent(mock)
  should.equal(
    sent_json(first),
    parse(
      "{\"identity_key\": \"aWQ=\", \"device_list\": \"bGlzdA==\",
        \"certificate\": \"Y2VydA==\", \"encrypted_identity\": \"ZW5j\",
        \"wrapped_backup_key\": \"d3JhcA==\", \"replaces\": null}",
    ),
  )
  should.equal(
    sent_json(rotation),
    parse(
      "{\"identity_key\": \"aWQy\", \"device_list\": \"bGlzdDI=\",
        \"certificate\": \"Y2VydDM=\", \"encrypted_identity\": \"ZW5jMg==\",
        \"wrapped_backup_key\": \"d3JhcDI=\",
        \"wrapped_previous_backup_keys\": \"cHJldg==\", \"replaces\": \"aWQ=\",
        \"transfers\": [{\"device_id\": \"d2\", \"certificate\": \"Y2VydDQ=\",
          \"message\": \"dHJhbnM=\"}]}",
    ),
  )
  should.equal(decoding.optional_bool(sent_json(reset), "reset"), Some(True))
  should.equal(#(published.identity_id, published.device_list_version), #(
    "i1",
    1,
  ))
  should.equal(route(list1), "PUT /api/users/@me/device-list")
  should.equal(
    sent_json(list1),
    parse("{\"device_list\": \"bGlzdDQ=\", \"base_version\": 3}"),
  )
  should.equal(
    sent_json(list2),
    parse(
      "{\"device_list\": \"bGlzdDU=\", \"base_version\": 4,
        \"certificate\": \"Y2VydDY=\"}",
    ),
  )
  should.equal(version, 4)
  should.equal(
    one,
    e2e.Identity(
      user_id: "u2",
      identity_key: "aWQ=",
      device_list: "bGlzdA==",
      device_list_version: 3,
      certificates: ["Y2VydA==", "Y2VydDI="],
      active: False,
      changed_at: at(time),
    ),
  )
  should.equal(mock_transport.query(many_request), [#("ids", "u2,u3")])
  should.equal(list.map(many, fn(identity) { identity.user_id }), ["u2"])
  should.equal(route(b1), "GET /api/users/@me/identity/backup")
  should.equal(mock_transport.query(b1), [])
  should.equal(
    #(
      backup.identity_key,
      backup.device_list,
      backup.encrypted_identity,
      backup.wrapped_backup_key,
      backup.wrapped_previous_backup_keys,
    ),
    #("aWQ=", "bGlzdA==", "ZW5j", "d3JhcA==", None),
  )
  should.equal(backup.replaced, [
    e2e.ReplacedIdentity(identity_id: "i0", replaced_at: Some(at(time))),
  ])
  // One starting over replaced, whose backup is still kept.
  should.equal(mock_transport.query(b2), [#("identity", "i0")])
  should.equal(replaced.replaced, [])
}

pub fn key_packages_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case mock_transport.method(request) {
        "PUT" -> "{\"handed_out\": [\"a3Ax\"]}"
        _ ->
          "{\"key_packages\": [{\"device_id\": \"d2\", \"data\": \"a3A=\"},
            {\"device_id\": \"d3\", \"data\": \"a3Ay\"}]}"
      }
    })
  let assert Ok(handed_out) =
    api.put_key_packages(c, [
      e2e.KeyPackageUpload(
        id: "a3Ax",
        data: "a3A=",
        expires_at: 1_767_000_000_000,
        last_resort: False,
      ),
      e2e.KeyPackageUpload(
        id: "bGFzdA==",
        data: "bGFzdA==",
        expires_at: 1_767_000_000_000,
        last_resort: True,
      ),
    ])
  let assert Ok(claimed) = api.claim_key_packages(c, "u2")
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "PUT /api/users/@me/devices/@me/key-packages",
    "POST /api/users/u2/key-packages/claim",
  ])
  let assert [put, _] = sent
  should.equal(
    sent_json(put),
    parse(
      "{\"key_packages\": [
        {\"id\": \"a3Ax\", \"data\": \"a3A=\", \"expires_at\": 1767000000000,
          \"last_resort\": false},
        {\"id\": \"bGFzdA==\", \"data\": \"bGFzdA==\",
          \"expires_at\": 1767000000000, \"last_resort\": true}]}",
    ),
  )
  should.equal(handed_out, ["a3Ax"])
  should.equal(list.map(claimed, fn(k) { #(k.device_id, k.data) }), [
    #("d2", "a3A="),
    #("d3", "a3Ay"),
  ])
  // None handed out yet.
  let #(none, _) = e2e_client(fn(_) { "{\"handed_out\": []}" })
  should.equal(api.put_key_packages(none, []), Ok([]))
}

pub fn a_conversations_group_its_group_info_a_commit_and_its_queue_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "GET /api/users/@me/conversations/c1/mls/group-info" ->
          "{\"generation\": 1, \"epoch\": 6, \"group_info\": \"aW5mbw==\"}"
        "POST /api/users/@me/conversations/c1/mls/commits" -> taken
        _ ->
          "{\"entries\": ["
          <> entry
          <> "], \"last_seq\": 5, \"floor_seq\": 1, \"generation\": 0,
            \"epoch\": 2}"
      }
    })
  let assert Ok(info) = api.group_info(c, "c1")
  let assert Ok(created) =
    api.commit(
      c,
      "c1",
      e2e.Commit(
        generation: 0,
        epoch: 0,
        commit: "Y29tbWl0",
        group_info: "aW5mbw==",
        initial_group_info: Some("aW5pdA=="),
        welcome: Some("d2VsY29tZQ=="),
      ),
    )
  let assert Ok(_) =
    api.commit(
      c,
      "c1",
      e2e.Commit(
        generation: 0,
        epoch: 1,
        commit: "Yw==",
        group_info: "aQ==",
        initial_group_info: None,
        welcome: None,
      ),
    )
  let assert Ok(page) = api.queue(c, "c1", 4, limit: Some(50))
  let assert Ok(_) = api.queue(c, "c1", 0, limit: None)
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "GET " <> conv <> "/mls/group-info",
    "POST " <> conv <> "/mls/commits",
    "POST " <> conv <> "/mls/commits",
    "GET " <> conv <> "/mls/queue",
    "GET " <> conv <> "/mls/queue",
  ])
  should.equal(info, e2e.MlsGroupInfo(1, 6, "aW5mbw=="))
  let assert [_, creation, next, q1, q2] = sent
  should.equal(
    sent_json(creation),
    parse(
      "{\"generation\": 0, \"epoch\": 0, \"commit\": \"Y29tbWl0\",
        \"group_info\": \"aW5mbw==\", \"initial_group_info\": \"aW5pdA==\",
        \"welcome\": \"d2VsY29tZQ==\"}",
    ),
  )
  should.equal(
    sent_json(next),
    parse(
      "{\"generation\": 0, \"epoch\": 1, \"commit\": \"Yw==\",
        \"group_info\": \"aQ==\"}",
    ),
  )
  should.equal(created, e2e.CommitTaken(8, 0, 4, Some(9)))
  should.equal(mock_transport.query(q1), [#("after", "4"), #("limit", "50")])
  should.equal(mock_transport.query(q2), [#("after", "0")])
  should.equal(#(page.last_seq, page.floor_seq, page.generation, page.epoch), #(
    5,
    1,
    0,
    2,
  ))
  let assert [e] = page.entries
  should.equal(
    #(
      e.seq,
      e.kind,
      e.data,
      e.sent_at,
      e.message_id,
      e.sender_user,
      e.sender_device,
      e.deleted,
    ),
    #(
      5,
      "edit",
      Some("AQID"),
      1_764_000_000_000,
      Some("m1"),
      Some("u1"),
      Some("d1"),
      False,
    ),
  )
}

pub fn members_an_addition_and_a_removal_are_commits_leaving_a_statement_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "POST /api/users/@me/conversations/c1/members" ->
          "{\"id\": \"cm3\", \"conversation_id\": \"c1\", \"user_id\": \"u3\",
            \"created_at\": \"" <> time <> "\", \"updated_at\": \"" <> time <> "\",
            \"status_id\": 1, \"commit\": " <> taken <> "}"
        "DELETE /api/users/@me/conversations/c1/members/u3" ->
          "{\"seq\": 10, \"generation\": 0, \"epoch\": 5}"
        _ -> "null"
      }
    })
  let assert Ok(added) = api.add_member(c, "c1", "u3", a_commit())
  let assert Ok(removed) =
    api.remove_member(
      c,
      "c1",
      "u3",
      e2e.Commit(
        generation: 0,
        epoch: 4,
        commit: "Yw==",
        group_info: "aQ==",
        initial_group_info: None,
        welcome: None,
      ),
    )
  should.equal(api.leave(c, "c1", statement: Some("c3Q=")), Ok(Nil))
  should.equal(api.leave(c, "c1", statement: None), Ok(Nil))
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "POST " <> conv <> "/members",
    "DELETE " <> conv <> "/members/u3",
    "DELETE " <> conv <> "/members/@me",
    "DELETE " <> conv <> "/members/@me",
  ])
  let assert [addition, removal, leaving, bare] = sent
  should.equal(
    sent_json(addition),
    parse(
      "{\"user_id\": \"u3\", \"generation\": 0, \"epoch\": 3,
        \"commit\": \"Y29tbWl0\", \"group_info\": \"aW5mbw==\",
        \"welcome\": \"d2VsY29tZQ==\"}",
    ),
  )
  should.equal(
    #(
      added.member.user_id,
      added.member.status_id,
      added.commit.seq,
      added.commit.welcome_seq,
    ),
    #("u3", Some(user_status.online), 8, Some(9)),
  )
  should.equal(
    sent_json(removal),
    parse(
      "{\"generation\": 0, \"epoch\": 4, \"commit\": \"Yw==\",
        \"group_info\": \"aQ==\"}",
    ),
  )
  should.equal(#(removed.seq, removed.epoch, removed.welcome_seq), #(
    10,
    5,
    None,
  ))
  should.equal(sent_json(leaving), parse("{\"statement\": \"c3Q=\"}"))
  // A conversation without a group: no statement, no body.
  should.equal(#(mock_transport.body_text(bare), content_type(bare)), #(
    "",
    Error(Nil),
  ))
}

fn sent_message(extra: String) -> String {
  "{\"id\": \"m1\", \"conversation_id\": \"c1\", \"author_id\": \"u1\",
    \"content\": null, \"type\": 0, \"created_at\": \"" <> time <> "\",
    \"updated_at\": \"" <> time <> "\", \"nonce\": \"n1\",
    \"ciphertext\": \"Y2lwaGVy\", \"seq\": 12, \"sent_at\": 1764000000123,
    \"generation\": 0, \"epoch\": 2, \"sender_device_id\": \"d1\",
    \"mentions\": [\"u2\"], \"attachments\": [], \"reactions\": []" <> extra <> "}"
}

pub fn messages_sent_edited_deleted_and_the_deleted_ones_listed_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "POST /api/users/@me/conversations/c1/messages" -> sent_message("")
        "PATCH /api/users/@me/conversations/c1/messages/m1" ->
          "{\"id\": \"m1\", \"edited_at\": \"" <> time <> "\",
            \"entry\": " <> entry <> "}"
        "DELETE /api/users/@me/conversations/c1/messages/m1" ->
          "{\"id\": \"m1\", \"entry\": {\"seq\": 6, \"kind\": \"delete\",
            \"data\": \"AQID\", \"sent_at\": 1764000000000,
            \"generation\": 0, \"epoch\": 2, \"message_id\": \"m1\",
            \"sender_user\": \"u1\", \"sender_device\": \"d1\"}}"
        _ -> "{\"ids\": [\"m0\", \"m1\"]}"
      }
    })
  let assert Ok(sent_back) =
    api.send_message(
      c,
      "c1",
      e2e.EncryptedMessage(
        ..e2e.encrypted_message(ciphertext: "Y2lwaGVy", nonce: "n1"),
        mentions: ["u2"],
        message_reference: Some(message.MessageReference(
          type_: Some(message_reference_type.reply),
          message_id: Some("m0"),
          room_id: None,
          space_id: None,
          fail_if_not_exists: None,
        )),
        allowed_mentions: Some(message.AllowedMentions(replied_user: False)),
        sticker_attachment_id: Some("st1"),
      ),
      files: [],
      on_progress: None,
      abort: no_abort(),
    )
  let assert Ok(edited) = api.edit_message(c, "c1", "m1", "ZWRpdA==")
  let assert Ok(deleted) = api.delete_message(c, "c1", "m1", "dG9tYg==")
  let assert Ok(gone) =
    api.deleted_messages(c, "c1", after: Some("m"), limit: Some(10))
  let assert Ok(_) = api.deleted_messages(c, "c1", after: None, limit: None)
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "POST " <> conv <> "/messages",
    "PATCH " <> conv <> "/messages/m1",
    "DELETE " <> conv <> "/messages/m1",
    "GET " <> conv <> "/messages/deleted",
    "GET " <> conv <> "/messages/deleted",
  ])
  let assert [send, edit, delete, listed, all] = sent
  // No content: conversations are end-to-end encrypted.
  should.equal(
    sent_json(send),
    parse(
      "{\"ciphertext\": \"Y2lwaGVy\", \"nonce\": \"n1\", \"mentions\": [\"u2\"],
        \"message_reference\": {\"type\": 0, \"message_id\": \"m0\"},
        \"allowed_mentions\": {\"replied_user\": false},
        \"sticker_attachment_id\": \"st1\"}",
    ),
  )
  should.equal(
    #(sent_back.id, sent_back.ciphertext, sent_back.seq, sent_back.nonce),
    #("m1", Some("Y2lwaGVy"), Some(12), Some("n1")),
  )
  should.equal(sent_json(edit), parse("{\"ciphertext\": \"ZWRpdA==\"}"))
  should.equal(#(edited.id, edited.edited_at, edited.entry.seq), #(
    "m1",
    at(time),
    5,
  ))
  should.equal(sent_json(delete), parse("{\"ciphertext\": \"dG9tYg==\"}"))
  should.equal(#(deleted.id, deleted.entry.kind, deleted.entry.seq), #(
    "m1",
    "delete",
    6,
  ))
  should.equal(mock_transport.query(listed), [
    #("after", "m"),
    #("limit", "10"),
  ])
  should.equal(mock_transport.query(all), [])
  should.equal(gone, ["m0", "m1"])
}

pub fn a_default_sticker_goes_in_the_clear_beside_the_empty_envelope_test() {
  let #(c, mock) =
    e2e_client(fn(_) { sent_message(", \"default_sticker_id\": \"ghost/lol\"") })
  let assert Ok(sent_back) =
    api.send_message(
      c,
      "c1",
      e2e.EncryptedMessage(
        ..e2e.encrypted_message(ciphertext: "ZW1wdHk=", nonce: "n2"),
        default_sticker_id: Some("ghost/lol"),
      ),
      files: [],
      on_progress: None,
      abort: no_abort(),
    )
  let assert [request] = mock_transport.sent(mock)
  should.equal(
    sent_json(request),
    parse(
      "{\"ciphertext\": \"ZW1wdHk=\", \"nonce\": \"n2\",
        \"default_sticker_id\": \"ghost/lol\"}",
    ),
  )
  should.equal(sent_back.default_sticker_id, Some("ghost/lol"))
}

pub fn a_message_has_one_sticker_at_most_test() {
  let #(c, mock) = e2e_client(fn(_) { sent_message("") })
  let assert Error(error.InvalidArgument(_)) =
    api.send_message(
      c,
      "c1",
      e2e.EncryptedMessage(
        ..e2e.encrypted_message(ciphertext: "ZW1wdHk=", nonce: "n2"),
        sticker_attachment_id: Some("st1"),
        default_sticker_id: Some("ghost/lol"),
      ),
      files: [],
      on_progress: None,
      abort: no_abort(),
    )
  should.equal(mock_transport.sent(mock), [])
}

/// A part of a multipart form: its name, its file name, and its content.
type Part {
  Part(name: String, filename: Option(String), content: String)
}

fn parts(request: transport.Request) -> List(Part) {
  let assert Ok(content_type) = content_type(request)
  let assert [_, boundary] = string.split(content_type, "boundary=")
  let assert Ok(body) = bit_array.to_string(body_bytes(request))
  string.split(body, "--" <> boundary)
  |> list.filter_map(fn(piece) {
    case string.split_once(piece, "\r\n\r\n") {
      Error(Nil) -> Error(Nil)
      Ok(#(head, content)) -> {
        let name = between(head, "name=\"", "\"")
        let filename = case between(head, "filename=\"", "\"") {
          Ok(filename) -> Some(filename)
          Error(Nil) -> None
        }
        case name {
          Ok(name) -> Ok(Part(name, filename, string.drop_end(content, 1)))
          Error(Nil) -> Error(Nil)
        }
      }
    }
  })
}

fn between(text: String, open: String, close: String) -> Result(String, Nil) {
  case string.split_once(text, "; " <> open) {
    Ok(#(_, rest)) ->
      case string.split_once(rest, close) {
        Ok(#(value, _)) -> Ok(value)
        Error(Nil) -> Error(Nil)
      }
    Error(Nil) -> Error(Nil)
  }
}

pub fn a_messages_sealed_files_go_up_in_a_form_each_after_its_id_test() {
  let #(c, mock) = e2e_client(fn(_) { sent_message("") })
  let progress = cell.new([])
  let assert Ok(_) =
    api.send_message(
      c,
      "c1",
      e2e.EncryptedMessage(
        ..e2e.encrypted_message(ciphertext: "Y2lwaGVy", nonce: "n1"),
        mentions: ["u2", "u3"],
        message_reference: Some(message.MessageReference(
          type_: None,
          message_id: Some("m0"),
          room_id: None,
          space_id: None,
          fail_if_not_exists: None,
        )),
        attachment_ids: ["a1", "a2"],
      ),
      files: [<<1, 2, 3>>, <<4, 5>>],
      on_progress: Some(fn(sent, total) {
        cell.update(progress, fn(seen) { [#(sent, total), ..seen] })
      }),
      abort: no_abort(),
    )
  let assert [s] = mock_transport.sent(mock)
  should.equal(route(s), "POST " <> conv <> "/messages")
  let assert Ok(form_type) = content_type(s)
  should.be_true(string.starts_with(form_type, "multipart/form-data; boundary="))
  should.equal(mock_transport.header(s, "X-Duvet-Client"), Ok("android/1.1.0"))
  // A list repeats its field, as a value: no file name.
  should.equal(parts(s), [
    Part("ciphertext", None, "Y2lwaGVy"),
    Part("nonce", None, "n1"),
    Part("message_reference", None, "{\"message_id\":\"m0\"}"),
    Part("mentions", None, "u2"),
    Part("mentions", None, "u3"),
    Part("attachment_ids", None, "a1"),
    Part("attachment_ids", None, "a2"),
    Part("files", Some("file"), "\u{01}\u{02}\u{03}"),
    Part("files", Some("file"), "\u{04}\u{05}"),
  ])
  should.be_true(string.contains(
    mock_transport.body_text(s),
    "content-type: application/octet-stream\r\n"
      <> "content-disposition: form-data; name=\"files\"; filename=\"file\"",
  ))
  let assert [#(last, _), ..] = cell.get(progress)
  should.equal(last, bit_array.byte_size(body_bytes(s)))
}

pub fn the_inbox_between_devices_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "POST /api/devices/d2/inbox" -> "{\"id\": \"i1\"}"
        "GET /api/users/@me/devices/@me/inbox" ->
          "[{\"id\": \"i1\", \"from_user_id\": \"u2\",
            \"from_device_id\": \"d2\", \"message\": \"bWVzc2FnZQ==\",
            \"created_at\": \"" <> time <> "\"}]"
        _ -> "null"
      }
    })
  should.equal(api.send_to_device(c, "d2", "bWVzc2FnZQ=="), Ok("i1"))
  let assert Ok(inbox) = api.inbox(c, after: Some("i0"), limit: Some(50))
  let assert Ok(_) = api.inbox(c, after: None, limit: None)
  should.equal(api.clear_inbox(c, "i1"), Ok(Nil))
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "POST /api/devices/d2/inbox",
    "GET /api/users/@me/devices/@me/inbox",
    "GET /api/users/@me/devices/@me/inbox",
    "DELETE /api/users/@me/devices/@me/inbox",
  ])
  let assert [send, listed, all, clear] = sent
  should.equal(sent_json(send), parse("{\"message\": \"bWVzc2FnZQ==\"}"))
  should.equal(mock_transport.query(listed), [
    #("after", "i0"),
    #("limit", "50"),
  ])
  should.equal(mock_transport.query(all), [])
  should.equal(mock_transport.query(clear), [#("through", "i1")])
  should.equal(inbox, [
    e2e.InboxMessage(
      id: "i1",
      from_user_id: "u2",
      from_device_id: "d2",
      message: "bWVzc2FnZQ==",
      created_at: at(time),
    ),
  ])
}

const share =
  "{\"id\": \"s1\", \"conversation_id\": \"c1\",
  \"from_user_id\": \"u1\", \"kind\": \"share\", \"range\": \"week\",
  \"starts_at\": \"2026-11-18T00:00:00Z\", \"size\": 1048609, \"parts\": 2}"

pub fn shared_history_a_package_its_parts_its_completion_and_its_ack_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case route(request) {
        "PUT /api/users/@me/conversations/c1/history-shares/s1" -> share
        "GET /api/users/@me/history-shares" ->
          "[" <> share <> ", {\"id\": \"s2\", \"conversation_id\": \"c1\",
            \"from_user_id\": \"u1\", \"kind\": \"catch_up\", \"range\": null,
            \"starts_at\": \"2026-11-18T00:00:00Z\", \"size\": 1048609,
            \"parts\": 2}]"
        _ -> "null"
      }
    })
  let assert Ok(made) = api.put_share(c, "c1", "s1", week_share(1_048_609, 2))
  let assert Ok(_) =
    api.put_share(
      c,
      "c1",
      "s1",
      e2e.HistoryShareUpload(..week_share(17, 1), kind: "catch_up", range: None),
    )
  let progress = cell.new([])
  let part = bit_array.concat(list.repeat(<<9>>, 100 * 1024))
  should.equal(
    api.put_share_part(
      c,
      "c1",
      "s1",
      0,
      part,
      on_progress: Some(fn(sent, total) {
        cell.update(progress, fn(seen) { [#(sent, total), ..seen] })
      }),
      abort: no_abort(),
    ),
    Ok(Nil),
  )
  should.equal(api.complete_share(c, "c1", "s1"), Ok(Nil))
  let assert Ok(shares) = api.shares(c)
  should.equal(api.ack_share(c, "s1"), Ok(Nil))
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "PUT " <> conv <> "/history-shares/s1",
    "PUT " <> conv <> "/history-shares/s1",
    "PUT " <> conv <> "/history-shares/s1/parts/0",
    "POST " <> conv <> "/history-shares/s1/complete",
    "GET /api/users/@me/history-shares",
    "POST /api/history-shares/s1/ack",
  ])
  let assert [first, catch_up, put_part, ..] = sent
  should.equal(
    sent_json(first),
    parse(
      "{\"to_user_id\": \"u2\", \"kind\": \"share\", \"range\": \"week\",
        \"starts_at\": \"2026-11-18T00:00:00.000Z\", \"size\": 1048609,
        \"parts\": 2}",
    ),
  )
  // A catch-up has no range.
  should.be_false(dict.has_key(sent_json(catch_up), "range"))
  should.equal(
    made,
    e2e.HistoryShare(
      id: "s1",
      conversation_id: "c1",
      from_user_id: "u1",
      kind: "share",
      range: Some("week"),
      starts_at: at("2026-11-18T00:00:00Z"),
      size: 1_048_609,
      parts: 2,
    ),
  )
  // The part goes as it is, with the session's headers.
  should.equal(content_type(put_part), Ok("application/octet-stream"))
  should.equal(body_bytes(put_part), part)
  should.equal(
    mock_transport.header(put_part, "Authorization"),
    Ok("Bearer tok"),
  )
  should.equal(
    mock_transport.header(put_part, "X-Duvet-Client"),
    Ok("android/1.1.0"),
  )
  let seen = cell.get(progress)
  let assert [last, ..] = seen
  should.equal(last, #(100 * 1024, 100 * 1024))
  should.be_true(list.length(seen) > 1)
  should.equal(list.map(shares, fn(s) { #(s.id, s.kind, s.range) }), [
    #("s1", "share", Some("week")),
    #("s2", "catch_up", None),
  ])
}

pub fn the_backup_its_segments_listed_one_put_in_its_days_place_test() {
  let segment =
    "{\"id\": \"g1\", \"conversation_id\": \"c1\", \"day\": \"2026-11-24\",
      \"complete\": true, \"key_id\": \"a2V5aWQ=\", \"size\": 2048,
      \"created_at\": \"" <> time <> "\"}"
  let #(c, mock) =
    e2e_client(fn(request) {
      case mock_transport.method(request) {
        "PUT" -> "{\"id\": \"g2\"}"
        _ -> "[" <> segment <> "]"
      }
    })
  let assert Ok(segments) =
    api.segments(
      c,
      conversation_id: Some("c1"),
      after: Some("g0"),
      identity: Some("i0"),
    )
  let assert Ok(_) =
    api.segments(c, conversation_id: None, after: None, identity: None)
  let assert Ok(id) =
    api.put_segment(
      c,
      "c1",
      "2026-11-24",
      <<1, 2, 3>>,
      replaces: Some("g1"),
      on_progress: None,
      abort: no_abort(),
    )
  let assert Ok(_) =
    api.put_segment(
      c,
      "c1",
      "2026-11-25",
      <<4>>,
      replaces: None,
      on_progress: None,
      abort: no_abort(),
    )
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "GET /api/users/@me/backup/segments",
    "GET /api/users/@me/backup/segments",
    "PUT /api/users/@me/backup/segments/c1/2026-11-24",
    "PUT /api/users/@me/backup/segments/c1/2026-11-25",
  ])
  let assert [listed, all, put, unseen] = sent
  should.equal(mock_transport.query(listed), [
    #("conversation_id", "c1"),
    #("after", "g0"),
    #("identity", "i0"),
  ])
  should.equal(mock_transport.query(all), [])
  should.equal(segments, [
    e2e.BackupSegment(
      id: "g1",
      conversation_id: "c1",
      day: "2026-11-24",
      complete: True,
      key_id: "a2V5aWQ=",
      size: 2048,
      created_at: at(time),
    ),
  ])
  should.equal(id, "g2")
  should.equal(mock_transport.query(put), [#("replaces", "g1")])
  should.equal(content_type(put), Ok("application/octet-stream"))
  should.equal(body_bytes(put), <<1, 2, 3>>)
  // It saw none of that day.
  should.equal(mock_transport.query(unseen), [#("replaces", "none")])
}

pub fn decryption_failures_a_kind_and_how_many_and_staffs_counts_test() {
  let #(c, mock) =
    e2e_client(fn(request) {
      case mock_transport.method(request) {
        "GET" ->
          "[{\"day\": \"2026-11-24\", \"kind\": \"message\",
            \"client\": \"android\", \"version\": \"1.1.0\", \"count\": 3}]"
        _ -> "null"
      }
    })
  should.equal(api.report_decrypt_failure(c, "message", count: None), Ok(Nil))
  should.equal(
    api.report_decrypt_failure(c, "welcome", count: Some(4)),
    Ok(Nil),
  )
  let assert Ok(counts) =
    api.decrypt_failures(c, from: Some("2026-11-01"), to: Some("2026-11-24"))
  let assert Ok(_) = api.decrypt_failures(c, from: None, to: None)
  let sent = mock_transport.sent(mock)
  should.equal(list.map(sent, route), [
    "POST /api/e2e/decrypt-failures",
    "POST /api/e2e/decrypt-failures",
    "GET /api/internal/e2e/decrypt-failures",
    "GET /api/internal/e2e/decrypt-failures",
  ])
  let assert [one, four, ranged, all] = sent
  should.equal(sent_json(one), parse("{\"kind\": \"message\"}"))
  should.equal(sent_json(four), parse("{\"kind\": \"welcome\", \"count\": 4}"))
  should.equal(mock_transport.query(ranged), [
    #("from", "2026-11-01"),
    #("to", "2026-11-24"),
  ])
  should.equal(mock_transport.query(all), [])
  should.equal(counts, [
    e2e.DecryptFailureCount(
      day: "2026-11-24",
      kind: "message",
      client: "android",
      version: "1.1.0",
      count: 3,
    ),
  ])
}

/// Every route that reads its answer, each answering what [Ok] would hold
/// as nothing: only whether it's a malformed answer counts.
fn reading_routes() -> List(
  #(String, fn(client.RestClient) -> Result(Nil, error.DuvetError)),
) {
  let ignore = fn(outcome: Result(a, error.DuvetError)) {
    case outcome {
      Ok(_) -> Ok(Nil)
      Error(failure) -> Error(failure)
    }
  }
  [
    #("config", fn(c) { ignore(api.config(c)) }),
    #("device_challenge", fn(c) { ignore(api.device_challenge(c)) }),
    #("register_device", fn(c) {
      ignore(api.register_device(c, registration()))
    }),
    #("devices", fn(c) { ignore(api.devices(c)) }),
    #("put_identity", fn(c) { ignore(api.put_identity(c, first_identity())) }),
    #("put_device_list", fn(c) {
      ignore(api.put_device_list(
        c,
        e2e.DeviceListUpload(
          device_list: "bGlzdA==",
          base_version: 3,
          certificate: None,
        ),
      ))
    }),
    #("identity", fn(c) { ignore(api.identity(c, "u2")) }),
    #("identities", fn(c) { ignore(api.identities(c, ["u2"])) }),
    #("identity_backup", fn(c) {
      ignore(api.identity_backup(c, identity: None))
    }),
    #("put_key_packages", fn(c) { ignore(api.put_key_packages(c, [])) }),
    #("claim_key_packages", fn(c) { ignore(api.claim_key_packages(c, "u2")) }),
    #("group_info", fn(c) { ignore(api.group_info(c, "c1")) }),
    #("commit", fn(c) { ignore(api.commit(c, "c1", a_commit())) }),
    #("queue", fn(c) { ignore(api.queue(c, "c1", 0, limit: None)) }),
    #("add_member", fn(c) { ignore(api.add_member(c, "c1", "u2", a_commit())) }),
    #("remove_member", fn(c) {
      ignore(api.remove_member(c, "c1", "u2", a_commit()))
    }),
    #("send_message", fn(c) {
      ignore(api.send_message(
        c,
        "c1",
        e2e.encrypted_message(ciphertext: "Y2lwaGVy", nonce: "n1"),
        files: [],
        on_progress: None,
        abort: no_abort(),
      ))
    }),
    #("edit_message", fn(c) {
      ignore(api.edit_message(c, "c1", "m1", "ZWRpdA=="))
    }),
    #("delete_message", fn(c) {
      ignore(api.delete_message(c, "c1", "m1", "dG9tYg=="))
    }),
    #("deleted_messages", fn(c) {
      ignore(api.deleted_messages(c, "c1", after: None, limit: None))
    }),
    #("send_to_device", fn(c) { ignore(api.send_to_device(c, "d2", "bXNn")) }),
    #("inbox", fn(c) { ignore(api.inbox(c, after: None, limit: None)) }),
    #("put_share", fn(c) {
      ignore(api.put_share(c, "c1", "s1", week_share(16, 1)))
    }),
    #("shares", fn(c) { ignore(api.shares(c)) }),
    #("share_part", fn(c) {
      ignore(api.share_part(c, "s1", 0, on_progress: None, abort: no_abort()))
    }),
    #("segments", fn(c) {
      ignore(api.segments(c, conversation_id: None, after: None, identity: None))
    }),
    #("put_segment", fn(c) {
      ignore(api.put_segment(
        c,
        "c1",
        "2026-11-24",
        <<1, 2>>,
        replaces: None,
        on_progress: None,
        abort: no_abort(),
      ))
    }),
    #("segment", fn(c) {
      ignore(api.segment(c, "g1", on_progress: None, abort: no_abort()))
    }),
    #("decrypt_failures", fn(c) {
      ignore(api.decrypt_failures(c, from: None, to: None))
    }),
  ]
}

pub fn a_2xx_answer_that_doesnt_read_is_a_malformed_answer_test() {
  // Not JSON, and JSON of no answer's shape.
  list.each(["<html>", "\"taken\""], fn(body) {
    list.each(reading_routes(), fn(pair) {
      let #(name, call) = pair
      let #(c, _) = e2e_client(fn(_) { body })
      case call(c) {
        Error(error.MalformedAnswer(status_code: 200, body: answered, cause: _)) ->
          should.equal(answered, body)
        other ->
          panic as {
            name <> " answered " <> body <> " with " <> string.inspect(other)
          }
      }
    })
  })
}

/// An object of the answer's shape whose field is missing, or of the wrong
/// type, doesn't read either: the model's decoder's failure is the answer's.
pub fn an_answer_with_a_field_missing_or_mistyped_is_a_malformed_answer_test() {
  let malformed = fn(
    body,
    call: fn(client.RestClient) -> Result(a, error.DuvetError),
  ) {
    let #(c, _) = e2e_client(fn(_) { body })
    case call(c) {
      Error(error.MalformedAnswer(status_code: 200, body: answered, cause: _)) ->
        should.equal(answered, body)
      _ -> panic as { body <> " read" }
    }
  }
  malformed("{\"unrelated\": true}", api.config)
  malformed("{\"device_challenge\": 7}", api.device_challenge)
  malformed("[{\"id\": \"d1\"}]", api.devices)
  malformed("{\"handed_out\": \"a3Ax\"}", fn(c) { api.put_key_packages(c, []) })
  malformed("null", fn(c) { api.commit(c, "c1", a_commit()) })
}

// ---------------------------------------------------------------------------
// Signed downloads: a part's, a segment's or an encrypted attachment's file,
// at the URL the API signed for it, fetched with none of the app's headers,
// which a redirect would carry to the storage.
// ---------------------------------------------------------------------------

fn has_no_app_header(request: transport.Request) -> Bool {
  !list.any(request.headers, fn(pair) {
    list.contains(app_headers, string.lowercase(pair.0))
  })
}

pub fn a_part_and_a_segment_come_from_the_url_their_route_answers_test() {
  let #(c, mock) =
    answering(fn(request) {
      let path = mock_transport.path(request)
      case string.starts_with(path, "/attachments/") {
        True -> Ok(transport.Response(200, [], <<1, 2, 3>>))
        False -> {
          let file = case string.contains(path, "history-shares") {
            True -> "a1"
            False -> "a2"
          }
          Ok(mock_transport.response(
            200,
            "{\"url\": \"/attachments/" <> file <> "?sig=ab%2Bc/d&exp=9\"}",
          ))
        }
      }
    })
  should.equal(
    api.share_part(c, "s1", 1, on_progress: None, abort: no_abort()),
    Ok(<<1, 2, 3>>),
  )
  should.equal(
    api.segment(c, "g1", on_progress: None, abort: no_abort()),
    Ok(<<1, 2, 3>>),
  )
  let sent = mock_transport.sent(mock)
  should.equal(
    list.map(sent, fn(request) { request.method <> " " <> request.url }),
    [
      "GET https://api.duvet.chat/api/history-shares/s1/parts/1",
      // The query as the API signed it, untouched.
      "GET https://api.duvet.chat/attachments/a1?sig=ab%2Bc/d&exp=9",
      "GET https://api.duvet.chat/api/users/@me/backup/segments/g1",
      "GET https://api.duvet.chat/attachments/a2?sig=ab%2Bc/d&exp=9",
    ],
  )
  // The routes go with the session; the files with nothing of the app's.
  let assert [part_route, part_file, segment_route, segment_file] = sent
  list.each([part_route, segment_route], fn(request) {
    should.equal(
      mock_transport.header(request, "Authorization"),
      Ok("Bearer tok"),
    )
  })
  list.each([part_file, segment_file], fn(request) {
    should.be_true(has_no_app_header(request))
  })
}

/// A client whose transport is [exchange], as Dart's MockClient.streaming.
fn streaming(
  exchange: transport.Transport,
  timeout_ms: Int,
) -> client.RestClient {
  client.new_with_duvet_client(
    exchange,
    api_router.default_router(),
    "tok",
    "sess",
    timeout_ms,
    "android/1.1.0",
  )
}

pub fn an_attachments_signed_url_its_bytes_with_progress_as_they_come_test() {
  let requests = cell.new([])
  let c =
    streaming(
      fn(request, _, on_activity) {
        cell.update(requests, fn(seen) { [request, ..seen] })
        on_activity(3, 7)
        on_activity(7, 7)
        Ok(
          transport.Response(200, [#("content-length", "7")], <<
            1, 2, 3, 4, 5, 6, 7,
          >>),
        )
      },
      20_000,
    )
  let progress = cell.new([])
  should.equal(
    api.signed_file(
      c,
      "https://api.duvet.chat/attachments/a1?sig=x&exp=9",
      on_progress: Some(fn(received, total) {
        cell.update(progress, fn(seen) { [#(received, total), ..seen] })
      }),
      abort: no_abort(),
    ),
    Ok(<<1, 2, 3, 4, 5, 6, 7>>),
  )
  should.equal(list.reverse(cell.get(progress)), [#(3, 7), #(7, 7)])
  let assert [request] = cell.get(requests)
  should.equal(request.url, "https://api.duvet.chat/attachments/a1?sig=x&exp=9")
  should.be_true(has_no_app_header(request))
}

pub fn a_length_the_answer_doesnt_say_is_minus_1_test() {
  let c =
    streaming(
      fn(_, _, on_activity) {
        on_activity(2, -1)
        Ok(transport.Response(200, [], <<1, 2>>))
      },
      20_000,
    )
  let progress = cell.new([])
  let assert Ok(_) =
    api.signed_file(
      c,
      "/attachments/a1?sig=x&exp=9",
      on_progress: Some(fn(received, total) {
        cell.update(progress, fn(seen) { [#(received, total), ..seen] })
      }),
      abort: no_abort(),
    )
  should.equal(cell.get(progress), [#(2, -1)])
}

pub fn a_refused_download_is_the_storages_not_the_sessions_test() {
  let #(c, mock) =
    answering(fn(_) { Ok(transport.Response(403, [], <<"expired":utf8>>)) })
  let assert Error(error.ApiError(failure)) =
    api.signed_file(
      c,
      "/attachments/a1?sig=x&exp=1",
      on_progress: None,
      abort: no_abort(),
    )
  should.equal(failure.status_code, 403)
  // No renewal: the session has nothing to do with it.
  should.equal(list.length(mock_transport.sent(mock)), 1)
}

pub fn a_limited_download_says_the_wait_it_was_given_test() {
  let #(c, _) =
    answering(fn(_) {
      Ok(
        transport.Response(429, [#("retry-after", "12")], <<"slow down":utf8>>),
      )
    })
  let assert Error(failure) =
    api.signed_file(
      c,
      "/attachments/a1?sig=x&exp=9",
      on_progress: None,
      abort: no_abort(),
    )
  should.equal(error.retry_after(failure), Some(12))
}

pub fn a_download_that_stops_arriving_fails_with_a_timeout_test() {
  // Some of it came, then nothing more: the caller's timer ends it.
  let request =
    transport.Request(
      method: "GET",
      url: "https://api.duvet.chat/attachments/a1",
      headers: [],
      body: [],
      timeout_ms: 100,
    )
  should.equal(
    send.send_receiving(
      fn(_, _, on_activity) {
        on_activity(3, 7)
        process.sleep_forever()
        Ok(transport.Response(200, [], <<>>))
      },
      request,
      100,
      no_abort(),
      None,
      None,
    ),
    Error(send.TimedOut("GET", "/attachments/a1", 100)),
  )
  // It gets a minute, whatever the client's timeout: here it's the transport
  // that gives up, at once.
  let c = streaming(fn(_, _, _) { Error(transport.Timeout) }, 100)
  let assert Error(error.RequestTimeout(timeout_ms: 60_000, ..)) =
    api.signed_file(
      c,
      "/attachments/a1?sig=x&exp=9",
      on_progress: None,
      abort: no_abort(),
    )
}
