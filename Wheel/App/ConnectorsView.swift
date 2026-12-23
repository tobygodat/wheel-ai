import SwiftUI

/// Services your apps can use. Each opens its own sign-in page; nothing is typed in here.
struct ConnectorsView: View {
  @Environment(Connectors.self) private var connectors
  @State private var busy: String?
  @State private var error: String?

  var body: some View {
    ScrollViewReader { page in
      list.onChange(of: connectors.all.count) { old, new in if new > old { withAnimation { page.scrollTo("connected", anchor: .center) } } }
    }
    .navigationTitle("Connectors").navigationBarTitleDisplayMode(.inline)
    .alert("Couldn't connect", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {} message: { Text(error ?? "") }
  }

  private var list: some View {
    List {
      if !connectors.all.isEmpty {
        Section {
          ForEach(connectors.all) { one in
            NavigationLink { ConnectorView(id: one.id) } label: { LabeledContent(one.name) { if one.signedOut { Text("Signed out") } } }
          }
        } header: { Text("Connected").id("connected") }
      }
      Section {
        ForEach(Connector.known.filter { connectors[$0.id] == nil }) { one in
          Button { connect(one.id) } label: {
            HStack { Text(one.name); Spacer(); if busy == one.id { ProgressView() } }.contentShape(.rect)
          }.disabled(busy != nil)
        }
        NavigationLink("Another Service") { ServiceForm() }
      } header: { Text("Add") } footer: {
        Text("You sign in on the service's own page, and the sign-in stays on this phone. Each app asks before it reads from a service, and again before it changes anything there. Zapier can reach Gmail, Google Calendar, Slack and many others.")
      }
    }
  }

  private func connect(_ id: String) {
    busy = id
    Task {
      defer { busy = nil }
      do { try await connectors.connect(id) } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
}

private struct ConnectorView: View {
  let id: String
  @Environment(Connectors.self) private var connectors
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss
  @State private var leaving = false
  @State private var error: String?

  var body: some View {
    List {
      if let one = connectors[id] {
        if one.signedOut { Section { Button("Sign In Again") { signIn() } } footer: { Text(error ?? "\(one.name) ended this sign-in. Apps that use it are waiting for it.") } }
        Section {
          Toggle("Agent can look at it", isOn: Binding { one.agentCanLook } set: { connectors.allowLooking($0, at: id) }).tint(.green)
        } footer: { Text("Lets your agent read a few items when you ask for an app, so it knows what they look like. What it reads is sent to the agent's company.") }
        tools("Can read", one.tools.filter(\.reads))
        tools("Can change", one.tools.filter { !$0.reads })
        Section { Button("Disconnect", role: .destructive) { leaving = true } } footer: { Text(one.url.host() ?? "") }
          .confirmationDialog("Disconnect \(one.name)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { connectors.disconnect(id); library.forget(connector: id); dismiss() }
          } message: { Text("Apps that use it stop updating. What they've already saved stays until you delete them.") }
      }
    }.navigationTitle(connectors[id]?.name ?? "").navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private func tools(_ title: String, _ tools: [Tool]) -> some View {
    if !tools.isEmpty { Section { DisclosureGroup { ForEach(tools, id: \.name) { Text($0.title).font(.subheadline) } } label: { LabeledContent(title, value: tools.count.formatted()) } } }
  }

  private func signIn() {
    Task { do { try await connectors.connect(id); error = nil } catch is CancellationError {} catch { self.error = error.localizedDescription } }
  }
}

/// Any other MCP server, by address.
private struct ServiceForm: View {
  @Environment(Connectors.self) private var connectors
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var address = ""
  @State private var token = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
        TextField("https://example.com/mcp", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        SecureField("Token, if it gave you one", text: $token).textContentType(.password)
      } footer: {
        VStack(alignment: .leading, spacing: 10) {
          Text("The address of an MCP server. Without a token, its sign-in page opens if it has one.")
          if let error { Text(error).foregroundStyle(.red) }
        }
      }
      Section {
        Button { connect() } label: { HStack { Text("Connect").fontWeight(.medium); Spacer(); if busy { ProgressView() } } }.disabled(busy || address.isEmpty || name.isEmpty)
      }
    }.navigationTitle("Another Service").navigationBarTitleDisplayMode(.inline)
  }

  private func connect() {
    let clean = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard let url = URL(string: clean(address)) else { error = "That isn't an address."; return }
    busy = true; error = nil
    Task {
      defer { busy = false }
      do { try await connectors.connect(clean(name), url, token: clean(token).isEmpty ? nil : clean(token)); dismiss() }
      catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
}

/// What one app has been allowed to do, with a way to take each back.
struct PermissionsView: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(Connectors.self) private var connectors
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        if let on = app.reminding {
          Section {
            Toggle(isOn: Binding { library[app.id]?.reminding ?? on } set: { yes in Task { await library.remind(yes, for: app.id) } }) {
              Text("Reminders")
              Text(coming)
            }.tint(.green)
          }
        }
        if !app.allowed.isEmpty || app.reminding == nil { Section {
          ForEach(app.allowed.sorted(), id: \.self) { permission in
            let (title, detail) = words(permission)
            HStack {
              VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.subheadline).foregroundStyle(.secondary) }
              Spacer()
              Button("Remove") { withAnimation { library.revoke(permission, from: app.id) } }.buttonStyle(.bordered).controlSize(.small)
            }
          }
          if app.allowed.isEmpty { Text("Nothing").foregroundStyle(.secondary) }
        } footer: { Text("\(app.name) asks again the next time it needs something you've removed.") } }
      }
      .navigationTitle("Permissions").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }.tint(.primary).presentationDetents([.medium, .large]).presentationBackground(Color(uiColor: .systemGroupedBackground))
  }

  /// The next one, so turning them off is a choice about something.
  private var coming: String {
    guard library[app.id]?.reminding == true else { return "None will be sent" }
    let next = (library[app.id]?.reminders ?? []).compactMap { one in one.slots(after: .now).first.map { (one.title, $0.next) } }.min { $0.1 < $1.1 }
    return next.map { "Next: \($0.0), \($0.1.formatted(.dateTime.month().day().hour().minute()))" } ?? "None coming up"
  }

  private func words(_ permission: String) -> (String, String) {
    if permission == AppRecord.agent { return ("Your agent", "Ask it things") }
    if let place = AppRecord.opened(permission) { return (place, "Open links") }
    if let id = AppRecord.app(permission) { return (library[id]?.name ?? "A deleted app", "Read what it has saved") }
    let parts = permission.split(separator: "/", maxSplits: 1).map(String.init)
    if parts.count == 2 { return (connectors.name(parts[0]) ?? parts[0], connectors[parts[0]]?.tools.first { $0.name == parts[1] }?.title ?? parts[1]) }
    if let name = connectors.name(permission) { return (name, "Read") }
    return (permission, "Load data")
  }
}
