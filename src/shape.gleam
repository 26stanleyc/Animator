//// The drawing Path types produced by the evaluator and rendered by the
//// animator.
////
//// The canvas maps a 1000-wide box centred on the origin onto its full size, and
//// x, y, and thickness are all in those units.

/// A point in world coordinates.
pub type Point {
  Point(x: Float, y: Float)
}

/// Angles are in degrees, measured from the positive x axis toward positive y.
/// Because y grows downward on the canvas, 90 points straight down and angles
/// increase clockwise on screen.
pub type Shape {
  Line(start: Point, end: Point)
  // A full circle, drawn clockwise starting from its rightmost point.
  Circle(center: Point, radius: Float)
  // Part of a circle, drawn from angle `from` to angle `to` (backward if to is
  // less than from).
  Arc(center: Point, radius: Float, from: Float, to: Float)
  // A closed outline through the points, ending back at the first one.
  Polygon(points: List(Point))
  // A smooth curve from start to end that bends toward control (a quadratic
  // Bézier curve).
  Curve(start: Point, control: Point, end: Point)
}

pub type Path {
  // start and end are the times (in tenths of a second) between which the path is
  // drawn: the reveal runs linearly from nothing at start to the complete shape at
  // end. A path with end <= start appears complete the moment it starts.
  Path(shape: Shape, start: Float, end: Float, thickness: Float)
}
