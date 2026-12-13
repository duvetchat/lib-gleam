/// The kind of place a notification level is for.
pub type NotificationTarget {
  NotificationTarget(Int)
}

pub const space = NotificationTarget(0)

pub const room = NotificationTarget(1)

pub const conversation = NotificationTarget(2)

pub fn from_int(value: Int) -> NotificationTarget {
  NotificationTarget(value)
}

pub fn value(target: NotificationTarget) -> Int {
  let NotificationTarget(value) = target
  value
}
