import EventKit
import Flutter
import Foundation

/// MethodChannel `navo/calendar`: EventKit events and reminders.
enum CalendarChannel {
  private static let store = EKEventStore()

  static func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "permissionStatus" {
      let kind = (call.arguments as? [String: Any])?["kind"] as? String
      let entity: EKEntityType = kind == "reminders" ? .reminder : .event
      switch EKEventStore.authorizationStatus(for: entity) {
      case .denied, .restricted: result("denied")
      case .notDetermined: result("notDetermined")
      default: result("granted")
      }
      return
    }
    guard let args = call.arguments as? [String: Any],
          let title = args["title"] as? String,
          let unix = readUnix(args)
    else {
      result(
        FlutterError(
          code: "bad_args",
          message: "Missing calendar arguments",
          details: nil
        )
      )
      return
    }
    let includeTime = (args["includeTime"] as? Bool) ?? true
    let date = Date(timeIntervalSince1970: TimeInterval(unix))
    switch call.method {
    case "addEvent":
      requestEvents { granted, error in
        guard granted else {
          result(
            FlutterError(
              code: "denied",
              message: error?.localizedDescription ?? "Calendar access denied",
              details: nil
            )
          )
          return
        }
        saveEvent(title: title, date: date, includeTime: includeTime, result: result)
      }
    case "addReminder":
      requestReminders { granted, error in
        guard granted else {
          result(
            FlutterError(
              code: "denied",
              message: error?.localizedDescription ?? "Reminders access denied",
              details: nil
            )
          )
          return
        }
        saveReminder(title: title, date: date, includeTime: includeTime, result: result)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func readUnix(_ args: [String: Any]) -> Int? {
    if let v = args["unixTime"] as? Int { return v }
    if let v = args["unixTime"] as? Int64 { return Int(v) }
    if let v = args["unixTime"] as? NSNumber { return v.intValue }
    if let v = args["unixTime"] as? Double { return Int(v) }
    return nil
  }

  private static func requestEvents(
    completion: @escaping (Bool, Error?) -> Void
  ) {
    if #available(iOS 17.0, *) {
      store.requestFullAccessToEvents(completion: completion)
    } else {
      store.requestAccess(to: .event, completion: completion)
    }
  }

  private static func requestReminders(
    completion: @escaping (Bool, Error?) -> Void
  ) {
    if #available(iOS 17.0, *) {
      store.requestFullAccessToReminders(completion: completion)
    } else {
      store.requestAccess(to: .reminder, completion: completion)
    }
  }

  private static func saveEvent(
    title: String,
    date: Date,
    includeTime: Bool,
    result: @escaping FlutterResult
  ) {
    let event = EKEvent(eventStore: store)
    event.title = title
    event.startDate = date
    if includeTime {
      event.isAllDay = false
      event.endDate = date.addingTimeInterval(3600)
    } else {
      event.isAllDay = true
      event.endDate =
        Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
    }
    event.calendar = store.defaultCalendarForNewEvents
    do {
      try store.save(event, span: .thisEvent, commit: true)
      DispatchQueue.main.async { result(nil) }
    } catch {
      DispatchQueue.main.async {
        result(
          FlutterError(
            code: "save_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }

  private static func saveReminder(
    title: String,
    date: Date,
    includeTime: Bool,
    result: @escaping FlutterResult
  ) {
    let reminder = EKReminder(eventStore: store)
    reminder.title = title
    reminder.calendar = store.defaultCalendarForNewReminders()
    var units: Set<Calendar.Component> = [.year, .month, .day]
    if includeTime {
      units.formUnion([.hour, .minute])
      reminder.addAlarm(EKAlarm(absoluteDate: date))
    }
    reminder.dueDateComponents = Calendar.current.dateComponents(units, from: date)
    do {
      try store.save(reminder, commit: true)
      DispatchQueue.main.async { result(nil) }
    } catch {
      DispatchQueue.main.async {
        result(
          FlutterError(
            code: "save_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }
}
