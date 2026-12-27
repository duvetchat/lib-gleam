//// How long each call waits for its answer. Most give up after the client's
//// timeout. Some the API answers only once something slow is done, within a
//// bound of its own, and a client that gives up before reports as failed what
//// the API then does.
////
//// The limits are the desktop app's (`requestLimits`, `uploadLimits` and each
//// call's `answerMs` in desktop-electrobun/src/mainview/src/lib/api/).

import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import gleeunit/should
import libduvet/api_router
import libduvet/error
import libduvet/http/bot
import libduvet/http/client
import libduvet/http/e2e
import libduvet/http/methods
import libduvet/http/multipart
import libduvet/http/transport
import libduvet/model/rest
import support/api_client
import support/fixtures
import support/mock_transport
import support/silent_server

const usual = 20_000

const minute = 60_000

/// As long as the files are many: a day.
const as_long_as_it_takes = 86_400_000

/// A call the API answers slowly: the most the API takes (0: as long as the
/// files are many), and how long the call waits.
type Slow {
  Slow(
    name: String,
    call: fn(client.RestClient) -> Nil,
    api_ms: Int,
    wait_ms: Int,
  )
}

fn slow() -> List(Slow) {
  let bucket =
    rest.BucketPayload(
      name: "b",
      endpoint: "https://s3.example",
      region: None,
      bucket_name: "b",
      access_key_id: "k",
      secret_access_key: "s",
      use_path_style: None,
      max_bytes: None,
      upload_limit_bytes: None,
    )
  let move =
    rest.CreateTransferPayload(
      source: "b1",
      target: "b2",
      attachment_ids: [],
      kinds: [],
      keep_source: False,
    )
  [
    // An email: 10 s to connect, 30 s to hand it over (internal/adapters/mailer).
    Slow(
      "sign_in",
      ended(methods.sign_in(_, "u", "p", "e@x.y", None)),
      40_000,
      minute,
    ),
    Slow(
      "send_verification_email",
      ended(methods.send_verification_email),
      40_000,
      minute,
    ),
    Slow(
      "forgot_password",
      ended(methods.forgot_password(_, "e@x.y")),
      40_000,
      minute,
    ),
    Slow(
      "send_reset_password_email",
      ended(methods.send_reset_password_email),
      40_000,
      minute,
    ),
    Slow(
      "send_change_email",
      ended(methods.send_change_email(_, "e@x.y")),
      40_000,
      minute,
    ),
    // A bucket checked, or a transfer's probed (transferCallTimeout).
    Slow(
      "create_my_bucket",
      ended(methods.create_my_bucket(_, bucket)),
      30_000,
      minute,
    ),
    Slow(
      "update_my_bucket",
      ended(methods.update_my_bucket(_, "b1", bucket)),
      30_000,
      minute,
    ),
    Slow(
      "create_space_bucket",
      ended(methods.create_space_bucket(_, "s1", bucket)),
      30_000,
      minute,
    ),
    Slow(
      "update_space_bucket",
      ended(methods.update_space_bucket(_, "s1", "b1", bucket)),
      30_000,
      minute,
    ),
    Slow(
      "create_my_transfer",
      ended(methods.create_my_transfer(_, move)),
      30_000,
      minute,
    ),
    Slow(
      "create_space_transfer",
      ended(methods.create_space_transfer(_, "s1", move)),
      30_000,
      minute,
    ),
    // A file deleted from its storage (transferCallTimeout), or all of them.
    Slow(
      "delete_my_attachment",
      ended(methods.delete_my_attachment(_, "a1")),
      30_000,
      minute,
    ),
    Slow(
      "delete_space_attachment",
      ended(methods.delete_space_attachment(_, "s1", "a1")),
      30_000,
      minute,
    ),
    Slow(
      "delete_all_my_attachments",
      ended(methods.delete_all_my_attachments),
      0,
      as_long_as_it_takes,
    ),
    Slow(
      "delete_all_space_attachments",
      ended(methods.delete_all_space_attachments(_, "s1")),
      0,
      as_long_as_it_takes,
    ),
    Slow(
      "delete_my_bucket",
      ended(methods.delete_my_bucket(_, "b1", True)),
      0,
      as_long_as_it_takes,
    ),
    Slow(
      "delete_space_bucket",
      ended(methods.delete_space_bucket(_, "s1", "b1", True)),
      0,
      as_long_as_it_takes,
    ),
    // The deletion's transaction (accountDeletionTime).
    Slow(
      "delete_account",
      ended(methods.delete_account(_, "p", [])),
      120_000,
      150_000,
    ),
    // A file read from its storage: 30 s without a byte (smallFileTimeout,
    // streamIdleTimeout), and the turns it waits for, 2 s each.
    Slow(
      "signed_file",
      ended(e2e.signed_file(_, "/attachments/a1?sig=s", None, None)),
      36_000,
      minute,
    ),
    // The wait for an interaction, as `wait_short` isn't given.
    Slow(
      "next_interaction",
      ended(bot.next_interaction(_, "app1", False)),
      20_000,
      minute,
    ),
  ]
}

