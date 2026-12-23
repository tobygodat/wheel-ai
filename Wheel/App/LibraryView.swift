import SwiftUI

/// The first screen: what you've made, what it says right now, and a place to ask for more.
struct LibraryView: View {
  @Environment(Library.self) private var library
  @Environment(Connection.self) private var connection
  @Environment(Router.self) private var router
  @Environment(Mailbox.self) private var mailbox
  @Environment(\.scenePhase) private var phase
  @State private var maker = Hand.all
  @State private var request = ""
  @State private var connecting = false
  @State private var deleting: AppRecord?
  @State private var editingIcon: AppRecord?
  @State private var placing: AppRecord?
  @Namespace private var cards

  var body: some View {
    @Bindable var router = router
    let making = library.jobs.values.filter(\.isNew).sorted { $0.id < $1.id }
    let makers = Hand.list(library.apps), maker = makers.contains(maker) ? maker : Hand.all, isResting = router.opened == nil && router.direct == nil
    NavigationStack {
      ScrollView {
        if makers.count > 1 { HandBar(makers: makers, chosen: maker) { choice in withAnimation(.snappy) { self.maker = choice } } }
        if library.apps.isEmpty && making.isEmpty && mailbox.arriving == nil { Empty(pick: { request = $0 }, bring: { router.delivery = .init() }) } else {
          LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            // One list, because a finished app takes the place of the job that made it, under the same id.
            if let page = mailbox.arriving { ArrivingCard(page: page, maker: mailbox.maker(of: page)) }
            ForEach((maker == .all || maker == .here ? making.map(Tile.job) : []) + library.apps.filter(maker.made).map(Tile.app)) { tile in
              Button { router.opened = .init(id: tile.id) } label: {
                switch tile {
                case .job(let job): JobCard(job: job)
                case .app(let app): AppCard(app: app, changing: library.jobs[app.id] != nil)
                }
              }
              .buttonStyle(Dimming()).matchedTransitionSource(id: tile.id, in: cards)
              .contextMenu {
                if case .app(let app) = tile {
                  Button("App Icon", systemImage: "app.badge.checkmark") { editingIcon = app }
                  Button("Add to Home Screen", systemImage: "plus.app") { placing = app }
                  SendLink(app: app) { Label("Send a Copy", systemImage: "square.and.arrow.up") }
                  Button("Delete", systemImage: "trash", role: .destructive) { deleting = app }
                }
              }
            }
          }.padding(.horizontal, 16).padding(.bottom, 16).padding(.top, makers.count > 1 ? 4 : 16)
        }
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("wheel.ai")
      .toolbarTitleDisplayMode(.inlineLarge)
      .toolbar {
        Button("Bring in an app", systemImage: "square.and.arrow.down") { router.delivery = .init() }
        Button(connection.saved == nil ? "Connect agent" : "Agent", systemImage: "person.crop.circle") { connecting = true }
          .labelStyle(AgentLabel(connected: connection.saved != nil))
      }
      .safeAreaBar(edge: .bottom) {
        Composer(prompt: "What do you want to make?", text: $request, send: make).padding(.horizontal, 12).padding(.bottom, 8)
      }
    }
    .fullScreenCover(item: $router.opened) { app in
      AppScreen(id: app.id).navigationTransition(.zoom(sourceID: app.id, in: cards))
    }
    .task(id: phase == .active && router.opened == nil) { if phase == .active, router.opened == nil { await library.refresh() } }
    // Only while the library is what they're looking at, so nothing changes under an app they're using.
    .task(id: phase == .active && isResting) {
      guard phase == .active, isResting else { return }
      mailbox.wake()
      while !Task.isCancelled { await mailbox.collect(into: library); try? await Task.sleep(for: .seconds(5)) }
    }
    .animation(.smooth, value: mailbox.arriving)
    .sheet(isPresented: $connecting) { ConnectView() }
    .sheet(item: $router.delivery) { BringSheet(delivery: $0) }
    .sheet(item: $editingIcon) { IconSheet(id: $0.id) }
    .sheet(item: $placing) { HomeScreenSheet(app: $0) }
    .modifier(Arrivals())
    .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { app in
      Button("Delete App and Data", role: .destructive) { withAnimation { library.delete(app.id) } }
    } message: { app in Text((app.place?.isHost == true ? "It's also deleted from iCloud, for everyone you share it with. They keep a copy. " : "") + "Everything saved in it goes too. A Home Screen icon has to be removed separately.") }
  }

  private enum Tile: Identifiable {
    case job(Library.Job), app(AppRecord)
    var id: String { switch self { case .job(let job): job.id; case .app(let app): app.id } }
  }

  private func make() {
    // Somebody who pastes a whole app here wants that app.
    if Crate(pasted: request) != nil { router.delivery = .init(kind: .code(request)); request = ""; return }
    if Crate.isLink(request) { router.delivery = .init(kind: .link); request = ""; return }
    guard let agent = connection.agent else { connecting = true; return }
    let id = library.make(request, with: agent)
    request = ""
    router.opened = .init(id: id)
  }
}

private struct AgentLabel: LabelStyle {
  let connected: Bool
  func makeBody(configuration: Configuration) -> some View { if connected { configuration.icon } else { configuration.title } }
}

