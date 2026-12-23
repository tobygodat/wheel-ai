import SwiftUI
import UIKit

/// The app's own colors and lettering, for its native screens and its pages alike. Anything left out stays the system's.
nonisolated struct Theme: Equatable, Sendable {
  var background: JSON?, card: JSON?, text: JSON?
  /// "rounded", "serif" or "mono".
  var font: String?
  /// "light" or "dark" for an app that only has the one look.
  var mode: String?

  init() {}
  init(_ json: JSON?) {
    background = json?["background"]; card = json?["card"]; text = json?["text"]
    font = json?["font"]?.string; mode = json?["mode"]?.string
  }

  var scheme: ColorScheme? { mode == "dark" ? .dark : mode == "light" ? .light : nil }
  var design: Font.Design? { switch font { case "rounded": .rounded; case "mono": .monospaced; case "serif": .serif; default: nil } }
  var uiDesign: UIFontDescriptor.SystemDesign { switch font { case "rounded": .rounded; case "mono": .monospaced; case "serif": .serif; default: .default } }
  /// Whether the titles at the top of its screens differ from the system's.
  var titled: Bool { design != nil || text != nil }

  func color(_ name: String) -> Color? {
    switch name {
    case "background": Palette.color(background)
    case "card": Palette.color(card)
    case "primary", "text": Palette.color(text)
    case "secondary": Palette.color(text)?.opacity(0.62)
    case "tertiary": Palette.color(text)?.opacity(0.36)
    default: nil
    }
  }

  // MARK: Pages

  /// The same colors as CSS variables.
  func css(tint: Color) -> [String: String] {
    let colors = ["--tint": tint, "--background": color("background") ?? Color(uiColor: .systemGroupedBackground),
                  "--card": color("card") ?? Color(uiColor: .secondarySystemGroupedBackground), "--text": color("text") ?? .primary]
    return colors.mapValues { "light-dark(\(Self.css($0, .light)), \(Self.css($0, .dark)))" }.merging(["--font": Self.families[font ?? ""] ?? "system-ui"]) { $1 }
  }
  private static let families = ["rounded": "ui-rounded, system-ui", "serif": "ui-serif, serif", "mono": "ui-monospace, monospace"]
  private static func css(_ color: Color, _ scheme: ColorScheme) -> String {
    let c = Palette.resolve(color, scheme)
    return "rgb(\([c.red, c.green, c.blue].map { String(Int((min(max($0, 0), 1) * 255).rounded())) }.joined(separator: " ")) / \(c.opacity.formatted(.number.precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US")))))"
  }

  // MARK: Checking

  /// Words nobody could read, such as black ones on a background that stays dark at night.
  var problems: [String] {
    guard background != nil || card != nil || text != nil else { return [] }
    let ink = color("text") ?? .primary, modes: [(String, ColorScheme)] = scheme.map { [($0 == .dark ? "dark" : "light", $0)] } ?? [("light", .light), ("dark", .dark)]
    return modes.flatMap { name, scheme in
      ["background", "card"].compactMap { place in
        let under = color(place) ?? Color(uiColor: place == "card" ? .secondarySystemGroupedBackground : .systemGroupedBackground)
        guard Palette.contrast(ink, under, scheme) < 4.5 else { return nil }
        return "The theme's text can't be read on its \(place) in \(name) mode. Give { light, dark } for each color, or set mode if the app only has one look."
      }
    }
  }
}
