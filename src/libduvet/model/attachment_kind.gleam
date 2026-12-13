/// What an attachment holds (`Attachment.kind`).
pub type AttachmentKind {
  AttachmentKind(Int)
}

/// A file as it was uploaded: a room message's, an avatar, an emoji's image.
pub const file = AttachmentKind(0)

/// An end-to-end encrypted message's file, sealed by its sender's device
/// (named `file`, `application/octet-stream`, without dimensions): its
/// message's envelope describes it, and `e2e.signed_file` downloads it.
pub const encrypted_file = AttachmentKind(1)

/// A segment of a user's encrypted backup.
pub const backup_segment = AttachmentKind(2)

/// A part of a shared history package.
pub const history_part = AttachmentKind(3)

pub fn from_int(value: Int) -> AttachmentKind {
  AttachmentKind(value)
}

pub fn value(kind: AttachmentKind) -> Int {
  let AttachmentKind(value) = kind
  value
}
