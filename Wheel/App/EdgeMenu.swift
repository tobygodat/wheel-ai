import SwiftUI

/// wheel.ai's own menu inside a mini app. All that shows is a small handle on the right edge, and pulling it in
/// stretches it into the menu. The left edge is taken: iOS goes back from there, or shrinks the app into the library.
struct EdgeMenu: ViewModifier {
  struct Item: Identifiable {
    var title: String, symbol: String, away = false
    /// The menu is gone before the action runs, for one that takes a picture of the screen.
    var atOnce = false
    var action: () -> Void
    var id: String { title }
  }

  let items: [Item]
  /// What's being changed right now. The handle says so once, and then glows until it's done.
  var busy: String?
  var tint = Color.gray
  var hidden = false
  /// What's new in the app, told beside the handle for a moment.
  @Binding var news: String?
  /// Set when the new version is waiting for them to say so. The handle keeps the app's color until they do.
  var show: (() -> Void)?

  /// How far out it is: 0 is the handle, 1 the menu.
  @State private var pull: CGFloat = 0
  @State private var full = CGSize(width: 250, height: 320)
  @AppStorage("knowsEdgeMenu") private var known = false
  @State private var hinting = false
  @State private var telling = false
  /// How far a note has been pushed back towards the edge.
  @State private var pushed: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let width: CGFloat = 250, rest: CGFloat = 4
  private var tall: CGFloat { busy == nil && show == nil ? 44 : 64 }

  func body(content: Content) -> some View {
    content
      .overlay {
        if !hidden {
          ZStack(alignment: .trailing) {
            // Anywhere else closes it, without pressing what's underneath.
            Color.black.opacity(0.14 * pull).contentShape(.rect).onTapGesture { settle(open: false) }
              .allowsHitTesting(pull > 0).accessibilityHidden(true)
            HStack(spacing: 10) {
              if pull == 0 { if let news { note(news) } else if telling, let busy { hint(busy) } else if hinting { hint("Pull to change this app") } }
              handle
            }
          }
          .ignoresSafeArea()
        }
      }
      .gesture(EdgePull(on: !hidden && pull < 1) { move(by: $0) } ended: { settle($0) })
      .gesture(EdgeTap(on: !hidden && pull == 0) { settle(open: true) })
      .sensoryFeedback(.impact(weight: .light), trigger: pull == 1) { _, out in out }
      .animation(.smooth, value: busy)
      .task(id: busy == nil) {
        withAnimation(.smooth) { telling = busy != nil }
        try? await Task.sleep(for: .seconds(4))
        withAnimation(.smooth) { telling = false }
      }
      .task(id: hidden) {
        guard !known, !hidden else { return }
        try? await Task.sleep(for: .seconds(1.2))
        withAnimation(.smooth) { hinting = !known }
        try? await Task.sleep(for: .seconds(6))
        withAnimation(.smooth) { hinting = false }
      }
  }

