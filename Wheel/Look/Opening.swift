import SwiftUI

/// The moment a new app opens. The picture of it that was in front grows until it fills the screen, and gives way to the real thing.
struct Opening: View {
  /// The waiting screen as it was, and where the app's picture was on it.
  struct Still: Identifiable {
    let id = UUID()
    let screen: UIImage
    var card: UIImage?
    var frame = CGRect.zero
  }

  /// Which of its pictures is in front right now, and where. Nothing draws from this, so it changes freely while they scroll.
  final class Front {
    var place: Int?
    var frame = CGRect.zero
  }

  let still: Still
  /// Whether the app underneath has something to show yet.
  let drawn: () -> Bool
  let done: () -> Void
  @State private var grown: CGFloat = 0
  @State private var gone: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { space in
      ZStack(alignment: .topLeading) {
        Image(uiImage: still.screen).resizable()
        if let card = still.card, !reduceMotion {
          Image(uiImage: card).resizable()
            .clipShape(.rect(cornerRadius: mix(30, space.size.height > space.size.width * 2 ? 55 : 0), style: .continuous))
            .frame(width: mix(still.frame.width, space.size.width), height: mix(still.frame.height, space.size.height))
            .offset(x: mix(still.frame.minX, 0), y: mix(still.frame.minY, 0))
        }
      }
      .scaleEffect(still.card == nil && !reduceMotion ? 1 + gone * 0.04 : 1)
    }
    .ignoresSafeArea().compositingGroup().opacity(1 - gone)
    // The picture has a clock of its own.
    .statusBarHidden(still.card != nil && !reduceMotion && gone == 0)
    // A second tap on the button that opened it shouldn't press something in the app.
    .contentShape(.rect).allowsHitTesting(gone == 0).accessibilityHidden(true)
    .task {
      if still.card != nil, !reduceMotion {
        withAnimation(.spring(duration: 0.46, bounce: 0)) { grown = 1 }
        try? await Task.sleep(for: .milliseconds(340))
      }
      for _ in 0..<65 where !drawn() { try? await Task.sleep(for: .milliseconds(40)) }
      withAnimation(.easeOut(duration: 0.28)) { gone = 1 } completion: { done() }
    }
  }

  private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * grown }
}
