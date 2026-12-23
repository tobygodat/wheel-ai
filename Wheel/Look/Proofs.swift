import SwiftUI

/// The new app's own screens, while the agent is still looking them over. They change in place when it improves them.
struct Proofs: View {
  let pictures: [Picture]
  let front: Opening.Front
  @State private var place: Int? = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { space in
      let shape = UIImage(data: pictures.first?.jpeg ?? Data())?.size ?? CGSize(width: 393, height: 852)
      let height = max(120, space.size.height - 92), width = height * shape.width / shape.height
      VStack(spacing: 14) {
        ScrollView(.horizontal) {
          HStack(spacing: 18) {
            ForEach(Array(pictures.enumerated()), id: \.offset) { at, picture in
              Print(picture: picture).frame(width: width, height: height)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if at == place ?? 0 { (front.place, front.frame) = (at, $0) } }
                .scrollTransition(reduceMotion ? .identity : .interactive) { $0.scaleEffect($1.isIdentity ? 1 : 0.95).opacity($1.isIdentity ? 1 : 0.6) }
                .onTapGesture { withAnimation(.smooth) { place = at } }
            }
          }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned).scrollPosition(id: $place, anchor: .center)
        .safeAreaPadding(.horizontal, max(16, (space.size.width - width) / 2))
        .frame(height: height)
        VStack(spacing: 2) {
          Text(title).font(.subheadline.weight(.medium)).contentTransition(.opacity)
          Text(!title.hasPrefix(Camera.first) ? "With made-up data. Yours starts empty." : pictures.first?.title == Camera.first ? "The agent is still looking it over." : "Swipe back to see it in use.").font(.footnote).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).lineLimit(1).padding(.horizontal, 24).animation(.smooth, value: place)
      }
      .padding(.top, 14).frame(maxWidth: .infinity)
    }
    .onDisappear { front.place = nil }
  }

  private var title: String { pictures.indices.contains(place ?? 0) ? pictures[place ?? 0].title : "" }
}

/// One screen. A newer picture of it fades in over the old one.
private struct Print: View {
  let picture: Picture
  @State private var image: UIImage?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
    ZStack {
      Color(uiColor: .secondarySystemGroupedBackground)
      if let image { Image(uiImage: image).resizable().id(picture.id).transition(.opacity) }
    }
    .clipShape(shape).overlay { shape.strokeBorder(Color(uiColor: .separator), lineWidth: 0.5) }
    .task(id: picture.id) {
      let new = await UIImage(data: picture.jpeg)?.byPreparingForDisplay()
      withAnimation(.smooth(duration: image == nil ? 0.25 : 0.7)) { image = new }
    }
    .accessibilityElement().accessibilityLabel(picture.title).accessibilityAddTraits(.isImage)
  }
}