  private var handle: some View {
    let shape = RoundedRectangle(cornerRadius: mix(Self.rest / 2, 28), style: .continuous)
    return ZStack(alignment: .leading) {
      // Not there at all while it's closed. Hiding it isn't enough: it's modal, and would still keep VoiceOver from the app.
      if pull > 0 {
        menu.fixedSize(horizontal: false, vertical: true).frame(width: Self.width)
          .onGeometryChange(for: CGSize.self) { $0.size } action: { full = $0 }
          .opacity(max(0, pull * 1.6 - 0.6))
          .allowsHitTesting(pull == 1).accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
      }
    }
    .frame(width: mix(Self.rest, full.width), height: mix(tall, full.height), alignment: .leading)
    .clipShape(shape)
    .glassEffect(.regular, in: shape)
    .overlay {
      Group {
        if busy == nil, show == nil { shape.fill(Color(uiColor: .systemGray)) }
        else if busy == nil || reduceMotion { shape.fill(tint) }
        else { shape.fill(tint).phaseAnimator([1, 0.25]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.9) } }
      }.opacity(1 - pull * 6).allowsHitTesting(false)
    }
    .padding(.trailing, mix(3, 10))
    .gesture(DragGesture(minimumDistance: 8).onChanged { move(by: -$0.translation.width, from: 1) }.onEnded { settle(-$0.predictedEndTranslation.width, from: 1) }, isEnabled: pull == 1 || pull > 0 && dragging)
    .overlay(alignment: .trailing) {
      if pull == 0 {
        // Touches go through to the app, so that a scroll can start here. `EdgePull` and `EdgeTap` see them on the way.
        Color.clear.frame(width: 16, height: 64).allowsHitTesting(false)
          .accessibilityElement().accessibilityAction { settle(open: true) }
          .accessibilityLabel(busy.map { "wheel.ai menu. Changing: \($0)" } ?? "wheel.ai menu").accessibilityAddTraits(.isButton)
          .accessibilityIdentifier("edge-menu")
      }
    }
  }

  @State private var dragging = false

  private var menu: some View {
    VStack(spacing: 0) {
      ForEach(items) { item in
        if item.away { Divider().padding(.horizontal, 18).padding(.vertical, 6) }
        Button { press(item) } label: {
          HStack(spacing: 14) {
            Image(systemName: item.symbol).frame(width: 26)
            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 18).frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(Dimming())
      }
    }
    .padding(.vertical, 8).foregroundStyle(.primary)
    .accessibilityAction(.escape) { settle(open: false) }
  }

  private func hint(_ words: String) -> some View {
    Text(words).font(.subheadline).contentTransition(.opacity).padding(.horizontal, 14).padding(.vertical, 9)
      .glassEffect(.regular, in: .capsule)
      .transition(.opacity.combined(with: .offset(x: 12))).accessibilityHidden(true)
  }

  /// Pressing it shows what's waiting, and pushing it back into the edge puts it off.
  private func note(_ words: String) -> some View {
    Button { put(away: true); show?() } label: {
      HStack(spacing: 12) {
        Text(words).multilineTextAlignment(.leading).lineLimit(4).fixedSize(horizontal: false, vertical: true)
        if show != nil { Text("Show").fontWeight(.semibold).padding(.horizontal, 14).padding(.vertical, 8).background(.fill.secondary, in: .capsule) }
      }
      .font(.subheadline).padding(.leading, 18).padding(.trailing, show == nil ? 18 : 10).padding(.vertical, 12)
    }
    // Clear glass is hard to read over an app's own big words.
    .buttonStyle(.plain).glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.6)).interactive(), in: .rect(cornerRadius: 24, style: .continuous))
    .frame(maxWidth: 310, alignment: .trailing).offset(x: pushed)
    .highPriorityGesture(DragGesture(minimumDistance: 8).onChanged { pushed = max(0, $0.translation.width) }.onEnded { put(away: $0.predictedEndTranslation.width > 90) })
    .transition(.opacity.combined(with: .offset(x: 12)))
    .task(id: words) {
      AccessibilityNotification.Announcement(words).post()
      try? await Task.sleep(for: .seconds(show == nil ? 8 : 14))
      if !Task.isCancelled { put(away: true) }
    }
  }

  private func put(away: Bool) {
    withAnimation(.smooth(duration: 0.3)) { if away { news = nil } else { pushed = 0 } } completion: { pushed = 0 }
  }

  private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * pull }

  /// Follows the finger, and drags its feet past the end.
  private func move(by distance: CGFloat, from start: CGFloat = 0) {
    dragging = true
    let to = start + distance / (Self.width * 0.8)
    pull = to > 1 ? 1 + (to - 1) * 0.08 : max(0.001, to)
  }

  private func press(_ item: Item) {
    guard item.atOnce else { settle(open: false); return item.action() }
    pull = 0
    Task { try? await Task.sleep(for: .milliseconds(30)); item.action() }
  }

  private func settle(_ predicted: CGFloat, from start: CGFloat = 0) { settle(open: start + predicted / Self.width > 0.4) }

  private func settle(open: Bool) {
    dragging = false
    if open { known = true; hinting = false; news = nil }
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.34, bounce: open ? 0.22 : 0)) { pull = open ? 1 : 0 }
  }
}

/// A pull that starts at the right edge of the screen, near the handle. The rest of the edge stays the app's.
private struct EdgePull: UIGestureRecognizerRepresentable {
  let on: Bool
  let moved: (CGFloat) -> Void
  let ended: (CGFloat) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Near { Near(width: 22, reach: 90) }
  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }
  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { if pan.state == .possible { pan.isEnabled = on } }
  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    let distance = -pan.translation(in: pan.view).x
    switch pan.state {
    case .began, .changed: moved(distance)
    case .ended: ended(distance - pan.velocity(in: pan.view).x * 0.2)
    case .cancelled, .failed: ended(0)
    default: break
    }
  }
}

private struct EdgeTap: UIGestureRecognizerRepresentable {
  let on: Bool
  let tapped: () -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Near { Near(width: 16, reach: 32) }
  func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
    let tap = UITapGestureRecognizer()
    tap.delegate = context.coordinator
    return tap
  }
  func updateUIGestureRecognizer(_ tap: UITapGestureRecognizer, context: Context) { tap.isEnabled = on }
  func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) { if tap.state == .ended { tapped() } }
}

/// Takes only touches that start by the handle, and goes ahead of whatever the app has there.
private final class Near: NSObject, UIGestureRecognizerDelegate {
  /// From the edge, and up or down from the middle.
  let width, reach: CGFloat
  init(width: CGFloat, reach: CGFloat) { self.width = width; self.reach = reach }

  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard let window = touch.window else { return false }
    let place = touch.location(in: window), screen = window.bounds
    return place.x > screen.maxX - width && abs(place.y - screen.midY) < reach
  }
  func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    guard let speed = (gesture as? UIPanGestureRecognizer)?.velocity(in: gesture.view) else { return true }
    return speed.x < 0 && abs(speed.x) > abs(speed.y)
  }
  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
}
