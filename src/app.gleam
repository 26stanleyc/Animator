//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import examples
import game
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://26stanleyc.github.io/Animator/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

// The code of a new drawing.
const default_code =
  "fn draw(shape_slider: Int) -> List(Path) {\n  [Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2)]\n}\n"

/// The stroke color of every path.
const path_color = "#cfe3ff"

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // Each drawing's name and code, including any edits.
    drawings: List(#(String, String)),
    // The name of the drawing in the editor.
    current: String,
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    // What's wrong with the code, or None if it runs.
    error: Option(String),
    // The argument that draw is called on, in [0, 100].
    shape_slider: Int,
    // The animation's speed, as a multiple of normal; negative is backward.
    speed: Float,
    // The Rocket Run game being played on the canvas, or None while the
    // drawing's animation is showing.
    game: Option(game.Game),
    // The highest Rocket Run score, saved in the browser.
    best_score: Int,
    // The saved Rocket Run levels and which one Play uses.
    levels: data.Levels,
  )
}

pub type Msg {
  SetCode(String)

  // A drop-down menu choice: a drawing's name, or "" to create a new one
  SelectDrawing(String)
  // The name entered for a new drawing, or "" if the user cancelled
  CreateDrawing(String)

  // Slider moves, each with the slider's new value as text
  SetShapeSlider(String)
  SetSpeed(String)

  // Layout controls
  ToggleCode

  // Rocket Run: start or stop the game, start a new run, and advance one frame
  // (dt tenths of a second with these keys held, and whether restart or quit was
  // pressed).
  TogglePlay
  RestartGame
  // The Level menu: a level's name, "" to play the open drawing alone, or
  // new_level_option to create one
  SelectLevel(String)
  // The name entered for a new level, or "" if the user cancelled
  CreateLevel(String)
  // A level checkbox: whether the named drawing is in the chosen level
  SetLevelDrawing(name: String, included: Bool)
  DeleteLevel
  GameTick(dt: Float, input: game.Input, restart: Bool, quit: Bool)
}

// The Level menu's value for "+ New level…". Level names are trimmed, so none
// can start with a space and be mistaken for it.
const new_level_option = " new"

// The localStorage key that holds the best Rocket Run score.
const best_score_key = "animator-rocket-best"

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let library = result.lazy_unwrap(data.load_library(), example_library)
  let model =
    Model(
      drawings: library.drawings,
      current: library.current,
      source: "",
      code_open: True,
      error: None,
      shape_slider: 10,
      speed: 1.0,
      game: None,
      best_score: data.storage_get(best_score_key)
        |> result.try(int.parse)
        |> result.unwrap(0),
      levels: data.load_levels(),
    )
  open_drawing(model, library.current)
}

// The library to start with when the browser has none saved.
fn example_library() -> data.Library {
  let assert [#(name, _), ..] = examples.all
  data.Library(drawings: examples.all, current: name)
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// its paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, evaluate user code and either animate
    // the result or report the error.
    SetCode(text) ->
      redraw(
        set_source(model, text),
        effect.from(fn(_) { render.reset_clock() }),
      )
      |> and_save

    SelectDrawing("") -> #(
      model,
      effect.from(fn(dispatch) {
        dispatch(CreateDrawing(data.prompt_drawing_name()))
      }),
    )

    SelectDrawing(name) -> open_drawing(model, name) |> and_save

    CreateDrawing(text) ->
      case string.trim(text) {
        "" -> #(model, effect.none())
        name -> open_drawing(model, name) |> and_save
      }

    // The clock isn't reset, so the drawing changes shape in place.
    SetShapeSlider(text) ->
      case int.parse(text) {
        Ok(value) -> redraw(Model(..model, shape_slider: value), effect.none())
        Error(Nil) -> #(model, effect.none())
      }

    SetSpeed(text) ->
      // A slider's value has no decimal point when it's a whole number.
      case float.parse(text) |> result.lazy_or(fn() { parse_whole(text) }) {
        Ok(speed) -> #(
          Model(..model, speed: speed),
          effect.from(fn(_) { render.set_speed(speed) }),
        )
        Error(Nil) -> #(model, effect.none())
      }

    TogglePlay ->
      case model.game {
        None -> start_game(model)
        Some(_) -> stop_game(model)
      }

    RestartGame -> start_game(model)

    // Level changes take effect when the next run starts.
    SelectLevel(choice) if choice == new_level_option -> #(
      model,
      effect.from(fn(dispatch) {
        dispatch(CreateLevel(data.prompt_level_name()))
      }),
    )

    SelectLevel(name) ->
      set_levels(model, data.Levels(..model.levels, current: name))

    CreateLevel(text) -> {
      let levels = model.levels.levels
      case string.trim(text) {
        "" -> #(model, effect.none())
        name ->
          case list.key_find(levels, name) {
            // An existing name just chooses that level.
            Ok(_) -> set_levels(model, data.Levels(levels, name))
            // A new level starts with the open drawing in it.
            Error(Nil) ->
              set_levels(
                model,
                data.Levels(
                  list.append(levels, [#(name, [model.current])]),
                  name,
                ),
              )
          }
      }
    }

    SetLevelDrawing(drawing, included) -> {
      let data.Levels(levels, current) = model.levels
      let drawings =
        list.key_find(levels, current)
        |> result.unwrap([])
        |> list.filter(fn(d) { d != drawing })
      let drawings = case included {
        True -> list.append(drawings, [drawing])
        False -> drawings
      }
      set_levels(
        model,
        data.Levels(list.key_set(levels, current, drawings), current),
      )
    }

    DeleteLevel -> {
      let data.Levels(levels, current) = model.levels
      set_levels(
        model,
        data.Levels(list.filter(levels, fn(l) { l.0 != current }), ""),
      )
    }

    GameTick(dt, input, restart, quit) ->
      case model.game {
        None -> #(model, effect.none())
        Some(_) if quit -> stop_game(model)
        Some(current) ->
          case restart && current.phase != game.Playing {
            True -> start_game(model)
            False -> tick_game(model, current, dt, input)
          }
      }
  }
}