/// The live line is the headline: opening the library should answer most questions by itself.
private struct AppCard: View {
  let app: AppRecord
  let changing: Bool
  @Environment(Library.self) private var library

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        IconArt(symbol: app.symbol, tint: app.tint, choice: app.icon, picture: library.picture(of: app)).frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 9, style: .continuous))
        Spacer()
        if changing { ProgressView().controlSize(.small) } else if let origin = app.origin { Text(origin.agent).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
      }
      Spacer(minLength: 12)
      if app.glance.isEmpty {
        Text(app.name).font(.headline).lineLimit(2)
      } else {
        Text(app.glance).font(.headline).lineLimit(2).contentTransition(.numericText())
        Text(app.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
    }.modifier(Card())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel([app.name, app.glance, app.origin.map { "from \($0.agent)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
      .accessibilityAddTraits(.isButton)
  }
}

/// Who made an app: wheel.ai's own agent, or one that sent it here.
private enum Hand: Hashable {
  case all, here, agent(String)
  var name: String { switch self { case .all: "All"; case .here: "Made Here"; case .agent(let name): name } }

  func made(_ app: AppRecord) -> Bool { switch self { case .all: true; case .here: app.origin == nil; case .agent(let name): app.origin?.agent == name } }

  /// Only the ones there's something from, and none if it all comes from one place.
  static func list(_ apps: [AppRecord]) -> [Hand] {
    let agents = Set(apps.compactMap { $0.origin?.agent }).sorted().map(Hand.agent), here = apps.contains { $0.origin == nil } ? [Hand.here] : []
    return agents.isEmpty || agents.count + here.count < 2 ? [.all] : [.all] + here + agents
  }
}

private struct HandBar: View {
  let makers: [Hand], chosen: Hand
  let choose: (Hand) -> Void

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(makers, id: \.self) { maker in
          let isChosen = maker == chosen
          Button { choose(maker) } label: {
            Text(maker.name).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 34)
              .foregroundStyle(isChosen ? Color(uiColor: .systemBackground) : .primary)
              .background(Color(uiColor: isChosen ? .label : .secondarySystemGroupedBackground), in: .capsule)
              .padding(.vertical, 5).contentShape(.rect)
          }.buttonStyle(Dimming()).accessibilityAddTraits(isChosen ? .isSelected : [])
        }
      }.padding(.horizontal, 16)
    }.scrollIndicators(.hidden).padding(.top, 4)
  }
}

private struct ArrivingCard: View {
  let page: Mailbox.Page
  let maker: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Vessel(seed: page.name, lines: 60).frame(width: 48, height: 48)
      Spacer(minLength: 0)
      Text(page.title).font(.headline).lineLimit(2)
      Text(maker.map { "Coming in from \($0)" } ?? "Coming in").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }.modifier(Card())
  }
}

private struct JobCard: View {
  let job: Library.Job
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Vessel(seed: job.id, lines: job.progress.lines, still: job.error != nil).frame(width: 48, height: 48)
      Spacer(minLength: 0)
      Text(job.error == nil ? job.words : job.needs == nil ? "Didn't work" : "Needs connecting").font(.headline).lineLimit(2)
      Text(job.request).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }.modifier(Card())
  }
}

private struct Card: ViewModifier {
  func body(content: Content) -> some View {
    content.multilineTextAlignment(.leading).foregroundStyle(.primary)
      .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading).padding(14)
      .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
  }
}

private struct Empty: View {
  let pick: (String) -> Void
  let bring: () -> Void
  private let ideas = ["A watering schedule for my plants", "Split a dinner bill by who had what", "Log my lifts and chart my best sets", "A brick breaker I can play with my thumb"]

  var body: some View {
    VStack(spacing: 0) {
      Vessel(seed: "wheel", lines: 150).frame(width: 150, height: 150).padding(.top, 40).padding(.bottom, 24).accessibilityHidden(true)
      Text("Ask for an app and it gets made here, on your phone.").font(.title3.weight(.medium)).multilineTextAlignment(.center).padding(.horizontal, 40)
      VStack(spacing: 0) {
        ForEach(ideas, id: \.self) { idea in
          Button { pick(idea) } label: { Text(idea).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13).contentShape(.rect) }
            .buttonStyle(Dimming())
          if idea != ideas.last { Divider() }
        }
      }
      .padding(.horizontal, 16)
      .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
      .padding(.horizontal, 16).padding(.top, 32)
      Button("Bring in one you already have", action: bring).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.vertical, 20)
    }
  }
}

/// One field and a send button, used for both making and changing.
struct Composer: View {
  let prompt: String
  @Binding var text: String
  var autofocus = false
  let send: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    let ready = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    HStack(alignment: .bottom, spacing: 8) {
      TextField(prompt, text: $text, axis: .vertical).accessibilityLabel(prompt).lineLimit(1...6).focused($focused).padding(.vertical, 7)
      Button { focused = false; send() } label: {
        Label("Send", systemImage: "arrow.up")
          .labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
          .frame(width: 34, height: 34).background(Color(uiColor: ready ? .label : .tertiaryLabel), in: .circle)
          .contentShape(.circle)
      }
      .buttonStyle(.plain).disabled(!ready)
    }
    .padding(.leading, 18).padding(.trailing, 7).padding(.vertical, 7)
    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25, style: .continuous))
    .onAppear { if autofocus { focused = true } }
  }
}
