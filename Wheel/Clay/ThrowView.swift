import SwiftUI

/// Throwing a pot: shape it, glaze it, fire it. What comes out is the app's icon.
struct ThrowView: View {
  @Bindable var potter: Potter
  /// What the app is called, once that's known.
  var name: String?
  /// Called with the pot when it's fired, and with nil to go back to a plain icon.
  let fired: (Pot?) -> Void
  /// Called when a glaze is picked, which is also the app's color.
  let glazed: (String) -> Void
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
    case .fired: name.map { "This is the icon for \($0) now." } ?? "This will be the app's icon."
    }
  }

  @ViewBuilder private var controls: some View {
    VStack(spacing: 14) {
      if potter.step == .glaze {
        HStack(spacing: 14) {
          ForEach(Glaze.all) { glaze in Swatch(name: glaze.name, color: glaze.color, picked: potter.glaze == glaze.name) { potter.glaze = glaze.name; glazed(glaze.name) } }
        }
      }
      HStack(spacing: 10) {
        switch potter.step {
        case .shape:
          Button("Pull Up", systemImage: "arrow.up") { potter.pullUp() }.buttonStyle(.bordered)
          Button("Glaze") { potter.turn(to: .glaze); glazed(potter.glaze) }.buttonStyle(.borderedProminent)
        case .glaze:
          Button("Back to Clay") { potter.turn(to: .shape) }.buttonStyle(.bordered)
          Button("Fire It") { potter.turn(to: .fired); fired(potter.finished) }.buttonStyle(.borderedProminent)
        case .fired:
          Button("Start Over") { potter.startOver() }.buttonStyle(.bordered)
          Button("Change Glaze") { potter.turn(to: .glaze) }.buttonStyle(.bordered)
        }
      }
      .buttonSizing(.flexible).controlSize(.large).tint(Palette.names[potter.glaze])
      if potter.step == .fired { Button("Use the Plain Icon Instead") { potter.turn(to: .glaze); fired(nil) }.font(.subheadline).tint(.secondary) }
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
