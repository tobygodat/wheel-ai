import Foundation

/// A pot as a potter feels it: how wide it is at every height, and how thick the wall is there.
/// Lengths are points on a 360 by 360 stage. Heights run from 0 at the foot to 1 at the lip.
nonisolated struct Pot: Codable, Hashable, Sendable {
  enum Step: Int, Codable, Sendable { case shape, glaze, fired }
  static let last = 64, tallest: Float = 247

  var height: Float
  /// 0 is a solid lump, 1 has been opened into a pot.
  var open: Float
  var radii: [Float]
  var walls: [Float]
  /// Where white slip has been brushed on. Empty means nowhere.
  var bands: [Float] = []
  var step = Step.shape

  /// A lump of clay at 0, and the pot it would become if nobody touched it at 1.
  static func thrown(_ u: Float) -> Pot {
    Pot(height: 94 + 91 * u, open: u,
        radii: curve { t in
          let lump = 13 + 85 * pow(max(0, 1 - pow((t - 0.27) / 0.73, 2)), 0.53) - 16 * bell(t / 0.13)
          let pot = 43 + 42 * bell((t - 0.41) / 0.34) + 13 * bell((t - 1.02) / 0.07) - 6 * bell((t - 0.86) / 0.16)
          return mix(lump, pot, u)
        },
        walls: curve { t in mix(10, 6.6, u) + 9 * bell(t / 0.18) })
  }

  enum Form: String, CaseIterable { case bowl, vase, bottle }

  /// Starting profiles. Each can still be pulled and pinched like hand-thrown clay.
  static func shaped(_ form: Form) -> Pot {
    var pot = thrown(1)
    switch form {
    case .bowl:
      pot.height = 103
      pot.radii = curve { t in 42 + 74 * sin(t * 1.42) }
    case .vase: break
    case .bottle:
      pot.height = 222
      pot.radii = curve { t in 54 + 11 * bell((t - 0.3) / 0.32) - 32 * smooth(0.52, 0.81, t) + 6 * bell((t - 0.98) / 0.036) }
    }
    return pot
  }

  enum Pattern: String, CaseIterable { case plain, rim, stripes }

  mutating func decorate(_ pattern: Pattern) {
    bands = []
    switch pattern {
    case .plain: break
    case .rim: brush(from: 0.88, to: 0.97)
    case .stripes:
      for t: Float in [0.33, 0.43, 0.53] { brush(from: t, to: t + 0.02) }
    }
  }

  // MARK: Hands

  /// One small move of a finger touching the clay at `t`: `out` is away from the middle and `down` is down the
  /// screen. Returns the height the finger has reached, because the clay moves with it.
  mutating func press(out: Float, down: Float, at t: Float) -> Float {
    let length = hypot(out, down)
    guard length > 0 else { return t }
    let wasOpen = open, wasHeight = height, before = radii
    open = min(1, open + length / 34)
    height = clamp(height - down * (0.52 + 0.65 * t), 66, Self.tallest)
    let here = clamp((t * wasHeight - down * 0.9) / height, 0, 1), reach = clamp(29 / height, 0.115, 0.29)
    for i in 0...Self.last {
      let f = Float(i) / Float(Self.last)
      let press = bell((f - here) / reach) * (0.27 + 0.73 * smooth(0, 0.12, f))
      let mouth = smooth(0.7, 1, f) * (open - wasOpen)
      // Clay pushed out of the way gathers just past the finger, and neighbouring rings settle together.
      let shoulder = bell((abs(f - here) - reach * 1.46) / (reach * 0.82))
      let flow = before[max(0, i - 1)] + before[min(Self.last, i + 1)] - 2 * before[i]
      radii[i] = clamp(before[i] + (out * 0.78 + down * 0.17) * (press - 0.094 * shoulder) + mouth * 22 + 0.17 * flow + (wasHeight - height) * 0.054 * f, 17, i < 6 ? 89 : 122)
      walls[i] = clamp(walls[i] + press * (down * 0.044 - 0.023 * length) - mouth * 2, 3.1, 16)
    }
    return here
  }

  /// What the Pull Up button does: the same move for people who can't drag.
  mutating func pullUp() {
    let grow = min(Self.tallest - height, 40), target = Self.thrown(1)
    height += grow
    for i in 0...Self.last {
      let t = Float(i) / Float(Self.last)
      radii[i] = clamp(mix(radii[i], target.radii[i], 0.53 * (1 - open)) * (1 - 0.0014 * grow * smooth(0.05, 0.5, t)), 20, 122)
      walls[i] = max(3.7, walls[i] * (1 - 0.0038 * grow * t))
    }
    open = 1
  }

  mutating func brush(from: Float, to: Float) {
    if bands.isEmpty { bands = Array(repeating: 0, count: Self.last + 1) }
    let half = 2.8 / height
    for i in 0...Self.last where (min(from, to) - half...max(from, to) + half).contains(Float(i) / Float(Self.last)) { bands[i] = 1 }
  }

  /// Part of the way from this pot to another, for animating between them.
  func blended(to other: Pot, _ u: Float) -> Pot {
    var pot = other
    pot.height = mix(height, other.height, u); pot.open = mix(open, other.open, u)
    pot.radii = zip(radii, other.radii).map { mix($0, $1, u) }
    pot.walls = zip(walls, other.walls).map { mix($0, $1, u) }
    return pot
  }

  // MARK: Surface

  /// One circle of the surface. Rings run up the outside, over the lip and down the inside.
  struct Ring {
    var radius: Float, height: Float, t: Float, inside: Float
    var out: Float = 0, up: Float = 0, band: Float = 0, line: Float = 0
  }

  func rings() -> [Ring] {
    let lipRadius = radii[Self.last], mouth = min(lipRadius * 0.58, walls[Self.last]), rim = mouth / 2
    let hollow = smooth(0, 0.27, open), top = height - rim * hollow
    var rings: [Ring] = []
    for i in 0...150 {
      let t = Float(i) / 150
      rings.append(Ring(radius: Self.value(radii, t) + Self.line(t) - 3.1 * (1 - smooth(0, 0.027, t)), height: top * t, t: t, inside: 0))
    }
    for i in 1...13 {
      let a = Float(i) * .pi / 13
      rings.append(Ring(radius: lipRadius - rim + rim * cos(a), height: top + rim * hollow * sin(a), t: 1, inside: Float(i) / 13 * 0.13 * hollow))
    }
    let floor = 0.89 * (1 - open) + 0.08
    for i in 1...96 {
      let t = 1 - (1 - floor) * Float(i) / 96
      let radius = max(1, Self.value(radii, t) - Self.value(walls, t)) * (0.22 + 0.78 * open + 0.78 * (1 - open) * exp(-Float(i) * 0.32))
      rings.append(Ring(radius: mix((lipRadius - mouth) * (1 - Float(i) / 98), radius + 0.38 * Self.line(t), hollow), height: mix(top, t * top, hollow), t: t,
                        inside: hollow * (0.13 + 0.87 * smooth(0, 0.28, 1 - t))))
    }
    rings.append(Ring(radius: 0.001, height: mix(top, floor * top - 2, hollow), t: floor, inside: hollow))
    for i in rings.indices {
      let before = rings[max(0, i - 1)], after = rings[min(rings.count - 1, i + 1)]
      let dr = after.radius - before.radius, dh = after.height - before.height, length = max(hypot(dr, dh), 0.0001)
      rings[i].out = dh / length; rings[i].up = -dr / length
      rings[i].band = bands.isEmpty || rings[i].t > 0.995 ? 0 : Self.value(bands, rings[i].t)
      rings[i].line = Self.line(rings[i].t)
    }
    return rings
  }

  /// The ridges fingers leave.
  private static func line(_ t: Float) -> Float {
    smooth(0, 0.06, t) * smooth(1, 0.96, t) * (0.24 * sin(119 * t + sin(t * 14)) + 0.12 * sin(t * 178) + 0.055 * cos(281 * t) + 0.32 * cos(t * 55))
  }

  private static func value(_ list: [Float], _ t: Float) -> Float {
    let f = t * Float(last), i = min(max(Int(f), 0), last - 1)
    return mix(list[i], list[i + 1], f - Float(i))
  }

  // MARK: Touch

  /// The height under a point on the stage, or nil when the finger isn't on the clay. `x` counts from the middle.
  /// `base` is where the foot sits on the stage and `zoom` how large the pot is drawn.
  func touched(x: Float, y: Float, base: Float = Stage.base, zoom: Float = 1) -> Float? {
    var best: (depth: Float, t: Float)?, earlier: (miss: Float, t: Float)?
    for i in 0...150 {
      let t = Float(i) / 150, r = Self.value(radii, t) * zoom
      guard abs(x) <= r else { earlier = nil; continue }
      let near = (r * r - x * x).squareRoot(), h = t * height * zoom
      let miss = base - Stage.across * h + Stage.tilt * near - y
      if miss == 0 || earlier.map({ ($0.miss > 0) != (miss > 0) }) == true {
        let depth = Stage.tilt * h + Stage.across * near
        if best == nil || depth > best!.depth { best = (depth, t) }
      }
      earlier = (miss, t)
    }
    return best?.t
  }

  /// The height of the wall closest to a finger that is just off the clay, or nil when none is within reach.
  /// A finger in the mouth, or just above it, has the lip.
  func beside(x: Float, y: Float, base: Float = Stage.base, reach: Float = 34) -> Float? {
    let lip = radii[Self.last], top = base - Stage.across * height
    if abs(x) < lip {
      let edge = Stage.tilt * (lip * lip - x * x).squareRoot()
      return (top - edge - reach...top + edge).contains(y) ? 1 : nil
    }
    let near = (0...Self.last).map { i in
      let t = Float(i) / Float(Self.last)
      return (away: hypot(abs(x) - radii[i], base - Stage.across * t * height - y), t: t)
    }.min { $0.away < $1.away }
    return near.flatMap { $0.away <= reach ? $0.t : nil }
  }
}

/// How the wheel is looked at: slightly from above, with no perspective.
nonisolated enum Stage {
  static let size: Float = 360, base: Float = 275, tilt: Float = 0.284
  static let across = (1 - tilt * tilt).squareRoot()
}

nonisolated private func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
nonisolated private func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(max(x, low), high) }
nonisolated private func bell(_ x: Float) -> Float { exp(-x * x) }
nonisolated private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) }
nonisolated private func curve(_ f: (Float) -> Float) -> [Float] { (0...Pot.last).map { f(Float($0) / Float(Pot.last)) } }
