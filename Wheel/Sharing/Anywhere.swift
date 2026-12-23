import CloudKit
import CoreTransferable
import SwiftUI

/// Who an app is shared with through iCloud, and the ways to let someone in or out.
struct Anywhere: View {
  let app: AppRecord, place: Place
  let close: () -> Void
  @Environment(Library.self) private var library
  @Environment(\.scenePhase) private var phase
  @State private var people: [Person]?
  /// The invitation as iCloud has it. The system's screen wants that once there are others.
  @State private var share: CKShare?
  @State private var leaving: Task<Void, Never>?
  @State private var removing: Person?
  @State private var problem: String?

  var body: some View {
    let board = library.boards[app.id]
    List {
      Section {
        VStack(spacing: 0) {
          Image(systemName: "person.2.fill").font(.system(size: 52)).foregroundStyle(app.tint).accessibilityHidden(true)
          Text("Shared through iCloud").font(.title3.weight(.semibold)).padding(.top, 18)
          Text(place.isHost ? "Only people you invite can open it. Everyone sees the same thing and can change it, wherever they are." : "Everyone sees the same thing and can change it, wherever they are.")
            .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
          Label(board?.isCurrent == true ? "Everything is up to date" : board?.isBehind == true ? "Some of this hasn't gone through yet" : "Looking for changes", systemImage: "circle.fill")
            .labelStyle(Together.Dot(color: board?.isCurrent == true ? .green : Color(uiColor: .tertiaryLabel))).font(.subheadline).padding(.top, 16)
          if let words = problem ?? board?.trouble { Text(words).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 10) }
        }.frame(maxWidth: .infinity)
      }.listRowBackground(Color.clear).listRowInsets(.init(top: 8, leading: 8, bottom: 8, trailing: 8))
      Section {
        if let people { ForEach(people) { row($0) } } else { HStack { Text("People").foregroundStyle(.secondary); Spacer(); ProgressView() } }
        if place.isHost {
          ShareLink(item: Invitation(place: place, name: app.name, picture: MiniAppEntity.png(app), share: people?.contains { !$0.isHost } == true ? share : nil), preview: SharePreview(app.name, image: Portrait(id: app.id))) { Label("Invite People", systemImage: "person.badge.plus") }
            .disabled(board?.isReady != true || leaving != nil)
        }
      } footer: { if place.isHost { Text("They need wheel.ai to open it, and can see who else is here.") } }
      Section {
        Button(role: place.isHost ? .destructive : nil, action: leave) {
          HStack { Text(place.isHost ? "Stop Sharing" : "Leave and Keep a Copy"); if leaving != nil { Spacer(); ProgressView() } }
        }.disabled(leaving != nil)
      } footer: { Text(place.isHost ? "It's deleted from iCloud. Everyone keeps a copy of the app." : "Then it's yours alone, and you can have your agent change it.") }
    }
    .animation(.smooth, value: people).animation(.smooth, value: board?.isCurrent)
    .navigationTitle(app.name).navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: close) } }
    // Someone may have been invited, or may have said yes.
    .task(id: phase) { while !Task.isCancelled { await look(); try? await Task.sleep(for: .seconds(5)) } }
    .confirmationDialog("Remove \(removing?.name ?? "this person")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { person in
      Button("Remove", role: .destructive) { remove(person) }
    } message: { _ in Text("They keep a copy with what they have now. They don't get anything new.") }
  }

  private func row(_ person: Person) -> some View {
    HStack {
      Text(person.isMe ? "You" : person.name ?? "Someone you invited")
      Spacer()
      if person.isHost { Text("Shares it").foregroundStyle(.secondary) } else if person.isInvited { Text("Invited").foregroundStyle(.secondary) }
      if place.isHost, !person.isHost { Button("Remove \(person.name ?? "this person")", systemImage: "minus.circle", role: .destructive) { removing = person }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red) }
    }
  }

  private func look() async {
    guard leaving == nil else { return }
    // Not knowing who's here for a moment isn't worth any words. The app says so itself if it isn't getting through.
    if let new = try? await library.cloud.people(in: place) { people = new.sorted { ($0.isHost ? 0 : 1, $0.name ?? "") < ($1.isHost ? 0 : 1, $1.name ?? "") } }
    if place.isHost, people?.contains(where: { !$0.isHost }) == true { share = try? await (library.cloud as? ICloud)?.share(place) }
  }

  private func remove(_ person: Person) {
    problem = nil
    Task {
      do { try await library.cloud.remove(person, from: place) } catch { problem = error.localizedDescription }
      await look()
    }
  }

  private func leave() {
    problem = nil
    leaving = Task {
      do { try await library.stop(app.id) } catch { problem = error.localizedDescription }
      leaving = nil
    }
  }
}

/// The invitation, for the system's own screen. That adds whoever it's sent to.
nonisolated struct Invitation: Transferable {
  let place: Place, name: String, picture: Data?
  /// Set once somebody was invited. Then the system's screen is about who is in it, and lets more people in.
  var share: CKShare?
  static var transferRepresentation: some TransferRepresentation {
    CKShareTransferRepresentation { item in
      if let share = item.share { return .existing(share, container: ICloud.container, allowedSharingOptions: ICloud.options) }
      return .prepareShare(container: ICloud.container, allowedSharingOptions: ICloud.options) { try await ICloud().share(item.place, title: item.name, picture: item.picture) }
    }
  }
}

/// An app someone shares through iCloud, before it's joined.
struct WelcomeSheet: View {
  let welcome: Welcome
  @Environment(Library.self) private var library
  @Environment(Router.self) private var router
  @Environment(\.dismiss) private var dismiss
  @State private var joining: Task<Void, Never>?
  @State private var problem: String?

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Group {
          if let picture = welcome.picture.flatMap(Self.small) { Image(uiImage: picture).resizable().scaledToFill().frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 19, style: .continuous)) }
          else { Image(systemName: "person.2.fill").font(.system(size: 48)).frame(height: 84) }
        }.accessibilityHidden(true)
        Text("Use \(welcome.title.isEmpty ? "this app" : welcome.title) together").font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 14)
        Text("\(welcome.from ?? "Someone") invited you. You get the app and what's in it. Everyone sees the same thing and can change it. It asks before it uses anything of yours.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 8)
        Spacer(minLength: 20)
        if let problem { Text(problem).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.bottom, 12) }
        MainButton(title: "Join", busy: joining != nil, action: join)
        Text("Only join people you know.").font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
      }
      .padding(.horizontal, 28).padding(.vertical, 16)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).presentationDetents([.height(460)]).presentationBackground(Color(uiColor: .systemBackground)).onDisappear { joining?.cancel(); library.dismiss(welcome) }
  }

  /// It's as big as whoever shares it made it, so it's never opened in full.
  private static func small(_ data: Data) -> UIImage? {
    guard data.count < 2_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 252] as CFDictionary
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map(UIImage.init)
  }

  private func join() {
    problem = nil
    joining = Task {
      defer { joining = nil }
      do {
        let id = try await library.join(welcome)
        dismiss()
        router.opened = .init(id: id)
      } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
  }
}
