import SwiftUI

/// A screen opened up for arranging. It draws the same parts, holding still, so each can be picked or moved.
struct ArrangedScreen: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var heights: [String: CGFloat] = [:]
  @State private var drag: Drag?

  private struct Drag { var part: String, by: CGFloat = 0, to: Int }
  private static let gap: CGFloat = 14

  /// A part, or a run of loose rows that can't be arranged.
  private struct Block: Identifiable { var id: String, part: String?, nodes: [Node], pinned = false }

  private var blocks: [Block] {
    var blocks: [Block] = []
    for kid in node.kids where !["Sheet", "Spacer"].contains(kid.kind) {
      if let part = kid.string("part") { blocks.append(Block(id: part, part: part, nodes: [kid])) }
      else if let last = blocks.indices.last, blocks[last].part == nil { blocks[last].nodes.append(kid) }
      else { blocks.append(Block(id: kid.id, part: nil, nodes: [kid])) }
    }
    return blocks + (node.slots["bottom"] ?? []).map { Block(id: $0.string("part") ?? $0.id, part: $0.string("part"), nodes: [$0], pinned: true) }
  }

  var body: some View {
    let blocks = blocks, movable = blocks.filter { !$0.pinned }.compactMap(\.part)
    ScrollViewReader { reader in
      ScrollView {
        VStack(spacing: Self.gap) {
          ForEach(blocks) { block in
            let place = block.part.flatMap(movable.firstIndex)
            HStack(spacing: 6) {
              if let part = block.part { PartView(node: block.nodes[0], picked: app.picked == part) { pick(part) } }
              else { Rows(nodes: block.nodes).allowsHitTesting(false).opacity(0.5) }
              if movable.count > 1 {
                Image(systemName: "line.3.horizontal").font(.body.weight(.medium)).foregroundStyle(.tertiary).frame(width: 34).frame(maxHeight: .infinity).contentShape(.rect)
                  .gesture(grip(block, place, movable)).opacity(place == nil ? 0 : 1).accessibilityHidden(true)
              }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[block.id] = $0 }
            .offset(y: offset(block, place, movable))
            .zIndex(drag?.part == block.id ? 1 : 0)
            .animation(drag == nil || drag?.part == block.id ? nil : .snappy(duration: 0.25), value: drag?.to)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(block.nodes.first.map(Arrangement.label) ?? "")
            .accessibilityValue(block.nodes.first?.isHidden == true ? "Hidden" : "")
            .accessibilityAddTraits(app.picked == block.part && block.part != nil ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { if let part = block.part { pick(part) } }
            .accessibilityActions {
              if let part = block.part, let place {
                if place > 0 { Button("Move up") { app.arrange { $0.move(part, to: place - 1, among: movable) } } }
                if place < movable.count - 1 { Button("Move down") { app.arrange { $0.move(part, to: place + 1, among: movable) } } }
              }
            }
            .id(block.id)
          }
        }
        .padding(.leading, 16).padding(.trailing, movable.count > 1 ? 6 : 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
      }
      // Anywhere that isn't a part lets go of the picked one.
      .contentShape(.rect)
      .onTapGesture { withAnimation(.snappy(duration: 0.2)) { app.picked = nil } }
      .onChange(of: node.kids.map { $0.string("part") }) { if let picked = app.picked, drag == nil { withAnimation(.snappy) { reader.scrollTo(picked) } } }
    }
    .background(Color(uiColor: .systemGroupedBackground))
    .sensoryFeedback(.selection, trigger: app.picked)
    .sensoryFeedback(.impact(weight: .light), trigger: drag?.to) { old, new in old != nil && new != nil }
  }

  private func pick(_ part: String) { withAnimation(.snappy(duration: 0.2)) { app.picked = app.picked == part ? nil : part } }

  // MARK: Moving

  private func step(_ part: String) -> CGFloat { (heights[part] ?? 0) + Self.gap }

  /// While a part is held, the others make room for it. Nothing really moves until it's let go.
  private func offset(_ block: Block, _ place: Int?, _ movable: [String]) -> CGFloat {
    guard let drag else { return 0 }
    if drag.part == block.id { return drag.by }
    guard let place, let from = movable.firstIndex(of: drag.part) else { return 0 }
    return from < place && place <= drag.to ? -step(drag.part) : drag.to <= place && place < from ? step(drag.part) : 0
  }

  private func grip(_ block: Block, _ place: Int?, _ movable: [String]) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { value in
        guard let part = block.part, let from = place, drag == nil || drag?.part == part else { return }
        let by = value.translation.height
        var to = from, passed: CGFloat = 0
        while by > 0, to < movable.count - 1, by > passed + step(movable[to + 1]) / 2 { to += 1; passed += step(movable[to]) }
        while by < 0, to > 0, -by > passed + step(movable[to - 1]) / 2 { to -= 1; passed += step(movable[to]) }
        if drag == nil { app.picked = part }
        drag = Drag(part: part, by: by, to: to)
      }
      .onEnded { _ in
        guard let held = drag, let from = movable.firstIndex(of: held.part) else { drag = nil; return }
        let crossed = from < held.to ? movable[(from + 1)...held.to].map(step).reduce(0, +) : -movable[held.to..<from].map(step).reduce(0, +)
        // Swap the real order under the finger without anything seeming to move, then let the part settle.
        var now = Transaction(animation: nil)
        now.disablesAnimations = true
        withTransaction(now) {
          if held.to != from { app.arrange { $0.move(held.part, to: held.to, among: movable) } }
          drag = Drag(part: held.part, by: held.by - crossed, to: held.to)
        }
        settle(held.part)
      }
  }

  private func settle(_ part: String) {
    guard !reduceMotion else { drag = nil; return }
    Task {
      withAnimation(.snappy(duration: 0.25)) { drag?.by = 0 } completion: { if drag?.part == part, drag?.by == 0 { drag = nil } }
    }
  }
}

