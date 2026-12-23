import SwiftUI

/// What someone drew on a picture of their screen, to show the agent what they mean.
struct Mark: Equatable {
  /// Each line's points, as shares of the picture's width and height.
  var lines: [[CGPoint]] = []
  /// Where the finger went down for the line it's drawing now.
  private var start: CGPoint?
  static let color = UIColor.systemOrange

  /// Follows a finger across a picture of this size.
  mutating func draw(from start: CGPoint, to point: CGPoint, in size: CGSize) {
    let share = { (point: CGPoint) in CGPoint(x: min(1, max(0, point.x / size.width)), y: min(1, max(0, point.y / size.height))) }
    if self.start != start { self.start = start; lines.append([share(start)]) }
    lines[lines.count - 1].append(share(point))
  }
  mutating func lift() { start = nil }
  mutating func undo() { _ = lines.popLast(); start = nil }

  func path(in size: CGSize) -> Path {
    Path { path in
      for line in lines {
        let points = line.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let first = points.first else { continue }
        path.move(to: first)
        // Curves through the middles, so that a quick circle doesn't come out with corners.
        for (a, b) in zip(points, points.dropFirst()) { path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
        path.addLine(to: points.last ?? first)
      }
    }
  }

  /// The picture with the lines on it.
  func drawn(on image: UIImage) -> UIImage {
    guard !lines.isEmpty else { return image }
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = true
    return UIGraphicsImageRenderer(size: image.size, format: format).image { renderer in
      image.draw(at: .zero)
      let line = renderer.cgContext
      line.setLineCap(.round)
      line.setLineJoin(.round)
      for (color, width) in [(UIColor.white, 8.0), (Self.color, 5.0)] {
        line.addPath(path(in: image.size).cgPath)
        line.setStrokeColor(color.cgColor)
        line.setLineWidth(width)
        line.strokePath()
      }
    }
  }
}

/// Asking for a change. The screen they were on lifts off and stays in view above the keyboard, and they can draw on it.
struct Pointing: View {
  let shot: UIImage
  @Binding var text: String
  let send: (UIImage) -> Void
  let close: () -> Void
  @State private var mark = Mark()
  @State private var lifted = false
  @State private var place = CGRect.zero
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      Color(uiColor: .systemGroupedBackground).opacity(lifted ? 1 : 0).ignoresSafeArea()
      VStack(spacing: 14) {
        HStack {
          Button("Cancel", systemImage: "xmark") { leave(close) }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
          Spacer()
          Button("Undo", systemImage: "arrow.uturn.backward") { mark.undo() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            .opacity(mark.lines.isEmpty ? 0 : 1).disabled(mark.lines.isEmpty)
        }
        .controlSize(.large).tint(.primary)
        .overlay {
          VStack(spacing: 1) {
            Text("What should change?").font(.headline)
            Text(mark.lines.isEmpty ? "Circle it, or just say it." : "Now say what to do with it.").font(.footnote).foregroundStyle(.secondary).contentTransition(.opacity)
          }
        }
        Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
        Composer(prompt: "Add, remove or rework anything", text: $text, autofocus: true) { leave { send(mark.drawn(on: shot)) } }
      }
      .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10).opacity(lifted ? 1 : 0)
      GeometryReader { space in
        let whole = space.frame(in: .global), frame = lifted ? slot : whole
        card(frame.size).position(x: frame.midX - whole.minX, y: frame.midY - whole.minY)
      }
      .ignoresSafeArea()
    }
    .animation(.smooth(duration: 0.25), value: mark.lines.isEmpty)
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: place)
    .task { withAnimation(motion) { lifted = true } }
    .accessibilityElement(children: .contain).accessibilityLabel("What should change?").accessibilityAddTraits(.isModal).accessibilityAction(.escape) { leave(close) }
  }

  private var motion: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.42, bounce: 0.16) }

  /// As large as fits in the space left, without changing its shape.
  private var slot: CGRect {
    let scale = min(place.width / shot.size.width, place.height / shot.size.height), size = CGSize(width: shot.size.width * scale, height: shot.size.height * scale)
    return CGRect(x: place.midX - size.width / 2, y: place.midY - size.height / 2, width: size.width, height: size.height)
  }

  private func card(_ size: CGSize) -> some View {
    let scale = size.width / shot.size.width, shape = RoundedRectangle(cornerRadius: lifted ? 55 * scale : 0, style: .continuous)
    return Image(uiImage: shot).resizable()
      .overlay {
        mark.path(in: size).stroke(.white, style: .init(lineWidth: max(5, 8 * scale), lineCap: .round, lineJoin: .round))
        mark.path(in: size).stroke(Color(uiColor: Mark.color), style: .init(lineWidth: max(3, 5 * scale), lineCap: .round, lineJoin: .round))
      }
      .frame(width: size.width, height: size.height)
      .clipShape(shape).overlay { shape.strokeBorder(Color(uiColor: .separator), lineWidth: 0.5).opacity(lifted ? 1 : 0) }
      .shadow(color: .black.opacity(lifted ? 0.12 : 0), radius: 18, y: 8)
      .contentShape(shape)
      .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .local).onChanged { mark.draw(from: $0.startLocation, to: $0.location, in: size) }.onEnded { _ in mark.lift() }, isEnabled: lifted)
      // More room to draw in, for as long as the keyboard isn't needed.
      .onTapGesture { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
      .sensoryFeedback(.selection, trigger: mark.lines.count)
      .accessibilityElement().accessibilityLabel("Your screen").accessibilityAddTraits(.isImage)
  }

  /// Puts the screen back where it was before anything else happens.
  private func leave(_ then: @escaping () -> Void) {
    // The buttons can still be tapped while they fade.
    guard lifted else { return }
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.32)) { lifted = false } completion: { then() }
  }
}
