import Network
import SwiftUI
import WebKit

/// One web page inside an app: HTML, CSS and JavaScript the agent wrote, with no way out but messages to the app's script.
/// Or a page somebody brought in, which asks `Helper` for the things a browser would do.
@Observable final class PageHost: NSObject {
  let name: String
  /// As tall as the page's content, for one that sits among other parts.
  private(set) var height: CGFloat = 0
  private(set) var ready = false

  @ObservationIgnored var view: PageWebView { stage.view }
  @ObservationIgnored private let stage: Stage
  @ObservationIgnored let site: Site
  /// A message, its value, and whether the person had just touched the page.
  @ObservationIgnored var send: (String, JSON, Bool) -> Void = { _, _, _ in }
  @ObservationIgnored var leave: (String) -> Void = { _ in }
  @ObservationIgnored var failed: (Problem) -> Void = { _ in }
  @ObservationIgnored var feel: (String) -> Void = { _ in }
  /// Something the page tried to load and wasn't allowed to.
  @ObservationIgnored var blocked: (String) -> Void = { _ in }
  @ObservationIgnored var helper: (any PageHelper)?
  @ObservationIgnored private var data: JSON
  @ObservationIgnored private var theme: [String: String]
  /// What a page that was brought in has saved, by kind and name, and the part that hasn't been handed over yet.
  @ObservationIgnored private var saved: [String: [String: JSON]]
  @ObservationIgnored private var unsent: [String: [String: JSON]] = [:]
  @ObservationIgnored private var sending: Task<Void, Never>?
  @ObservationIgnored private var asks: [Int: Task<Void, Never>] = [:]
  private let address: URL
  static let script = Engine.resource("page"), web = Engine.resource("web")

  init(name: String, site: Site, data: JSON, theme: [String: String], saved: JSON = .null) {
    self.name = name; self.site = site; self.data = data; self.theme = theme
    self.saved = saved.fields.mapValues(\.fields)
    address = URL(string: "wheel-page://app/")!.appending(path: site.home)
    stage = Stage.next ?? Stage()
    Stage.next = nil
    super.init()
    stage.server.site = site
    stage.relay.page = self
    view.navigationDelegate = self
    view.uiDelegate = self
    if site.isWeb { view.behave(like: site) }
    load()
  }

  /// The person's data goes in ahead of the page, so its first drawing already has it.
  private func setUp() {
    let scripts = view.configuration.userContentController, web = site.isWeb ? ", web: \(Self.web), saved: JSON.parse(\(JSON.string(JSON.object(saved.mapValues(JSON.object)).text).text))" : ""
    scripts.removeAllUserScripts()
    scripts.addUserScript(WKUserScript(source: "globalThis.__setup = { common: \(Engine.common)\(web) };\n\(Self.script)", injectionTime: .atDocumentStart, forMainFrameOnly: false))
    scripts.addUserScript(WKUserScript(source: "__wheel.take(\(data.text)); \(site.isWeb ? "" : "__wheel.wear(\(Self.text(theme)));")", injectionTime: .atDocumentStart, forMainFrameOnly: true))
  }

