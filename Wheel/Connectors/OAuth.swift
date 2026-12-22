import CryptoKit
import Foundation

/// Signs in to a connector on the service's own page.
/// https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization
nonisolated enum OAuth {
  /// Stays in the Keychain. Mini apps and the agent never see it.
  struct Session: Codable, Equatable, Sendable {
    var access: String
    var refresh: String?
    var expires: Date?
    var scope: String?
    /// Missing when the person pasted a token instead of signing in.
    var client: Client?
  }

  /// Who we are to the service, and where to renew or end the sign-in.
  struct Client: Codable, Equatable, Sendable {
    var id: String
    var secret: String?
    var resource: String
    var token: URL
    var revoke: URL?
  }

  /// What a service publishes about signing in.
  struct Place: Sendable {
    var issuer: String
    var resource: String
    var authorize: URL
    var token: URL
    var register: URL?
    var revoke: URL?
    var scope: String?
    var namesItself: Bool
  }

  /// Everything goes over https, except to this phone itself while testing.
  static func safe(_ url: URL) -> Bool { url.host() != nil && (url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host()))) }

  // MARK: Finding out where to sign in

  static func find(_ server: URL, challenge: String?) async throws -> Place {
    var about: JSON?
    for page in [field("resource_metadata", in: challenge).flatMap { URL(string: $0) }, wellKnown("oauth-protected-resource", server), wellKnown("oauth-protected-resource", server, root: true)] {
      if let page, safe(page), let found = try await read(page) { about = found; break }
    }
    // It has to describe this server, or it could send this server's sign-in to someone else.
    let resource = about?["resource"]?.string ?? plain(server)
    guard let described = URL(string: resource), described.host() == server.host(), plain(server).hasPrefix(plain(described)) else { throw Problem(message: "Its sign-in details are for a different address.") }
    let origin = "\(server.scheme!)://\(server.host()!)\(server.port.map { ":\($0)" } ?? "")"
    let issuer = about?["authorization_servers"]?.array?.first?.string ?? origin

    var details: JSON?
    if let url = URL(string: issuer), safe(url) {
      let hasPath = !["", "/"].contains(url.path())
      for page in [wellKnown("oauth-authorization-server", url), wellKnown("openid-configuration", url), hasPath ? url.appending(path: ".well-known/openid-configuration") : nil] {
        if let page, let found = try await read(page), found["issuer"]?.string == issuer { details = found; break }
      }
    }
    func address(_ name: String) -> URL? { details?[name]?.string.flatMap { URL(string: $0) }.flatMap { safe($0) ? $0 : nil } }
    guard let details, let authorize = address("authorization_endpoint"), let token = address("token_endpoint") else { throw Problem(message: "It wants a sign-in but doesn't say where. If it gave you a token, add it by address.") }
    guard details["code_challenge_methods_supported"]?.array?.contains(.string("S256")) == true else { throw Problem(message: "Its sign-in isn't secure enough to use from an app.") }

    var scope = field("scope", in: challenge) ?? about?["scopes_supported"]?.array?.compactMap(\.string).joined(separator: " ")
    // Without this some services sign the person out after an hour.
    if details["scopes_supported"]?.array?.contains(.string("offline_access")) == true, scope?.split(separator: " ").contains("offline_access") != true { scope = [scope, "offline_access"].compactMap { $0 }.joined(separator: " ") }
    return Place(issuer: issuer, resource: resource, authorize: authorize, token: token, register: address("registration_endpoint"), revoke: address("revocation_endpoint"), scope: scope,
                 namesItself: details["authorization_response_iss_parameter_supported"]?.bool == true)
  }

  /// `name="value"` or `name=value` out of a `WWW-Authenticate` header.
  static func field(_ name: String, in header: String?) -> String? {
    guard let header, let match = try? Regex("(?:^|[\\s,])\(name)=(?:\"([^\"]*)\"|([^\\s,]+))").firstMatch(in: header) else { return nil }
    return (match.output[1].substring ?? match.output[2].substring).map(String.init)
  }

  private static func wellKnown(_ name: String, _ url: URL, root: Bool = false) -> URL? {
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    let path = root ? "" : parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
    parts.path = "/.well-known/\(name)\(path)"
    parts.query = nil
    return parts.url
  }

  private static func plain(_ url: URL) -> String { let text = url.absoluteString; return text.hasSuffix("/") ? String(text.dropLast()) : text }

  // MARK: Signing in

  @MainActor static func signIn(to server: URL, name: String, challenge: String?, keeping scope: String? = nil) async throws -> Session {
    var place = try await find(server, challenge: challenge)
    // Asking for more later mustn't lose what was granted before.
    if let scope { place.scope = Set((place.scope ?? "").split(separator: " ") + scope.split(separator: " ")).sorted().joined(separator: " ") }
    guard let register = place.register else { throw Problem(message: "\(name) only lets apps in that it has approved, and wheel.ai isn't one yet. If \(name) gives you a token, add it by address instead.") }
    let state = WebForm.random(), verifier = WebForm.random()
    var client: Client!, back = ""
    let callback = try await SignInPage.visit { redirect in
      back = redirect
      let card: JSON = .object([
        "client_name": .string("wheel.ai"), "application_type": .string("native"), "redirect_uris": .array([.string(redirect)]), "token_endpoint_auth_method": .string("none"),
        "grant_types": .array([.string("authorization_code"), .string("refresh_token")]), "response_types": .array([.string("code")]),
      ])
      let made = try await post(register, Data(card.text.utf8), "application/json")
      guard let id = made["client_id"]?.string else { throw Problem(message: "\(name) wouldn't let wheel.ai sign in.") }
      client = Client(id: id, secret: made["client_secret"]?.string, resource: place.resource, token: place.token, revoke: place.revoke)
      return page(place, client: id, redirect: redirect, state: state, verifier: verifier)
    }
    let code = try read(callback.fields, state: state, place: place, name: name)
    return try await redeem(["grant_type": "authorization_code", "code": code, "redirect_uri": back, "code_verifier": verifier], client, scope: place.scope)
  }

  static func page(_ place: Place, client: String, redirect: String, state: String, verifier: String) -> URL {
    var parts = URLComponents(url: place.authorize, resolvingAgainstBaseURL: false)!
    var fields = ["response_type": "code", "client_id": client, "redirect_uri": redirect, "state": state, "resource": place.resource,
                  "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL, "code_challenge_method": "S256"]
    fields["scope"] = place.scope
    parts.percentEncodedQuery = [parts.percentEncodedQuery, WebForm.encode(fields)].compactMap { $0 }.joined(separator: "&")
    return parts.url!
  }

  /// The code, once it's certain this answer is to our question and from the right place.
  static func read(_ fields: [String: String], state: String, place: Place, name: String) throws -> String {
    let wrong = Problem(message: "That sign-in didn't match this phone. Try again.")
    guard fields["state"] == state else { throw wrong }
    if let issuer = fields["iss"] { guard issuer == place.issuer else { throw wrong } } else if place.namesItself { throw wrong }
    if let error = fields["error"] { if error == "access_denied" { throw CancellationError() }; throw Problem(message: fields["error_description"] ?? "\(name) answered with \(error).") }
    guard let code = fields["code"] else { throw wrong }
    return code
  }

  static func renew(_ session: Session) async throws -> Session {
    guard let refresh = session.refresh, let client = session.client else { throw MCP.Failure.signIn(nil) }
    var next = try await redeem(["grant_type": "refresh_token", "refresh_token": refresh], client, scope: session.scope)
    next.refresh = next.refresh ?? refresh
    return next
  }

  static func end(_ session: Session) async {
    guard let client = session.client, let revoke = client.revoke else { return }
    var fields = ["token": session.refresh ?? session.access, "client_id": client.id]
    fields["client_secret"] = client.secret
    _ = try? await post(revoke, Data(WebForm.encode(fields).utf8), "application/x-www-form-urlencoded")
  }

  private static func redeem(_ fields: [String: String], _ client: Client, scope: String?) async throws -> Session {
    var fields = fields.merging(["client_id": client.id, "resource": client.resource]) { $1 }
    fields["client_secret"] = client.secret
    let made = try await post(client.token, Data(WebForm.encode(fields).utf8), "application/x-www-form-urlencoded")
    guard let access = made["access_token"]?.string else { throw MCP.Failure.signIn(nil) }
    return Session(access: access, refresh: made["refresh_token"]?.string, expires: made["expires_in"]?.number.map { .now.addingTimeInterval($0) }, scope: made["scope"]?.string ?? scope, client: client)
  }

  // MARK: Requests

  /// Nil when there's nothing there.
  private static func read(_ url: URL) async throws -> JSON? {
    let (data, response) = try await Web.session.data(for: URLRequest(url: url, timeoutInterval: 20))
    return (response as? HTTPURLResponse)?.statusCode == 200 ? try? JSONDecoder().decode(JSON.self, from: data) : nil
  }

  private static func post(_ url: URL, _ body: Data, _ type: String) async throws -> JSON {
    var request = URLRequest(url: url, timeoutInterval: 30)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue(type, forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await Web.session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0, json = try? JSONDecoder().decode(JSON.self, from: data)
    if (200..<300).contains(status) { return json ?? .null }
    // The sign-in itself is no longer good, which is different from the service having a bad day.
    if json?["error"]?.string == "invalid_grant" || json?["error"]?.string == "invalid_client" { throw MCP.Failure.signIn(nil) }
    throw Problem(message: json?["error_description"]?.string ?? "The sign-in failed with error \(status).")
  }
}
