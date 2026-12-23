import SwiftUI

/// A new app taking shape, and something to do with your hands meanwhile: throw its icon, or arrange its screens
/// from the sketch the agent sends ahead. You can leave; it carries on.
struct Making: View {
  let job: Library.Job
  /// True once the app is in the library and only waiting to be opened.
  let ready: Bool
  let front: Opening.Front
  let open: () -> Void
  let retry: () -> Void
  let connect: (String) -> Void
  let ask: (String) -> Void
  let leave: () -> Void
  @Environment(Library.self) private var library
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var sketch: MiniApp?
  @State private var side = Side.icon

  enum Side { case proofs, layout, icon, pottery }

  private var record: AppRecord? { library[job.id] }
  private var choice: IconChoice { record?.icon ?? job.bench.choice }
  private var symbol: String? { record?.symbol ?? job.sketch?.symbol }
  private var color: String? { record?.color ?? arrangement.color?.now ?? job.sketch?.color }
  private var original: String? {
    guard let record else { return job.sketch?.color }
    return Arrangement.moved(record.color, from: record.arrangement?.color, to: nil)
  }
  private var picture: UIImage? {
    guard choice == .pot else { return nil }
    if let record { return library.picture(of: record) }
    return job.bench.icon.flatMap(UIImage.init)
  }

  private var arrangement: Arrangement {
    if let record { return record.arrangement ?? Arrangement() }
    return job.bench.arrangement ?? Arrangement()
  }
  private var name: String? { record?.name ?? job.sketch.map { arrangement.name?.now ?? $0.name } }

  var body: some View {
    VStack(spacing: 0) {
      Group {
        if side == .layout, let sketch, let tree = sketch.tree {
          VStack(spacing: 0) {
            Group { if tree.kind == "Tabs" { TabsView(node: tree) } else { StackView(root: tree, stack: "root") } }.environment(sketch).tint(sketch.tint)
            ArrangePanel(app: sketch, name: name ?? "", symbol: symbol ?? "", color: color ?? "", original: original ?? "",
                         choice: choice, picture: picture, makeIcon: { job.touched = true; turn(to: .icon) }, ask: ask)
          }
        } else {
          NavigationStack {
            Group {
              if side == .proofs, !job.progress.pictures.isEmpty {
                Proofs(pictures: job.progress.pictures, front: front)
              } else if side == .pottery {
                ThrowView(potter: job.potter) {
                  let glaze = job.potter.glaze
                  change { $0.color = .init(was: original, now: glaze) }
                  library.fire(job.potter.finished, for: job.id)
                  turn(to: .icon)
                }
              } else {
                IconGallery(symbol: symbol, tint: tint, choice: choice, picture: picture, making: true) {
                  library.choose($0, for: job.id)
                }
              }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .topBarLeading) { down }
              ToolbarItem(placement: .principal) { sides }
            }
          }
        }
      }
      .frame(maxHeight: .infinity)
      Dock(job: job, name: name, ready: ready, open: open, retry: retry, connect: connect, stop: { leave(); library.cancel(job.id) })
    }
    .environment(\.hostButton, AnyView(down))
    .environment(\.hostTitle, AnyView(sides))
    .onChange(of: job.sketch, initial: true) { draw() }
    // The real thing beats the sketch, unless someone is working on that.
    .onChange(of: job.progress.pictures.isEmpty, initial: true) { if !job.progress.pictures.isEmpty, !job.touched { turn(to: .proofs) } }
    .onChange(of: arrangement.color?.now) { sketch?.tint = tint }
    .onChange(of: job.potter.worked) { if job.potter.worked { job.touched = true } }
    .onChange(of: sketch?.picked) { if sketch?.picked != nil { job.touched = true } }
    // A stroke on the clay, or a part on the move, shouldn't swipe the whole screen away.
    .interactiveDismissDisabled()
  }

  private var tint: Color { Palette.tint(color ?? "") ?? .gray }
  private var down: some View { Button("All Apps", systemImage: "chevron.down", action: leave).tint(.primary) }
  private var sides: some View {
    Picker("Work on", selection: Binding { side } set: { job.touched = true; turn(to: $0) }) {
      if !job.progress.pictures.isEmpty { Text("App").tag(Side.proofs) }
      if sketch != nil { Text("Layout").tag(Side.layout) }
      Text("Icons").tag(Side.icon)
      Text("Pottery").tag(Side.pottery)
    }.pickerStyle(.segmented).frame(maxWidth: 138 + (sketch == nil ? 0 : 56) + (job.progress.pictures.isEmpty ? 0 : 56) + 56)
  }
  private func turn(to next: Side) { withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { side = next } }

  private func change(_ edit: (inout Arrangement) -> Void) {
    if let sketch { return sketch.arrange(edit) }
    var new = arrangement
    edit(&new)
    library.keep(new, for: job.id)
  }

  private func draw() {
    guard let drawing = job.sketch else { return }
    let app = MiniApp(code: drawing.code, state: nil, tint: tint, arrangement: arrangement, isSketch: true, keep: { [library, job] in job.touched = true; library.keep($0, for: job.id) })
    guard app.problem == nil else { return }
    sketch = app
    // Don’t switch away from an icon or pot someone is working on.
    if !job.touched && !job.potter.worked { turn(to: .layout) }
  }
}