  private func load() {
    ready = false
    setUp()
    let scripts = view.configuration.userContentController
    Task {
      do {
        let rules = try await Self.rules.value
        scripts.removeAllContentRuleLists()
        scripts.add(rules)
        view.load(URLRequest(url: address))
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
    view.evaluateJavaScript("__wheel.take(\(new.text))")
  }

  func wear(_ new: [String: String]) {
    guard new != theme, !site.isWeb else { return }
    theme = new
    view.evaluateJavaScript("__wheel.wear(\(Self.text(new)))")
  }
  /// Hands over what the page has saved since last time.
  func flush() {
    sending?.cancel()
    sending = nil
    guard !unsent.isEmpty else { return }
    let changes = JSON.object(unsent.mapValues(JSON.object))
    unsent = [:]
    send("#keep", changes, false)
  }
  /// The last of its messages. Whatever it was waiting for no longer matters.
  func close() {
    flush()
    asks.values.forEach { $0.cancel() }
  }
  private func keep(_ changes: JSON) {
    for (area, values) in changes.fields { for (key, value) in values.fields {
      unsent[area, default: [:]][key] = value
      saved[area, default: [:]][key] = value == .null ? nil : value
    } }
    // Games save many times a second.
    if sending == nil { sending = Task { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { flush() } } }
  }

  /// Something the page is waiting for an answer to.
  private func ask(_ id: Int, _ name: String, _ input: JSON) {
    guard let helper else { return }
    let tapped = tapped, say = { [weak self] (how: String, value: JSON) in _ = self?.view.evaluateJavaScript("__wheel.answer(\(id), \"\(how)\", \(value.text))") }
    asks[id] = Task { [weak self] in
      do { say("done", try await helper.answer(name, input, tapped: tapped) { say("more", .string($0)) }) }
      catch let no as Refusal { say("failed", .object(["code": .string(no.code), "message": .string(no.message)])) }
      catch { say("failed", .object(["code": .string("upstream_error"), "message": .string(error.localizedDescription)])) }
      self?.asks[id] = nil
    }
  }
  private var tapped: Bool { view.touched > .now.addingTimeInterval(-5) }

  private static func text(_ names: [String: String]) -> String { JSON.object(names.mapValues(JSON.string)).text }

  func receive(_ message: JSON) {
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
      view.paintEdges()
      Self.prepare()
    case "error":
      let file = message["file"]?.string ?? "", place = file.isEmpty ? "In the page \"\(name)\"" : "In \(file)"
      failed(Problem(message: "\(place): \(message["message"]?.string ?? "Unknown error")", line: message["line"]?.number.flatMap(Int.init(exactly:)) ?? 0))
    case "keep": if let text = message["value"]?.string, let changes = try? JSONDecoder().decode(JSON.self, from: Data(text.utf8)) { keep(changes) }
    case "ask":
      guard let id = message["id"]?.number.flatMap(Int.init(exactly:)), let name = message["name"]?.string, let input = try? JSONDecoder().decode(JSON.self, from: Data((message["value"]?.string ?? "null").utf8)) else { return }
      ask(id, name, input)
    case "stop": if let id = message["id"]?.number.flatMap(Int.init(exactly:)) { asks[id]?.cancel() }
    case "copy": if tapped, let text = message["name"]?.string { helper?.copy(text) }
    case "wants": helper?.misses(message["name"]?.string ?? "")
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

    /// Whatever a page still finds a way to dial goes to a door on this phone that nobody can open.
    private static let wall = {
      var nowhere = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 1))
      nowhere.allowFailover = false
      return nowhere
    }()

    init() {
      let setup = WKWebViewConfiguration()
      // Every page starts with nothing: no cookies or storage, and none left behind.
      setup.websiteDataStore = .nonPersistent()
      setup.websiteDataStore.proxyConfigurations = [Self.wall]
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

extension PageHost: WKNavigationDelegate, WKUIDelegate {
  /// The page itself is the only thing that ever loads here, or for an app that was brought in, one of its other pages.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return .cancel }
    guard site.isWeb else { return url == address ? .allow : .cancel }
    guard site.hasPage(url) else { return .cancel }
    // A new page starts with everything saved up to now.
    setUp()
    return .allow
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { _ = await helper?.dialog(message, kind: .alert, start: nil) }
  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool { await helper?.dialog(message, kind: .confirm, start: nil) != nil }
  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? { await helper?.dialog(prompt, kind: .prompt, start: defaultText ?? "") }
  /// Apps can't use the camera or microphone.
  func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

/// What a page that was brought in needs from outside: the web, the agent, the person.
protocol PageHelper: AnyObject {
  func answer(_ name: String, _ input: JSON, tapped: Bool, more: @escaping (String) -> Void) async throws -> JSON
  /// Nil for Cancel.
  func dialog(_ message: String, kind: PageDialog, start: String?) async -> String?
  func copy(_ text: String)
  /// It asked for something of Claude's that isn't here.
  func misses(_ name: String)
}
enum PageDialog { case alert, confirm, prompt }
/// A no that the page can read.
nonisolated struct Refusal: Error { var code: String, message: String }

final class PageWebView: WKWebView {
  /// The last time a finger landed here. Pages can pretend to be tapped, so this doesn't ask them.
  private(set) var touched = Date.distantPast
  /// What the phone and wheel.ai cover on each side. The page reads it as `env(safe-area-inset-top)` and so on.
  var covered = UIEdgeInsets.zero { didSet { if covered != oldValue { fit() } } }
  /// False for a page that knows nothing of a phone's edges. Then it's laid out between them instead.
  private var reachesEdges = true
  /// The part that isn't covered, if the page keeps to it.
  var clear: CGRect { bounds.inset(by: reachesEdges ? .zero : covered) }
  private let above = UIView(), below = UIView()
  private var painting: Task<Void, Never>?
  private func fit() {
    let inset = reachesEdges ? .zero : covered
    if scrollView.contentInset != inset {
      let atTop = scrollView.contentOffset.y <= -scrollView.contentInset.top
      obscuredContentInsets = inset
      scrollView.contentInset = inset
      if atTop { scrollView.contentOffset.y = -inset.top }
    }
    safeAreaInsetsDidChange()
    setNeedsLayout()
    paintEdges()
  }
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
    // Many pages change with the phone's light and dark.
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PageWebView, _) in view.paintEdges() }
    #if DEBUG
    isInspectable = true
    #endif
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Somebody else's page has a background of its own, and was made to be shown whole.
  func behave(like site: Site) {
    isOpaque = true
    backgroundColor = .systemBackground
    underPageBackgroundColor = nil
    for edge in [above, below] { edge.isUserInteractionEnabled = false; addSubview(edge) }
    Task { reachesEdges = await site.reachesEdges(); fit() }
  }

  /// A game that fills the screen would have a plain bar above and below it. Those take the color it has there instead.
  func paintEdges(after wait: Duration = .milliseconds(400)) {
    guard !reachesEdges else { return }
    painting?.cancel()
    painting = Task { [weak self] in
      try? await Task.sleep(for: wait)
      guard !Task.isCancelled, let self, window != nil else { return }
      let fits = scrollView.contentSize.height <= clear.height + 1, clear = clear
      for (edge, y) in [(above, clear.minY), (below, clear.maxY - 3)] {
        let color = fits ? await color(at: y) : nil
        guard !Task.isCancelled else { return }
        UIView.animate(withDuration: 0.25) { edge.backgroundColor = color }
      }
      // One that scrolls goes under the clock, so there it's only the ground behind the page that changes.
      guard !fits, scrollView.contentOffset.y < 1 - clear.minY else { return }
      if let color = await color(at: clear.minY), !Task.isCancelled { underPageBackgroundColor = color }
    }
  }
  private func color(at y: CGFloat) async -> UIColor? {
    let strip = WKSnapshotConfiguration()
    strip.rect = CGRect(x: 0, y: y, width: bounds.width, height: 3)
    strip.afterScreenUpdates = false
    return try? await takeSnapshot(configuration: strip).ground
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    above.frame = CGRect(x: 0, y: 0, width: bounds.width, height: clear.minY)
    below.frame = CGRect(x: 0, y: clear.maxY, width: bounds.width, height: bounds.height - clear.maxY)
  }

  override var safeAreaInsets: UIEdgeInsets { reachesEdges ? covered : .zero }
  /// No bar of web form arrows above the keyboard.
  override var inputAccessoryView: UIView? { nil }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let hit = super.hitTest(point, with: event)
    if hit != nil, event?.type == .touches { touched = .now; paintEdges(after: .seconds(1)) }
    return hit
  }
}
