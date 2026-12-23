import SwiftUI

/// A chosen symbol keeps its own background when the app changes.
nonisolated enum IconChoice: Codable, Hashable, Sendable {
  case original, print(Motif, Ink), pot
}

/// The raw values are also the identifiers saved in each app's record.
nonisolated enum Motif: String, Codable, CaseIterable, Sendable {
  case study, flask, orbit, idea, palette, brush, feather
  case camera, video, microphone, photo, presentation, chart, list
  case database, bug, cube, megaphone, send, mail, inbox
  case phone, globe, location, directions, binoculars, home, calendar
  case coffee, journal, done, timer, focus, weights, wallet
  case sunrise, sprout, summit, bloom, tide, moon, record
  case game, heart, bolt, star, code, bookmark, music

  var symbol: String? {
    switch self {
    case .study: "graduationcap.fill"
    case .flask: "flask.fill"
    case .orbit, .sprout, .feather, .presentation, .bloom: nil
    case .idea: "lightbulb.fill"
    case .palette: "paintpalette.fill"
    case .brush: "paintbrush.fill"
    case .camera: "camera.fill"
    case .video: "video.fill"
    case .microphone: "mic.fill"
    case .photo: "photo.fill"
    case .chart: "chart.bar.fill"
    case .list: "list.bullet.rectangle.fill"
    case .database: "cylinder.split.1x2.fill"
    case .bug: "ladybug.fill"
    case .cube: "cube.fill"
    case .megaphone: "megaphone.fill"
    case .send: "paperplane.fill"
    case .mail: "envelope.fill"
    case .inbox: "tray.fill"
    case .phone: "phone.fill"
    case .globe: "globe"
    case .location: "mappin.and.ellipse"
    case .directions: "signpost.right.and.left.fill"
    case .binoculars: "binoculars.fill"
    case .home: "house.fill"
    case .calendar: "calendar"
    case .coffee: "cup.and.saucer.fill"
    case .journal: "book.closed.fill"
    case .done: "checkmark.circle.fill"
    case .timer: "timer"
    case .focus: "target"
    case .weights: "dumbbell.fill"
    case .wallet: "wallet.bifold.fill"
    case .sunrise: "sunrise.fill"
    case .summit: "mountain.2.fill"
    case .tide: "water.waves"
    case .moon: "moon.fill"
    case .record: "opticaldisc.fill"
    case .game: "gamecontroller.fill"
    case .heart: "heart.fill"
    case .bolt: "bolt.fill"
    case .star: "star.fill"
    case .code: "chevron.left.forwardslash.chevron.right"
    case .bookmark: "bookmark.fill"
    case .music: "music.note"
    }
  }
}

nonisolated enum Ink: String, Codable, CaseIterable, Sendable {
  case graphite, clay, honey, fern, sea, midnight, berry

  var color: Color {
    switch self {
    case .graphite: Palette.rgb(0x353535)
    case .clay: Palette.rgb(0xD65D43)
    case .honey: Palette.rgb(0xD79022)
    case .fern: Palette.rgb(0x258165)
    case .sea: Palette.rgb(0x3478CD)
    case .midnight: Palette.rgb(0x393B79)
    case .berry: Palette.rgb(0xA54D85)
    }
  }
}

/// A single silhouette shared by the picker, the library and Shortcuts.
struct IconGlyph: View {
  let motif: Motif
  let size: CGFloat

  var body: some View {
    if let symbol = motif.symbol {
      Image(systemName: symbol)
        .symbolRenderingMode(.monochrome)
        .font(.system(size: motif == .summit || motif == .code ? size * 0.82 : size, weight: .semibold))
    } else if motif == .orbit {
      ZStack {
        Circle().frame(width: size, height: size)
        Ellipse().stroke(lineWidth: size * 0.095)
          .frame(width: size * 1.42, height: size * 0.48)
          .rotationEffect(.degrees(-28))
      }
    } else if motif == .presentation {
      VStack(spacing: size * 0.07) {
        Capsule().frame(width: size * 1.3, height: size * 0.11)
        RoundedRectangle(cornerRadius: size * 0.09)
          .frame(width: size * 1.1, height: size * 0.68)
          .overlay(alignment: .bottom) {
            Image(systemName: "chevron.up").font(.system(size: size * 0.43, weight: .heavy))
              .offset(y: size * 0.27)
          }
      }.offset(y: -size * 0.09)
    } else if motif == .bloom {
      ZStack {
        ForEach(0..<3) { i in
          Capsule().frame(width: size * 0.38, height: size * 1.12)
            .rotationEffect(.degrees(Double(i) * 60))
        }
        Circle().frame(width: size * 0.29).blendMode(.destinationOut)
      }.compositingGroup()
    } else if motif == .feather {
      Path { p in
        p.move(to: .init(x: 0, y: 1.1))
        p.addQuadCurve(to: .init(x: 1.05, y: 0), control: .init(x: 0.13, y: 0))
        p.addQuadCurve(to: .init(x: 0.81, y: 0.42), control: .init(x: 1.15, y: 0.13))
        p.addLine(to: .init(x: 0.62, y: 0.49))
        p.addLine(to: .init(x: 0.85, y: 0.49))
        p.addQuadCurve(to: .init(x: 0.14, y: 0.94), control: .init(x: 0.73, y: 0.87))
        p.addLine(to: .init(x: 0.08, y: 1.1))
        p.closeSubpath()
      }
      .applying(CGAffineTransform(scaleX: size, y: size))
      .frame(width: size * 1.1, height: size * 1.1)
    } else {
      ZStack {
        RoundedRectangle(cornerRadius: size * 0.06)
          .frame(width: size * 0.12, height: size * 0.64).offset(y: size * 0.2)
        UnevenRoundedRectangle(topLeadingRadius: size, bottomTrailingRadius: size)
          .frame(width: size * 0.58, height: size * 0.55).offset(x: size * 0.26, y: -size * 0.25)
        UnevenRoundedRectangle(bottomLeadingRadius: size, topTrailingRadius: size)
          .frame(width: size * 0.53, height: size * 0.48).offset(x: -size * 0.25, y: -size * 0.04)
      }
    }
  }
}
