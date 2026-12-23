import SwiftUI

/// Maps each kind of element to the SwiftUI view that shows it.
struct NodeView: View {
  let node: Node

  var body: some View {
    switch node.kind {
    // Rows style themselves, so padding and backgrounds land inside the cell.
    case "Row", "Link": RowView(node: node)
    case "Section": SectionView(node: node)
    case "Spacer": Spacer(minLength: node.number("min") ?? 0)
    case "Sheet": EmptyView()
    default: element.modifier(Styled(node: node))
    }
  }

  @ViewBuilder private var element: some View {
    switch node.kind {
    case "VStack": VStack(alignment: Palette.horizontal(node.string("align")), spacing: node.number("gap") ?? 8) { kids }
    case "HStack": HStack(alignment: Palette.vertical(node.string("valign")), spacing: node.number("gap") ?? 8) { kids }
    case "ZStack": ZStack { kids }
    case "Grid":
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: node.number("gap") ?? 12), count: max(1, Int(node.number("columns") ?? 2))), spacing: node.number("gap") ?? 12) { kids }
    case "Card": CardView(node: node)
    case "Screen": ScreenView(node: node)
    case "Tabs": TabsView(node: node)
    case "Text": TextView(node: node)
    case "Icon": SymbolView(node: node)
    case "Divider": Divider()
    case "Countdown": CountdownView(node: node)
    case "Progress": MeterView(node: node)
    case "Ring": RingView(node: node)
    case "Chart": ChartView(node: node)
    case "Canvas": CanvasView(node: node)
    case "Page": PageView(node: node)
    case "Button": ButtonView(node: node)
    case "Menu": MenuView(node: node)
    case "TextField", "TextArea": FieldView(node: node)
    case "Toggle": ToggleView(node: node)
    case "Slider": SliderView(node: node)
    case "Stepper": StepperView(node: node)
    case "Picker": PickerView(node: node)
    case "DatePicker": DateView(node: node)
    case "ColorPicker": ColorView(node: node)
    default: EmptyView()
    }
  }

  private var kids: some View { ForEach(node.kids) { NodeView(node: $0) } }
}

struct Kids: View {
  let nodes: [Node]
  init(_ nodes: [Node]) { self.nodes = nodes }
  var body: some View { ForEach(nodes) { NodeView(node: $0) } }
}

// MARK: Showing things

private struct TextView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let text = node.string("text") ?? ""
    Text(node.flag("markdown") ? (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text) : AttributedString(text))
      .font(Palette.font(node)).monospacedDigit()
      .foregroundStyle(app.color(node["color"]) ?? app.ink)
      .strikethrough(node.flag("strike"))
      .lineLimit(node.number("lines").map { Int($0) })
      .multilineTextAlignment(node.string("align") == "center" ? .center : node.string("align") == "trailing" ? .trailing : .leading)
      .contentTransition(.numericText())
  }
}

private struct SymbolView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    Image(systemName: node.string("symbol") ?? node.string("text") ?? "questionmark")
      .font(node["size"] == nil && node["style"] == nil ? .body : Palette.font(node))
      .foregroundStyle(app.color(node["color"]) ?? app.tint)
      .contentTransition(.symbolEffect(.replace))
      .accessibilityHidden(node.string("text") == nil)
  }
}

private struct CardView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    VStack(alignment: Palette.horizontal(node.string("align")), spacing: node.number("gap") ?? 8) {
      if let title = node.string("text") { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
      Kids(node.kids)
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: Palette.horizontal(node.string("align")), vertical: .center))
    .background(node["bg"] == nil ? app.card : .clear, in: .rect(cornerRadius: 22, style: .continuous))
  }
}

/// Counts to or from a moment in time without the app having to tick.
private struct CountdownView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let until = node.number("until").map { Date(timeIntervalSince1970: $0 / 1000) }
    let since = node.number("since").map { Date(timeIntervalSince1970: $0 / 1000) }
    Group {
      if let until { Text(timerInterval: min(.now, until)...until, countsDown: true) }
      else { Text(timerInterval: (since ?? .now)...Date.distantFuture, countsDown: false) }
    }
    .font(Palette.font(node)).monospacedDigit()
    .foregroundStyle(app.color(node["color"]) ?? app.ink)
    .multilineTextAlignment(.center)
  }
}

private struct MeterView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let color = app.color(node["color"]) ?? app.tint
    if let value = node.number("value") {
      ProgressView(value: min(max(value / (node.number("max") ?? 1), 0), 1)) { if let text = node.string("text") { Text(text).font(.subheadline) } }.tint(color)
    } else { ProgressView(node.string("text") ?? "").tint(color) }
  }
}

private struct RingView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let size = node.number("size") ?? 160, line = node.number("line") ?? size * 0.1
    let color = app.color(node["color"]) ?? app.tint
    let part = min(max((node.number("value") ?? 0) / (node.number("max") ?? 1), 0), 1), scale = node.number(Node.scaleMark) ?? 1
    ZStack {
      Circle().stroke(color.opacity(0.16), lineWidth: line)
      Circle().trim(from: 0, to: part).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
      VStack(spacing: 2) { Kids(node.kids) }
    }
    .padding(line / 2)
    .frame(width: size, height: size)
    // Resized by hand. What's in the middle was laid out for the ring's own size, so it all scales together.
    .scaleEffect(scale).frame(width: size * scale, height: size * scale)
    .animation(.smooth, value: part)
    .accessibilityElement(children: .combine)
    .accessibilityValue(Text(part, format: .percent.precision(.fractionLength(0))))
  }
}

