import SwiftUI

struct IconSheet: View {
  let id: String
  @Environment(Library.self) private var library
  @Environment(\.dismiss) private var dismiss
  @State private var potter: Potter?
  @State private var pottery = false

  var body: some View {
    NavigationStack {
      Group {
        if let app = library[id] {
          if pottery, let potter {
            ThrowView(potter: potter) {
              var arrangement = app.arrangement ?? .init()
              arrangement.color = Arrangement.swap(arrangement.color, shown: app.color, to: potter.glaze)
              library.keep(arrangement, for: id)
              library.fire(potter.finished, for: id)
              pottery = false
            }
          } else {
            IconGallery(symbol: app.symbol, tint: app.tint, choice: app.icon, picture: library.picture(of: app)) {
              library.choose($0, for: id)
            }
          }
        }
      }
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle("App icon").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
        ToolbarItem(placement: .principal) {
          Picker("App icon", selection: $pottery) {
            Text("Icons").tag(false)
            Text("Pottery").tag(true)
          }.pickerStyle(.segmented).frame(width: 194)
        }
      }
    }
    .tint(.primary).interactiveDismissDisabled(pottery)
    .onAppear {
      if potter == nil, let app = library[id] {
        potter = Potter(pot: app.pot, glaze: Glaze.all.contains { $0.name == app.color } ? app.color : nil)
      }
    }
  }
}

struct IconGallery: View {
  let symbol: String?
  let tint: Color
  let choice: IconChoice
  let picture: UIImage?
  var making = false
  let choose: (IconChoice) -> Void

  private var selected: Motif? {
    if case let .print(motif, _) = choice { return motif }
    return nil
  }

  private var ink: Ink {
    if case let .print(_, ink) = choice { return ink }
    return .graphite
  }

  private var title: String {
    switch choice {
    case .original: symbol == nil ? "Waiting for the app icon" : "Original icon"
    case .pot: "Your pottery"
    case .print(let motif, let ink): "\(motif.rawValue.capitalized), \(ink.rawValue)"
    }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: making ? 12 : 20) {
        let side: CGFloat = making ? 80 : 96
        IconArt(symbol: symbol ?? "app.dashed", tint: tint, choice: choice, picture: picture)
          .frame(width: side, height: side)
          .clipShape(.rect(cornerRadius: side * 0.23, style: .continuous))
          .accessibilityElement().accessibilityLabel("Current icon, \(title)")

        if let selected {
          HStack(spacing: 0) {
            ForEach(Ink.allCases, id: \.self) { color in
              Button { choose(.print(selected, color)) } label: {
                Circle().fill(color.color).frame(width: 28, height: 28)
                  .overlay { Circle().strokeBorder(.primary.opacity(0.12)) }
                  .overlay {
                    if ink == color { Circle().stroke(.primary, lineWidth: 2).padding(-4) }
                  }
                  .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
              }
              .buttonStyle(Dimming())
              .accessibilityLabel(color.rawValue.capitalized)
              .accessibilityAddTraits(ink == color ? .isSelected : [])
            }
          }.frame(maxWidth: 322)
        } else {
          Text(title).font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
        }

        VStack(spacing: 0) {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 0)], spacing: 4) {
            ForEach(Motif.allCases, id: \.self) { motif in
              Button { choose(.print(motif, ink)) } label: {
                IconGlyph(motif: motif, size: 21)
                  .foregroundStyle(.primary).compositingGroup().opacity(0.92)
                  .frame(maxWidth: .infinity, minHeight: 44)
                  .background {
                    if selected == motif {
                      RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(uiColor: .systemFill)).frame(width: 44, height: 44)
                    }
                  }
                  .contentShape(.rect)
              }
              .buttonStyle(Dimming())
              .accessibilityLabel(motif.rawValue.capitalized)
              .accessibilityAddTraits(selected == motif ? .isSelected : [])
            }
          }
          .padding(.vertical, 12).padding(.horizontal, 8)
          Divider()
          HStack {
            Button("Pick for me") {
              if let next = Motif.allCases.filter({ $0 != selected }).randomElement() { choose(.print(next, ink)) }
            }
            Spacer()
            Button("Use Original") { choose(.original) }.disabled(choice == .original)
          }
          .buttonStyle(.plain).font(.subheadline.weight(.medium))
          .padding(.horizontal, 18).frame(minHeight: 52)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
      }
      .frame(maxWidth: 366)
      .padding(.horizontal, 16).padding(.vertical, making ? 14 : 28)
    }
    .frame(maxWidth: .infinity)
    .sensoryFeedback(.selection, trigger: choice)
  }
}