// ── Rocket Run ─────────────────────────────────────────────────────────────────

// Replace the saved levels, and save them in the browser.
fn set_levels(model: Model, levels: data.Levels) -> #(Model, Effect(Msg)) {
  #(
    Model(..model, levels: levels),
    effect.from(fn(_) { data.save_levels(levels) }),
  )
}

// The drawings (name and source) that Play uses: the chosen level's, or the open
// drawing alone if no level is chosen.
fn level_drawings(model: Model) -> List(#(String, String)) {
  case list.key_find(model.levels.levels, model.levels.current) {
    Error(Nil) -> [#(model.current, model.source)]
    Ok(names) ->
      list.filter(model.drawings, fn(drawing) {
        list.contains(names, drawing.0)
      })
  }
}

// Start a new run on the chosen level, beginning at the shape slider's value.
// Starting again replaces any run already going.
fn start_game(model: Model) -> #(Model, Effect(Msg)) {
  let drawings = level_drawings(model)
  // With several drawings, an error names the drawing it came from.
  let levels =
    list.map(drawings, fn(drawing) {
      let #(name, source) = drawing
      fn(shape_slider) {
        run_source(shape_slider, source)
        |> result.map_error(fn(message) {
          case drawings {
            [_, _, ..] -> name <> ": " <> message
            _ -> message
          }
        })
      }
    })
  let current = game.start(model.shape_slider, levels)
  #(
    Model(..model, game: Some(current)),
    effect.from(fn(dispatch) {
      game.start_loop(fn(dt, up, down, left, right, restart, quit) {
        dispatch(GameTick(dt, game.Input(up, down, left, right), restart, quit))
      })
      game.draw(game.frame(current))
    }),
  )
}

// End the run, if there is one, and show the drawing's animation again.
fn stop_game(model: Model) -> #(Model, Effect(Msg)) {
  case model.game {
    None -> #(model, effect.none())
    Some(_) -> #(
      Model(..model, game: None),
      effect.from(fn(_) { game.stop_loop() }),
    )
  }
}

// Advance the run by one frame and paint it. A crash that beats the best score
// saves the new best.
fn tick_game(
  model: Model,
  current: game.Game,
  dt: Float,
  input: game.Input,
) -> #(Model, Effect(Msg)) {
  let next = game.step(current, dt, input)
  let score = game.score(next)
  let just_crashed = current.phase == game.Playing && next.phase == game.Crashed
  let save = case just_crashed && score > model.best_score {
    True ->
      effect.from(fn(_) {
        data.storage_set(best_score_key, int.to_string(score))
      })
    False -> effect.none()
  }
  #(
    Model(..model, game: Some(next), best_score: case just_crashed {
      True -> int.max(score, model.best_score)
      False -> model.best_score
    }),
    effect.batch([effect.from(fn(_) { game.draw(game.frame(next)) }), save]),
  )
}

