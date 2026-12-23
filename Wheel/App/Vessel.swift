import SwiftUI

/// A pot being thrown, drawn as stacked rings. It grows as the agent writes: one ring per few lines.
struct Vessel: View {
  let seed: String
  var lines = 0
  var still = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let shape = Shape(seed)
    TimelineView(.animation(minimumInterval: 1 / 60, paused: still || reduceMotion)) { clock in
      Rings(shape: shape, height: min(1, 0.06 + Double(lines) / 160), time: still || reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate)
        .animation(.smooth(duration: 0.8), value: lines)
    }
  }

  /// Every app gets its own pot: where it bellies out, where it narrows, and how far.
  nonisolated struct Shape {
    var foot = 0.42, belly = 0.8, neck = 0.4, lip = 0.52
    init(_ seed: String) {
      var n = seed.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) }
      func next(_ low: Double, _ high: Double) -> Double { n = n &* 6364136223846793005 &+ 1442695040888963407; return low + (high - low) * Double(n >> 40) / Double(1 << 24) }
      foot = next(0.32, 0.46); belly = next(0.66, 0.9); neck = next(0.28, 0.6); lip = neck + next(0.04, 0.2)
    }
    /// Radius from the foot (0) to the lip (1), a smooth curve through four widths.
    func radius(_ t: Double) -> Double {
      let stops = [(0.0, foot), (0.42, belly), (0.86, neck), (1.0, lip)]
      let i = stops.lastIndex { $0.0 <= t } ?? 0
      guard i < stops.count - 1 else { return lip }
      let x = (t - stops[i].0) / (stops[i + 1].0 - stops[i].0)
      return stops[i].1 + (stops[i + 1].1 - stops[i].1) * x * x * (3 - 2 * x)
    }
  }
}

private struct Rings: View, Animatable {
  let shape: Vessel.Shape
  var height: Double
  let time: Double
  var animatableData: Double { get { height } set { height = newValue } }

  var body: some View {
    Canvas { canvas, size in
      let half = min(size.width, size.height) / 2, center = size.width / 2
      let floor = size.height - half * 0.24, tall = floor - half * 0.3, line = max(1, half / 90)
      func ring(_ x: Double, _ y: Double, _ r: Double) -> CGRect { CGRect(x: x - r, y: y - r * 0.24, width: r * 2, height: r * 0.48) }
      // The wheel, with one mark so you can see it turn.
      let wheel = ring(center, floor, half * 0.98)
      canvas.stroke(Path(ellipseIn: wheel), with: .color(.primary.opacity(0.35)), lineWidth: line)
      let turn = time.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 * .pi + 0.9
      func rim(_ k: Double) -> CGPoint { CGPoint(x: center + cos(turn) * half * k, y: floor + sin(turn) * half * k * 0.24) }
      canvas.stroke(Path { $0.move(to: rim(0.8)); $0.addLine(to: rim(0.98)) }, with: .color(.primary.opacity(0.6)), lineWidth: line)

      let count = 26, up = Double(count) * height
      let shown = min(count, Int(up.rounded(.up)))
      func slice(_ t: Double) -> CGRect {
        // Wet clay is widest and wobbliest near the top while it's still rising.
        let loose = (1 - height) * t + 0.015
        let r = half * 0.78 * (shape.radius(t) * height + (0.55 + 0.1 * t) * (1 - height))
        return ring(center + sin(time * 5 - t * 2.4) * half * 0.07 * loose, floor - t * tall, r)
      }
      // The pot hides the wheel behind it.
      var solid = canvas
      solid.blendMode = .destinationOut
      for i in 0..<shown * 3 { solid.fill(Path(ellipseIn: slice(Double(i) / Double(count * 3 - 3))), with: .color(.black)) }
      for i in 0..<shown {
        let box = slice(Double(i) / Double(count - 1)), top = i == shown - 1
        let path = top ? Path(ellipseIn: box) : Path { $0.addArc(center: .zero, radius: 1, startAngle: .zero, endAngle: .degrees(180), clockwise: false) }
          .applying(CGAffineTransform(translationX: box.midX, y: box.midY).scaledBy(x: box.width / 2, y: box.height / 2))
        canvas.stroke(path, with: .color(.primary.opacity(top ? 0.9 : 0.55)), lineWidth: line)
      }
    }
  }
}

/// The wheel from above, used as the host's button inside a mini app.
struct WheelMark: View {
  var body: some View {
    ZStack { ForEach([1.0, 0.62, 0.2], id: \.self) { Circle().stroke(lineWidth: 1.6).scaleEffect($0) } }.frame(width: 18, height: 18).accessibilityLabel("wheel.ai")
  }
}

/// An app's icon: a chosen symbol, a fired pot, or its original symbol.
struct IconArt: View {
  let symbol: String
  let tint: Color
  var choice: IconChoice = .original
  var picture: UIImage?
  var body: some View {
    GeometryReader { box in
      if case let .print(motif, ink) = choice {
        ink.color.overlay {
          IconGlyph(motif: motif, size: box.size.width * 0.49).foregroundStyle(.white)
        }
      } else if choice == .pot, let picture {
        Image(uiImage: picture).resizable()
      } else {
        Rectangle().fill(tint.gradient)
          .overlay { Image(systemName: symbol).font(.system(size: box.size.width * 0.5, weight: .medium)).foregroundStyle(.white) }
      }
    }.aspectRatio(1, contentMode: .fit)
  }
}
