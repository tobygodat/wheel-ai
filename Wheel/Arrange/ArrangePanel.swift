import SwiftUI

/// What can be set by hand: the app's name, color and icon, or whatever part is picked.
struct ArrangePanel: View {
  let app: MiniApp
  let name: String
  let symbol: String
  /// The app's color now, and the one the agent chose.
  let color: String, original: String
  let choice: IconChoice
  var picture: UIImage?
  let makeIcon: () -> Void
  let ask: (String) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let found = picked
    VStack(spacing: 14) {
      if let (part, siblings) = found { PartPanel(app: app, part: part, siblings: siblings, ask: ask).id(part.string("part")) } else { whole }
    }
    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
    .frame(maxWidth: .infinity, minHeight: 132, alignment: .top)
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .overlay(alignment: .top) { Divider() }
    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: app.picked)
  }

  private var whole: some View {
    VStack(spacing: 12) {
      HStack(spacing: 12) {
        Button(action: makeIcon) { IconArt(symbol: symbol, tint: Palette.tint(color) ?? .gray, choice: choice, picture: picture).frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 10, style: .continuous)) }
          .buttonStyle(Dimming()).accessibilityLabel("Change app icon")
        TitleField(prompt: "Name", title: name, font: .title3.weight(.semibold)) { new in app.arrange { $0.name = Arrangement.swap($0.name, shown: name, to: new) } }
        if app.arrangement != Arrangement() { Button("Reset") { withAnimation(.snappy) { app.arrange { $0 = Arrangement() } } }.font(.subheadline).tint(.secondary) }
      }
      HStack(spacing: 0) {
        ForEach([original] + Glaze.all.map(\.name), id: \.self) { choice in
          if choice == original || choice != Glaze.all.first(where: { $0.name == original })?.name {
            Swatch(name: choice.hasPrefix("#") ? "Original" : choice.capitalized, color: Palette.tint(choice) ?? .gray, picked: choice == color) { app.arrange { $0.color = Arrangement.swap($0.color, shown: color, to: choice) } }.frame(maxWidth: .infinity)
          }
        }
      }
      Text(app.isSketch ? "Tap any part to change it. The numbers are only samples." : "Tap any part to change it.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
  }

  /// The picked part and the names of the ones it can trade places with.
  private var picked: (Node, [String])? {
    guard let name = app.picked, let tree = app.tree else { return nil }
    let screens = (tree.kind == "Tabs" ? tree.kids.flatMap(\.kids) : [tree]) + app.screens.values
    for screen in screens {
      if let part = screen.kids.first(where: { $0.string("part") == name && $0.kind != "Sheet" }) { return (part, zip(screen.kids, Arrangement.keys(of: screen)).compactMap { $0.1 == nil ? nil : $0.0.string("part") }) }
      if let part = screen.slots["bottom"]?.first(where: { $0.string("part") == name }) { return (part, []) }
    }
    return nil
  }
}

private struct PartPanel: View {
  let app: MiniApp
  let part: Node
  let siblings: [String]
  let ask: (String) -> Void
  @State private var wish = ""
  @State private var asked = false
  @FocusState private var typing: Bool

  /// Things whose words are a title. Anywhere else they're more likely to be data.
  private static let titled: Set<String> = ["Section", "Card", "Button", "Toggle", "Stepper", "Slider", "Picker", "DatePicker", "Row", "Link", "Menu"]

