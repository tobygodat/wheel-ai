import SwiftUI

/// Throwing a pot: shape it, glaze it, fire it. Apply it when you're happy with it.
struct ThrowView: View {
  @Bindable var potter: Potter
  /// Only applying the finished piece changes the icon and the app's tint.
  let apply: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(spacing: 0) {
      Spacer(minLength: 0)
      ClayView(potter: potter).aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(potter.step == .shape ? "Clay on the wheel" : potter.step == .glaze ? "Pot, ready to glaze" : "Fired pot")
        .accessibilityActions { if potter.step == .shape { Button("Pull up") { potter.pullUp() } } }
      Text(hint).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(minHeight: 40, alignment: .top).padding(.horizontal, 32)
      Spacer(minLength: 0)
      controls.padding(.horizontal, 16).padding(.bottom, 12)
    }
    .animation(reduceMotion ? nil : .snappy, value: potter.step)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Undo", systemImage: "arrow.uturn.backward") { potter.undo() }.disabled(!potter.canUndo || potter.step == .fired)
      }
    }
  }

  private var hint: String {
    switch potter.step {
    case .shape: potter.worked ? "Drag up for height, in or out for width." : "Put a finger on the clay and pull up."
    case .glaze: "Pick a glaze. Drag across the pot to leave a white band."
    case .fired: "Use this pot as your icon and its glaze as the app color."
    }
  }

  @ViewBuilder private var controls: some View {
    VStack(spacing: 14) {
      if potter.step == .shape {
        options(Pot.Form.allCases, action: potter.shape)
      }
      if potter.step == .glaze {
        options(Pot.Pattern.allCases, action: potter.decorate)
        HStack(spacing: 8) {
          ForEach(Glaze.all) { glaze in Swatch(name: glaze.name, color: glaze.color, picked: potter.glaze == glaze.name) { potter.glaze = glaze.name } }
        }
      }
      HStack(spacing: 10) {
        switch potter.step {
        case .shape:
          Button("Pull Up", systemImage: "arrow.up") { potter.pullUp() }.buttonStyle(.bordered)
          Button("Glaze") { potter.turn(to: .glaze) }.buttonStyle(.borderedProminent)
        case .glaze:
          Button("Back to Clay") { potter.turn(to: .shape) }.buttonStyle(.bordered)
          Button("Fire It") { potter.turn(to: .fired) }.buttonStyle(.borderedProminent)
        case .fired:
          Button("Edit Glaze") { potter.turn(to: .glaze) }.buttonStyle(.bordered)
          Button("Use as Icon", action: apply).buttonStyle(.borderedProminent)
        }
      }
      .buttonSizing(.flexible).controlSize(.large).tint(Palette.names[potter.glaze])
      if potter.step == .fired {
        Button("Start Over") { potter.startOver() }.font(.subheadline).tint(.secondary).frame(minHeight: 44)
      }
    }
  }

  private func options<T: RawRepresentable & Hashable>(_ options: [T], action: @escaping (T) -> Void) -> some View where T.RawValue == String {
    HStack(spacing: 8) {
      ForEach(options, id: \.self) { option in
        Button(option.rawValue.capitalized) { action(option) }
          .buttonStyle(.bordered).buttonSizing(.flexible).controlSize(.regular)
          .tint(.primary).frame(minHeight: 44)
      }
    }
  }
}

/// A round dab of color to pick.
struct Swatch: View {
  let name: String
  let color: Color
  let picked: Bool
  let pick: () -> Void
  var body: some View {
    Button(action: pick) {
      Circle().fill(color).padding(picked ? 5 : 2).overlay { Circle().strokeBorder(picked ? color : .clear, lineWidth: 2.5) }
        .frame(width: 38, height: 38).frame(minWidth: 40, minHeight: 44).contentShape(.rect)
    }
    .buttonStyle(Dimming()).accessibilityLabel(name).accessibilityAddTraits(picked ? .isSelected : [])
    .animation(.snappy(duration: 0.2), value: picked)
  }
}
