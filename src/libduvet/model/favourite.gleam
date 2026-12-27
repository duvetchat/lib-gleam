import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import libduvet/model/decoding
import libduvet/model/favourite_kind.{type FavouriteKind}
import libduvet/model/space

/// An emoji or a sticker the user keeps at hand, on their account:
/// `methods.get_favourites` lists theirs, and FAVOURITE_ADD carries one. A user
/// has each [kind] and [target] once, until they remove it. The kinds are
/// `favourite_kind`'s: a Unicode emoji (0), a custom emoji (1), a space's
/// sticker (2) or a default sticker (3).
pub type Favourite {
  Favourite(
    kind: FavouriteKind,
    /// Which one, as its [kind] names it.
    target: String,
    /// When the user added it.
    created_at: Timestamp,
    /// The custom emoji of a `favourite_kind.custom_emoji` as it is now, and
    /// the sticker of a `favourite_kind.sticker`, whatever space it's of: the
    /// user may have left it, and then can't send the sticker. None once it's
    /// deleted, and for the other kinds.
    emoji: Option(space.SpaceEmoji),
    sticker: Option(space.SpaceSticker),
  )
}

pub fn from_json(object: decoding.Object) -> Favourite {
  Favourite(
    kind: favourite_kind.from_int(decoding.int(object, "kind")),
    target: decoding.string(object, "target"),
    created_at: decoding.time(object, "created_at"),
    emoji: decoding.optional_object(object, "emoji")
      |> option.map(space.space_emoji_from_json),
    sticker: decoding.optional_object(object, "sticker")
      |> option.map(space.space_sticker_from_json),
  )
}