// MARK: Lists

private struct SectionView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let removable = node.kids.contains { $0.handles("remove") }
    Section {
      ForEach(node.kids) { NodeView(node: $0).deleteDisabled(!$0.handles("remove")) }
        .onDelete(perform: removable ? { rows in for i in rows { app.send(node.kids[i], "remove") } } : nil)
        .onMove(perform: node.handles("move") ? { from, to in
          guard let first = from.first else { return }
          app.send(node, "move", .object(["from": .number(Double(first)), "to": .number(Double(to > first ? to - 1 : to))]))
        } : nil)
    } header: { label("text") } footer: { label("footer") }
  }

  /// The system already greys these out, unless the app has its own color for words.
  @ViewBuilder private func label(_ key: String) -> some View {
    if let text = node.string(key) { if app.theme.text == nil { Text(text) } else { Text(text).foregroundStyle(.secondary) } }
  }
}

struct RowView: View {
  let node: Node
  /// While arranging, a row is only a picture of itself.
  var inert = false
  @Environment(MiniApp.self) private var app

  var body: some View {
    let menu = node.slots["menu"], swipe = node.slots["swipe"]
    if inert {
      HStack(spacing: 12) { content.frame(maxWidth: .infinity, alignment: .leading); if node.kind == "Link" { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) } }
    } else {
      row
        .contextMenu(menu.map { items in ContextMenu { Kids(items) } })
        .swipeActions(edge: .leading) { if let swipe { Kids(swipe) } }
    }
  }

  @ViewBuilder private var row: some View {
    if node.kind == "Link" { NavigationLink(value: node.id) { content } }
    else if node.handles("tap") { Button { app.send(node, "tap") } label: { content.contentShape(.rect) }.tint(.primary) }
    else { content }
  }

  @ViewBuilder private var content: some View {
    let text = node.string("text"), detail = node.string("detail")
    HStack(spacing: 12) {
      if let symbol = node.string("symbol") {
        Image(systemName: symbol).foregroundStyle(app.color(node["color"]) ?? app.tint)
          .frame(width: 26).contentTransition(.symbolEffect(.replace))
      }
      if let text {
        VStack(alignment: .leading, spacing: 2) {
          Text(text).strikethrough(node.flag("strike")).foregroundStyle(node.flag("dim") || node.flag("strike") ? .secondary : .primary)
          if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      Kids(node.kids).multilineTextAlignment(text == nil ? .leading : .trailing)
      if let value = node.string("value") { Text(value).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText()) }
    }
  }
}

// MARK: Controls

private struct ButtonView: View {
  let node: Node
  @Environment(MiniApp.self) private var app

  var body: some View {
    let role: ButtonRole? = node.flag("destructive") ? .destructive : nil, tint = app.color(node["color"]) ?? (role == nil ? app.tint : .red)
    let button = Button(role: role) { app.send(node, "tap") } label: {
      if !node.kids.isEmpty { VStack { Kids(node.kids) } }
      else if let text = node.string("text"), let symbol = node.string("symbol") {
        if node.flag("iconOnly") { Label(text, systemImage: symbol).labelStyle(.iconOnly) } else { Label(text, systemImage: symbol) }
      } else if let symbol = node.string("symbol") { Image(systemName: symbol) }
      else { Text(node.string("text") ?? "").contentTransition(.numericText()) }
    }
    .tint(tint)
    .disabled(node.flag("disabled"))
    let wide: CGFloat? = node.flag("wide") ? .infinity : nil, style = node.string("style")
    let styled = Group {
      switch style {
      case "main": button.buttonStyle(.borderedProminent).buttonSizing(wide == nil ? .fitted : .flexible).controlSize(.large)
      case "soft": button.buttonStyle(.bordered).buttonSizing(wide == nil ? .fitted : .flexible).controlSize(.large)
      case "glass": button.buttonStyle(.glass).buttonSizing(wide == nil ? .fitted : .flexible).controlSize(.large)
      case "plain": button.buttonStyle(Dimming())
      default: button
      }
    }
    // The app's color for words would otherwise cover the color a button gives its own.
    if style == "plain" || style == "glass" || app.theme.text == nil && (style != "main" || node.flag("disabled")) { styled }
    else if node.flag("disabled") { styled.foregroundStyle(.tertiary) }
    else if style == "main" { styled.foregroundStyle(Palette.label(on: tint)) }
    else { styled.foregroundStyle(.tint) }
  }
}

private struct MenuView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    Menu { Kids(node.kids) } label: {
      if let symbol = node.string("symbol") { Label(node.string("text") ?? "More", systemImage: symbol).labelStyle(.iconOnly) } else { Text(node.string("text") ?? "More") }
    }.tint(app.tint)
  }
}