/// Every other call, by its file: the API answers it at once, or within the
/// usual timeout (a message search's two queries, 5 s each). A message sent
/// again while its first try is still being posted may wait 30 s for it: the
/// desktop gives up on it after 20 s too, and its nonce makes one more try
/// safe. What a call sends as a form or as bytes waits as an upload does,
/// whatever the call. (Three here ask the API nothing.)
const quick = [
  #(
    "methods",
    "accept_friend_request accept_team_invite activate_my_bucket
    activate_space_bucket add_bot_to_space add_conversation_reaction
    add_favourite add_room_reaction assign_role_to_member ban_user
    cancel_my_transfer cancel_space_transfer change_email
    clear_notification_level create_application create_bot create_command
    create_dm create_emoji create_group create_role create_room
    create_room_invite create_space create_sticker create_team create_webhook
    deactivate_my_bucket deactivate_space_bucket decline_team_invite
    default_sticker_url delete_application delete_bot delete_command
    delete_direct_message delete_emoji delete_message delete_push_registration
    delete_role delete_room delete_room_overwrite delete_space delete_sticker
    delete_team delete_webhook emoji_image_url fetch_default_sticker
    forget_space_commands forward_message get_bot_user get_call_history
    get_command get_conversation_message_thread get_conversation_pins
    get_conversations get_direct_message_by_id get_direct_messages
    get_direct_messages_after get_favourites get_friends get_invite
    get_mention_counts get_message_by_id get_message_thread get_messages
    get_messages_after get_my_attachments get_my_buckets get_my_storage_status
    get_my_transfer get_my_transfer_files get_my_transfers
    get_notification_settings get_pending_requests get_room_pins
    get_sent_requests get_space_attachments get_space_bans get_space_buckets
    get_space_commands get_space_members get_space_storage_used
    get_space_transfer get_space_transfer_files get_space_transfers
    invite_to_team join_invite kick_member leave_conversation leave_space
    list_applications list_commands list_default_stickers list_emojis
    list_my_emojis list_my_stickers list_my_team_invites list_space_invites
    list_stickers list_team_members list_teams list_webhooks me
    overwrite_commands pin_conversation_message pin_room_message
    reject_friend_request remove_bot_from_space remove_conversation_reaction
    remove_favourite remove_role_from_member remove_room_reaction
    remove_team_member reset_bot_token reset_password reset_webhook_token
    resign_attachment revoke_invite search_conversation_messages
    search_space_messages send_conversation_recording send_conversation_typing
    send_friend_request send_message send_recording_indicator
    send_typing_indicator send_voice_note set_member_voice
    set_notification_level set_push_registration set_status submit_modal
    transfer_space_ownership transfer_team_ownership unban_user unfriend
    unpin_conversation_message unpin_room_message update_application update_bot
    update_command update_conversation update_emoji update_message update_role
    update_room update_space update_sticker update_team update_user
    update_user_flags_badges update_webhook upload_profile_image
    upsert_room_overwrite use_command use_component verify_email",
  ),
  #(
    "e2e",
    "ack_share add_member bind_device claim_key_packages clear_inbox commit
    complete_share config decrypt_failures delete_device delete_message
    deleted_messages device_challenge devices edit_message group_info
    identities identity identity_backup inbox leave put_device_list
    put_identity put_key_packages put_segment put_share put_share_part queue
    register_device remove_member report_decrypt_failure segment segments
    send_message send_to_device share_part shares",
  ),
  #(
    "bot",
    "create_command delete_command delete_message delete_message_in_room
    edit_message edit_message_in_room follow_up get_application get_command
    get_message list_commands overwrite_commands respond send_message
    update_command",
  ),
]