/// How far along it is, always at the bottom of the screen.
private struct Dock: View {
  let job: Library.Job
  let name: String?
  let ready: Bool
  let open: () -> Void
  let retry: () -> Void
  let connect: (String) -> Void
  let stop: () -> Void
  @Environment(Connectors.self) private var connectors
  @State private var listing = false

  var body: some View {
    let service = job.needs.flatMap { id in connectors.name(id).map { (id: id, name: $0) } }
    VStack(spacing: 10) {
      if let error = job.error {
        VStack(alignment: .leading, spacing: 2) {
          Text(service.map { "This needs \($0.name)" } ?? "That didn't work").font(.subheadline.weight(.semibold))
          Text(error).font(.footnote).foregroundStyle(.secondary).lineLimit(8).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
      } else { Track(steps: job.steps) }
      HStack(spacing: 12) {
        if job.error != nil {
          Button("Remove", action: stop).tint(.secondary)
          Spacer(minLength: 0)
          Button(service.map { "Connect \($0.name)" } ?? "Try Again") { if let service { connect(service.id) } else { retry() } }.buttonStyle(.borderedProminent).tint(.primary).foregroundStyle(Color(uiColor: .systemBackground))
        } else {
          Button { listing = true } label: {
            HStack(spacing: 6) {
              VStack(alignment: .leading, spacing: 1) {
                Text(ready ? "\(name ?? "Your app") is ready" : job.words).font(.subheadline.weight(.semibold)).lineLimit(1).contentTransition(.opacity)
                if ready { Text("Open it when you're done here.").font(.footnote).foregroundStyle(.secondary) }
                else { TimelineView(.periodic(from: job.began, by: 1)) { clock in Text(job.pace.left(after: clock.date.timeIntervalSince(job.began), job.progress, worked: job.passedAt.map { clock.date.timeIntervalSince($0) }, sees: job.sees)).font(.footnote).foregroundStyle(.secondary).monospacedDigit() } }
              }
              Spacer(minLength: 0)
              if !ready { Image(systemName: "list.bullet").font(.subheadline.weight(.medium)).foregroundStyle(.secondary) }
            }.contentShape(.rect)
          }.buttonStyle(Dimming()).accessibilityHint("Shows each step")
          if !ready, job.passed != nil { Button("Open Now", action: open).buttonStyle(.bordered).tint(.primary).accessibilityHint("It already works. What the agent improves comes in later.") }
          if ready { Button("Open", action: open).buttonStyle(.borderedProminent).tint(.primary).foregroundStyle(Color(uiColor: .systemBackground)) }
        }
      }.frame(minHeight: 38)
    }
    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
    .background { Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea(edges: .bottom) }
    .overlay(alignment: .top) { Divider() }
    .animation(.smooth, value: job.progress)
    .animation(.smooth, value: ready)
    .animation(.smooth, value: job.passed == nil)
    .sheet(isPresented: $listing) { StepList(job: job, ready: ready, stop: stop) }
  }
}

/// One mark per step. They fill from the left as steps get done, whatever order the agent takes them in.
private struct Track: View {
  let steps: [Step]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let planned = steps.filter(\.planned), done = planned.count { $0.state == .done }, doing = planned.count { $0.state == .doing }
    HStack(spacing: 3) {
      ForEach(planned.indices, id: \.self) { i in
        Capsule().fill(i < done ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(uiColor: .systemFill))).frame(height: 4)
          .overlay { if i >= done, i < done + doing { Capsule().fill(.primary).phaseAnimator(reduceMotion ? [0.4] : [0.2, 0.6]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.9) } } }
      }
    }
    .accessibilityElement().accessibilityLabel("\(done) of \(planned.count) steps done")
  }
}

