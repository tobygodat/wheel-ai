import CoreImage.CIFilterBuiltins
import SwiftUI

/// The ways to give an app to someone else, or who has it open now if it's already used together.
struct ShareSheet: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss
  @State private var publishing: Task<Void, Never>?
  @State private var problem: String?

  var body: some View {
    let app = library[app.id] ?? app
    NavigationStack {
      if let seat = app.seat { Together(app: app, seat: seat) { dismiss() } }
      else if let place = app.place { Anywhere(app: app, place: place) { dismiss() } }
      else { choices }
    }.tint(.primary).presentationDetents(app.isTogether ? [.large] : [.medium, .large])
      .presentationBackground(Color(uiColor: app.isTogether ? .systemBackground : .systemGroupedBackground))
  }

  private func publish() {
    problem = nil
    publishing = Task {
      do { try await library.publish(app.id) } catch { problem = error.localizedDescription }
      publishing = nil
    }
  }

  private var choices: some View {
      List {
        let canShare = library.canShare(app.id)
        Section {
          Button { withAnimation(.smooth) { library.share(app.id) } } label: { Choice(title: "With people near you", detail: "They join by scanning a code. Nothing leaves your phones.", symbol: "iphone.radiowaves.left.and.right") }
          Button(action: publish) { Choice(title: "With people anywhere", detail: "You invite them. It's kept in your iCloud.", symbol: "icloud", isBusy: publishing != nil) }
        } header: { Text("Use it together") } footer: {
          let sources = library.sources(of: app.id)
          if let problem { Text(problem).foregroundStyle(.red) }
          else if !canShare { Text("\(app.name) was made for the web, and those can't be used together yet.") }
          else if !sources.isEmpty { Text("\(app.name) has read from \(sources.formatted()). Whoever joins sees what it saved from there.") }
          else { Text("Everyone sees the same thing and can change it.") }
        }.disabled(!canShare || publishing != nil)
        Section {
          SendLink(app: app) { Choice(title: "Send a copy", detail: "They get their own, with nothing saved in it.", symbol: "square.and.arrow.up") }
        } footer: { Text("They need wheel.ai to open it. " + (canShare ? "Names and places you mentioned when you asked for this app can be part of it." : "Anything written in its pages goes along.")) }
      }
      .navigationTitle("Share \(app.name)").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
  }

  struct Choice: View {
    let title: String, detail: String, symbol: String
    var isBusy = false
    var body: some View {
      HStack(spacing: 16) {
        Group { if isBusy { ProgressView() } else { Image(systemName: symbol).font(.title3) } }.frame(width: 30)
        VStack(alignment: .leading, spacing: 3) { Text(title); Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        Spacer(minLength: 0)
      }.padding(.vertical, 6).contentShape(.rect)
    }
  }
}

/// Who's here, and on the phone that shares it, the code that lets more people in.
struct Together: View {
  let app: AppRecord, seat: Seat
  let close: () -> Void
  @Environment(Library.self) private var library

  var body: some View {
    let room = library.rooms[app.id], here = room?.here ?? 1
    VStack(spacing: 0) {
      Spacer(minLength: 0)
      if seat.isHost {
        QRCode(text: Invite(seat, name: app.name).url.absoluteString).frame(width: 232, height: 232)
          .padding(20).background(.white, in: .rect(cornerRadius: 28, style: .continuous))
          .accessibilityLabel("Code for joining \(app.name)")
        Text("Point another iPhone's camera here").font(.title3.weight(.semibold)).padding(.top, 24)
        Text("It needs wheel.ai, and to be near this one or on the same Wi-Fi. You see each other's changes while you both have \(app.name) open.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
      } else {
        Image(systemName: here > 1 ? "person.2.fill" : "person.2").font(.system(size: 56)).foregroundStyle(app.tint).accessibilityHidden(true)
        Text(here > 1 ? "You're using this together" : "Looking for the others").font(.title3.weight(.semibold)).padding(.top, 24)
        Text(here > 1 ? "Everyone sees the same thing and can change it." : "The phone that shares \(app.name) has to have it open nearby. What you do until then goes through once you're back together.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
      }
      Label(here > 1 ? "\(here) phones have it open" : "Only this phone has it open", systemImage: "circle.fill")
        .labelStyle(Dot(color: here > 1 ? .green : Color(uiColor: .tertiaryLabel))).font(.subheadline).contentTransition(.numericText()).padding(.top, 20)
      if let trouble = room?.trouble { Text(trouble).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 12) }
      Spacer(minLength: 24)
      Button(seat.isHost ? "Stop Sharing" : "Leave and Keep a Copy", role: seat.isHost ? .destructive : nil) { withAnimation(.smooth) { library.unshare(app.id) } }.frame(minHeight: 44)
      Text(seat.isHost ? "Everyone keeps the app, with what's in it now." : "Then it's yours alone, and you can have your agent change it.").font(.footnote).foregroundStyle(.secondary)
    }
    .animation(.smooth, value: here)
    .padding(.horizontal, 28).padding(.bottom, 12).frame(maxWidth: .infinity)
    .navigationTitle(app.name).navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: close) } }
  }

  struct Dot: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.font(.system(size: 8)).foregroundStyle(color); configuration.title } }
  }
}

