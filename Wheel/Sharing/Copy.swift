import Foundation

/// This phone's own copy of data that everyone goes by somewhere else: on the phone that shares an app, or in iCloud.
///
/// People work on it straight away. This works what the others did into it, and knows what hasn't got there yet.
final class Copy {
  var memory: Room.Memory { didSet { if memory != oldValue { keep(memory) } } }
  private let keep: (Room.Memory) -> Void
  /// True until it has first been heard how things are there. What was on its way before then never arrives any more.
  var isFirst = true
  private var isMerging = false
  /// Code that couldn't start here, and that the others' data has been tried with.
  private var tried: String?

  init(_ memory: Room.Memory, keep: @escaping (Room.Memory) -> Void) { (self.memory, self.keep) = (memory, keep) }

  enum Outcome {
    case done
    /// The app has a problem. It has to be heard again once that's gone.
    case later
    /// The app can't show how things are now. Sending what it has would undo that for everyone.
    case hidden
  }

  /// Hears how things are there. `heard` is the number of the last thing from this phone that's in it. `parcel` is the
  /// code it goes with, if that's new, and `update` puts it in place.
  func hear(_ state: String, heard: Int, parcel: Parcel?, in app: MiniApp, update: (Parcel) -> Void) -> Outcome {
    let arrived = heard >= memory.number, known = arrived ? memory.sent ?? memory.shared : memory.shared
    // What the app does by itself as it opens isn't something this person did, if others have gone on in the meantime. A
    // list that starts afresh every morning would do that to what they have ticked off since.
    let start = isFirst && state != known && app.loaded.from == known ? app.loaded.to : known
    // Something on its way is something done here, even if it has been undone since.
    let isIdle = app.state == start && (arrived || isFirst || memory.sent == nil)
    // Nothing goes out until it's clear what's new here, and in the shape the new code has for it.
    isMerging = true
    defer { isMerging = false }
    if let parcel, parcel.code != app.code { update(parcel) }
    // This phone missed a version, and the code can't read data that old. It can read the others'.
    let isLost = app.isLost && tried != app.code
    if isLost {
      tried = app.code
      app.start(on: state)
      if !app.isLost, !isIdle { app.tell("This app was changed while you were away", "What you did in it since then didn't fit the new version.") }
    }
    // Someone who has done nothing here takes the others' data as it is.
    let since = isLost || (isIdle && state != known) ? app.state : start == known ? nil : start.flatMap(app.data)
    guard app.problem == nil else { return .later }
    let falls = app.falls
    if !take(state, heard: heard, since: since, in: app) {
      // It may be that what was done here doesn't go with what they did. Theirs alone can still be fine, and counts for
      // everyone. Not if it took too long, because then it would again.
      guard app.problem == nil else { return .later }
      guard app.falls == falls, let mine = app.state, mine != since, take(state, heard: heard, since: mine, in: app) else { return .hidden }
      app.tell("Your last change didn't fit", "Someone else changed something at the same time, and the two don't go together. You see it as they have it now.")
    }
    isFirst = false
    return .done
  }

  /// Works how things are there into what was done here since `start`, or since what the two last had in common. False if
  /// the app can't show that.
  private func take(_ state: String, heard: Int, since start: String?, in app: MiniApp) -> Bool {
    let code = Room.mark(app.code)
    var next = memory
    if next.code != code { (next.shared, next.sent, next.code) = (next.shared.flatMap(app.data), next.sent.flatMap(app.data), code) }
    if let start { (next.shared, next.sent) = (start, nil) }
    let shared = next.shared ?? app.state ?? state, arrived = heard >= next.number
    // What's there now has what this phone sent in it, or doesn't yet.
    let base = arrived ? next.sent ?? shared : shared
    // At first, what hasn't arrived by now never will. It goes again with whatever else is new here.
    next.sent = arrived || isFirst ? nil : next.sent.map { app.mix($0, state, since: shared) ?? $0 }
    // It goes on from the number there, but not from one so high that there's no next.
    (next.shared, next.number) = (state, max(next.number, min(heard, .max / 2)))
    guard app.merge(state, since: base, winning: false) else { return false }
    memory = next
    return true
  }

  struct Did { var number: Int, base: String, state: String }

  /// What was done here that the others don't have. Nil if that's nothing, or if the last of it is still on its way.
  func next(in app: MiniApp) -> Did? {
    guard !isMerging, !isFirst, memory.sent == nil, app.problem == nil, let shared = memory.shared, let state = app.state, state != shared else { return nil }
    (memory.sent, memory.number) = (state, memory.number + 1)
    return Did(number: memory.number, base: shared, state: state)
  }
}
