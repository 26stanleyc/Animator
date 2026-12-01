//// Rocket Run: a side-scrolling dodge game whose level is the user's drawing.
////
//// This module holds the game's rules: moving the rocket, scrolling obstacles,
//// detecting crashes, scoring, and starting each lap. game_ffi.mjs only reads the
//// keyboard, runs the frame loop, and paints the Frame this module describes.
////
//// Units match the drawing: the world is 1000 wide, centred on the origin, with y
//// growing downward, and time is in tenths of a second.

import gleam/dict.{type Dict}
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import render.{type RenderPath, RenderPath}
import shape.{type Path, type Point, Point}

/// The rocket's x position when a run starts, near the left edge. A/D or the
/// left/right arrow keys move it from there.
pub const rocket_x = -400.0

/// The colour obstacles are painted in.
const obstacle_color = "#ff5c8a"

// Half the world's width: the right edge, where obstacles enter, is at x = 500.
const half_width = 500.0

// How far the rocket's centre may move from the middle, up or down.
const rocket_limit = 460.0

// The rocket's top speed (world units per tenth of a second) and how quickly it
// reaches it: the fraction of the gap to the target speed closed per tenth.
const rocket_top_speed = 45.0

const rocket_ease = 1.2

// How far the rocket tilts (in radians) at top speed.
const max_tilt = 0.35

// Obstacles scroll this fast when a run starts (world units per tenth of a
// second).
const base_scroll = 18.0

// The run's pace starts at 1 and rises steadily, doubling after pace_ramp tenths
// of a second, up to max_pace. Scrolling, the rocket's top speed, and scoring
// all scale with it.
const pace_ramp = 450.0

const max_pace = 3.0

// Each lap calls draw with a shape_slider this much larger, up to 100.
const slider_step = 10

// A lap's level is made of pieces, each one drawing's paths. Every lap has each
// drawing in the mix once, in random order, and every extra_every laps one more
// piece (a random drawing from the mix) joins, up to max_extra more.
const extra_every = 2

const max_extra = 3

// Each piece starts a random distance, between these two, to the right of the
// piece before it, so neighbouring pieces overlap on screen.
const min_spacing = 200.0

const max_spacing = 600.0

// Every piece leaves a crossing: before it is placed, its finished height is
// measured, and a piece taller than the rocket's reach (rocket_reach above and
// below the middle) less `crossing` is scaled down to fit. It is then placed so
// that a single open band at least `crossing` tall stays at the top or bottom.
// crossing is about twice the rocket's height with its fins.
const crossing = 140.0

// After a piece's random height leaves the level impassable (pieces can close
// each other's crossings), it tries other random heights this many times before
// it starts shrinking.
const rerolls = 5

// A level is passable when some flight path gets all the way through it, with
// the rocket climbing or diving at most `climb` units per unit the level
// scrolls (well under its top speed of 2.5, to leave time to react), and keeping
// `clearance` between its body and every line. The level is examined in columns
// column_width wide. A piece that leaves no such path is shrunk by
// shrink_factor and placed again; after max_tries tries it is left out.
const column_width = 10.0

const climb = 1.5

const clearance = 30.0

const shrink_factor = 0.85

const max_tries = 35

// Half the height of the rocket's body, and how far its body reaches behind
// and ahead of rocket_x: the extent of its hitbox circles.
const rocket_half_height = 18.0

const rocket_back = 41.0

const rocket_front = 50.0

// How far the painted rocket reaches behind and ahead of its centre, fin tips
// and outline included, even while tilted (game_ffi.mjs's drawRocket).
const drawn_back = 60.0

const drawn_front = 55.0

/// The keys held down this frame.
pub type Input {
  Input(up: Bool, down: Bool, left: Bool, right: Bool)
}

pub type Phase {
  Playing
  Crashed
  // draw failed or returned nothing to dodge.
  Failed(message: String)
}

/// One of the drawing's paths as an obstacle: its points where the drawing puts
/// them, the times between which it draws in, and its thickness.
pub type Obstacle {
  Obstacle(points: List(Point), start: Float, end: Float, thickness: Float)
}

