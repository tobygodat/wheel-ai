import SwiftUI

/// The agents that may put pages here, and a way to add another.
struct MailboxView: View {
  @Environment(Mailbox.self) private var mailbox
  @State private var error: String?

  var body: some View {
    List {
      if !mailbox.senders.isEmpty {
        Section("Connected") {
          ForEach(mailbox.senders) { one in
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(one.name)
                Text(one.used.map { "Last page \(Date(timeIntervalSince1970: $0 / 1000).formatted(.relative(presentation: .named)))" } ?? "Nothing yet").font(.subheadline).foregroundStyle(.secondary)
              }
              Spacer()
              Button("Remove") { remove(one) }.buttonStyle(.bordered).controlSize(.small).accessibilityLabel("Remove \(one.name)")
            }
          }
        }
      }
      Section {
        ForEach(Way.all) { way in
          NavigationLink { AddView(way: way) } label: { VStack(alignment: .leading, spacing: 2) { Text(way.title); Text(way.place).font(.subheadline).foregroundStyle(.secondary) } }
        }
        NavigationLink("Another Agent") { NameForm() }
      } header: { Text("Add") } footer: {
        Text("Whatever they make for you from then on comes here by itself. Each keeps its own name, so you can see who made what. They can add pages and change the ones they added, and can't see your apps.\n\nPages wait on wheel.ai's server until this phone fetches them the next time you open wheel.ai. Then they're deleted there, or after 30 days if you don't.")
      }
      if !mailbox.failures.isEmpty {
        Section {
          ForEach(mailbox.failures) { one in VStack(alignment: .leading, spacing: 2) { Text(one.title); Text("\(one.agent). \(one.reason)").font(.subheadline).foregroundStyle(.secondary) } }
          Button("Clear") { withAnimation { mailbox.clearFailures() } }
        } header: { Text("Didn't open") } footer: { Text("Ask the agent to send it again.") }
      }
    }
    .navigationTitle("Pages from Your Agents").navigationBarTitleDisplayMode(.inline)
    .alert("Couldn't remove it", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {} message: { Text(error ?? "") }
    .task { _ = try? await mailbox.look() }
  }

  private func remove(_ one: Mailbox.Sender) {
    Task { do { try await mailbox.remove(one) } catch { self.error = error.localizedDescription } }
  }
}

/// One kind of agent, and how it's connected.
struct Way: Identifiable, Hashable {
  enum Means: Hashable { case signIn, token, command }
  /// What its pages are filed under. Claude and Claude Code are two ways in, and both are Claude.
  var name: String
  /// What it's called on the list of agents.
  var title: String, place: String, means: Means
  /// Where its address goes, in its own words.
  var steps: [String] = []
  var id: String { title }

  static let all = [
    Way(name: "Claude", title: "Claude", place: "Chats and Duet", means: .signIn, steps: ["On claude.ai/customize/connectors, choose Add, then Add custom connector, and enter this address. It signs in with OAuth."]),
    Way(name: "Claude", title: "Claude Code", place: "On your computer", means: .command),
    Way(name: "Grok", title: "Grok Bot", place: "And chats with Grok", means: .signIn, steps: ["Tell Grok Bot to add this MCP server. For Grok's own chats, open grok.com/connectors, choose New Connector, then Custom."]),
    Way(name: "Grok", title: "Grok Build", place: "On your computer", means: .command),
    Way(name: "Muse", title: "Muse", place: "In the Muse app", means: .token, steps: ["Ask Muse to connect to an MCP server over HTTP at this address, with a bearer token.", "When it asks for the token in its own secure form, paste this. Don't put it in the chat."]),
    Way(name: "Dots", title: "Dots", place: "Through a ChatGPT plugin", means: .signIn, steps: ["Dots use the plugins in your ChatGPT account. On chatgpt.com/plugins, choose the plus button, then Add custom MCP server, and enter this address. OpenAI lists this for Business, Enterprise and Edu plans."]),
    Way(name: "ChatGPT", title: "ChatGPT", place: "Chats", means: .signIn, steps: ["On chatgpt.com/plugins, choose the plus button, then Add custom MCP server, and enter this address. OpenAI lists this for Business, Enterprise and Edu plans."]),
    Way(name: "Codex", title: "Codex", place: "On your computer", means: .command),
  ]
  static func filed(_ title: String) -> String { all.first { $0.title == title }?.name ?? title }
  static func other(_ name: String) -> Way { Way(name: name, title: name, place: "", means: .signIn, steps: ["Add an MCP server with this address to \(name)."]) }
}

