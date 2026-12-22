import CryptoKit
import Foundation

/// "Continue with ChatGPT": lets an open-source app use the person's own ChatGPT plan.
/// https://developers.openai.com/siwc/token-sharing-open-source/sign-in
enum ChatGPT {
  struct Session: Codable, Equatable, Sendable {
    var clientID: String
    var subject: String
    var email: String?
    var idToken: String
    var accessToken: String
    var refreshToken: String
    var expires: Date
  }

  static let issuer = "https://auth.openai.com"
  static let resource = "https://api.openai.com/v1"
  static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

  /// One attempt's secrets, checked again when the browser comes back.
  struct Attempt {
    let state = WebForm.random(), nonce = WebForm.random(), verifier = WebForm.random()
    let host: String
    let redirect: String

    var url: URL {
      var parts = URLComponents(string: "\(ChatGPT.issuer)/api/accounts/authorize")!
      let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
      parts.queryItems = [
        "client_id": "dynamic_agent_client", "agent_name_hint": "wheel.ai", "ext_agent_host_id": host, "response_type": "code",
        "redirect_uri": redirect, "scope": ChatGPT.scopes, "resource": ChatGPT.resource, "state": state, "nonce": nonce,
        "code_challenge_method": "S256", "code_challenge": challenge,
      ].map(URLQueryItem.init).sorted { $0.name < $1.name }
      return parts.url!
    }

    /// The code and the client id OpenAI issued for this phone.
    func read(_ callback: URLComponents) throws -> (code: String, clientID: String) {
      let items = callback.fields
      guard items["state"] == state else { throw AgentError.server("That sign-in didn't match this phone. Try again.") }
      if let error = items["error"] { throw AgentError.server(error == "access_denied" ? "ChatGPT sign-in was cancelled." : items["error_description"] ?? error) }
      guard let code = items["code"], let client = items["client_id"], client != "dynamic_agent_client" else { throw AgentError.server("ChatGPT didn't finish signing in. Try again.") }
      return (code, client)
    }
  }

  /// The same phone must always present the same id, or OpenAI treats it as a new one.
  private static var hostID: String {
    if let saved = Keychain.read("host") { return String(decoding: saved, as: UTF8.self) }
    let id = "urn:uuid:\(UUID().uuidString.lowercased())"
    Keychain.write("host", Data(id.utf8))
    return id
  }

  static func signIn() async throws -> Session {
    let host = hostID
    var attempt: Attempt!
    let callback = try await SignInPage.visit { redirect in
      attempt = Attempt(host: host, redirect: redirect)
      return attempt.url
    }
    let (code, client) = try attempt.read(callback)
    let tokens = try await post("oauth/token", ["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": attempt.verifier, "redirect_uri": attempt.redirect, "resource": resource])
    guard tokens["scope"]?.string?.split(separator: " ").contains("chatgpt.tokens.use.direct") == true else {
      throw AgentError.server("ChatGPT didn't give wheel.ai permission to use your plan.")
    }
    guard let idToken = tokens["id_token"]?.string else { throw AgentError.keyRejected }
    let claims = try await IDToken.verify(idToken, audience: client, nonce: attempt.nonce)
    return try session(tokens, client: client, subject: claims["sub"]?.string ?? "", email: claims["email"]?.string, idToken: idToken)
  }

  static func refresh(_ old: Session) async throws -> Session {
    let tokens = try await post("oauth/token", ["grant_type": "refresh_token", "client_id": old.clientID, "refresh_token": old.refreshToken, "resource": resource])
    return try session(tokens, client: old.clientID, subject: old.subject, email: old.email, idToken: tokens["id_token"]?.string ?? old.idToken, refresh: old.refreshToken)
  }

  static func revoke(_ session: Session) async {
    _ = try? await post("oauth/revoke", ["token": session.refreshToken, "token_type_hint": "refresh_token", "client_id": session.clientID])
  }

  private static func session(_ tokens: JSON, client: String, subject: String, email: String?, idToken: String, refresh: String? = nil) throws -> Session {
    guard let access = tokens["access_token"]?.string, let refresh = tokens["refresh_token"]?.string ?? refresh else { throw AgentError.keyRejected }
    return Session(clientID: client, subject: subject, email: email, idToken: idToken, accessToken: access, refreshToken: refresh, expires: .now.addingTimeInterval(tokens["expires_in"]?.number ?? 3600))
  }

  private static func post(_ path: String, _ form: [String: String]) async throws -> JSON {
    var request = URLRequest(url: URL(string: "\(issuer)/api/accounts/\(path)")!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(WebForm.encode(form).utf8)
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw AgentError.offline }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AgentError.keyRejected }
    return data.isEmpty ? .null : try JSONDecoder().decode(JSON.self, from: data)
  }
}

nonisolated enum IDToken {
  static func verify(_ token: String, audience: String, nonce: String) async throws -> JSON {
    let (data, _) = try await URLSession.shared.data(from: URL(string: "https://auth.openai.com/.well-known/jwks.json")!)
    return try verify(token, keys: JSONDecoder().decode(JSON.self, from: data), audience: audience, nonce: nonce, now: .now)
  }

  static func verify(_ token: String, keys: JSON, audience: String, nonce: String, now: Date) throws -> JSON {
    let bad = AgentError.server("ChatGPT's sign-in couldn't be verified. Try again.")
    let parts = token.split(separator: ".").map(String.init)
    guard parts.count == 3, let head = Data(base64URL: parts[0]), let body = Data(base64URL: parts[1]), let signature = Data(base64URL: parts[2]) else { throw bad }
    let header = try JSONDecoder().decode(JSON.self, from: head), claims = try JSONDecoder().decode(JSON.self, from: body)
    guard header["alg"]?.string == "RS256", let key = keys["keys"]?.array?.first(where: { $0["kid"] == header["kid"] }),
          let n = key["n"]?.string.flatMap({ Data(base64URL: $0) }), let e = key["e"]?.string.flatMap({ Data(base64URL: $0) }),
          let rsa = SecKeyCreateWithData(der(0x30, der(0x02, positive(n)) + der(0x02, positive(e))) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil),
          SecKeyVerifySignature(rsa, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil)
    else { throw bad }
    let audiences = claims["aud"]?.array?.compactMap(\.string) ?? [claims["aud"]?.string].compactMap { $0 }
    guard claims["iss"]?.string == "https://auth.openai.com", audiences.contains(audience), claims["nonce"]?.string == nonce, claims["exp"]?.number ?? 0 > now.timeIntervalSince1970 else { throw bad }
    return claims
  }

  // Security wants an RSA key as a DER sequence of two integers.
  private static func der(_ tag: UInt8, _ body: Data) -> Data {
    if body.count < 128 { return Data([tag, UInt8(body.count)]) + body }
    let size = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }.drop { $0 == 0 }
    return Data([tag, 0x80 | UInt8(size.count)]) + size + body
  }
  private static func positive(_ n: Data) -> Data { n.first ?? 0 >= 128 ? Data([0]) + n : n }
}

nonisolated extension Data {
  var base64URL: String { base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
  init?(base64URL text: String) {
    let plain = text.replacing("-", with: "+").replacing("_", with: "/")
    self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
  }
}