pub type Game {
  Game(
    // The drawings in the mix: each one evaluates its draw at a shape_slider
    // value, giving its paths.
    levels: List(fn(Int) -> Result(List(Path), String)),
    // The shape_slider value of the first lap.
    base_slider: Int,
    // Laps completed so far; 0 during the first lap.
    lap: Int,
    obstacles: List(Obstacle),
    // How far right the drawing starts, so its leftmost point is just past the
    // right edge when the lap begins.
    entry_shift: Float,
    // How far the level scrolls before all of it has passed the left edge.
    lap_length: Float,
    // How far the level has scrolled since this lap began.
    scrolled: Float,
    // Time since the run began, which sets its pace.
    elapsed: Float,
    // How far the world has scrolled over every lap (for the background).
    travel: Float,
    rocket_x: Float,
    rocket_y: Float,
    // Horizontal and vertical speed.
    velocity_x: Float,
    velocity: Float,
    score: Float,
    phase: Phase,
    // Time since the crash, for the explosion.
    since_crash: Float,
  )
}

/// What game_ffi.mjs paints each frame.
pub type Frame {
  Frame(
    // Obstacles on screen, in world coordinates.
    obstacles: List(RenderPath),
    rocket_x: Float,
    rocket_y: Float,
    tilt: Float,
    // Whether the rocket's engine is pushing (for a bigger flame).
    thrust: Bool,
    travel: Float,
    crashed: Bool,
    since_crash: Float,
  )
}

/// A new game whose levels mix the given drawings, each a function that runs
/// draw at a shape_slider value. The first lap uses base_slider.
pub fn start(
  base_slider: Int,
  levels: List(fn(Int) -> Result(List(Path), String)),
) -> Game {
  Game(
    levels: levels,
    base_slider: base_slider,
    lap: 0,
    obstacles: [],
    entry_shift: 0.0,
    lap_length: 0.0,
    scrolled: 0.0,
    elapsed: 0.0,
    travel: 0.0,
    rocket_x: rocket_x,
    rocket_y: 0.0,
    velocity_x: 0.0,
    velocity: 0.0,
    score: 0.0,
    phase: Playing,
    since_crash: 0.0,
  )
  |> begin_lap(0)
}

/// Advance the game by dt tenths of a second with the keys in input held.
pub fn step(game: Game, dt: Float, input: Input) -> Game {
  case game.phase {
    Playing -> play(game, dt, input)
    Crashed -> Game(..game, since_crash: game.since_crash +. dt)
    Failed(_) -> game
  }
}

/// The score as a whole number.
pub fn score(game: Game) -> Int {
  float.truncate(game.score)
}

/// How fast the run is going, as a multiple of its starting speed.
pub fn pace(game: Game) -> Float {
  float.min(1.0 +. game.elapsed /. pace_ramp, max_pace)
}

/// The circles (centre and radius) that stand for the rocket in collisions. They
/// cover its body and nose, matching the drawing in game_ffi.mjs; the fins are
/// left out, so a near miss feels fair.
pub fn hitbox(rocket_x: Float, rocket_y: Float) -> List(#(Point, Float)) {
  [
    #(Point(rocket_x -. 25.0, rocket_y), 16.0),
    #(Point(rocket_x +. 8.0, rocket_y), 18.0),
    #(Point(rocket_x +. 38.0, rocket_y), 12.0),
  ]
}

/// What to paint for the game's current moment.
pub fn frame(game: Game) -> Frame {
  let obstacles =
    list.filter_map(game.obstacles, fn(o) {
      case drawn(o, game) {
        [] -> Error(Nil)
        points -> Ok(RenderPath(points, o.thickness, obstacle_color, 0.0, 0.0))
      }
    })
  Frame(
    obstacles: obstacles,
    rocket_x: game.rocket_x,
    rocket_y: game.rocket_y,
    tilt: game.velocity /. { rocket_top_speed *. pace(game) } *. max_tilt,
    thrust: game.velocity != 0.0 || game.velocity_x != 0.0,
    travel: game.travel,
    crashed: game.phase == Crashed,
    since_crash: game.since_crash,
  )
}

// ── Rules ─────────────────────────────────────────────────────────────────────

