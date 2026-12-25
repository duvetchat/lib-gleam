/// The values the `status` of a storage transfer's file takes: this one, not
/// reached yet.
pub const pending = 0

/// Being copied: after a restart of the API, it's copied again.
pub const copying = 1

/// In the target.
pub const moved = 2

/// Left where it was: deleted meanwhile, moved by something else, or too large
/// for the target.
pub const skipped = 3

/// Not copied: the file's `error` says why.
pub const failed = 4
