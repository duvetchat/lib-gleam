/// What a user is notified of in a place: every message, only the messages
/// that mention them, or nothing, which also leaves out the place's unread
/// mark and its mention count. A place without a level of the user's own
/// notifies by its default: a room by its space's level, a space by its
/// `default_notifications`, a conversation by every message.
pub type NotificationLevel {
  NotificationLevel(Int)
}

pub const all = NotificationLevel(0)

pub const mentions = NotificationLevel(1)

pub const nothing = NotificationLevel(2)

pub fn from_int(value: Int) -> NotificationLevel {
  NotificationLevel(value)
}

pub fn value(level: NotificationLevel) -> Int {
  let NotificationLevel(value) = level
  value
}