fn play(game: Game, dt: Float, input: Input) -> Game {
  let pace = pace(game)
  let top_speed = rocket_top_speed *. pace
  let ease = float.min(1.0, rocket_ease *. dt)
  let velocity =
    game.velocity
    +. { direction(input.up, input.down) *. top_speed -. game.velocity }
    *. ease
  let rocket_y =
    float.clamp(
      game.rocket_y +. velocity *. dt,
      min: 0.0 -. rocket_limit,
      max: rocket_limit,
    )
  let velocity_x =
    game.velocity_x
    +. { direction(input.left, input.right) *. top_speed -. game.velocity_x }
    *. ease
  // The whole rocket, fins and nose, stays inside the frame.
  let x =
    float.clamp(
      game.rocket_x +. velocity_x *. dt,
      min: drawn_back -. half_width,
      max: half_width -. drawn_front,
    )
  let distance = base_scroll *. pace *. dt
  let game =
    Game(
      ..game,
      velocity: velocity,
      rocket_y: rocket_y,
      velocity_x: velocity_x,
      rocket_x: x,
      elapsed: game.elapsed +. dt,
      scrolled: game.scrolled +. distance,
      travel: game.travel +. distance,
      score: game.score +. dt *. pace,
    )
  case list.any(game.obstacles, hits_rocket(_, game)) {
    True -> Game(..game, phase: Crashed, since_crash: 0.0)
    False ->
      case game.scrolled >. game.lap_length {
        True -> begin_lap(game, game.lap + 1)
        False -> game
      }
  }
}

// Build the level for the given lap from pieces of the mix's drawings, and
// start it from the beginning.
fn begin_lap(game: Game, lap: Int) -> Game {
  let slider = int.min(game.base_slider + lap * slider_step, 100)
  let extras =
    list.repeat(Nil, int.min(lap / extra_every, max_extra))
    |> list.filter_map(fn(_) { list.first(list.shuffle(game.levels)) })
  let picks = list.append(list.shuffle(game.levels), extras)
  case picks, list.try_map(picks, load_piece(_, slider)) {
    [], _ ->
      Game(
        ..game,
        phase: Failed("this level has no drawings: tick some in the Level menu"),
      )
    _, Error(message) -> Game(..game, phase: Failed(message))
    _, Ok(pieces) -> {
      let #(obstacles, _) =
        list.fold(pieces, #([], 0.0), fn(acc, piece) {
          let #(placed, cursor) = acc
          let spacing =
            min_spacing +. float.random() *. { max_spacing -. min_spacing }
          #(
            place(placed, at_left(fit_height(piece)), cursor, 0),
            cursor +. spacing,
          )
        })
      let #(left, right) = extent(obstacles, fn(p) { p.x })
      let entry_shift = half_width -. left
      Game(
        ..game,
        lap: lap,
        obstacles: obstacles,
        entry_shift: entry_shift,
        // The lap ends once the level's right side has passed the left edge.
          lap_length: entry_shift +. right +. half_width,
        scrolled: 0.0,
      )
    }
  }
}

// One drawing's paths as obstacles, from its own call to draw (so random gives
// each piece its own shape).
fn load_piece(
  load: fn(Int) -> Result(List(Path), String),
  slider: Int,
) -> Result(List(Obstacle), String) {
  use paths <- result.try(load(slider))
  case paths {
    [] -> Error("draw returned no paths, so there is nothing to dodge")
    _ -> Ok(list.map(paths, to_obstacle))
  }
}

// Add a piece (whose left side is at x = 0) to the level, starting at x =
// cursor and at a random height. If the level would then have no way through,
// try other heights, then shrink the piece, and leave it out if nothing works.
fn place(
  placed: List(Obstacle),
  piece: List(Obstacle),
  cursor: Float,
  tries: Int,
) -> List(Obstacle) {
  let level =
    list.append(placed, list.map(at_random_height(piece), later(_, cursor)))
  case passable(level), tries >= max_tries {
    True, _ -> level
    False, True -> placed
    False, False -> {
      let piece = case tries < rerolls {
        True -> piece
        False -> at_left(scale(piece, shrink_factor))
      }
      place(placed, piece, cursor, tries + 1)
    }
  }
}

// The rocket's body reaches this far above and below the middle.
const rocket_reach = 478.0

// The piece scaled down, if needed, so its finished height (counting line
// thickness) leaves a crossing within the rocket's reach.
fn fit_height(piece: List(Obstacle)) -> List(Obstacle) {
  let #(top, bottom) = extent(piece, fn(p) { p.y })
  let tallest = 2.0 *. rocket_reach -. crossing
  case bottom -. top >. tallest {
    True -> scale(piece, tallest /. { bottom -. top })
    False -> piece
  }
}