  var body: some View {
    let name = part.string("part") ?? "", place = siblings.firstIndex(of: name), settings = app.arrangement.parts[name]
    HStack(spacing: 4) {
      Button("Back to the whole app", systemImage: "chevron.left") { app.picked = nil }.labelStyle(.iconOnly).font(.body.weight(.semibold)).frame(width: 26, height: 36, alignment: .leading).contentShape(.rect).tint(.secondary)
      if Self.titled.contains(part.kind), part.string("text") != nil {
        TitleField(prompt: name.contains("|") ? "Title" : name, title: part.string("text") ?? "", font: .headline) { app.rename(part, $0) }
      } else { Text(Arrangement.label(part)).font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
      if let place, siblings.count > 1 {
        tool("Move up", "arrow.up") { app.arrange { $0.move(name, to: place - 1, among: siblings) } }.disabled(place == 0)
        tool("Move down", "arrow.down") { app.arrange { $0.move(name, to: place + 1, among: siblings) } }.disabled(place == siblings.count - 1)
      }
      tool(part.isHidden ? "Show" : "Hide", part.isHidden ? "eye.slash" : "eye") { app.arrange { $0.parts[name, default: .init()].hidden = part.isHidden ? nil : true } }
    }
    if !part.isHidden { knobs(name, settings) }
    if let link = part.links.first(where: { ($0.string("text") ?? "") != "" }) {
      Button { app.open(link) } label: { HStack { Text("Open \(link.string("text") ?? "")").lineLimit(1); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }.contentShape(.rect) }.font(.subheadline).tint(app.tint)
    }
    HStack(spacing: 8) {
      TextField(asked ? "Added. Anything else?" : "Ask for a change here", text: $wish).focused($typing).submitLabel(.send).onSubmit(send)
      Button("Send", systemImage: "arrow.up.circle.fill", action: send).labelStyle(.iconOnly).font(.title2).tint(.primary).disabled(wish.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 40).background(Color(uiColor: .tertiarySystemFill), in: .capsule)
  }

  private func send() {
    let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    ask("In \"\(Arrangement.label(part))\": \(text)")
    wish = ""
    asked = true
    typing = false
  }

  private func tool(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
    Button(name, systemImage: symbol) { withAnimation(.snappy) { action() } }.labelStyle(.iconOnly).font(.body.weight(.medium)).frame(width: 40, height: 36).contentShape(.rect).tint(.primary)
  }

  /// A setting only shows up when it's clear what it would change: one chart, one ring, one button or one picker.
  @ViewBuilder private func knobs(_ name: String, _ settings: Arrangement.Part?) -> some View {
    let all = part.everything
    if let chart = only("Chart", all) {
      HStack(spacing: 10) {
        if !["pie", "point"].contains(chart.string("type") ?? "bar") { choice("Kind", chart.string("type") ?? "bar", [("Line", "line"), ("Bar", "bar"), ("Area", "area")]) { $0.chart = $1 } }
        choice("Size", settings?.size ?? 1, [("S", 0.7), ("M", 1), ("L", 1.4)]) { $0.size = $1 == 1 ? nil : $1 }
      }
    }
    if only("Ring", all) != nil { choice("Size", settings?.size ?? 1, [("Small", 0.7), ("Medium", 1), ("Large", 1.25)]) { $0.size = $1 == 1 ? nil : $1 } }
    if let button = only("Button", all), !button.flag("iconOnly") { choice("Style", button.string("style") ?? "text", [("Filled", "main"), ("Tinted", "soft"), ("Plain", "text")]) { $0.button = $1 } }
    if let picker = only("Picker", all), let options = picker["options"]?.array {
      let styles = [("Menu", "menu"), ("Segments", "segments"), ("Wheel", "wheel")].filter { $0.1 != "segments" || options.count <= 5 }
      choice("Style", picker.string("style") ?? "menu", styles) { $0.picker = $1 }
    }
  }

  private func only(_ kind: String, _ all: [Node]) -> Node? {
    let found = all.filter { $0.kind == kind }
    return found.count == 1 ? found[0] : nil
  }

  private func choice<T: Hashable>(_ label: String, _ now: T, _ options: [(String, T)], _ set: @escaping (inout Arrangement.Part, T) -> Void) -> some View {
    let name = part.string("part") ?? ""
    return Picker(label, selection: Binding { now } set: { new in withAnimation(.snappy) { app.arrange { set(&$0.parts[name, default: .init()], new) } } }) {
      ForEach(options, id: \.1) { Text($0.0).tag($0.1) }
    }.pickerStyle(.segmented)
  }
}

/// Text you can tap and type over. It counts once you're done, not on every letter.
private struct TitleField: View {
  let prompt: String
  let title: String
  let font: Font
  let set: (String) -> Void
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField(prompt, text: $text).font(font).focused($focused).submitLabel(.done).padding(.trailing, focused ? 0 : 26)
      .onAppear { text = title }
      .onChange(of: title) { text = title }
      .onChange(of: focused) { if !focused { finish() } }
      .onDisappear(perform: finish)
      .overlay(alignment: .trailing) { if !focused { Image(systemName: "pencil").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true).allowsHitTesting(false) } }
      .frame(maxWidth: .infinity)
  }

  private func finish() {
    let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if new != title { set(new) }
  }
}

nonisolated extension Node {
  /// This element and everything drawn inside it.
  fileprivate var everything: [Node] { [self] + kids.flatMap(\.everything) }
}
