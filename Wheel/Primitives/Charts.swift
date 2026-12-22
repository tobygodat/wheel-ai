import Charts
import SwiftUI

struct ChartView: View {
  let node: Node
  @Environment(MiniApp.self) private var app

  private struct Point: Identifiable { let id: Int; let label: String, x: Double?, y: Double, series: String? }

  private var points: [Point] {
    (node["data"]?.array ?? []).enumerated().compactMap { i, item in
      guard let y = item["y"]?.number ?? item["value"]?.number else { return nil }
      let x = item["x"] ?? item["name"] ?? .number(Double(i))
      return Point(id: i, label: x.string ?? "", x: { if case .number(let n) = x { n } else { nil } }(), y: y, series: item["series"]?.string)
    }
  }

  var body: some View {
    let points = points, color = Palette.color(node["color"], tint: app.tint) ?? app.tint
    let dates = node.flag("dates"), numeric = !points.isEmpty && points.allSatisfy { $0.x != nil }
    Chart(points) { p in
      if node.string("type") == "pie" {
        SectorMark(angle: .value("Value", p.y), innerRadius: .ratio(0.62), angularInset: 2).cornerRadius(5).foregroundStyle(by: .value("Name", p.label))
      } else if dates, let x = p.x { mark(p, .value("Date", Date(timeIntervalSince1970: x / 1000), unit: .day), color) }
      else if numeric, let x = p.x, node.string("type") != "bar" { mark(p, .value("X", x), color) }
      else { mark(p, .value("X", p.label), color) }
    }
    .chartXAxis(node["xAxis"]?.bool == false ? .hidden : .automatic)
    .chartYAxis(node["yAxis"]?.bool == false ? .hidden : .automatic)
    .chartLegend(points.contains { $0.series != nil } || node.string("type") == "pie" ? .automatic : .hidden)
    .frame(height: node.number("height") ?? 180)
  }

  @ChartContentBuilder private func mark<X: Plottable>(_ p: Point, _ x: PlottableValue<X>, _ color: Color) -> some ChartContent {
    let y = PlottableValue<Double>.value("Value", p.y)
    if let series = p.series { shape(x, y).foregroundStyle(by: PlottableValue<String>.value("Series", series)) } else { shape(x, y).foregroundStyle(color) }
  }

  private func shape<X: Plottable>(_ x: PlottableValue<X>, _ y: PlottableValue<Double>) -> AnyChartContent {
    switch node.string("type") {
    case "line": AnyChartContent(LineMark(x: x, y: y).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round)))
    case "area": AnyChartContent(AreaMark(x: x, y: y).interpolationMethod(.monotone).opacity(0.3))
    case "point": AnyChartContent(PointMark(x: x, y: y))
    default: AnyChartContent(BarMark(x: x, y: y).cornerRadius(5))
    }
  }
}

/// A free drawing surface, for games and anything the other primitives can't make.
struct CanvasView: View {
  let node: Node
  @Environment(MiniApp.self) private var app
  @State private var began = Date.now
  @State private var dragging = false

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 60, paused: !node.flag("animate"))) { timeline in
      Canvas { context, size in
        for stroke in app.frame(node, size: size, time: timeline.date.timeIntervalSince(began)) { draw(stroke, in: &context) }
      }
    }
    .frame(maxWidth: .infinity, minHeight: node.points("height") ?? 300, maxHeight: node.points("height") ?? .infinity)
    .contentShape(.rect)
    .gesture(gesture, isEnabled: node.handles("tap") || node.handles("drag"))
  }

  private var gesture: some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        app.send(node, "drag", point(value.location, dragging ? "move" : "start"), animated: false)
        dragging = true
      }
      .onEnded { value in
        dragging = false
        app.send(node, "drag", point(value.location, "end"), animated: false)
        if hypot(value.translation.width, value.translation.height) < 10 { app.send(node, "tap", point(value.location, "end"), animated: false) }
      }
  }

  private func point(_ p: CGPoint, _ phase: String) -> JSON { .object(["x": .number(p.x), "y": .number(p.y), "phase": .string(phase)]) }

  private func draw(_ stroke: Stroke, in context: inout GraphicsContext) {
    let at = stroke.at
    let fill = Palette.color(stroke.fill, tint: app.tint), line = Palette.color(stroke.stroke, tint: app.tint)
    context.opacity = stroke.opacity
    var path = Path()
    switch stroke.op {
    case "rect" where at.count == 5: path.addRoundedRect(in: CGRect(x: at[0], y: at[1], width: at[2], height: at[3]), cornerSize: CGSize(width: at[4], height: at[4]), style: .continuous)
    case "circle" where at.count == 3: path.addEllipse(in: CGRect(x: at[0] - at[2], y: at[1] - at[2], width: at[2] * 2, height: at[2] * 2))
    case "line" where at.count >= 4:
      path.addLines(stride(from: 0, to: at.count - 1, by: 2).map { CGPoint(x: at[$0], y: at[$0 + 1]) })
      if stroke.closed == true { path.closeSubpath() }
    case "text" where at.count == 3:
      let weight = Palette.weights[stroke.weight ?? ""] ?? .regular
      return context.draw(Text(stroke.text ?? "").font(.system(size: at[2], weight: weight, design: .rounded)).foregroundStyle(fill ?? .primary), at: CGPoint(x: at[0], y: at[1]))
    case "symbol" where at.count == 3:
      return context.draw(Text(Image(systemName: stroke.text ?? "questionmark")).font(.system(size: at[2])).foregroundStyle(fill ?? .primary), at: CGPoint(x: at[0], y: at[1]))
    default: return
    }
    if let fill { context.fill(path, with: .color(fill)) }
    if let line { context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round)) }
  }
}
