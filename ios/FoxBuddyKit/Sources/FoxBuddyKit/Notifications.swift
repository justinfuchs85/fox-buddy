import Foundation
import UserNotifications

/// The only two notifications Fox Buddy sends, both rare, both only when they're true:
/// - the evening nudge, at 7 pm, only on a day when one more habit would make it a good day;
/// - the morning heads-up, at 8 am, only after a good day that draws something new into his room.
/// Each is worked out again whenever today changes (in the app, or from the widget), so a nudge that stops
/// being true is taken back before it's sent.
public enum DenNotifications {
    public static let eveningID = "den.evening", pieceID = "den.newPiece"
    public static let eveningHour = 19, morningHour = 8
    static var group: UserDefaults { UserDefaults(suiteName: FoxBuddy.appGroup) ?? .standard }

    public static var evening: Bool {
        get { group.bool(forKey: "notify.evening") }
        set { group.set(newValue, forKey: "notify.evening") }
    }
    public static var piece: Bool {
        get { group.bool(forKey: "notify.piece") || UserDefaults.standard.bool(forKey: "pieceNotifications") }
        set { group.set(newValue, forKey: "notify.piece"); UserDefaults.standard.removeObject(forKey: "pieceNotifications") }
    }

    /// Asks iOS once; true if notifications are allowed.
    public static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    public static func refresh(_ l: Ledger, now: Date = Date(), calendar: Calendar = .current) {
        let center = UNUserNotificationCenter.current(), today = Day(now, calendar: calendar)
        center.removePendingNotificationRequests(withIdentifiers: [eveningID, pieceID])

        if evening, l.oneAway(on: today), calendar.component(.hour, from: now) < eveningHour {
            let c = UNMutableNotificationContent()
            c.title = "One more and today counts"
            if let next = RoomPiece.next(after: l.goodDays.count) {
                let left = next.goodDays - l.goodDays.count
                c.body = left <= 1 ? "And it draws \(next.name.lowercased()) into his den tomorrow." : "\(next.name) is \(left) good days away. This would be one."
            } else {
                c.body = "He's keeping count."
            }
            c.sound = .default
            c.userInfo = ["source": "notification:evening"]
            var at = calendar.dateComponents([.year, .month, .day], from: now); at.hour = eveningHour
            center.add(UNNotificationRequest(identifier: eveningID, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }

        if piece, !l.isRestDay(today), (l.dayCompletion(on: today) ?? 0) >= 0.5,
           let next = RoomPiece.next(after: l.goodDays.count), next.goodDays == l.goodDays.count + 1 {
            let c = UNMutableNotificationContent()
            c.title = "Something new in his den"
            c.body = "Yesterday counted. Come see what got drawn in."
            c.sound = .default
            c.userInfo = ["source": "notification:piece"]
            var at = calendar.dateComponents([.year, .month, .day], from: today.adding(1, calendar: calendar).date(calendar: calendar))
            at.hour = morningHour
            center.add(UNNotificationRequest(identifier: pieceID, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
    }
}

/// Whether today's find has been seen in the app yet (the widget hints at it until then).
public enum FindSeen {
    static var group: UserDefaults { UserDefaults(suiteName: FoxBuddy.appGroup) ?? .standard }
    public static func mark(_ day: Day) { group.set(day.key, forKey: "findSeen") }
    public static func seen(_ day: Day) -> Bool { group.string(forKey: "findSeen") == day.key }
}