/// Keeps its own copy of the text so typing never waits on, or fights with, the app's code.
private struct FieldView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  @State private var text = ""
  @FocusState private var focused: Bool

  private var value: String { node["value"]?.string ?? "" }

  var body: some View {
    Group {
      if node.flag("secure") { SecureField(node.string("text") ?? "", text: $text) }
      else if node.kind == "TextArea" { TextField(node.string("text") ?? "", text: $text, axis: .vertical).lineLimit(Int(node.number("lines") ?? 3)...) }
      else { TextField(node.string("text") ?? "", text: $text) }
    }
    .font(Palette.font(node))
    .keyboardType(keyboard)
    .textInputAutocapitalization(["email", "url"].contains(node.string("keyboard")) ? .never : .sentences)
    .submitLabel(node.handles("submit") ? .done : .return)
    .focused($focused)
    .onAppear { text = value; if node.flag("focus"), !app.isPosing { focused = true } }
    .onChange(of: text) { if text != value { app.send(node, "change", .string(text), animated: false) } }
    .onChange(of: value) { if value != text && !(Double(value) != nil && Double(value) == Double(text)) && !(value == "0" && text.isEmpty) { text = value } }
    .onSubmit { app.send(node, "submit", .string(text)); if node.flag("keepFocus") { focused = true } }
  }

  private var keyboard: UIKeyboardType {
    switch node.string("keyboard") { case "number": .numberPad; case "decimal": .decimalPad; case "email": .emailAddress; case "url": .URL; case "phone": .phonePad; default: .default }
  }
}

private struct ToggleView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    Toggle(node.string("text") ?? "", isOn: Binding { node.flag("value") } set: { app.send(node, "change", .bool($0)) }).tint(app.color(node["color"]) ?? .green)
  }
}

private struct SliderView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let low = node.number("min") ?? 0, high = max(node.number("max") ?? 1, low + 0.0001)
    let value = Binding { min(max(node.number("value") ?? low, low), high) } set: { app.send(node, "change", .number($0), animated: false) }
    Group {
      if let step = node.number("step"), step > 0 { Slider(value: value, in: low...high, step: step) } else { Slider(value: value, in: low...high) }
    }.tint(app.color(node["color"]) ?? app.tint)
  }
}

private struct StepperView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let low = node.number("min") ?? -.greatestFiniteMagnitude, high = max(node.number("max") ?? .greatestFiniteMagnitude, low)
    Stepper(value: Binding { node.number("value") ?? 0 } set: { app.send(node, "change", .number($0)) }, in: low...high, step: node.number("step") ?? 1) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(node.string("text") ?? "")
          if let detail = node.string("detail") { Text(detail).font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText()) }
        }
        Spacer()
        Text(node.string("shows") ?? node.string("value") ?? "").foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
      }
    }
  }
}

private struct PickerView: View {
  let node: Node
  @Environment(MiniApp.self) private var app

  /// `options` may be plain values or { value, text, symbol }.
  private var options: [(value: JSON, text: String, symbol: String?)] {
    (node["options"]?.array ?? []).map { option in
      let value = option["value"] ?? option["id"] ?? option["text"] ?? option["label"] ?? option
      return (value, (option["text"] ?? option["label"] ?? option["title"] ?? value).string ?? "", (option["symbol"] ?? option["icon"])?.string)
    }
  }

  var body: some View {
    let picker = Picker(node.string("text") ?? "", selection: Binding { node["value"] ?? .null } set: { app.send(node, "change", $0) }) {
      ForEach(options, id: \.value) { option in
        if let symbol = option.symbol { Label(option.text, systemImage: symbol).tag(option.value) } else { Text(option.text).tag(option.value) }
      }
    }.tint(app.tint)
    switch node.string("style") {
    case "segments": picker.pickerStyle(.segmented)
    case "wheel": picker.pickerStyle(.wheel).labelsHidden()
    case "list": picker.pickerStyle(.navigationLink)
    default: picker.pickerStyle(.menu)
    }
  }
}

private struct DateView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    let parts: DatePickerComponents = node.string("show") == "time" ? .hourAndMinute : node.string("show") == "both" ? [.date, .hourAndMinute] : .date
    let picker = DatePicker(node.string("text") ?? "", selection: Binding { Date(timeIntervalSince1970: (node.number("value") ?? Date.now.timeIntervalSince1970 * 1000) / 1000) } set: {
      app.send(node, "change", .number(($0.timeIntervalSince1970 * 1000).rounded()))
    }, displayedComponents: parts).tint(app.tint)
    if node.string("style") == "calendar" { picker.datePickerStyle(.graphical) } else { picker }
  }
}

private struct ColorView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  var body: some View {
    ColorPicker(node.string("text") ?? "", selection: Binding { app.color(node["value"]) ?? .blue } set: { color in
      let c = color.resolve(in: EnvironmentValues())
      let hex = [c.red, c.green, c.blue].map { String(format: "%02X", Int(min(max($0, 0), 1) * 255)) }.joined()
      app.send(node, "change", .string("#" + hex))
    }, supportsOpacity: false)
  }
}
