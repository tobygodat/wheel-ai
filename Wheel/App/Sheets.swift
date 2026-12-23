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
  @State private var delivery: Delivery?

  var body: some View {
    let code = library.code(app.id, app.current) ?? ""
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
        Section {
          if Source(code).isWeb { Button("Replace with Newer Files") { delivery = .init(over: app.id) } }
          NavigationLink("Code") { CodeView(code: code) }
        }
      }
      .navigationTitle(app.name).navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }.presentationDetents([.medium, .large]).presentationBackground(Color(uiColor: .systemGroupedBackground))
      .sheet(item: $delivery) { BringSheet(delivery: $0) }
  }
}

private struct CodeView: View {
  let code: String
  var body: some View {
    ScrollView { Text(code).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
      .navigationTitle("Code").toolbar { ShareLink(item: code) }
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
        IconArt(symbol: app.symbol, tint: app.tint, choice: app.icon, picture: library.picture(of: app)).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 15, style: .continuous))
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
