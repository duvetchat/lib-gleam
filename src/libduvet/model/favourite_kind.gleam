/// What a `favourite.Favourite` is, and so what its `target` names.
pub type FavouriteKind {
  FavouriteKind(Int)
}

/// A Unicode emoji: the emoji itself, in its fully-qualified form.
pub const unicode_emoji = FavouriteKind(0)

/// A custom emoji: its ID (`SpaceEmoji`'s `id`).
pub const custom_emoji = FavouriteKind(1)

/// A space's sticker: its own ID (`SpaceSticker`'s `id`), not the
/// `attachment_id` messages name it by.
pub const sticker = FavouriteKind(2)

/// A default sticker: its `<pack>/<sticker>` (`DefaultSticker`'s `id`).
pub const default_sticker = FavouriteKind(3)

pub fn from_int(value: Int) -> FavouriteKind {
  FavouriteKind(value)
}

pub fn value(kind: FavouriteKind) -> Int {
  let FavouriteKind(value) = kind
  value
}
