import Foundation

struct ClaudeResetSchedule: Equatable {
    private static let preferenceKey = "claudeTarget.resetMinuteOfWeekUTC"
    private static let minutesPerWeek = 7 * 24 * 60
    fileprivate static let week: TimeInterval = TimeInterval(minutesPerWeek * 60)
    // Sunday, 1970-01-04 at midnight UTC anchors the start of each UTC week.
    private static let sundayAnchor: TimeInterval = 259_200
    static let standard = ClaudeResetSchedule(minuteOfWeekUTC: 3 * 1440 + 16 * 60)!
    let minuteOfWeekUTC: Int

    init?(minuteOfWeekUTC: Int) {
        guard (0..<Self.minutesPerWeek).contains(minuteOfWeekUTC) else { return nil }
        self.minuteOfWeekUTC = minuteOfWeekUTC
    }

    static func load(defaults: UserDefaults = .standard) -> Self {
        let value = defaults.object(forKey: preferenceKey) as? Int
        return value.flatMap(Self.init(minuteOfWeekUTC:)) ?? .standard
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(minuteOfWeekUTC, forKey: Self.preferenceKey)
    }

    fileprivate func elapsed(at date: Date) -> TimeInterval {
        let anchor = Self.sundayAnchor + TimeInterval(minuteOfWeekUTC * 60)
        let remainder = (date.timeIntervalSince1970 - anchor).truncatingRemainder(dividingBy: Self.week)
        return remainder < 0 ? remainder + Self.week : remainder
    }

    func nextReset(after date: Date) -> Date {
        date.addingTimeInterval(Self.week - elapsed(at: date))
    }

    static func local(weekday: Int, hour: Int, minute: Int, after now: Date,
                      timeZone: TimeZone = .autoupdatingCurrent) -> Self? {
        guard (1...7).contains(weekday), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let fields = DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday)
        guard let date = calendar.nextDate(after: now, matching: fields,
                                           matchingPolicy: .nextTimePreservingSmallerComponents,
                                           repeatedTimePolicy: .first, direction: .forward) else { return nil }
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let utc = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let day = utc.weekday, let hour = utc.hour, let minute = utc.minute else { return nil }
        return Self(minuteOfWeekUTC: (day - 1) * 1440 + hour * 60 + minute)
    }
}

enum ClaudeTarget {
    static func percentage(at date: Date, schedule: ClaudeResetSchedule = .standard) -> Double {
        schedule.elapsed(at: date) / ClaudeResetSchedule.week * 100
    }

    static func title(at date: Date = Date(), label: String = "ClaudeMaxxing",
                      schedule: ClaudeResetSchedule = .standard) -> String {
        "\(label): \(Int(percentage(at: date, schedule: schedule).rounded()))%"
    }
}
