import SwiftUI

/// Shows a page: as tall as what's in it among other parts, or edge to edge on a screen of its own.
struct PageView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  @Environment(\.fullPage) private var covered
  @Environment(\.refresh) private var refresh
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// It's taking long enough that an empty space would look broken.
  @State private var slow = false

  var body: some View {
    if let page = app.page(node) {
      Surface(view: page.view, covered: covered, refresh: refresh)
        .frame(maxWidth: .infinity).frame(height: covered != nil || node["height"] != nil ? nil : page.ready ? max(page.height, 1) : slow ? 120 : 1)
        .opacity(page.ready ? 1 : 0).animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page.ready)
        .overlay { if slow, !page.ready { ProgressView() } }
        .task { try? await Task.sleep(for: .seconds(0.6)); slow = true }
        .onChange(of: node["data"]) { page.show(node["data"] ?? .null) }
        .onChange(of: app.tint) { page.wear(app.theme.css(tint: app.tint)) }
    } else {
      // A sketch comes before its pages do.
      RoundedRectangle(cornerRadius: 22, style: .continuous).fill(app.card)
        .overlay { Label(Arrangement.label(node), systemImage: "paintbrush.pointed").font(.subheadline).foregroundStyle(.secondary) }
        .frame(maxWidth: .infinity).frame(height: node["height"] == nil ? 260 : nil)
    }
  }
}

/// Holds the web view. The same one moves between holders, so a page carries on when the screen around it is rebuilt.
private struct Surface: UIViewRepresentable {
  let view: PageWebView
  let covered: EdgeInsets?
  let refresh: RefreshAction?

  func makeUIView(context: Context) -> Holder { Holder() }
  func updateUIView(_ holder: Holder, context: Context) {
    holder.page = view
    view.covered = covered.map { UIEdgeInsets(top: $0.top, left: $0.leading, bottom: $0.bottom, right: $0.trailing) } ?? .zero
    // Among other parts, the screen around it does the scrolling.
    view.scrollView.isScrollEnabled = covered != nil
    guard covered != nil, let refresh else { view.scrollView.refreshControl = nil; return }
    let spinner = view.scrollView.refreshControl ?? UIRefreshControl()
    spinner.removeAction(identifiedBy: .init("refresh"), for: .valueChanged)
    spinner.addAction(UIAction(identifier: .init("refresh")) { [weak spinner] _ in Task { await refresh(); spinner?.endRefreshing() } }, for: .valueChanged)
    if view.scrollView.refreshControl == nil { view.scrollView.refreshControl = spinner }
  }

  final class Holder: UIView {
    var page: PageWebView? { didSet { claim() } }
    override func didMoveToWindow() { claim() }
    override func layoutSubviews() { if page?.superview === self { page?.frame = bounds } }
    private func claim() {
      guard window != nil, let page, page.superview !== self else { return }
      addSubview(page)
      page.frame = bounds
    }
  }
}
