import MetalKit
import SwiftUI

/// Someone's hands on the wheel: the pot they're working on, what they did before, and how the wheel is turning.
@Observable final class Potter {
  private(set) var step = Pot.Step.shape
  private(set) var canUndo = false
  /// True once they have touched the clay at all.
  private(set) var worked = false
  var glaze: String { didSet { look.glaze = Palette.pigment(glaze); wake() } }

  @ObservationIgnored private(set) var pot: Pot
  @ObservationIgnored private var past: [Pot] = []
  /// Where the pot is heading, when a button moved it.
  @ObservationIgnored private var move: (from: Pot, to: Pot, began: Double)?
  @ObservationIgnored fileprivate var look = Kiln.Look(angle: 0.7)
  @ObservationIgnored private var speed: Float = 0
  @ObservationIgnored private var last: Double?
  @ObservationIgnored private var hand: (at: Float?, x: Float, y: Float, side: Float)?
  @ObservationIgnored private var felt: Float = 0
  @ObservationIgnored private let touch = UIImpactFeedbackGenerator(style: .soft)
  /// With Reduce Motion on, the wheel stands still and changes land at once.
  @ObservationIgnored var still = false { didSet { wake() } }
  /// Asks the view for a frame when nothing is moving by itself.
  @ObservationIgnored fileprivate var wake: () -> Void = {}

  init(pot: Pot? = nil, glaze: String? = nil) {
    self.pot = pot ?? .thrown(0)
    self.glaze = glaze ?? Glaze.all[0].name
    look.glaze = Palette.pigment(self.glaze)
    if let pot { step = pot.step; worked = true; settle() }
  }

  // MARK: Hands

  /// A finger at a point on the stage, counted from the middle and from the top.
  func press(x: Float, y: Float) {
    guard step != .fired else { return }
    if hand == nil { settleMove() }
    var hand = hand ?? (nil, x, y, 1)
    guard var at = hand.at else {
      // Fingers often land beside the clay. They take hold when they get to it.
      let at = pot.touched(x: x, y: y) ?? (step == .shape ? pot.beside(x: x, y: y) : nil)
      self.hand = (at, x, y, x < 0 ? -1 : 1)
      guard let at else { return }
      remember()
      worked = true
      touch.prepare()
      if step == .glaze { pot.brush(from: at, to: at); touch.impactOccurred(intensity: 0.5); wake() }
      return
    }
    let dx = x - hand.x, dy = y - hand.y, length = hypot(dx, dy)
    guard length > 0 else { return }
    if step == .glaze {
      guard let next = pot.touched(x: x, y: y) else { return }
      pot.brush(from: at, to: next)
      at = next
    } else {
      // Near the middle a sideways push goes across the pot, so it moves the wall less.
      let grip = min(1, abs(x) / (pot.radii[Int(at * Float(Pot.last))] * 0.4)) * hand.side
      let parts = max(1, Int((length / 3).rounded(.up)))
      for _ in 0..<parts { at = pot.press(out: dx * grip / Float(parts), down: dy / Float(parts), at: at) }
    }
    hand.at = at; hand.x = x; hand.y = y
    self.hand = hand
    felt += length
    if felt > 16 { felt = 0; touch.impactOccurred(intensity: 0.35) }
    wake()
  }

  func release() { hand = nil }

  func pullUp() {
    settleMove()
    remember()
    worked = true
    var next = pot
    next.pullUp()
    go(to: next)
    touch.impactOccurred(intensity: 0.7)
  }

  func shape(_ form: Pot.Form) {
    settleMove()
    remember()
    worked = true
    var next = Pot.shaped(form)
    next.bands = pot.bands
    go(to: next)
    touch.impactOccurred(intensity: 0.7)
  }

  func decorate(_ pattern: Pot.Pattern) {
    settleMove()
    remember()
    worked = true
    pot.decorate(pattern)
    wake()
    touch.impactOccurred(intensity: 0.5)
  }

  func undo() {
    settleMove()
    guard let before = past.popLast() else { return }
    canUndo = !past.isEmpty
    go(to: before)
  }

  func startOver() {
    settleMove()
    remember()
    go(to: .thrown(0))
    turn(to: .shape)
  }

