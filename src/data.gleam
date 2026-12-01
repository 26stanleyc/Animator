//// The library of saved drawings. A drawing is a name and the source of its draw
//// function.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result

/// Every drawing's name and source, and the name of the one that's open.
pub type Library {
  Library(drawings: List(#(String, String)), current: String)
}

// ── Saving and loading ────────────────────────────────────────────────────────

// The one localStorage key that holds the whole library, as JSON.
const library_key = "animator-library"

/// Save the library in the browser, replacing the one saved before.
pub fn save_library(library: Library) -> Nil {
  json.object([
    #("current", json.string(library.current)),
    #(
      "drawings",
      json.array(library.drawings, fn(drawing) {
        json.object([
          #("name", json.string(drawing.0)),
          #("source", json.string(drawing.1)),
        ])
      }),
    ),
  ])
  |> json.to_string
  |> storage_set(library_key, _)
}

/// The library saved in the browser, or an Error if there isn't one that can be
/// used: its current drawing must be one of its drawings.
pub fn load_library() -> Result(Library, Nil) {
  use text <- result.try(storage_get(library_key))
  use library <- result.try(
    json.parse(text, library_decoder()) |> result.replace_error(Nil),
  )
  list.key_find(library.drawings, library.current)
  |> result.replace(library)
}

fn library_decoder() -> decode.Decoder(Library) {
  let drawing_decoder = {
    use name <- decode.field("name", decode.string)
    use source <- decode.field("source", decode.string)
    decode.success(#(name, source))
  }
  use current <- decode.field("current", decode.string)
  use drawings <- decode.field("drawings", decode.list(drawing_decoder))
  decode.success(Library(drawings, current))
}

// ── localStorage (data_ffi.mjs) ───────────────────────────────────────────────

/// The string stored in localStorage under key, or an Error if there isn't one.
@external(javascript, "./data_ffi.mjs", "storageGet")
pub fn storage_get(key: String) -> Result(String, Nil)

/// Store value in localStorage under key, replacing anything already there. If that
/// isn't possible, this logs the reason to the browser console.
@external(javascript, "./data_ffi.mjs", "storageSet")
pub fn storage_set(key: String, value: String) -> Nil

// ── The new-drawing prompt (data_ffi.mjs) ─────────────────────────────────────

/// Prompt the user to name a new drawing; "" (empty string) means they
/// cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptDrawingName")
pub fn prompt_drawing_name() -> String

// ── Rocket Run levels ─────────────────────────────────────────────────────────

/// The saved Rocket Run levels, each a name and the names of the drawings it
/// mixes, and the name of the chosen level, or "" to play the open drawing alone.
pub type Levels {
  Levels(levels: List(#(String, List(String))), current: String)
}

// The localStorage key that holds the levels, as JSON.
const levels_key = "animator-rocket-levels"

/// Save the levels in the browser, replacing the ones saved before.
pub fn save_levels(levels: Levels) -> Nil {
  json.object([
    #("current", json.string(levels.current)),
    #(
      "levels",
      json.array(levels.levels, fn(level) {
        json.object([
          #("name", json.string(level.0)),
          #("drawings", json.array(level.1, json.string)),
        ])
      }),
    ),
  ])
  |> json.to_string
  |> storage_set(levels_key, _)
}

/// The levels saved in the browser, or none if there aren't any that can be
/// used. A chosen level that no longer exists falls back to "".
pub fn load_levels() -> Levels {
  let level_decoder = {
    use name <- decode.field("name", decode.string)
    use drawings <- decode.field("drawings", decode.list(decode.string))
    decode.success(#(name, drawings))
  }
  let decoder = {
    use current <- decode.field("current", decode.string)
    use levels <- decode.field("levels", decode.list(level_decoder))
    decode.success(Levels(levels, current))
  }
  case
    storage_get(levels_key)
    |> result.try(fn(text) {
      json.parse(text, decoder) |> result.replace_error(Nil)
    })
  {
    Ok(Levels(levels, current)) ->
      case list.key_find(levels, current) {
        Ok(_) -> Levels(levels, current)
        Error(Nil) -> Levels(levels, "")
      }
    Error(Nil) -> Levels([], "")
  }
}

/// Prompt the user to name a new level; "" means they cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptLevelName")
pub fn prompt_level_name() -> String