// Add to an update's effects: save the updated model's library in the browser.
fn and_save(updated: #(Model, Effect(Msg))) -> #(Model, Effect(Msg)) {
  let #(model, effects) = updated
  let save =
    effect.from(fn(_) {
      data.save_library(data.Library(model.drawings, model.current))
    })
  #(model, effect.batch([effects, save]))
}

// Change the current drawing's code.
fn set_source(model: Model, source: String) -> Model {
  let drawings = list.key_set(model.drawings, model.current, source)
  Model(..model, drawings: drawings, source: source)
}

// Show the drawing called name in the editor and animate it. A name that isn't in
// use yet becomes a new drawing, so creating one never replaces another's code.
fn open_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  // A run's level is the drawing it started with, so switching drawings ends it.
  let #(model, end_game) = stop_game(model)
  let source =
    list.key_find(model.drawings, name) |> result.unwrap(default_code)
  let #(model, animation) =
    redraw(
      set_source(Model(..model, current: name), source),
      effect.from(fn(_) { render.reset_clock() }),
    )
  // If this drawing's code is broken, don't leave the previous drawing up.
  let animation = case model.error {
    None -> animation
    Some(_) -> effect.from(fn(_) { render.set_drawing([]) })
  }
  #(model, effect.batch([end_game, animation, editor.mount(source, SetCode)]))
}

fn parse_whole(text: String) -> Result(Float, Nil) {
  result.map(int.parse(text), int.to_float)
}

// Run the model's code. If it works, replace the drawing on the canvas and also
// perform the effect on_success (Lustre doesn't say which happens first).
fn redraw(model: Model, on_success: Effect(Msg)) -> #(Model, Effect(Msg)) {
  case run_source(model.shape_slider, model.source) {
    // Parsed and evaluated: draw the result.
    Ok(paths) -> #(
      Model(..model, error: None),
      effect.batch([
        effect.from(fn(_) {
          render.set_drawing(list.map(paths, render.render_path(_, path_color)))
        }),
        on_success,
      ]),
    )
    // Broken (parse or evaluation): show the error. The last drawing that
    // worked stays on the canvas.
    Error(msg) -> #(Model(..model, error: Some(msg)), effect.none())
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its animated drawing
// on the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("anim-col")], [
    html.div([attr.class("canvas-area")], [
      view_reveal_code(model),
      html.canvas([attr.id("animation-canvas"), attr.class("canvas")]),
      view_game(model),
      view_error(model),
    ]),
    html.div([attr.class("controls")], [
      view_drawing_select(model),
      view_play_button(model),
      view_level(model),
      view_slider(
        "Shape",
        int.to_string(model.shape_slider),
        [
          attr.attribute("data-test-id", "shape-slider"),
          attr.min("0"),
          attr.max("100"),
          attr.step("1"),
        ],
        SetShapeSlider,
      ),
      view_slider(
        "Speed",
        float.to_string(model.speed),
        [
          attr.attribute("data-test-id", "speed-slider"),
          attr.min("-3"),
          attr.max("3"),
          attr.step("0.1"),
        ],
        SetSpeed,
      ),
    ]),
  ])
}

// The drop-down menu of drawings, ending with an option to create a new one.
fn view_drawing_select(model: Model) -> Element(Msg) {
  let options =
    list.map(model.drawings, fn(drawing) {
      let #(name, _) = drawing
      html.option(
        [attr.value(name), attr.selected(name == model.current)],
        name,
      )
    })
  html.select(
    [
      attr.class("drawing-select"),
      attr.attribute("data-test-id", "drawing-select"),
      attr.attribute("aria-label", "Drawing"),
      // Puts the menu back on the current drawing after a cancelled prompt.
      attr.value(model.current),
      event.on_change(SelectDrawing),
    ],
    list.append(options, [html.option([attr.value("")], "+ New drawing…")]),
  )
}

// The button that starts Rocket Run on the current drawing, or stops it.
fn view_play_button(model: Model) -> Element(Msg) {
  let label = case model.game {
    None -> "🚀 Play"
    Some(_) -> "■ Stop"
  }
  html.button(
    [
      attr.class("play-btn"),
      attr.attribute("title", "Rocket Run: fly through your drawing"),
      event.on_click(TogglePlay),
    ],
    [html.text(label)],
  )
}

