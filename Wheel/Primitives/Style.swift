import SwiftUI

/// The colors someone can glaze a pot, and an app, by hand. They read well on white, on black and under white text.
nonisolated struct Glaze: Identifiable, Sendable {
  let name: String, light: Int, dark: Int
  var id: String { name }
  static let all = [
    Glaze(name: "Indigo", light: 0x524ED1, dark: 0x736FE3), Glaze(name: "Jade", light: 0x287965, dark: 0x358B73), Glaze(name: "Ocean", light: 0x226CB0, dark: 0x3681C4),
    Glaze(name: "Plum", light: 0x95466B, dark: 0xB86188), Glaze(name: "Ochre", light: 0xAC5427, dark: 0xBD6538), Glaze(name: "Iron", light: 0x40444D, dark: 0x797E88),
  ]
  var color: Color { Color(uiColor: UIColor { UIColor(Palette.rgb($0.userInterfaceStyle == .dark ? dark : light)) }) }
}

nonisolated enum Palette {
  /// System colors in lower case, glazes with a capital.
  static let names: [String: Color] = system.merging(Glaze.all.map { ($0.name, $0.color) }) { $1 }
  private static let system: [String: Color] = [
    "red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "mint": .mint, "teal": .teal, "cyan": .cyan,
    "blue": .blue, "indigo": .indigo, "purple": .purple, "pink": .pink, "brown": .brown, "gray": .gray,
    "white": .white, "black": .black, "clear": .clear, "primary": .primary, "secondary": .secondary,
    "tertiary": Color(uiColor: .tertiaryLabel), "tint": .accentColor,
    "background": Color(uiColor: .systemBackground), "card": Color(uiColor: .secondarySystemGroupedBackground),
    "fill": Color(uiColor: .tertiarySystemFill),
  ]

  /// "blue", "blue/20" for 20% opacity, "#RRGGBB", or { light, dark }.
  static func color(_ value: JSON?, tint: Color = .accentColor, theme: Theme? = nil) -> Color? {
    if let light = value?["light"], let dark = value?["dark"], let light = color(light, tint: tint, theme: theme), let dark = color(dark, tint: tint, theme: theme) {
      return Color(uiColor: UIColor { UIColor($0.userInterfaceStyle == .dark ? dark : light) })
    }
    guard case .string(let text)? = value else { return nil }
    let parts = text.split(separator: "/")
    guard let name = parts.first else { return nil }
    let base: Color? = name == "tint" ? tint : name.hasPrefix("#") ? hex(name.dropFirst()) : theme?.color(String(name)) ?? names[String(name)]
    guard parts.count == 2, let percent = Double(parts[1]) else { return base }
    return base?.opacity(percent / 100)
  }

  private static func hex(_ digits: Substring) -> Color? { number(digits).map(rgb) }
  private static func number(_ digits: Substring) -> Int? {
    let full = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
    return full.count == 6 ? Int(full, radix: 16) : nil
  }

  /// An app's main color, by name or as "#RRGGBB". The agent picks one shade, so it's shifted where it would be
  /// hard to see: darker in light mode, lighter in dark mode.
  static func tint(_ name: String) -> Color? {
    guard name.hasPrefix("#") else { return names[name] }
    guard let base = number(name.dropFirst()) else { return nil }
    func shifted(_ scheme: ColorScheme) -> UIColor {
      let ground = scheme == .dark ? rgb(0x1C1C1E) : .white, edge = scheme == .dark ? Color.white : .black
      let mixed = stride(from: 0.0, through: 1, by: 0.05).lazy.map { rgb(base).mix(with: edge, by: $0) }.first { contrast($0, ground, scheme) >= 3 }
      return UIColor(Color(resolve(mixed ?? edge, scheme)))
    }
    let light = shifted(.light), dark = shifted(.dark)
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
  }

  /// White for words on a filled button, as iOS has it even on green, or black where white wouldn't show, as on yellow.
  static func label(on fill: Color) -> Color {
    let white = [ColorScheme.light, .dark].map { contrast(.white, fill, $0) >= 1.9 }
    return Color(uiColor: UIColor { white[$0.userInterfaceStyle == .dark ? 1 : 0] ? .white : .black })
  }

  static func resolve(_ color: Color, _ scheme: ColorScheme) -> Color.Resolved {
    var environment = EnvironmentValues()
    environment.colorScheme = scheme
    return color.resolve(in: environment)
  }
  /// How far apart two colors are in brightness, from 1 to 21. Text needs 4.5.
  static func contrast(_ a: Color, _ b: Color, _ scheme: ColorScheme) -> Double {
    let (a, b) = (resolve(a, scheme), resolve(b, scheme))
    func light(_ c: Color.Resolved) -> Double { 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue) }
    return (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05)
  }

  /// A named color as clay takes it, which is the same in light and dark.
  static func pigment(_ name: String?) -> SIMD3<Float> {
    let c = resolve(name.flatMap(tint) ?? Glaze.all[0].color, .light)
    return SIMD3(c.red, c.green, c.blue)
  }
  static func rgb(_ n: Int) -> Color { Color(red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255) }

  static func font(_ node: Node, default standard: Font = .body) -> Font {
    let weight = node.string("weight").flatMap { weights[$0] }
    let design: Font.Design? = switch node.string("design") { case "rounded": .rounded; case "mono": .monospaced; case "serif": .serif; case "plain": .default; default: nil }
    var font = standard
    if let points = node["size"], case .number(let size) = points { font = .system(size: size, weight: weight, design: design) }
    else if let style = node.string("style").flatMap({ styles[$0] }) { font = .system(style, design: design) }
    else if design != nil { font = .system(.body, design: design) }
    return weight.map { font.weight($0) } ?? font
  }

  static let weights: [String: Font.Weight] = ["light": .light, "regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy]
  static let styles: [String: Font.TextStyle] = [
    "largeTitle": .largeTitle, "title": .title, "title2": .title2, "title3": .title3, "headline": .headline, "body": .body,
    "callout": .callout, "subheadline": .subheadline, "footnote": .footnote, "caption": .caption,
  ]

  static func horizontal(_ name: String?) -> HorizontalAlignment { name == "center" ? .center : name == "trailing" ? .trailing : .leading }
  static func vertical(_ name: String?) -> VerticalAlignment { name == "top" ? .top : name == "bottom" ? .bottom : name == "baseline" ? .firstTextBaseline : .center }
  static func frame(_ name: String?) -> Alignment {
    switch name { case "leading": .leading; case "trailing": .trailing; case "top": .top; case "bottom": .bottom; default: .center }
  }
}

