import SwiftUI

extension EnvironmentValues {
  /// What sits at the top left of a stack's first screen, such as a sheet's close button. An app's own screens have nothing there.
  @Entry var hostButton: AnyView?
  /// What takes the place of the app's own toolbar while it's being arranged.
  @Entry var hostTitle: AnyView?
  @Entry var hostAction: AnyView?
  @Entry var isSheet = false
  /// Set for a page that has a whole screen to itself: how much of it the phone and wheel.ai cover on each side.
  @Entry var fullPage: EdgeInsets?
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
  @Environment(MiniApp.self) private var app
  var body: some View {
    TabView(selection: Binding { node.kids.first { $0.id == app.tab }?.id ?? node.kids.first?.id ?? "" } set: { app.tab = $0 }) {
      ForEach(node.kids) { tab in
        Tab(tab.string("text") ?? "", systemImage: tab.string("symbol") ?? "circle", value: tab.id) {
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
      .fontDesign(app.theme.design).modifier(Inked(color: app.theme.color("text")))
      .navigationTitle(node.string("text") ?? "")
      // With nothing at the top left, the title can share a line with the app's own buttons.
      .toolbarTitleDisplayMode(!large ? .inline : hostButton == nil ? .inlineLarge : .large)
      .toolbarVisibility(bare ? .hidden : .automatic, for: .navigationBar)
      .background { if app.theme.titled || app.theme.background != nil { BarStyle(theme: app.theme) } }
      .toolbar(removing: full ? .title : nil)
      .toolbar {
        if isRoot, let hostButton { ToolbarItem(placement: .topBarLeading) { hostButton } }
        if app.arranging {
          if isRoot, let hostTitle { ToolbarItem(placement: .principal) { hostTitle } }
          if let hostAction { ToolbarItem(placement: .topBarTrailing) { hostAction } }
        } else if let items = node.slots["toolbar"] { ToolbarItemGroup(placement: .topBarTrailing) { Kids(items) } }
      }
      .modifier(Refreshing(node: node))
      .modifier(Searching(node: app.arranging ? nil : node.slots["search"]?.first, query: $query))
      .scrollEdgeEffectHidden(fades, for: .all)
      .safeAreaBar(edge: .bottom) {
        if !app.arranging, let bottom = node.slots["bottom"] {
          VStack(spacing: 8) { Kids(bottom) }.padding(.horizontal, 16).padding(.bottom, 8)
            .background { if fades { fade } }
        }
      }
      // A keyboard that's up while pictures are taken belongs to something else on the screen.
      .ignoresSafeArea(app.isPosing ? .keyboard : [], edges: .bottom)
      .background { if app.isPosing { app.background.ignoresSafeArea() } }
      .sheet(item: Binding { sheets.first { app.screens[$0.id] != nil } } set: { if $0 == nil, let open = sheets.first(where: { app.screens[$0.id] != nil }) { app.send(open, "close") } }) { sheet in
        if let screen = app.screens[sheet.id] {
          StackView(root: screen, stack: sheet.id)
            .environment(\.hostButton, AnyView(Button("Close", systemImage: "xmark") { app.send(sheet, "close") }.tint(.primary)))
            .environment(\.isSheet, true)
            .presentationDetents(sheet.string("height") == "medium" ? [.medium, .large] : [.large])
        }
      }
  }

  /// The system's haze behind bars and pinned buttons is near white or black, which shows as a stripe across any other color.
  private var fades: Bool { app.theme.background != nil && !full && !app.arranging }
  private var fade: some View {
    LinearGradient(stops: [.init(color: app.background.opacity(0), location: 0), .init(color: app.background, location: 0.35)], startPoint: .top, endPoint: .bottom)
      .padding(.top, -28).ignoresSafeArea().allowsHitTesting(false)
  }

  /// One page, edge to edge, in place of a title and a column of parts.
  private var full: Bool { node.flag("full") && !app.arranging }
  /// Nothing to put in a bar, so the app gets its space.
  private var bare: Bool {
    isRoot && hostButton == nil && !app.arranging && (full || (node.string("text") ?? "").isEmpty) && node.slots["toolbar"] == nil && node.slots["search"] == nil
  }
  private var large: Bool { isRoot && !isSheet && !node.flag("compact") && !full }

  /// Rows and sections make the whole screen a system list. Anything else is a scrolling column.
  @ViewBuilder private func layout(_ content: [Node]) -> some View {
    if full {
      GeometryReader { space in ZStack { Kids(content) }.environment(\.fullPage, space.safeAreaInsets).ignoresSafeArea() }
        .background { app.background.ignoresSafeArea() }
    } else if content.contains(where: { ["Section", "Row", "Link"].contains($0.kind) }) {
      List {
        ForEach(content) { kid in
          if ["Section", "Row", "Link"].contains(kid.kind) { NodeView(node: kid).listRowBackground(app.theme.color("card")) }
          else { Section { NodeView(node: kid).frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) } }
        }
      }
      .scrollDismissesKeyboard(.interactively)
      .scrollContentBackground(app.theme.background == nil ? .automatic : .hidden).background(app.background)
    } else if node.flag("fixed") {
      VStack(spacing: node.number("gap") ?? 16) { Kids(content) }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(node.number("padding") ?? 16)
        .background(app.background)
    } else {
      ScrollView {
        VStack(alignment: Palette.horizontal(node.string("align") ?? "center"), spacing: node.number("gap") ?? 16) { Kids(content) }
          .frame(maxWidth: .infinity).padding(16)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(app.background)
    }
  }
}

/// The app's colors and lettering for the bar at the top. SwiftUI has no way to set them all: a title put in the toolbar
/// by hand doesn't give way to the small one as the screen scrolls, and a bar given a color loses the title's.
private struct BarStyle: UIViewControllerRepresentable {
  let theme: Theme

  func makeUIViewController(context: Context) -> Holder { Holder() }
  func updateUIViewController(_ holder: Holder, context: Context) {
    // Read so this runs again when the person changes their text size.
    _ = context.environment.dynamicTypeSize
    holder.theme = theme
    holder.apply()
  }

  final class Holder: UIViewController {
    var theme = Theme()
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); apply() }
    override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); apply() }

    func apply() {
      guard let bar = navigationController?.navigationBar else { return }
      let large = attributes(.largeTitle, .bold), small = attributes(.headline, .semibold)
      guard let ground = theme.color("background") else { bar.largeTitleTextAttributes = large; bar.titleTextAttributes = small; return }
      let still = UINavigationBarAppearance()
      still.configureWithTransparentBackground()
      still.largeTitleTextAttributes = large
      still.titleTextAttributes = small
      bar.scrollEdgeAppearance = still
      let scrolled = UINavigationBarAppearance(barAppearance: still)
      scrolled.largeTitleTextAttributes = large
      scrolled.titleTextAttributes = small
      scrolled.backgroundColor = UIColor(ground)
      bar.standardAppearance = scrolled
    }

    private func attributes(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> [NSAttributedString.Key: Any] {
      let plain = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style)
      let heavy = plain.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
      let font = UIFont(descriptor: heavy.withDesign(theme.uiDesign) ?? heavy, size: 0)
      return [.font: font, .foregroundColor: theme.color("text").map { UIColor($0) } ?? .label]
    }
  }
}

/// The app's own color for words. Without one nothing is set, so that everything keeps the system's color for what it is.
private struct Inked: ViewModifier {
  let color: Color?
  func body(content: Content) -> some View { if let color { content.foregroundStyle(color) } else { content } }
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