fn ended(
  call: fn(client.RestClient) -> Result(a, b),
) -> fn(client.RestClient) -> Nil {
  fn(api) {
    let assert Error(_) = call(api)
    Nil
  }
}

/// How long [call] waits for its answer, by a client whose timeout is
/// [timeout_ms].
fn wait_of(call: fn(client.RestClient) -> Nil, timeout_ms: Int) -> Int {
  let mock = mock_transport.always(500, "no")
  call(client.new(
    mock_transport.transport(mock),
    api_router.default_router(),
    "tok",
    "",
    timeout_ms,
  ))
  let assert [request] = mock_transport.sent(mock)
  request.timeout_ms
}

pub fn a_call_the_api_answers_slowly_outwaits_it_test() {
  list.each(slow(), fn(slow) {
    should.equal(#(slow.name, wait_of(slow.call, usual)), #(
      slow.name,
      slow.wait_ms,
    ))
    should.be_true(slow.wait_ms > slow.api_ms)
  })
}

pub fn a_client_that_waits_longer_for_everything_still_does_test() {
  let long = 300_000
  list.each(slow(), fn(slow) {
    should.equal(#(slow.name, wait_of(slow.call, long)), #(
      slow.name,
      int.max(slow.wait_ms, long),
    ))
  })
}

/// The calls of src/libduvet/http/[file].gleam, each with its source.
fn calls_in(file: String) -> List(#(String, String)) {
  fixtures.read_text("src/libduvet/http/" <> file <> ".gleam")
  |> string.replace("\r\n", "\n")
  |> string.split("\npub fn ")
  |> list.drop(1)
  |> list.filter_map(fn(rest) {
    use #(name, _) <- result.try(string.split_once(rest, "("))
    use #(source, _) <- result.try(string.split_once(rest, "\n}\n"))
    case string.contains(source, "client: client.RestClient") {
      True -> Ok(#(name, source))
      False -> Error(Nil)
    }
  })
}

/// A call that isn't here: if the API does something slow before it answers (a
/// storage called, an email sent, a wait), give it a `patient` meta and a line
/// in `slow`; else list it in `quick`.
pub fn every_call_says_how_long_it_waits_test() {
  let slow_names = list.map(slow(), fn(slow) { slow.name })
  list.each(quick, fn(entry) {
    let #(file, names) = entry
    let listed =
      string.replace(names, "\n", " ")
      |> string.split(" ")
      |> list.filter(fn(name) { name != "" })
    let calls = calls_in(file)
    let names = list.map(calls, fn(call) { call.0 })
    let known = fn(name) {
      list.contains(listed, name) || list.contains(slow_names, name)
    }
    should.equal(
      #("new in", file, list.filter(names, fn(name) { !known(name) })),
      #("new in", file, []),
    )
    should.equal(
      #(
        "gone from",
        file,
        list.filter(listed, fn(name) { !list.contains(names, name) }),
      ),
      #("gone from", file, []),
    )
    let patient =
      list.filter(calls, fn(call) {
        list.contains(listed, call.0) && string.contains(call.1, "patient(")
      })
    should.equal(
      #("slow in", file, list.map(patient, fn(call) { call.0 })),
      #("slow in", file, []),
    )
  })
}

pub fn any_other_call_keeps_the_clients_timeout_test() {
  let options = methods.send_message_options()
  [
    ended(methods.get_friends),
    ended(methods.send_message(_, "r1", "hi", options)),
    // Without its files, a bucket's deletion calls no storage.
    ended(methods.delete_my_bucket(_, "b1", False)),
    ended(methods.delete_space_bucket(_, "s1", "b1", False)),
    ended(e2e.config),
    // Its 3 seconds are well inside.
    ended(bot.next_interaction(_, "app1", True)),
  ]
  |> list.each(fn(call) {
    should.equal(wait_of(call, usual), usual)
    should.equal(wait_of(call, 3000), 3000)
  })
}

// ---------------------------------------------------------------------------
// Uploads. The API stores a request's files once it has the whole body, one
// after another: 30 s and 1 s more per 256 KiB each (copyTimeout), and 30 s to
// record it (uploadCommitTimeout).
// ---------------------------------------------------------------------------