// The piece moved to a random height where it fits on screen. If that leaves
// no crossing (an open band at least `crossing` tall within the rocket's reach)
// above or below it, it moves up or down (picked at random) just enough to
// leave one.
fn at_random_height(piece: List(Obstacle)) -> List(Obstacle) {
  let #(top, bottom) = extent(piece, fn(p) { p.y })
  let lowest_dy = 0.0 -. half_width -. top
  let highest_dy = half_width -. bottom
  let dy = case lowest_dy <. highest_dy {
    True -> lowest_dy +. float.random() *. { highest_dy -. lowest_dy }
    False -> 0.0
  }
  let room_above = top +. dy +. rocket_reach
  let room_below = rocket_reach -. { bottom +. dy }
  let dy = case room_above >=. crossing || room_below >=. crossing {
    True -> dy
    False ->
      case float.random() <. 0.5 {
        // Its top moves down to leave the crossing above it.
        True -> crossing -. rocket_reach -. top
        // Its bottom moves up to leave the crossing below it.
        False -> rocket_reach -. crossing -. bottom
      }
  }
  list.map(piece, move(_, 0.0, dy))
}

// The obstacle moved distance to the right. It also draws in later, by the time
// the level takes to scroll that distance, so it draws in as it approaches just
// as it would at the front of the level.
fn later(o: Obstacle, distance: Float) -> Obstacle {
  let delay = distance /. base_scroll
  Obstacle(
    ..move(o, distance, 0.0),
    start: o.start +. delay,
    end: o.end +. delay,
  )
}

// The piece moved so its left side (counting thickness) is at x = 0.
fn at_left(piece: List(Obstacle)) -> List(Obstacle) {
  let #(left, _) = extent(piece, fn(p) { p.x })
  list.map(piece, move(_, 0.0 -. left, 0.0))
}

// The piece scaled by factor about its centre, lines and all.
fn scale(piece: List(Obstacle), factor: Float) -> List(Obstacle) {
  let #(left, right) = extent(piece, fn(p) { p.x })
  let #(top, bottom) = extent(piece, fn(p) { p.y })
  let cx = { left +. right } /. 2.0
  let cy = { top +. bottom } /. 2.0
  list.map(piece, fn(o) {
    let points =
      list.map(o.points, fn(p) {
        Point(cx +. { p.x -. cx } *. factor, cy +. { p.y -. cy } *. factor)
      })
    Obstacle(..o, points: points, thickness: o.thickness *. factor)
  })
}

