//// The default stickers: the packs the API ships, which anyone may send
//// anywhere, in a room or a conversation, whatever Space they're in.

import gleam/list
import gleam/option.{type Option, None, Some}
import libduvet/model/decoding

/// The files a default sticker has, for each theme: [Svg], its picture
/// animated with CSS, which a browser plays; [Webp], the same animation as an
/// animated WebP, for what can't play an SVG's CSS; [Still], its picture with
/// reduced motion.
pub type DefaultStickerFormat {
  Svg
  Webp
  Still
}

/// One format's file of a default sticker for each theme: its path on the
/// API, with its version (`?v=`), which `methods.default_sticker_url` makes a
/// URL. [light] is the picture for a light background, [dark] for a dark one.
pub type DefaultStickerThemeFiles {
  DefaultStickerThemeFiles(light: String, dark: String)
}

pub fn theme_files_from_json(
  object: decoding.Object,
) -> DefaultStickerThemeFiles {
  DefaultStickerThemeFiles(
    light: decoding.string(object, "light"),
    dark: decoding.string(object, "dark"),
  )
}

/// The file for a dark background when [dark], else for a light one.
pub fn theme_file(files: DefaultStickerThemeFiles, dark dark: Bool) -> String {
  case dark {
    True -> files.dark
    False -> files.light
  }
}

/// A default sticker's files: [svg], its picture animated with CSS, which a
/// browser plays; [webp], the same animation as an animated WebP, for what
/// can't play an SVG's CSS; [still], its picture with reduced motion.
pub type DefaultStickerFiles {
  DefaultStickerFiles(
    svg: DefaultStickerThemeFiles,
    webp: DefaultStickerThemeFiles,
    still: DefaultStickerThemeFiles,
  )
}

pub fn files_from_json(object: decoding.Object) -> DefaultStickerFiles {
  DefaultStickerFiles(
    svg: theme_files_from_json(decoding.object(object, "svg")),
    webp: theme_files_from_json(decoding.object(object, "webp")),
    still: theme_files_from_json(decoding.object(object, "still")),
  )
}

/// The files of one format.
pub fn files_of(
  files: DefaultStickerFiles,
  format: DefaultStickerFormat,
) -> DefaultStickerThemeFiles {
  case format {
    Svg -> files.svg
    Webp -> files.webp
    Still -> files.still
  }
}

/// A default sticker: one the API ships, which anyone may send anywhere, in a
/// room or a conversation, whatever Space they're in. A message names it by
/// [id] (`<pack>/<sticker>`) in `default_sticker_id`; the ID names the
/// sticker, not a theme, so each reader draws the picture for their own.
pub type DefaultSticker {
  DefaultSticker(
    id: String,
    name: String,
    tags: List(String),
    files: DefaultStickerFiles,
  )
}

pub fn from_json(object: decoding.Object) -> DefaultSticker {
  DefaultSticker(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    tags: decoding.string_list_or_empty(object, "tags"),
    files: files_from_json(decoding.object(object, "files")),
  )
}

/// A set of default stickers.
pub type DefaultStickerPack {
  DefaultStickerPack(id: String, name: String, stickers: List(DefaultSticker))
}

pub fn pack_from_json(object: decoding.Object) -> DefaultStickerPack {
  DefaultStickerPack(
    id: decoding.string(object, "id"),
    name: decoding.string(object, "name"),
    stickers: decoding.objects_or_empty(object, "stickers", from_json),
  )
}

/// Every default pack, as `GET /api/stickers/default` lists them
/// (`methods.list_default_stickers`).
pub type DefaultStickerManifest {
  DefaultStickerManifest(packs: List(DefaultStickerPack))
}

pub fn manifest_from_json(object: decoding.Object) -> DefaultStickerManifest {
  DefaultStickerManifest(packs: decoding.objects_or_empty(
    object,
    "packs",
    pack_from_json,
  ))
}

/// The sticker of [id], or none when no pack has it.
pub fn sticker(
  manifest: DefaultStickerManifest,
  id: String,
) -> Option(DefaultSticker) {
  let found =
    list.find_map(manifest.packs, fn(pack) {
      list.find(pack.stickers, fn(sticker) { sticker.id == id })
    })
  case found {
    Ok(sticker) -> Some(sticker)
    Error(Nil) -> None
  }
}