  func turn(to next: Pot.Step) {
    settleMove()
    // A lump can't hold anything. It opens on its way to the glaze.
    if next != .shape, pot.open < 0.9 { var open = pot; open.pullUp(); go(to: open) }
    step = next
    pot.step = next
    move?.to.step = next
    if next == .fired { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    if still { settle() }
    wake()
  }

  private func remember() {
    past.append(pot)
    if past.count > 60 { past.removeFirst() }
    canUndo = true
  }

  private func go(to next: Pot) {
    var next = next
    next.step = step
    if still { pot = next; wake() } else { move = (pot, next, CACurrentMediaTime()) }
    wake()
  }

  /// The pot as it will be once it stops moving.
  var finished: Pot { move?.to ?? pot }

  private func settleMove() { if let move { pot = move.to; self.move = nil } }

  // MARK: The wheel

  private var goals: (coat: Float, fired: Float, lifted: Float, speed: Float) {
    switch step { case .shape: (0, 0, 0, 4.4); case .glaze: (1, 0, 0, 1.5); case .fired: (1, 1, 1, 0.45) }
  }

  private func settle() { let goal = goals; look.coat = goal.coat; look.fired = goal.fired; look.lifted = goal.lifted }

  /// Moves everything on to this moment.
  fileprivate func tick(_ now: Double) {
    let passed = Float(min(now - (last ?? now), 0.05)), goal = goals
    last = now
    if let move {
      let u = Float(min(1, (now - move.began) / 0.5)), eased = 1 - pow(1 - u, 3)
      pot = move.from.blended(to: move.to, eased)
      if u >= 1 { pot = move.to; self.move = nil }
    }
    guard !still else { return settle() }
    let pull = 1 - exp(-passed * 5)
    speed += (goal.speed - speed) * pull
    look.coat += (goal.coat - look.coat) * pull
    look.fired += (goal.fired - look.fired) * pull
    look.lifted += (goal.lifted - look.lifted) * pull
    look.angle = (look.angle + speed * passed).truncatingRemainder(dividingBy: 2 * .pi)
  }
}

/// The clay itself. It fills a square.
struct ClayView: UIViewRepresentable {
  let potter: Potter
  @Environment(\.accessibilityReduceMotion) private var still
  @Environment(\.colorScheme) private var scheme

  func makeCoordinator() -> Drawer { Drawer(potter) }

  func makeUIView(context: Context) -> MTKView {
    let view = Hands(potter: potter)
    view.device = Kiln.shared?.device
    view.delegate = context.coordinator
    view.colorPixelFormat = .bgra8Unorm
    view.depthStencilPixelFormat = .depth32Float
    view.sampleCount = Kiln.samples
    view.clearColor = MTLClearColorMake(0, 0, 0, 0)
    view.isOpaque = false
    view.backgroundColor = .clear
    view.preferredFramesPerSecond = 60
    potter.wake = { [weak view] in if view?.enableSetNeedsDisplay == true { view?.setNeedsDisplay() } }
    Task { await Kiln.shared?.warmUp(); view.setNeedsDisplay() }
    return view
  }

  func updateUIView(_ view: MTKView, context: Context) {
    view.enableSetNeedsDisplay = still
    view.isPaused = still
    if potter.still != still { potter.still = still }
    potter.look.room = scheme == .dark ? 0.5 : 1
    view.setNeedsDisplay()
  }

  final class Drawer: NSObject, MTKViewDelegate {
    private let potter: Potter
    init(_ potter: Potter) { self.potter = potter }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
      potter.tick(CACurrentMediaTime())
      guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
      Kiln.shared?.draw(potter.pot, potter.look, into: pass) { $0.present(drawable) }
    }
  }

  /// Takes touches straight from UIKit, because fast strokes need every point the screen saw.
  private final class Hands: MTKView {
    let potter: Potter
    init(potter: Potter) { self.potter = potter; super.init(frame: .zero, device: nil) }
    required init(coder: NSCoder) { fatalError() }

    private func press(_ touch: UITouch) {
      let p = touch.location(in: self), scale = CGFloat(Stage.size) / bounds.width
      potter.press(x: Float(p.x * scale) - Stage.size / 2, y: Float(p.y * scale))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { if let touch = touches.first { press(touch) } }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let touch = touches.first else { return }
      for one in event?.coalescedTouches(for: touch) ?? [touch] { press(one) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { potter.release() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { potter.release() }
    /// A sheet would otherwise take an upward stroke for a swipe on itself.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool { !(gesture is UIPanGestureRecognizer) }
  }
}
