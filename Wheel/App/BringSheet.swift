import SwiftUI
import UniformTypeIdentifiers

/// Something from elsewhere that's on its way in.
struct Delivery: Identifiable {
  enum Kind { case nothing, files([URL]), code(String), link }
  let id = UUID()
  var kind = Kind.nothing
  /// The app it's a newer version of.
  var over: String?
}

/// Brings in an app made somewhere else: pick a file or paste its code, watch it being tried, and hear what's different here.
struct BringSheet: View {
  let delivery: Delivery
  @Environment(Library.self) private var library
  @Environment(Connection.self) private var connection
  @Environment(Router.self) private var router
  @Environment(\.dismiss) private var dismiss
  @State private var stage = Stage.choosing
  @State private var picking = false
  @State private var connecting = false
  @State private var copied = false
  @State private var error: String?
  @State private var work: Task<Void, Never>?

  private enum Stage { case choosing, working(Importer.Step), done(String, Importer.Brought) }
  static let request = "Give me this artifact as a zip file with everything it needs to run: every file exactly as it is, and the main page as index.html at the top."

  var body: some View {
    NavigationStack {
      Group {
        switch stage {
        case .choosing: choices
        case .working(let step): working(step)
        case .done(let id, let brought): done(id, brought)
        }
      }
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).presentationDetents([isDone ? .fraction(0.62) : .medium, .large]).presentationBackground(Color(uiColor: .systemGroupedBackground))
    .fileImporter(isPresented: $picking, allowedContentTypes: Crate.kinds) { result in
      switch result {
      // One of wheel.ai's own has a sheet of its own.
      case .success(let place) where place.pathExtension.lowercased() == "wheel": dismiss(); router.receive(place)
      case .success(let place): bring { try await Crate.read([place]) }
      case .failure(let problem): error = problem.localizedDescription
      }
    }
    .alert("That didn't work", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {} message: { Text(error ?? "") }
    .sheet(isPresented: $connecting) { ConnectView() }
    .task {
      switch delivery.kind {
      case .files(let places): bring { try await Crate.read(places) }
      case .code(let text): paste(text)
      case .nothing, .link: break
      }
    }
    .onDisappear { work?.cancel() }
  }

  private var isDone: Bool { if case .done = stage { true } else { false } }
  private var title: String {
    if isDone { return "" }
    return delivery.over == nil ? "Bring in an app" : "Replace the page"
  }

  // MARK: Choosing

  private var choices: some View {
    List {
      Section {
        Button("Choose a File", systemImage: "folder") { picking = true }
        // iOS shows its own button for this, because then it needn't ask whether pasting is all right.
        HStack {
          Label("Paste its code", systemImage: "doc.on.clipboard")
          Spacer()
          PasteButton(payloadType: String.self) { texts in if let text = texts.first { paste(text) } }.labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small).tint(Color(uiColor: .systemGray))
        }
      } footer: {
        Text(delivery.over == nil ? "A web page, a zip, or React code. It runs here the way it did there, and your agent can change it." : "What you've saved in it stays, and you can go back to the version you have now. It has to ask again before it uses anything of yours.")
      }
      if delivery.over == nil {
        Section { NavigationLink("Pages from Your Agents") { MailboxView() } } footer: { Text("Connect Claude, Grok Bot, Muse, Dots or another agent once, and what it makes comes in by itself.") }
      }
      Section {
        VStack(alignment: .leading, spacing: 10) {
          Text(Self.request)
          Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = Self.request; withAnimation { copied = true } }
            .font(.subheadline.weight(.medium)).buttonStyle(.borderless).contentTransition(.symbolEffect(.replace))
        }.padding(.vertical, 4)
      } header: { Text("From Claude") } footer: {
        Text("Send that in the chat that made it, save the zip to Files, then choose it here. A link isn't enough, because Claude doesn't give other apps the page behind it. Anything you saved in it there doesn't come along.")
      }
    }
  }

  // MARK: Trying it

  private func working(_ step: Importer.Step) -> some View {
    VStack(spacing: 20) {
      Vessel(seed: delivery.id.uuidString, lines: lines(step)).frame(width: 120, height: 120).accessibilityHidden(true)
      Text(words(step)).font(.headline).monospacedDigit().contentTransition(.numericText()).animation(.smooth, value: step)
    }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
  }

  private func words(_ step: Importer.Step) -> String {
    switch step {
    case .sorting: "Unpacking it"
    case .fetching(let done, let all): all > 3 ? "Getting what it uses, \(done) of \(all)" : "Getting what it uses"
    case .trying: "Trying it out"
    }
  }
  private func lines(_ step: Importer.Step) -> Int {
    switch step {
    case .sorting: 20
    case .fetching(let done, let all): 30 + 60 * done / max(all, 1)
    case .trying: 150
    }
  }

  private func paste(_ text: String) {
    guard let crate = Crate(pasted: text) else {
      error = Crate.isLink(text) ? "That's a link. Ask Claude for the files as shown below, or open the page and copy its code." : "That doesn't look like a whole page or a React component."
      return
    }
    bring { crate }
  }

  private func bring(_ crate: @escaping () async throws -> Crate) {
    withAnimation(.smooth) { stage = .working(.sorting) }
    work = Task {
      do {
        let crate = try await crate(), old = delivery.over.flatMap { id in library[id].flatMap { library.code(id, $0.current) } }
        let brought = try await Importer.run(crate, over: old.map { Source($0) }) { step in stage = .working(step) }
        try Task.checkCancellation()
        let id = try library.bring(brought, named: crate.name, over: delivery.over)
        // With nothing to say, the app says it best.
        if brought.notes.isEmpty { open(id) } else { withAnimation(.smooth) { stage = .done(id, brought) } }
      } catch {
        guard !Task.isCancelled else { return }
        withAnimation(.smooth) { stage = .choosing }
        self.error = error.localizedDescription
      }
    }
  }

  // MARK: What's different

  @ViewBuilder private func done(_ id: String, _ brought: Importer.Brought) -> some View {
    let app = library[id]
    VStack(spacing: 0) {
      if let app {
        IconArt(symbol: app.symbol, tint: app.tint, choice: app.icon, picture: library.picture(of: app)).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 15, style: .continuous))
        Text(app.name).font(.title3.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 10)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(brought.notes, id: \.self) { Text($0).frame(maxWidth: .infinity, alignment: .leading) }
        }.padding(.top, 22)
      }.scrollBounceBehavior(.basedOnSize).padding(.bottom, 16)
      VStack(spacing: 10) {
        Button { open(id) } label: { Text("Open").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).foregroundStyle(Color(uiColor: .systemBackground))
        if brought.canAdapt { Button { adapt(id) } label: { Text("Have Your Agent Fix It").frame(maxWidth: .infinity) }.buttonStyle(.bordered) }
      }.controlSize(.large).padding(.bottom, 12)
    }.padding(.horizontal, 24)
  }

  private func adapt(_ id: String) {
    guard let agent = connection.agent else { connecting = true; return }
    library.change(id, Maker.adapt, with: agent)
    open(id)
  }

  private func open(_ id: String) {
    dismiss()
    guard delivery.over == nil else { return }
    Task {
      // The app grows out of its card, which has to be there first.
      try? await Task.sleep(for: .milliseconds(450))
      router.opened = .init(id: id)
    }
  }
}