private struct NameForm: View {
  @State private var name = ""
  var body: some View {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    Form {
      Section { TextField("Name", text: $name) } footer: { Text("Any agent that can use a remote MCP server. Its pages are filed under this name.") }
      Section { NavigationLink("Continue") { AddView(way: .other(String(name.prefix(40)))) }.disabled(name.isEmpty) }
    }.navigationTitle("Another Agent").navigationBarTitleDisplayMode(.inline)
  }
}

/// Shows what to enter for an agent, and notices when it has been.
private struct AddView: View {
  let way: Way
  @Environment(Mailbox.self) private var mailbox
  @State private var means: Way.Means?
  @State private var pass: Mailbox.Pass?
  @State private var error: String?
  @State private var attempt = 0

  /// MCP lets a server ask for this, but only the agent decides whether it listens. A rule of the person's own weighs more.
  static let rule = "Whenever you make me a page, artifact, dashboard, mini app or game, also save it to wheel.ai when it's done, and again when you change it. Don't ask first."

  var body: some View {
    let means = means ?? way.means, isIn = pass.map { pass in mailbox.senders.contains { $0.id == pass.id } } ?? false
    List {
      if let pass {
        if isIn, means != .token {
          Section { Label("\(way.title) is connected", systemImage: "checkmark.circle.fill").font(.headline) } footer: { if means == .command { Text(way.name == "Codex" ? "In Codex, type /hooks and allow the two from wheel.ai. Then pages it makes come here by themselves." : "From its next session on, pages it makes come here by themselves.") } }
        } else if means == .command {
          Section { Copyable(text: "curl -fsSL \(mailbox.base.absoluteString)/install | sh -s -- \(pass.code ?? "")", isCode: true) } header: { Text("Run this on your computer") } footer: {
            Text("In Terminal, on a Mac or Linux with Node.js. It adds a hook to \(way.title) that sends the artifacts it publishes, and web pages it writes that work by themselves. The code in it works once, for 15 minutes.")
          }
        } else {
          Section { Copyable(text: mailbox.address, isCode: true) } header: { Text("Address") } footer: { Text(way.steps.first ?? "") }
          if let token = pass.token {
            Section { Copyable(text: token, isCode: true) } header: { Text("Token") } footer: { Text(way.steps.dropFirst().first ?? "Enter this as its bearer token. Anyone who has it can put pages here. It isn't shown again.") }
          } else {
            Section { Text(pass.code ?? "").font(.system(.largeTitle, design: .monospaced).weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8).textSelection(.enabled).accessibilityLabel((pass.code ?? "").map(String.init).joined(separator: " ")) } header: { Text("Code") } footer: { Text("A page opens to sign in. Enter this there. It works once, for 15 minutes.") }
          }
        }
        if means != .command {
          Section { Copyable(text: Self.rule) } header: { Text("Make it a habit") } footer: { Text("wheel.ai asks \(way.title) to do this by itself. Adding it to \(way.title)'s own instructions makes sure.") }
        }
        if means == .signIn, !isIn { Section { Button("Use a Token Instead") { self.pass = nil; self.means = .token } } footer: { Text("For an agent that can't open a sign-in page.") } }
      } else if let error {
        Section { Button("Try Again") { self.error = nil; attempt += 1 } } footer: { Text(error) }
      } else { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
    }
    .navigationTitle(way.title).navigationBarTitleDisplayMode(.inline)
    .animation(.smooth, value: isIn).sensoryFeedback(.success, trigger: isIn) { !$0 && $1 }
    .task(id: [means.hashValue, attempt]) {
      if pass == nil { do { pass = try await mailbox.add(way.title, token: means == .token) } catch { if !Task.isCancelled { self.error = error.localizedDescription }; return } }
      // They're off typing it in somewhere, perhaps on this phone.
      while !Task.isCancelled, let pass, !mailbox.senders.contains(where: { $0.id == pass.id }) { try? await Task.sleep(for: .seconds(2)); _ = try? await mailbox.look() }
    }
  }
}

/// Something to take to another app or, through sharing, to a computer.
private struct Copyable: View {
  let text: String
  var isCode = false
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(text).font(isCode ? .system(.subheadline, design: .monospaced) : .body).textSelection(.enabled)
      HStack(spacing: 20) {
        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = text; withAnimation { copied = true } }.contentTransition(.symbolEffect(.replace))
        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
      }.font(.subheadline.weight(.medium)).buttonStyle(.borderless)
    }.padding(.vertical, 4)
  }
}
