/// A user's presence: `status_id` in the API, and the status they chose in
/// `status`.
pub type UserStatus {
  UserStatus(Int)
}

pub const offline = UserStatus(0)

pub const online = UserStatus(1)

pub const dnd = UserStatus(2)

/// Away: shown as do not disturb is, and keeps nothing quiet.
pub const idle = UserStatus(3)

/// Chosen only (`methods.set_status`, `GatewayUser`'s `status`): everyone, the
/// user's own sessions too, sees an invisible user [offline].
pub const invisible = UserStatus(4)

pub fn from_int(value: Int) -> UserStatus {
  UserStatus(value)
}

pub fn value(status: UserStatus) -> Int {
  let UserStatus(value) = status
  value
}

/// The status's name, as apps write it: an invisible one's is `offline`, as
/// everyone sees it.
pub fn to_label(status: UserStatus) -> String {
  case value(status) {
    1 -> "online"
    2 -> "dnd"
    3 -> "idle"
    _ -> "offline"
  }
}
