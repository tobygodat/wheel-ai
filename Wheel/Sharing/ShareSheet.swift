import SwiftUI

/// The ways to give an app to someone else.
struct ShareSheet: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          SendLink(app: app) { Choice(title: "Send a copy", detail: "They get their own, with nothing saved in it.", symbol: "square.and.arrow.up") }
        } footer: { Text("They need wheel.ai to open it. Names and places you mentioned when you asked for this app can be part of it.") }
      }
      .navigationTitle("Share \(app.name)").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }.tint(.primary).presentationDetents([.medium, .large]).presentationBackground(Color(uiColor: .systemGroupedBackground))
  }

  struct Choice: View {
    let title: String, detail: String, symbol: String
    var body: some View {
      HStack(spacing: 16) {
        Image(systemName: symbol).font(.title3).frame(width: 30)
        VStack(alignment: .leading, spacing: 3) { Text(title); Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        Spacer(minLength: 0)
      }.padding(.vertical, 6).contentShape(.rect)
    }
  }
}

struct SendLink<Label: View>: View {
  let app: AppRecord
  @ViewBuilder let label: Label
  var body: some View {
    ShareLink(item: Package(id: app.id, name: app.name), preview: SharePreview(app.name, image: Portrait(id: app.id))) { label }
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
        Text("Someone made this in wheel.ai. You get your own, with nothing saved in it yet, and it asks before it uses anything of yours.")
          .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 8)
        Spacer(minLength: 20)
        if let problem { Text(problem).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center).padding(.bottom, 12) }
        Button(action: add) {
          ZStack { Text("Add to My Apps").opacity(adding == nil ? 1 : 0); if adding != nil { ProgressView().tint(Color(uiColor: .systemBackground)) } }
            .fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 6)
        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).foregroundStyle(Color(uiColor: .systemBackground)).disabled(adding != nil)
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
