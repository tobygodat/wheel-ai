import SwiftUI

extension EnvironmentValues {
  /// What sits at the top left of a stack's first screen: the host's button, or a sheet's close button.
  @Entry var hostButton: AnyView?
  /// What takes the place of the app's own toolbar while it's being arranged.
  @Entry var hostTitle: AnyView?
  @Entry var hostAction: AnyView?
  @Entry var isSheet = false
}

/// One navigation stack: the app's root, a tab, or a sheet.
struct StackView: View {
  let root: Node
  let stack: String
  @Environment(MiniApp.self) private var app

  var body: some View {
    NavigationStack(path: Binding { app.paths[stack] ?? [] } set: { app.setPath($0, in: stack) }) {
      ScreenView(node: root, isRoot: true)
        .navigationDestination(for: String.self) { id in
          if let screen = app.screens[id] { ScreenView(node: screen) }
        }
    }
  }
}

struct TabsView: View {
  let node: Node
  var body: some View {
    TabView {
      ForEach(node.kids) { tab in
        Tab(tab.string("text") ?? "", systemImage: tab.string("symbol") ?? "circle") {
          StackView(root: tab.kids.first { $0.kind == "Screen" } ?? tab, stack: tab.id)
        }
      }
    }
  }
}

struct ScreenView: View {
  let node: Node
  var isRoot = false
  @Environment(MiniApp.self) private var app
  @Environment(\.hostButton) private var hostButton
  @Environment(\.hostTitle) private var hostTitle
  @Environment(\.hostAction) private var hostAction
  @Environment(\.isSheet) private var isSheet
  @State private var query = ""

  var body: some View {
    let sheets = node.kids.filter { $0.kind == "Sheet" }
    let content = node.kids.filter { $0.kind != "Sheet" }
    Group { if app.arranging { ArrangedScreen(node: node) } else { layout(content) } }
      .navigationTitle(node.string("text") ?? "")
      .navigationBarTitleDisplayMode(isRoot && !isSheet && !node.flag("compact") ? .large : .inline)
      .toolbar {
        if isRoot, let hostButton { ToolbarItem(placement: .topBarLeading) { hostButton } }
        if app.arranging {
          if isRoot, let hostTitle { ToolbarItem(placement: .principal) { hostTitle } }
          if let hostAction { ToolbarItem(placement: .topBarTrailing) { hostAction } }
        } else if let items = node.slots["toolbar"] { ToolbarItemGroup(placement: .topBarTrailing) { Kids(items) } }
      }
      .modifier(Refreshing(node: node))
      .modifier(Searching(node: app.arranging ? nil : node.slots["search"]?.first, query: $query))
      .safeAreaBar(edge: .bottom) { if !app.arranging, let bottom = node.slots["bottom"] { VStack(spacing: 8) { Kids(bottom) }.padding(.horizontal, 16).padding(.bottom, 8) } }
      .sheet(item: Binding { sheets.first { app.screens[$0.id] != nil } } set: { if $0 == nil, let open = sheets.first(where: { app.screens[$0.id] != nil }) { app.send(open, "close") } }) { sheet in
        if let screen = app.screens[sheet.id] {
          StackView(root: screen, stack: sheet.id)
            .environment(\.hostButton, AnyView(Button("Close", systemImage: "xmark") { app.send(sheet, "close") }.tint(.primary)))
            .environment(\.isSheet, true)
            .presentationDetents(sheet.string("height") == "medium" ? [.medium, .large] : [.large])
        }
      }
  }

  /// Rows and sections make the whole screen a system list. Anything else is a scrolling column.
  @ViewBuilder private func layout(_ content: [Node]) -> some View {
    if content.contains(where: { ["Section", "Row", "Link"].contains($0.kind) }) {
      List {
        ForEach(content) { kid in
          if ["Section", "Row", "Link"].contains(kid.kind) { NodeView(node: kid) }
          else { Section { NodeView(node: kid).frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) } }
        }
      }.scrollDismissesKeyboard(.interactively)
    } else if node.flag("fixed") {
      VStack(spacing: node.number("gap") ?? 16) { Kids(content) }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(node.number("padding") ?? 16)
        .background(Color(uiColor: .systemGroupedBackground))
    } else {
      ScrollView {
        VStack(alignment: Palette.horizontal(node.string("align") ?? "center"), spacing: node.number("gap") ?? 16) { Kids(content) }
          .frame(maxWidth: .infinity).padding(16)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Color(uiColor: .systemGroupedBackground))
    }
  }
}

private struct Refreshing: ViewModifier {
  let node: Node
  @Environment(MiniApp.self) private var app
  func body(content: Content) -> some View { if node.handles("refresh") { content.refreshable { await app.refresh(node) } } else { content } }
}

private struct Searching: ViewModifier {
  let node: Node?
  @Binding var query: String
  @Environment(MiniApp.self) private var app
  func body(content: Content) -> some View {
    if let node {
      content.searchable(text: $query, prompt: node.string("text") ?? "Search")
        .onChange(of: query) { app.send(node, "change", .string(query), animated: false) }
    } else { content }
  }
}
