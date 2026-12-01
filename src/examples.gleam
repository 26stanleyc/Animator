//// The drawings that a browser with no saved library starts with: each one's
//// name and source.

pub const all = [
  #(
    "fan",
    "fn draw(shape_slider: Int) -> List(Path) {
  fan(30, Point(-200, -200))
}

fn fan(n: Int, start: Point) -> List(Path) {
  case n > 0 {
    True -> [Path(Line(start, Point(n * 10, 200)), 0, 30, 3), ..fan(n - 1, start)]
    False -> []
  }
}
",
  ),
  #(
    "square_spiral",
    "fn draw(shape_slider: Int) -> List(Path) {
  let turns = 20 + shape_slider / 4
  spiral(Point(0, 0), Point(1, 0), 0, turns)
}

fn spiral(p: Point, d: Point, i: Int, n: Int) -> List(Path) {
  case i == n {
    True -> []
    False -> {
      let len = { i / 2 + 1 } * 24
      let q = Point(p.x + d.x * len, p.y + d.y * len)
      [
        Path(Line(p, q), i * 3, i * 3 + 3, 3),
        ..spiral(q, Point(0 - d.y, d.x), i + 1, n)
      ]
    }
  }
}
",
  ),
  #(
    "string_art",
    "fn draw(shape_slider: Int) -> List(Path) {
  let n = 8 + shape_slider / 10
  list.flatten([
    quadrant(1, 1, n, 0),
    quadrant(-1, 1, n, n + 1),
    quadrant(-1, -1, n, { n + 1 } * 2),
    quadrant(1, -1, n, { n + 1 } * 3),
  ])
}

fn quadrant(sx: Int, sy: Int, n: Int, base: Int) -> List(Path) {
  strings(0, sx, sy, n, base)
}

fn strings(i: Int, sx: Int, sy: Int, n: Int, base: Int) -> List(Path) {
  case i > n {
    True -> []
    False -> {
      let a = Point(sx * 420 * i / n, 0)
      let b = Point(0, sy * 420 * { n - i } / n)
      let t = { base + i } * 2
      [Path(Line(a, b), t, t + 8, 2), ..strings(i + 1, sx, sy, n, base)]
    }
  }
}
",
  ),
  #(
    "tree",
    "fn draw(shape_slider: Int) -> List(Path) {
  let depth = 4 + shape_slider / 20
  branch(Point(0, 420), Point(0, -220), 0, depth)
}

fn branch(p: Point, d: Point, level: Int, depth: Int) -> List(Path) {
  case level == depth {
    True -> []
    False -> {
      let q = Point(p.x + d.x, p.y + d.y)
      let left = Point({ d.x - d.y } / 2, { d.y + d.x } / 2)
      let right = Point({ d.x + d.y } / 2, { d.y - d.x } / 2)
      [
        Path(Line(p, q), level * 4, level * 4 + 4, depth - level),
        ..list.append(
          branch(q, left, level + 1, depth),
          branch(q, right, level + 1, depth),
        )
      ]
    }
  }
}
",
  ),
  #(
    "rocket_level",
    "// A level for Rocket Run (press Play). The whole drawing starts just past the
// right edge and scrolls left, while each path draws in over its start-to-end
// time. Every wave is a wall that grows in from the top and bottom, leaving a
// gap to fly through, then a rock that pops in off to the side. Each lap calls
// draw with a shape_slider 10 larger, which narrows the gaps.
fn draw(shape_slider: Int) -> List(Path) {
  let gap = 300 - shape_slider * 3 / 2
  waves(0, 14, gap, 0)
}

// middle is the height of this wave's gap. The next gap is at most 200 above or
// below it, so the rocket can always reach it in time, and the rock between the
// two sits clear of the way from one gap to the next.
fn waves(i: Int, n: Int, gap: Int, middle: Int) -> List(Path) {
  case i == n {
    True -> []
    False -> {
      let x = i * 260 - 450
      let t = i * 14 + 16
      let next = limit(middle + random(0, 401) - 200, 300)
      let rock = rock_height(middle, next, gap)
      [
        Path(Line(Point(x, 0 - 500), Point(x, middle - gap / 2)), t, t + 12, 16),
        Path(Line(Point(x, 500), Point(x, middle + gap / 2)), t, t + 12, 16),
        Path(Line(Point(x + 130, rock), Point(x + 180, rock + 40)), t + 12, t + 12, 12),
        ..waves(i + 1, n, gap, next)
      ]
    }
  }
}

// A height for a rock above or below the way between gaps at heights a and b,
// on whichever side has room (a random one if both do).
fn rock_height(a: Int, b: Int, gap: Int) -> Int {
  let above = smaller(a, b) - gap / 2 - 110
  let below = larger(a, b) + gap / 2 + 70
  case above < 0 - 480 {
    True -> below
    False ->
      case below > 440 {
        True -> above
        False ->
          case random(0, 2) == 0 {
            True -> above
            False -> below
          }
      }
  }
}

fn smaller(a: Int, b: Int) -> Int {
  case a < b {
    True -> a
    False -> b
  }
}

fn larger(a: Int, b: Int) -> Int {
  case a > b {
    True -> a
    False -> b
  }
}

// v, kept between -m and m.
fn limit(v: Int, m: Int) -> Int {
  case v > m {
    True -> m
    False ->
      case v < 0 - m {
        True -> 0 - m
        False -> v
      }
  }
}
",
  ),
  #(
    "shape_parade",
    "// The shapes beyond Line: Circle, Arc, Polygon, and Curve. Drag the shape
// slider to reshape them, or press Play to fly through them.
fn draw(shape_slider: Int) -> List(Path) {
  let r = 80 + shape_slider
  [
    Path(Circle(Point(-250, -250), r), 0, 15, 6),
    Path(Arc(Point(250, -250), r, 0, 90 + shape_slider * 27 / 10), 15, 30, 10),
    Path(Polygon(hexagon(Point(-250, 250), r)), 30, 45, 6),
    ..waves(0, 4, 60 + shape_slider)
  ]
}

// A regular hexagon around c; 87/100 is about the sine of 60 degrees.
fn hexagon(c: Point, r: Int) -> List(Point) {
  let h = r * 87 / 100
  [
    Point(c.x + r, c.y),
    Point(c.x + r / 2, c.y + h),
    Point(c.x - r / 2, c.y + h),
    Point(c.x - r, c.y),
    Point(c.x - r / 2, c.y - h),
    Point(c.x + r / 2, c.y - h),
  ]
}

// A wavy line of curves that bend down and up in turn.
fn waves(i: Int, n: Int, height: Int) -> List(Path) {
  case i == n {
    True -> []
    False -> {
      let x = 60 + i * 100
      let sign = 1 - i % 2 * 2
      let bend = Point(x + 50, 250 + sign * height)
      [
        Path(Curve(Point(x, 250), bend, Point(x + 100, 250)), 45 + i * 4, 49 + i * 4, 6),
        ..waves(i + 1, n, height)
      ]
    }
  }
}
",
  ),
]
