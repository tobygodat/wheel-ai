import CryptoKit
import UIKit
import UserNotifications

/// A notification an app wants sent. The app lists them from its data, the way it draws its screen, so what's
/// been paid, done or deleted stops being listed and its notification goes away.
nonisolated struct Reminder: Codable, Hashable, Sendable {
  enum Every: String, Codable, Sendable { case day, week, month, year }
  var id: String
  /// Milliseconds, as in the app's script.
  var at: Double
  var title: String
  var body: String?
  var every: Every?

  var date: Date { Date(timeIntervalSince1970: at / 1000) }

  /// One entry in the phone's schedule.
  struct Slot: Hashable, Sendable { var next: Date; var parts: DateComponents; var repeats = false }

  func slots(after now: Date, in calendar: Calendar = .current) -> [Slot] {
    let exact: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    guard let every else { return date > now ? [Slot(next: date, parts: calendar.dateComponents(exact, from: date))] : [] }
    let (step, parts): (Calendar.Component, Set<Calendar.Component>) = switch every {
      case .day: (.day, [.hour, .minute]); case .week: (.weekOfYear, [.weekday, .hour, .minute])
      case .month: (.month, [.day, .hour, .minute]); case .year: (.year, [.month, .day, .hour, .minute])
    }
    var n = max(0, (calendar.dateComponents([step], from: date, to: now).value(for: step) ?? 0) - 1)
    func turn(_ n: Int) -> Date { calendar.date(byAdding: step, value: n, to: date) ?? date }
    while turn(n) <= now { n += 1 }
    // iOS repeats "the 31st" only in months that have one, and starts at once however far off the first time is.
    // Those get their next few dates instead. Opening wheel.ai adds more.
    let day = calendar.component(.day, from: date), late = n == 0 && turn(-1) > now
    if late || day > 28 && (every == .month || every == .year) {
      return (n..<n + 3).map { Slot(next: turn($0), parts: calendar.dateComponents(exact, from: turn($0))) }
    }
    return [Slot(next: turn(n), parts: calendar.dateComponents(parts, from: date), repeats: true)]
  }
}

/// Keeps the phone's schedule the same as what every app lists.
@MainActor final class Reminders: NSObject {
  struct Entry: Sendable { var id, app, name: String; var reminder: Reminder; var slot: Reminder.Slot }

  /// The phone's side of it, so tests don't send real notifications.
  struct Phone {
    var allow: () async -> Bool
    var waiting: () async -> [String]
    var add: (Entry) async -> Void
    var remove: ([String]) -> Void
  }

  private let phone: Phone
  private var work: Task<Void, Never>?
  init(phone: Phone? = nil) { self.phone = phone ?? .real; super.init() }

  /// Asks the first time. After that it says what the answer was, or what Settings says now.
  func allow() async -> Bool { await phone.allow() }

  func sync(_ apps: [AppRecord]) {
    let wanted = Self.plan(apps, now: .now), before = work
    work = Task { [phone] in
      await before?.value
      let waiting = Set(await phone.waiting()), ids = Set(wanted.map(\.id))
      let gone = waiting.subtracting(ids)
      if !gone.isEmpty { phone.remove(Array(gone)) }
      for entry in wanted where !waiting.contains(entry.id) { await phone.add(entry) }
    }
  }

  /// Done once everything asked for so far is on the schedule.
  func settled() async { await work?.value }

  /// iOS keeps 64 for the whole of wheel.ai, so the soonest go first.
  static func plan(_ apps: [AppRecord], now: Date) -> [Entry] {
    let all = apps.filter { $0.reminding == true }.flatMap { app in
      (app.reminders ?? []).flatMap { reminder in
        reminder.slots(after: now).map { slot in
          // Named after everything in it, so one that changes in any way is a new one.
          let words = [app.id, app.name, reminder.id, "\(slot.parts)", "\(slot.repeats)", reminder.title, reminder.body ?? ""].joined(separator: "\n")
          let print = SHA256.hash(data: Data(words.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
          return Entry(id: "\(app.id)/\(print)", app: app.id, name: app.name, reminder: reminder, slot: slot)
        }
      }
    }
    var seen = Set<String>()
    return Array(all.filter { seen.insert($0.id).inserted }.sorted { $0.slot.next < $1.slot.next }.prefix(64))
  }
}

extension Reminders: UNUserNotificationCenterDelegate {
  func listen() { UNUserNotificationCenter.current().delegate = self }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

  /// Tapping one opens the app it came from.
  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    if let id = response.notification.request.content.userInfo["app"] as? String { Shared.router.jump(to: id) }
  }
}

private extension Reminders.Phone {
  static var real: Self {
    let center = UNUserNotificationCenter.current()
    return Self(
      allow: { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false },
      waiting: { await center.pendingNotificationRequests().map(\.identifier) },
      add: { entry in
        let content = UNMutableNotificationContent()
        content.title = entry.reminder.title
        content.subtitle = entry.name
        content.body = entry.reminder.body ?? ""
        content.sound = .default
        content.threadIdentifier = entry.app
        content.userInfo = ["app": entry.app]
        // The app's own icon, because the one iOS puts on every notification is wheel.ai's. iOS moves the file away.
        if let app = Shared.library[entry.app], let icon = MiniAppEntity.png(app) {
          let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".png")
          if (try? icon.write(to: file)) != nil, let picture = try? UNNotificationAttachment(identifier: "icon", url: file) { content.attachments = [picture] }
        }
        try? await center.add(UNNotificationRequest(identifier: entry.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: entry.slot.parts, repeats: entry.slot.repeats)))
      },
      remove: { center.removePendingNotificationRequests(withIdentifiers: $0) })
  }
}