@external(erlang, "duvet_fixtures", "zeroes")
fn zeroes(size: Int) -> BitArray

const mib = 1_048_576

fn with_files(sizes: List(Int)) -> methods.SendMessageOptions(a) {
  let files =
    list.index_map(sizes, fn(size, index) {
      multipart.FilePart(
        field: "files",
        bytes: zeroes(size),
        filename: int.to_string(index) <> ".bin",
      )
    })
  methods.SendMessageOptions(..methods.send_message_options(), files: files)
}

pub fn an_upload_waits_for_its_files_to_be_stored_test() {
  [
    #(ended(methods.send_message(_, "r1", "hi", with_files([10]))), [10], 62),
    #(
      ended(methods.send_message(_, "r1", "hi", with_files([mib, 2 * mib]))),
      [mib, 2 * mib],
      // The form's own lines pass 3 MiB.
      120 + 2 * 13,
    ),
    #(
      ended(methods.send_voice_note(_, "r1", zeroes(10), None, "webm")),
      [10],
      62,
    ),
    #(
      ended(methods.upload_profile_image(
        _,
        methods.Avatar,
        zeroes(10),
        "a.png",
        None,
      )),
      [10],
      62,
    ),
    // The API deletes the picture it had before it answers.
    #(
      ended(methods.update_space(
        _,
        "s1",
        None,
        None,
        None,
        None,
        None,
        False,
        True,
        None,
        None,
      )),
      [],
      62,
    ),
    #(
      ended(e2e.put_share_part(_, "c1", "h1", 0, zeroes(mib), None, None)),
      [mib],
      68,
    ),
  ]
  |> list.each(fn(upload) {
    let #(call, sizes, seconds) = upload
    should.equal(wait_of(call, usual), seconds * 1000)
    let api =
      list.fold(sizes, 0, fn(sum, size) {
        sum + 60 + { size + 262_143 } / 262_144
      })
    should.be_true(seconds > int.max(api, 30))
  })
}

/// An upload whose answer comes late goes through; the usual timeout still
/// ends one that stalls on its way (test/timeouts_test.gleam).
pub fn an_upload_answered_late_goes_through_test() {
  let mock =
    mock_transport.start(fn(_) {
      process.sleep(500)
      Ok(mock_transport.json_response(api_client.message_json()))
    })
  let api =
    client.new(
      mock_transport.transport(mock),
      api_router.default_router(),
      "tok",
      "",
      100,
    )
  let assert Ok(message) =
    methods.send_message(api, "r1", "hi", with_files([10]))
  should.equal(message.id, "m1")
  let assert Error(error.RequestTimeout(timeout_ms: 100, ..)) =
    methods.send_message(api, "r1", "hi", methods.send_message_options())
}

/// Aborted while it waits for its answer, a call ends at once, whatever its
/// limit, and drops its connection.
pub fn an_abort_ends_the_wait_for_an_answer_at_once_test() {
  [
    fn(api, abort) {
      // Once the last of the body is on its way.
      let on_progress = fn(sent, total) {
        case sent == total {
          True -> {
            process.send_after(abort, 200, Nil)
            Nil
          }
          False -> Nil
        }
      }
      methods.send_message(
        api,
        "r1",
        "hi",
        methods.SendMessageOptions(
          ..with_files([10]),
          on_progress: Some(on_progress),
          abort: Some(abort),
        ),
      )
      |> result.replace(Nil)
    },
    fn(api, abort) {
      process.send_after(abort, 200, Nil)
      e2e.signed_file(api, "/attachments/a1?sig=s", None, Some(abort))
      |> result.replace(Nil)
    },
  ]
  |> list.each(fn(call) {
    // It takes every request whole, and answers none.
    let server = silent_server.start(True)
    let api =
      client.new(
        transport.hackney(usual),
        api_router.ApiRouter(
          api: "127.0.0.1:" <> int.to_string(silent_server.port(server)),
          ws: "ws.duvet.chat",
          base: "duvet.chat",
          cdn: "none",
          secure: False,
        ),
        "tok",
        "",
        usual,
      )
    let started = timestamp.system_time()
    should.equal(call(api, process.new_subject()), Error(error.RequestAborted))
    let took = timestamp.difference(started, timestamp.system_time())
    should.be_true(duration.to_milliseconds(took) < 5000)
    silent_server.dropped(server)
    silent_server.stop(server)
  })
}