// The Level menu, opening upward: choose the level Play uses (or the open
// drawing alone), create one, and tick the drawings the chosen level mixes.
fn view_level(model: Model) -> Element(Msg) {
  let data.Levels(levels, current) = model.levels
  let summary = case current {
    "" -> "Level: this drawing"
    name -> "Level: " <> name
  }
  let option = fn(value, label) {
    html.option([attr.value(value), attr.selected(value == current)], label)
  }
  let choices =
    list.flatten([
      [option("", "Just this drawing")],
      list.map(levels, fn(level) { option(level.0, level.0) }),
      [option(new_level_option, "+ New level…")],
    ])
  let body = case list.key_find(levels, current) {
    Error(Nil) -> [
      html.p([attr.class("level-note")], [
        html.text(
          "Plays the open drawing on its own. Make a level to mix several drawings.",
        ),
      ]),
    ]
    Ok(names) -> [
      html.p([attr.class("level-note")], [html.text("Drawings in this level:")]),
      ..list.append(
        list.map(model.drawings, fn(drawing) {
          html.label([attr.class("mix-item")], [
            html.input([
              attr.type_("checkbox"),
              attr.checked(list.contains(names, drawing.0)),
              event.on_check(SetLevelDrawing(drawing.0, _)),
            ]),
            html.text(drawing.0),
          ])
        }),
        [
          html.button(
            [attr.class("level-delete"), event.on_click(DeleteLevel)],
            [
              html.text("Delete level"),
            ],
          ),
        ],
      )
    ]
  }
  html.details([attr.class("mix")], [
    html.summary(
      [
        attr.class("mix-summary"),
        attr.attribute("title", "Choose or make a Rocket Run level"),
      ],
      [html.text(summary)],
    ),
    html.div([attr.class("mix-list")], [
      html.select(
        [
          attr.class("drawing-select level-select"),
          attr.attribute("aria-label", "Level"),
          // Puts the menu back on the chosen level after a cancelled prompt.
          attr.value(current),
          event.on_change(SelectLevel),
        ],
        choices,
      ),
      ..body
    ]),
  ])
}

// Rocket Run's score, best score, and lap over the canvas, a reminder of the
// keys, and a card when the run is over.
fn view_game(model: Model) -> Element(Msg) {
  case model.game {
    None -> element.none()
    Some(current) -> {
      let score = game.score(current)
      html.div([attr.class("game-overlay")], [
        html.div([attr.class("game-hud")], [
          view_hud_item("Score", score),
          view_hud_item("Best", int.max(score, model.best_score)),
          view_hud_item("Lap", current.lap + 1),
        ]),
        html.div([attr.class("game-hint")], [
          html.text("WASD or arrow keys to fly · Esc to exit"),
        ]),
        view_game_card(current.phase, score),
      ])
    }
  }
}

fn view_hud_item(name: String, value: Int) -> Element(Msg) {
  html.div([attr.class("game-hud-item")], [
    html.span([attr.class("game-hud-name")], [html.text(name)]),
    html.span([attr.class("game-hud-value")], [html.text(int.to_string(value))]),
  ])
}

fn view_game_card(phase: game.Phase, score: Int) -> Element(Msg) {
  case phase {
    game.Playing -> element.none()
    game.Crashed ->
      html.div([attr.class("game-card")], [
        html.div([attr.class("game-card-title")], [html.text("💥 Crashed!")]),
        html.div([], [html.text("Score: " <> int.to_string(score))]),
        html.button([attr.class("play-btn"), event.on_click(RestartGame)], [
          html.text("Restart (Space or R)"),
        ]),
      ])
    game.Failed(message) ->
      html.div([attr.class("game-card")], [
        html.div([attr.class("game-card-title")], [
          html.text("Can't build the level"),
        ]),
        html.div([], [html.text(message)]),
      ])
  }
}

// A slider between its name and its current value.
fn view_slider(
  name: String,
  value: String,
  attributes: List(attr.Attribute(Msg)),
  on_input: fn(String) -> Msg,
) -> Element(Msg) {
  html.label([attr.class("slider")], [
    html.text(name),
    html.input([
      attr.type_("range"),
      attr.value(value),
      event.on_input(on_input),
      ..attributes
    ]),
    html.span([attr.class("slider-value")], [html.text(value)]),
  ])
}

// A warning overlaid on the bottom of the right pane while the code is broken.
fn view_error(model: Model) -> Element(Msg) {
  case model.error {
    None -> element.none()
    Some(msg) ->
      html.div([attr.class("error-message"), attr.role("alert")], [
        html.strong([], [html.text("⚠ Error: ")]),
        html.text(msg),
      ])
  }
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