/// One part, as it will look, with an outline when it's picked.
private struct PartView: View {
  let node: Node
  let picked: Bool
  let pick: () -> Void
  @Environment(MiniApp.self) private var app

  var body: some View {
    Group {
      if node.isHidden {
        HStack { Text(Arrangement.label(node)); Spacer(); Image(systemName: "eye.slash") }
          .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 12)
          .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(uiColor: .separator), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
      } else if node.kind == "Section" { Block(node: node) }
      else if ["Row", "Link"].contains(node.kind) { Rows(nodes: [node]) }
      else { NodeView(node: node).frame(maxWidth: .infinity) }
    }
    .allowsHitTesting(false)
    .padding(6)
    .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(app.tint, lineWidth: 2).opacity(picked ? 1 : 0) }
    .contentShape(.rect)
    .onTapGesture(perform: pick)
  }

  private struct Block: View {
    let node: Node
    var body: some View {
      VStack(alignment: .leading, spacing: 7) {
        if let text = node.string("text") { Text(text).font(.headline).foregroundStyle(.secondary).padding(.leading, 16) }
        Rows(nodes: node.kids)
        if let text = node.string("footer") { Text(text).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16) }
      }
    }
  }
}

/// List rows outside a list. A long one stops after a few, so a part never outgrows the screen it's moved around on.
private struct Rows: View {
  let nodes: [Node]
  private let most = 4

  var body: some View {
    let extra = nodes.count > most ? nodes.count - most + 1 : 0
    VStack(spacing: 0) {
      ForEach(nodes.prefix(nodes.count - extra)) { node in
        Group { if ["Row", "Link"].contains(node.kind) { RowView(node: node, inert: true) } else { NodeView(node: node).frame(maxWidth: .infinity, alignment: .leading) } }
          .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
        if node.id != nodes.last?.id { Divider().padding(.leading, 16) }
      }
      if extra > 0 { Text("\(extra) more").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12) }
    }
    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
  }
}
