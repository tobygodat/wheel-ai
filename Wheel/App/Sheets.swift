import AppIntents
import SwiftUI

struct ChangeSheet: View {
  @Binding var text: String
  let send: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("What should change?").font(.headline).padding(.horizontal, 6)
      Composer(prompt: "Add, remove or rework anything", text: $text, autofocus: true) { send(); dismiss() }
      Text("Your data stays. You can go back to any earlier version.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
    }
    .padding(16).frame(maxHeight: .infinity, alignment: .top).padding(.top, 12)
    .presentationDetents([.height(190), .medium]).presentationDragIndicator(.visible)
  }
}

struct VersionsView: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(app.versions.reversed()) { version in
            Button { Task { await library.use(version: version.id, of: app.id) } } label: {
              HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(version.request).lineLimit(3)
                  if !version.note.isEmpty { Text(version.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(4) }
                  Text(version.date, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.tertiary)
                }
                Spacer()
                if version.id == app.current { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityLabel("In use") }
              }.contentShape(.rect)
            }.buttonStyle(.plain)
          }
        } footer: { Text("Tap one to use it. What you've saved stays the same.") }
        Section { NavigationLink("Code") { CodeView(code: library.code(app.id, app.current) ?? "") } }
      }
      .navigationTitle(app.name).navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }.presentationDetents([.medium, .large])
  }
}

private struct CodeView: View {
  let code: String
  var body: some View {
    ScrollView { Text(code).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
      .navigationTitle("Code").toolbar { ShareLink(item: code) }
  }
}

/// Back to the wheel with an app that's already made.
struct ClaySheet: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss
  @State private var potter: Potter?

  var body: some View {
    NavigationStack {
      Group {
        if let potter {
          ThrowView(potter: potter, name: app.name, fired: { library.fire($0, for: app.id) }, glazed: { glaze in
            var arrangement = app.arrangement ?? .init()
            arrangement.color = Arrangement.swap(arrangement.color, shown: app.color, to: glaze)
            library.keep(arrangement, for: app.id)
          })
        }
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle("App icon").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).interactiveDismissDisabled()
    .onAppear { if potter == nil { potter = Potter(pot: app.pot, glaze: Glaze.all.contains { $0.name == app.color } ? app.color : nil) } }
  }
}

/// iOS won't let an app add icons itself, so this hands over to Shortcuts, which can.
struct HomeScreenSheet: View {
  let app: AppRecord
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        IconArt(symbol: app.symbol, tint: app.tint, picture: library.picture(of: app)).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 15, style: .continuous))
        Text(app.name).font(.caption).padding(.top, 6)
        VStack(alignment: .leading, spacing: 16) {
          step(1, "Open Shortcuts with the button below.")
          step(2, "Touch and hold \(app.name), then tap Add to Home Screen.")
          step(3, "Tap the checkmark. The name and icon are already filled in.")
        }.padding(.vertical, 28)
        ShortcutsLink().shortcutsLinkStyle(.automaticOutline)
      }
      .padding(.horizontal, 28).frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
      .navigationTitle("Add to Home Screen").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
    .tint(.primary).presentationDetents([.height(440)])
  }

  private func step(_ n: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Text("\(n)").font(.headline).monospacedDigit().foregroundStyle(.secondary)
      Text(text).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