/// The props every element accepts.
struct Styled: ViewModifier {
  let node: Node
  @Environment(MiniApp.self) private var app

  func body(content: Content) -> some View {
    let background = app.color(node["bg"])
    content
      .modifier(Padded(value: node["padding"]))
      .frame(width: node.points("width"), height: node.points("height"), alignment: Palette.frame(node.string("align")))
      .frame(maxWidth: node.flag("grow") ? .infinity : nil, alignment: Palette.frame(node.string("align")))
      .background { if let background { RoundedRectangle(cornerRadius: node.number("radius") ?? 0, style: .continuous).fill(background) } }
      .clipShape(RoundedRectangle(cornerRadius: node.number("radius") ?? 0, style: .continuous), isEnabled: node["radius"] != nil)
      .opacity(node.number("opacity") ?? 1)
      .modifier(Pressable(node: node))
  }
}

private struct Padded: ViewModifier {
  let value: JSON?
  func body(content: Content) -> some View {
    if let sides = value?.array, sides.count == 2 {
      content.padding(.vertical, sides[0].number ?? 0).padding(.horizontal, sides[1].number ?? 0)
    } else if case .bool(true)? = value { content.padding() }
    else { content.padding(value?.number ?? 0) }
  }
}

/// Taps, long presses and context menus on things that aren't already controls.
private struct Pressable: ViewModifier {
  let node: Node
  @Environment(MiniApp.self) private var app

  func body(content: Content) -> some View {
    let ownsTap = ["Button", "Row", "Link", "Canvas", "Menu"].contains(node.kind)
    let base = content.contextMenu(node.slots["menu"].map { items in ContextMenu { ForEach(items) { NodeView(node: $0) } } })
    if node.handles("tap") && !ownsTap {
      Button { app.send(node, "tap") } label: { base.contentShape(.rect) }.buttonStyle(Dimming())
    } else if node.handles("hold") {
      base.onLongPressGesture { app.send(node, "hold") }
    } else { base }
  }
}

struct Dimming: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? 0.6 : 1).scaleEffect(configuration.isPressed ? 0.98 : 1).animation(.snappy(duration: 0.2), value: configuration.isPressed)
  }
}

extension View {
  @ViewBuilder func clipShape(_ shape: some Shape, isEnabled: Bool) -> some View {
    if isEnabled { clipShape(shape) } else { self }
  }
}