/// Whether some flight path gets the rocket through the level. Sweeping along
/// it one column at a time, this tracks every height the rocket's centre could
/// be at: the range grows by what the rocket can climb or dive in one column,
/// then loses the heights where its body (with clearance) would touch a line in
/// any column it spans. The level is passable if some height survives to the end.
pub fn passable(level: List(Obstacle)) -> Bool {
  case level {
    [] -> True
    _ -> {
      let columns = column_spans(level)
      let #(left, right) = extent(level, fn(p) { p.x })
      sweep(
        columns,
        column_of(left -. rocket_front),
        column_of(right +. rocket_back),
        [#(0.0 -. rocket_limit, rocket_limit)],
      )
    }
  }
}

// The vertical spans that the level's line segments (with their thickness)
// cover in each column.
fn column_spans(level: List(Obstacle)) -> Dict(Int, List(#(Float, Float))) {
  list.fold(level, dict.new(), fn(columns, o) {
    let half = o.thickness /. 2.0
    list.fold(list.window_by_2(o.points), columns, fn(columns, segment) {
      let #(a, b) = segment
      let first = column_of(float.min(a.x, b.x) -. half)
      let last = column_of(float.max(a.x, b.x) +. half)
      fold_range(first, last, columns, fn(columns, c) {
        let span = covered_span(a, b, half, c)
        dict.upsert(columns, c, fn(spans) {
          case spans {
            Some(spans) -> [span, ..spans]
            None -> [span]
          }
        })
      })
    })
  })
}

// reachable holds the heights (as sorted, separate ranges) the rocket's centre
// could be at with the rocket at column c.
fn sweep(
  columns: Dict(Int, List(#(Float, Float))),
  c: Int,
  last: Int,
  reachable: List(#(Float, Float)),
) -> Bool {
  case reachable, c > last {
    [], _ -> False
    _, True -> True
    _, False -> {
      let x = int.to_float(c) *. column_width
      let margin = rocket_half_height +. clearance
      let blocked =
        fold_range(
          column_of(x -. rocket_back),
          column_of(x +. rocket_front),
          [],
          fn(spans, k) {
            list.append(result.unwrap(dict.get(columns, k), []), spans)
          },
        )
        |> list.map(fn(span) { #(span.0 -. margin, span.1 +. margin) })
      let spread = climb *. column_width
      let reachable =
        reachable
        |> list.map(fn(range) {
          #(
            float.max(range.0 -. spread, 0.0 -. rocket_limit),
            float.min(range.1 +. spread, rocket_limit),
          )
        })
        |> merge
        |> list.fold(blocked, _, fn(ranges, span) {
          list.flat_map(ranges, remove(_, span))
        })
      sweep(columns, c + 1, last, reachable)
    }
  }
}

// Sorted ranges with any that overlap joined together.
fn merge(ranges: List(#(Float, Float))) -> List(#(Float, Float)) {
  case ranges {
    [a, b, ..rest] if b.0 <=. a.1 -> merge([#(a.0, float.max(a.1, b.1)), ..rest])
    [a, ..rest] -> [a, ..merge(rest)]
    [] -> []
  }
}

// What's left of range after taking out span: nothing, one range, or two.
fn remove(
  range: #(Float, Float),
  span: #(Float, Float),
) -> List(#(Float, Float)) {
  let below = case span.0 >. range.0 {
    True -> [#(range.0, float.min(span.0, range.1))]
    False -> []
  }
  let above = case span.1 <. range.1 {
    True -> [#(float.max(span.1, range.0), range.1)]
    False -> []
  }
  list.filter(list.append(below, above), fn(r) { r.0 <. r.1 })
}

fn column_of(x: Float) -> Int {
  float.truncate(float.floor(x /. column_width))
}

fn fold_range(first: Int, last: Int, acc: a, f: fn(a, Int) -> a) -> a {
  case first > last {
    True -> acc
    False -> fold_range(first + 1, last, f(acc, first), f)
  }
}

// The vertical span the segment from a to b covers within column c, widened by
// half its thickness. Where the column lies past the segment's end (reached only
// by its thickness), the nearest end counts.
fn covered_span(a: Point, b: Point, half: Float, c: Int) -> #(Float, Float) {
  let left = float.min(a.x, b.x)
  let right = float.max(a.x, b.x)
  let x0 = float.clamp(int.to_float(c) *. column_width, min: left, max: right)
  let x1 =
    float.clamp(int.to_float(c + 1) *. column_width, min: left, max: right)
  let dx = b.x -. a.x
  let #(y0, y1) = case float.absolute_value(dx) <. 0.000001 {
    // Vertical: the whole segment is in this column.
    True -> #(a.y, b.y)
    False -> #(
      a.y +. { b.y -. a.y } *. { x0 -. a.x } /. dx,
      a.y +. { b.y -. a.y } *. { x1 -. a.x } /. dx,
    )
  }
  #(float.min(y0, y1) -. half, float.max(y0, y1) +. half)
}

fn to_obstacle(path: Path) -> Obstacle {
  // render_path turns any shape into the points that outline it.
  let points = render.render_path(path, obstacle_color).points
  Obstacle(points, path.start, path.end, path.thickness)
}

fn move(o: Obstacle, dx: Float, dy: Float) -> Obstacle {
  let points = list.map(o.points, fn(p) { Point(p.x +. dx, p.y +. dy) })
  Obstacle(..o, points: points)
}

// The smallest and largest coordinate (x or y, chosen by coordinate) of the
// obstacles' points, counting each one's thickness.
fn extent(
  obstacles: List(Obstacle),
  coordinate: fn(Point) -> Float,
) -> #(Float, Float) {
  list.fold(obstacles, #(1.0e9, -1.0e9), fn(range, o) {
    let half = o.thickness /. 2.0
    list.fold(o.points, range, fn(range, p) {
      #(
        float.min(range.0, coordinate(p) -. half),
        float.max(range.1, coordinate(p) +. half),
      )
    })
  })
}

// The part of the obstacle drawn so far, where it is on screen now, or [] if it
// hasn't started. The whole drawing scrolls left together from just past the
// right edge, while each path draws in over its start-to-end time exactly as
// the animation reveals it. That time is measured in distance scrolled (a tenth
// of a second at the starting speed), so as the run speeds up, the drawing's
// animation speeds up with it and the level keeps its shape.
fn drawn(o: Obstacle, game: Game) -> List(Point) {
  let time = game.scrolled /. base_scroll
  case time >=. o.start {
    False -> []
    True -> {
      let shift = game.entry_shift -. game.scrolled
      let duration = o.end -. o.start
      let fraction = case duration <=. 0.0 {
        True -> 1.0
        False ->
          float.clamp({ time -. o.start } /. duration, min: 0.0, max: 1.0)
      }
      reveal(o.points, fraction)
      |> list.map(fn(p) { Point(p.x +. shift, p.y) })
    }
  }
}

/// The first `fraction` (from 0 to 1) of the polyline through points, measured
/// in segments as canvas.mjs reveals it: whole segments, then part of the next.
/// A polyline that has only just started is its first point twice, a dot.
pub fn reveal(points: List(Point), fraction: Float) -> List(Point) {
  case points {
    [] -> []
    [first, ..] -> {
      let segments = list.length(points) - 1
      let along = fraction *. int.to_float(segments)
      let whole = int.min(segments, float.truncate(along))
      let partial = along -. int.to_float(whole)
      let kept = list.take(points, whole + 1)
      let tip = case list.drop(points, whole) {
        [a, b, ..] if partial >. 0.0 -> [
          Point(
            a.x +. { b.x -. a.x } *. partial,
            a.y +. { b.y -. a.y } *. partial,
          ),
        ]
        _ -> []
      }
      case list.append(kept, tip) {
        [only] -> [only, first]
        revealed -> revealed
      }
    }
  }
}

// -1.0 when only the first key is held, 1.0 when only the second is, else 0.0.
fn direction(negative: Bool, positive: Bool) -> Float {
  case negative, positive {
    True, False -> -1.0
    False, True -> 1.0
    _, _ -> 0.0
  }
}

fn hits_rocket(o: Obstacle, game: Game) -> Bool {
  case drawn(o, game) {
    [] -> False
    points -> {
      let segments = list.window_by_2(points)
      list.any(hitbox(game.rocket_x, game.rocket_y), fn(circle) {
        let #(centre, radius) = circle
        let reach = radius +. o.thickness /. 2.0
        list.any(segments, fn(segment) {
          let #(a, b) = segment
          squared_distance_to_segment(centre, a, b) <. reach *. reach
        })
      })
    }
  }
}

/// The squared distance from p to the nearest point of the segment from a to b.
pub fn squared_distance_to_segment(p: Point, a: Point, b: Point) -> Float {
  let dx = b.x -. a.x
  let dy = b.y -. a.y
  let length_squared = dx *. dx +. dy *. dy
  // How far along the segment the nearest point is, from 0 (a) to 1 (b).
  let t = case length_squared == 0.0 {
    True -> 0.0
    False ->
      float.clamp(
        { { p.x -. a.x } *. dx +. { p.y -. a.y } *. dy } /. length_squared,
        min: 0.0,
        max: 1.0,
      )
  }
  let nx = a.x +. t *. dx -. p.x
  let ny = a.y +. t *. dy -. p.y
  nx *. nx +. ny *. ny
}

// ── The browser side (game_ffi.mjs) ───────────────────────────────────────────

/// Start the frame loop and take over the canvas and keyboard. Each frame calls
/// tick(dt, up, down, restart, quit): dt is the tenths of a second that passed,
/// up and down are whether those keys are held, and restart (Space or R) and quit
/// (Escape) are whether those keys were pressed since the last frame.
@external(javascript, "./game_ffi.mjs", "startGame")
pub fn start_loop(
  tick: fn(Float, Bool, Bool, Bool, Bool, Bool, Bool) -> Nil,
) -> Nil

/// Stop the frame loop and give the canvas back to the drawing's animation.
@external(javascript, "./game_ffi.mjs", "stopGame")
pub fn stop_loop() -> Nil

/// Paint a frame onto the page's canvas.
@external(javascript, "./game_ffi.mjs", "drawGame")
pub fn draw(frame: Frame) -> Nil
