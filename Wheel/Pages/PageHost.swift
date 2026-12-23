import SwiftUI
import WebKit

/// One web page inside an app: HTML, CSS and JavaScript the agent wrote, with no way out but messages to the app's script.
@Observable final class PageHost: NSObject {
  let name: String
  /// As tall as the page's content, for one that sits among other parts.
  private(set) var height: CGFloat = 0
  private(set) var ready = false

  @ObservationIgnored var view: PageWebView { stage.view }
  @ObservationIgnored private let stage: Stage
  /// A message, its value, and whether the person had just touched the page.
  @ObservationIgnored var send: (String, JSON, Bool) -> Void = { _, _, _ in }
  @ObservationIgnored var leave: (String) -> Void = { _ in }
  @ObservationIgnored var failed: (Problem) -> Void = { _ in }
  @ObservationIgnored var feel: (String) -> Void = { _ in }
  /// Something the page tried to load and wasn't allowed to.
  @ObservationIgnored var blocked: (String) -> Void = { _ in }
  @ObservationIgnored private var data: JSON
  @ObservationIgnored private var theme: [String: String]
  private static let address = URL(string: "wheel-page://app/")!
  static let script = Engine.resource("page")

  init(name: String, html: String, data: JSON, theme: [String: String]) {
    self.name = name; self.data = data; self.theme = theme
    stage = Stage.next ?? Stage()
    Stage.next = nil
    super.init()
    stage.server.serve(html)
    stage.relay.page = self
    view.navigationDelegate = self
    load()
  }

  /// The person's data goes in ahead of the page, so its first drawing already has it.
  private func load() {
    ready = false
    let scripts = view.configuration.userContentController
    scripts.removeAllUserScripts()
    scripts.addUserScript(WKUserScript(source: "globalThis.__setup = { common: \(Engine.common) };\n\(Self.script)", injectionTime: .atDocumentStart, forMainFrameOnly: false))
    scripts.addUserScript(WKUserScript(source: "wheel.__take(\(data.text)); wheel.__wear(\(Self.text(theme)));", injectionTime: .atDocumentStart, forMainFrameOnly: true))
    Task {
      do {
        let rules = try await Self.rules.value
        scripts.removeAllContentRuleLists()
        scripts.add(rules)
        view.load(URLRequest(url: Self.address))
      } catch { failed(Problem(message: "The page \"\(name)\" couldn't be opened safely.")) }
    }
  }
  /// Stops the connections a content policy doesn't cover, such as getting ready for a site ahead of time.
  private static let rules = Task { @MainActor in
    guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "pages", encodedContentRuleList: blocked) else { throw Problem(message: "No rules.") }
    return rules
  }
  private nonisolated static let blocked = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}}]
    """

  func show(_ new: JSON) {
    guard new != data else { return }
    data = new
    view.evaluateJavaScript("wheel.__take(\(new.text))")
  }

  func wear(_ new: [String: String]) {
    guard new != theme else { return }
    theme = new
    view.evaluateJavaScript("wheel.__wear(\(Self.text(new)))")
  }
  private static func text(_ names: [String: String]) -> String { JSON.object(names.mapValues(JSON.string)).text }

  fileprivate func receive(_ message: JSON) {
    switch message["kind"]?.string {
    case "send":
      guard let name = message["name"]?.string, let value = try? JSONDecoder().decode(JSON.self, from: Data((message["value"]?.string ?? "null").utf8)) else { return }
      send(name, value, view.touched > .now.addingTimeInterval(-2))
    case "link": if view.touched > .now.addingTimeInterval(-2), let address = message["name"]?.string { leave(address) }
    case "haptic": feel(message["name"]?.string ?? "light")
    // Something as tall as its own frame would otherwise keep growing.
    case "height": height = min(message["height"]?.number ?? 0, 4000)
    case "ready":
      ready = true
      Self.prepare()
    case "error": failed(Problem(message: "In the page \"\(name)\": \(message["message"]?.string ?? "Unknown error")", line: Int(message["line"]?.number ?? 0)))
    case "blocked": blocked(message["name"]?.string ?? "")
    default: break
    }
  }

  /// Gets a web view running for whichever page is opened next. Starting one takes far longer than filling it.
  static func prepare() { if Stage.next == nil { Stage.next = Stage() } }

  /// A web view and what it's wired to. It's only ever used for one page.
  private final class Stage {
    static var next: Stage?
    let view: PageWebView, server = PageServer(), relay = Relay()

    init() {
      let setup = WKWebViewConfiguration()
      // Every page starts with nothing: no cookies or storage, and none left behind.
      setup.websiteDataStore = .nonPersistent()
      setup.setURLSchemeHandler(server, forURLScheme: "wheel-page")
      setup.allowsInlineMediaPlayback = true
      setup.userContentController.add(relay, name: "wheel")
      view = PageWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 300), configuration: setup)
      view.loadHTMLString("", baseURL: nil)
    }
  }

  /// WebKit holds on to whoever listens. This lets go of the page once the app is closed.
  private final class Relay: NSObject, WKScriptMessageHandler {
    weak var page: PageHost?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
      page?.receive(.object(body.compactMapValues { ($0 as? String).map(JSON.string) ?? ($0 as? NSNumber).map { .number($0.doubleValue) } }))
    }
  }
}

extension PageHost: WKNavigationDelegate {
  /// The page itself is the only thing that ever loads here.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    action.request.url == Self.address && action.targetFrame?.isMainFrame == true ? .allow : .cancel
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
}

final class PageWebView: WKWebView {
  /// The last time a finger landed here. Pages can pretend to be tapped, so this doesn't ask them.
  private(set) var touched = Date.distantPast
  /// What the phone and wheel.ai cover on each side. The page reads it as `env(safe-area-inset-top)` and so on.
  var covered = UIEdgeInsets.zero { didSet { if covered != oldValue { safeAreaInsetsDidChange() } } }
  private var scrolling: NSKeyValueObservation?

  override init(frame: CGRect, configuration: WKWebViewConfiguration) {
    super.init(frame: frame, configuration: configuration)
    isOpaque = false
    backgroundColor = .clear
    underPageBackgroundColor = .clear
    scrollView.contentInsetAdjustmentBehavior = .never
    allowsLinkPreview = false
    // iOS blurs whatever is under the clock. That's right for words sliding past it, and wrong for a picture that starts there.
    scrolling = scrollView.observe(\.contentOffset, options: .initial) { view, _ in MainActor.assumeIsolated { view.topEdgeEffect.isHidden = view.contentOffset.y < 4 } }
    scrollView.bottomEdgeEffect.isHidden = true
    #if DEBUG
    isInspectable = true
    #endif
  }
  required init?(coder: NSCoder) { fatalError() }

  override var safeAreaInsets: UIEdgeInsets { covered }
  /// No bar of web form arrows above the keyboard.
  override var inputAccessoryView: UIView? { nil }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let hit = super.hitTest(point, with: event)
    if hit != nil, event?.type == .touches { touched = .now }
    return hit
  }
}
