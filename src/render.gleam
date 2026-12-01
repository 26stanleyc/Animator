//// Convert each shape into a list of points called a RenderPath.

import gleam/float
import gleam/int
import gleam/list
import shape.{
  type Path, type Point, type Shape, Arc, Circle, Curve, Line, Point, Polygon,
}

/// One path as canvas.mjs setDrawing consumes it (field by field): the
/// polyline, stroke colour/width, and the start and end times (in tenths of a second)
/// between which the reveal runs — so the renderer's clock needs no shape
/// knowledge.
pub type RenderPath {
  RenderPath(
    points: List(Point),
    thickness: Float,
    color: String,
    start: Float,
    end: Float,
  )
}

// ── The canvas (canvas.mjs) ───────────────────────────────────────────────────

/// Replace the drawing being animated in the page's
/// `<canvas id="animation-canvas">` element. If that element doesn't appear within
/// about 10 seconds, this logs an error to the browser console. This keeps the
/// current time, so a drawing that replaces a finished one appears complete. To
/// animate it from the start, also call reset_clock.
@external(javascript, "./canvas.mjs", "setDrawing")
pub fn set_drawing(paths: List(RenderPath)) -> Nil

/// Set the animation's speed, as a multiple of its normal speed: 1.0 is normal and
/// is where it starts, 0.0 pauses, and a negative rate plays it backward.
/// Time stops at the start of the drawing and when its last path finishes, so
/// playing a finished drawing again takes a call to reset_clock.
@external(javascript, "./canvas.mjs", "setSpeed")
pub fn set_speed(rate: Float) -> Nil

/// Jump the animation back to its start, where the canvas is empty.
@external(javascript, "./canvas.mjs", "resetClock")
pub fn reset_clock() -> Nil

pub fn render_path(path: Path, color: String) -> RenderPath {
  RenderPath(outline(path.shape), path.thickness, color, path.start, path.end)
}

/// The points that a shape is drawn through, in drawing order. Curved shapes
/// become many short segments, so they reveal smoothly along their length.
pub fn outline(shape: Shape) -> List(Point) {
  case shape {
    Line(a, b) -> [a, b]
    Circle(center, radius) -> arc_points(center, radius, 0.0, 360.0)
    Arc(center, radius, from, to) -> arc_points(center, radius, from, to)
    // Back to the first point, to close the outline.
    Polygon([first, ..] as points) -> list.append(points, [first])
    Polygon([]) -> []
    Curve(a, control, b) ->
      list.map(steps(curve_segments), fn(t) {
        // The quadratic Bézier: (1-t)²·a + 2(1-t)t·control + t²·b.
        let u = 1.0 -. t
        Point(
          u *. u *. a.x +. 2.0 *. u *. t *. control.x +. t *. t *. b.x,
          u *. u *. a.y +. 2.0 *. u *. t *. control.y +. t *. t *. b.y,
        )
      })
  }
}

// How many segments a curve is drawn with.
const curve_segments = 24

// Points around a circle from angle `from` to angle `to` (in degrees). A full
// circle gets more segments the larger it is (24 to 180), and an arc gets its
// share of those.
fn arc_points(
  center: Point,
  radius: Float,
  from: Float,
  to: Float,
) -> List(Point) {
  let full = int.clamp(float.round(radius /. 2.0), min: 24, max: 180)
  let sweep = to -. from
  let segments =
    int.max(
      1,
      float.round(int.to_float(full) *. float.absolute_value(sweep) /. 360.0),
    )
  list.map(steps(segments), fn(t) {
    let radians = { from +. sweep *. t } *. pi /. 180.0
    Point(
      center.x +. radius *. cos(radians),
      center.y +. radius *. sin(radians),
    )
  })
}

// segments + 1 evenly spaced values from 0.0 to 1.0.
fn steps(segments: Int) -> List(Float) {
  list.repeat(Nil, segments + 1)
  |> list.index_map(fn(_, i) { int.to_float(i) /. int.to_float(segments) })
}

const pi = 3.141592653589793

@external(javascript, "./math_ffi.mjs", "sin")
fn sin(radians: Float) -> Float

@external(javascript, "./math_ffi.mjs", "cos")
fn cos(radians: Float) -> Float