struct QRCode: View {
  let text: String
  var body: some View { if let picture { Image(uiImage: picture).interpolation(.none).resizable().scaledToFit() } }

  private var picture: UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    guard let code = filter.outputImage, let image = CIContext().createCGImage(code, from: code.extent) else { return nil }
    return UIImage(cgImage: image)
  }
}

struct SendLink<Label: View>: View {
  let app: AppRecord
  @ViewBuilder let label: Label
  var body: some View {
    ShareLink(item: Package(id: app.id, name: app.name), preview: SharePreview(app.name, image: Portrait(id: app.id))) { label }
  }
}

/// Shows what came from another phone.
struct Arrivals: ViewModifier {
  @Environment(Router.self) private var router

  func body(content: Content) -> some View {
    let problem: String? = if case .problem(let words) = router.arrival { words } else { nil }
    content
      .sheet(item: Binding<Router.Arrival?> { problem == nil ? router.arrival : nil } set: { if $0 == nil { router.arrival = nil } }) { arrival in
        switch arrival {
        case .parcel(let parcel): ArrivalSheet(parcel: parcel)
        case .invite(let invite): JoinSheet(invite: invite)
        case .welcome(let welcome): WelcomeSheet(welcome: welcome)
        case .problem: EmptyView()
        }
      }
      .alert("Couldn't open that", isPresented: Binding { problem != nil } set: { if !$0 { router.arrival = nil } }) {} message: { Text(problem ?? "") }
  }
}

/// An app someone else has open and is sharing, before it's joined.
struct JoinSheet: View {
  let invite: Invite
  @Environment(Library.self) private var library
  @Environment(Router.self) private var router
  @Environment(\.dismiss) private var dismiss
  @State private var joining: Task<Void, Never>?
  @State private var problem: String?

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Image(systemName: "person.2.fill").font(.system(size: 48)).frame(height: 84).accessibilityHidden(true)
        Text("Use \(invite.name.isEmpty ? "this app" : invite.name) together").font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 14)
        Text("You get the app and what's in it. While you're near each other, you see the same thing and can both change it.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 8)
        Spacer(minLength: 20)
        if let problem { Text(problem).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.bottom, 12) }
        MainButton(title: "Join", busy: joining != nil, action: join)
        Text("Only join people you know.").font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
      }
      .padding(.horizontal, 28).padding(.vertical, 16)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).presentationDetents([.height(440)]).presentationBackground(Color(uiColor: .systemBackground)).onDisappear { joining?.cancel() }
  }

  private func join() {
    problem = nil
    joining = Task {
      let limit = Task { try await Task.sleep(for: .seconds(20)); joining?.cancel(); problem = "Couldn't find the other phone. It has to have the app open, and be near this one or on the same Wi-Fi." }
      defer { limit.cancel(); joining = nil }
      do {
        let id = try await library.join(invite) { try await Radio.host(of: $0) { words in Task { @MainActor in if let words { problem = words } } } } arrived: { limit.cancel() }
        dismiss()
        router.opened = .init(id: id)
      } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
  }
}

struct MainButton: View {
  let title: String, busy: Bool
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      ZStack { Text(title).opacity(busy ? 0 : 1); if busy { ProgressView().tint(Color(uiColor: .systemBackground)) } }
        .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 6)
    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).foregroundStyle(Color(uiColor: .systemBackground)).disabled(busy)
  }
}

/// An app someone sent, before it's added.
struct ArrivalSheet: View {
  let parcel: Parcel
  @Environment(Library.self) private var library
  @Environment(Router.self) private var router
  @Environment(\.dismiss) private var dismiss
  @State private var adding: Task<Void, Never>?
  @State private var problem: String?

  var body: some View {
    let picture = parcel.pot.flatMap { Kiln.shared?.icon($0, color: parcel.color) }.flatMap(UIImage.init)
    NavigationStack {
      VStack(spacing: 0) {
        IconArt(symbol: UIImage(systemName: parcel.symbol) == nil ? "app.dashed" : parcel.symbol, tint: Palette.tint(parcel.color) ?? .gray, choice: parcel.choice ?? .original, picture: picture)
          .frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 19, style: .continuous)).accessibilityHidden(true)
        Text(parcel.name).font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 14)
        Text("Someone sent you this from wheel.ai. You get your own, with nothing saved in it yet, and it asks before it uses anything of yours.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 8)
        Spacer(minLength: 20)
        if let problem { Text(problem).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.bottom, 12) }
        MainButton(title: "Add to My Apps", busy: adding != nil, action: add)
        Text("Only add apps from people you know.").font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
      }
      .padding(.horizontal, 28).padding(.vertical, 16)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).presentationDetents([.height(440)]).presentationBackground(Color(uiColor: .systemBackground)).onDisappear { adding?.cancel() }
  }

  private func add() {
    problem = nil
    adding = Task {
      do {
        let id = try await library.install(parcel)
        dismiss()
        router.opened = .init(id: id)
      } catch { problem = error.localizedDescription }
      adding = nil
    }
  }
}