private struct StepList: View {
  let job: Library.Job
  let ready: Bool
  let stop: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(job.steps) { step in
            HStack(spacing: 12) {
              Group {
                switch step.state {
                case .done: Image(systemName: "checkmark").fontWeight(.semibold)
                case .doing: ProgressView().controlSize(.small)
                case .waiting: Circle().strokeBorder(Color(uiColor: .tertiaryLabel), lineWidth: 1.5).frame(width: 14, height: 14)
                }
              }.frame(width: 22)
              Text(step.name).foregroundStyle(step.state == .waiting ? .secondary : .primary)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(step.name)
            .accessibilityValue(step.state == .done ? "Done" : step.state == .doing ? "In progress" : "Not started")
          }
        } header: { Text(job.request).textCase(nil).lineLimit(3) }
        if !job.bench.asks.isEmpty { Section("Then") { ForEach(job.bench.asks, id: \.self) { Text($0) } } }
        if !ready { Button("Stop Making It", role: .destructive) { dismiss(); stop() } }
      }
      .navigationTitle(ready ? "Done" : "Making it").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }.tint(.primary).presentationDetents([.medium, .large])
  }
}

extension Library.Job {
  /// Everything between the request and a working app, and how far it has got.
  var steps: [Step] {
    let now = progress, over = finished, works = passedAt != nil, written = over || works || now.checking || now.fixing > 0
    var steps = [Step(id: "#think", name: "Think it through", state: now.began || over ? .done : .doing)]
    if isNew, now.sketch != nil || !now.writing { steps.append(Step(id: "#sketch", name: "Sketch the screens", state: now.sketch != nil ? .done : now.began ? .doing : .waiting)) }
    for name in plan + now.parts.filter({ !plan.contains($0) }) {
      steps.append(Step(id: name, name: name, state: written ? .done : name == now.parts.last ? .doing : now.parts.contains(name) ? .done : .waiting, planned: plan.contains(name)))
    }
    if plan.isEmpty { steps.append(Step(id: "#write", name: "Write the app", state: written ? .done : now.writing ? .doing : .waiting)) }
    steps.append(Step(id: "#check", name: "Try every button", state: over || works || now.fixing > 0 ? .done : now.checking ? .doing : .waiting))
    if now.fixing > 0, !works { steps.append(Step(id: "#fix", name: now.fixing == 1 ? "Fix a problem" : "Fix \(now.fixing) problems", state: over ? .done : .doing)) }
    if sees { steps.append(Step(id: "#look", name: "Look it over", state: over ? .done : works ? .doing : .waiting)) }
    return steps
  }

  /// What it's doing now, in a few words.
  var words: String {
    let now = progress
    if now.looking { return "Looking at your data" }
    if now.reading { return "Reading the code" }
    switch now.sitting {
    case .posing: return "Taking pictures of it"
    case .judging: return "Looking it over"
    case .retouching: return now.checking ? "Trying every button again" : "Touching it up"
    case nil: break
    }
    if now.checking { return "Trying every button" }
    if now.fixing > 0 { return now.fixing == 1 ? "Fixing a problem" : "Fixing \(now.fixing) problems" }
    if !now.began { return "Thinking it through" }
    return now.parts.last.map { "Writing \($0)" } ?? (isNew && now.sketch == nil && !now.writing ? "Sketching it" : "Writing the app")
  }
}
