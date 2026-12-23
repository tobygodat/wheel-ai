import SwiftUI

/// Pick an agent. Nothing goes anywhere until someone does this, and it says where things will go.
struct ConnectView: View {
  @Environment(Connection.self) private var connection
  @Environment(Connectors.self) private var connectors
  @Environment(Mailbox.self) private var mailbox
  @Environment(\.dismiss) private var dismiss
  @State private var models: [Connection.Model] = []
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      List {
        if let saved = connection.saved { connected(saved) } else { choices }
        Section { NavigationLink { ConnectorsView() } label: { LabeledContent("Connectors") { if !connectors.all.isEmpty { Text(connectors.all.count.formatted()) } } } } footer: { Text("Let your apps use Linear, Notion, Todoist and others.") }
        Section { NavigationLink { MailboxView() } label: { LabeledContent("Pages from Your Agents") { if !mailbox.senders.isEmpty { Text(mailbox.senders.count.formatted()) } } } } footer: { Text("What Claude, Grok Bot, Muse, Dots and others make for you turns up here too.") }
      }
        .navigationTitle(connection.saved == nil ? "Connect an agent" : "Agent").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .alert("Couldn't connect", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {} message: { Text(error ?? "") }
    }.tint(.primary)
  }

  @ViewBuilder private var choices: some View {
    Section {
      Button { chatGPT() } label: { row("ChatGPT", "Sign in and use your ChatGPT plan") { if busy { ProgressView() } } }.disabled(busy)
      NavigationLink { KeyForm(kind: .claude, done: { dismiss() }) } label: { row("Claude", "Uses an API key, billed by Anthropic") {} }
      NavigationLink { KeyForm(kind: .openAI, done: { dismiss() }) } label: { row("OpenAI", "Uses an API key, billed by OpenAI") {} }
      NavigationLink { KeyForm(kind: .other, done: { dismiss() }) } label: { row("Something else", "Any server that speaks the OpenAI chat format") {} }
    } footer: {
      Text("Your agent writes the apps. It gets what you ask for and, when you change an app, that app's code and saved data. All of that goes straight there from this phone, and sign-ins stay in its Keychain.")
    }
  }

  @ViewBuilder private func connected(_ saved: Connection.Saved) -> some View {
    Section {
      LabeledContent("Connected to", value: saved.session?.email ?? saved.base?.host() ?? saved.kind.name)
      if models.isEmpty { LabeledContent("Model", value: saved.model) } else {
        Picker("Model", selection: Binding { saved.model } set: { connection.choose(model: $0) }) {
          ForEach(models) { Text($0.name).tag($0.id) }
          if !models.contains(where: { $0.id == saved.model }) { Text(saved.model).tag(saved.model) }
        }
      }
      if saved.kind == .chatGPT { Link("Manage usage", destination: URL(string: "https://chatgpt.com/settings/usage")!) }
    }
    .task {
      let secret = saved.kind == .chatGPT ? try? await connection.freshToken() : saved.secret
      models = (try? await Connection.models(kind: saved.kind, secret: secret ?? "", base: saved.base)) ?? []
    }
    Section { Button("Disconnect", role: .destructive) { connection.disconnect(); models = [] } } footer: { Text("Your apps stay and keep working.") }
  }

  private func row(_ title: String, _ detail: String, @ViewBuilder trailing: () -> some View) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.subheadline).foregroundStyle(.secondary) }
      Spacer()
      trailing()
    }.contentShape(.rect)
  }

  private func chatGPT() {
    busy = true
    Task {
      defer { busy = false }
      do {
        let session = try await ChatGPT.signIn()
        guard let model = try await Connection.models(kind: .chatGPT, secret: session.accessToken, base: nil).first else { throw AgentError.server("Your ChatGPT plan has no models wheel.ai can use.") }
        connection.connect(.init(kind: .chatGPT, secret: "", model: model.id, session: session))
        dismiss()
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
}

private struct KeyForm: View {
  let kind: Connection.Kind
  let done: () -> Void
  @Environment(Connection.self) private var connection
  @State private var key = ""
  @State private var address = ""
  @State private var model = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    Form {
      Section {
        if kind == .other {
          TextField("https://example.com/v1", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          TextField("Model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        SecureField(kind == .other ? "Key, if it needs one" : "API key", text: $key).textContentType(.password)
      } footer: {
        VStack(alignment: .leading, spacing: 10) {
          if let page { Link("Get a key", destination: page).font(.footnote.weight(.medium)) }
          if kind == .claude { Text("Max, Ultra and Team plans come with monthly API credits, which this key can use. [Claim them on claude.ai](https://claude.ai/settings/billing).") }
          Text("Connecting lets wheel.ai send your requests, and the code and saved data of apps you change, to \(company).")
          if let error { Text(error).foregroundStyle(.red) }
        }
      }
      Section {
        Button { connect() } label: { HStack { Text("Connect").fontWeight(.medium); Spacer(); if busy { ProgressView() } } }
          .disabled(busy || (kind == .other ? address.isEmpty : key.isEmpty))
      }
    }.navigationTitle(kind.name).navigationBarTitleDisplayMode(.inline)
  }

  private var company: String { switch kind { case .claude: "Anthropic"; case .openAI, .chatGPT: "OpenAI"; case .other: "that server" } }
  private var page: URL? {
    switch kind {
    case .claude: URL(string: "https://platform.claude.com/settings/keys")
    case .openAI: URL(string: "https://platform.openai.com/api-keys")
    default: nil
    }
  }

  private func connect() {
    busy = true; error = nil
    Task {
      defer { busy = false }
      let secret = key.trimmingCharacters(in: .whitespacesAndNewlines), base = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))
      do {
        let models = try await Connection.models(kind: kind, secret: secret, base: kind == .other ? base : nil)
        guard let first = models.first else { throw AgentError.server("That key has no models it can use.") }
        let chosen = kind == .claude ? models.first { $0.id == Claude.standard }?.id : model.isEmpty ? nil : model
        connection.connect(.init(kind: kind, secret: secret, model: chosen ?? first.id, base: kind == .other ? base : nil))
        done()
      } catch { self.error = error.localizedDescription }
    }
  }
}
