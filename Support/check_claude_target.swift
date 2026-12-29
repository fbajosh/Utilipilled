import Foundation

@main
enum ClaudeTargetChecks {
    static func main() {
        let formatter = ISO8601DateFormatter()
        func date(_ value: String) -> Date { formatter.date(from: value)! }
        // Monday 22:17 at fixed UTC-5, including during US daylight saving time.
        for timestamp in ["2026-11-17T03:17:00Z", "2026-07-21T03:17:00Z"] {
            let instant = date(timestamp)
            precondition(ClaudeTarget.title(at: instant) == "ClaudeMaxxing: 78%")
            precondition(abs(ClaudeTarget.percentage(at: instant) - 78.15) < 0.01)
        }
        let reset = date("2026-11-18T16:00:00Z")
        precondition(ClaudeTarget.percentage(at: reset) == 0)
        precondition(ClaudeTarget.title(at: reset.addingTimeInterval(-1)) == "ClaudeMaxxing: 100%")
        precondition(ClaudeTarget.title(at: reset.addingTimeInterval(302_400)) == "ClaudeMaxxing: 50%")
        precondition(ClaudeTarget.percentage(at: reset.addingTimeInterval(604_800)) == 0)
        precondition(ClaudeTarget.title(at: date("1970-01-06T03:17:00Z")) == "ClaudeMaxxing: 78%")
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for zone in ["America/New_York", "America/Los_Angeles", "Europe/London", "Asia/Tokyo"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            precondition(ClaudeTarget.title(at: date("2026-07-21T03:17:00Z")) == "ClaudeMaxxing: 78%")
            precondition(ClaudeTarget.percentage(at: reset) == 0)
        }
        let est = TimeZone(identifier: "America/New_York")!
        let sunday = ClaudeResetSchedule.local(weekday: 1, hour: 11, minute: 30,
                                              after: date("2026-01-05T00:00:00Z"), timeZone: est)!
        precondition(sunday.nextReset(after: date("2026-01-05T00:00:00Z")) == date("2026-01-11T16:30:00Z"))
        let summerReset = date("2026-07-12T16:30:00Z")
        precondition(sunday.nextReset(after: date("2026-07-11T00:00:00Z")) == summerReset)
        precondition(ClaudeTarget.title(at: summerReset, schedule: sunday) == "ClaudeMaxxing: 0%")
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = est
        precondition(localCalendar.component(.hour, from: summerReset) == 12)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let crossing = ClaudeResetSchedule.local(weekday: 2, hour: 1, minute: 5,
                                                 after: date("2026-01-05T00:00:00Z"), timeZone: tokyo)!
        precondition(crossing.nextReset(after: date("2026-01-05T00:00:00Z")) == date("2026-01-11T16:05:00Z"))
        let suite = "local.Utilipilled.ClaudeResetChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(ClaudeResetSchedule.load(defaults: defaults) == .standard)
        sunday.save(defaults: defaults)
        precondition(ClaudeResetSchedule.load(defaults: defaults) == sunday)
        precondition(ClaudeResetSchedule(minuteOfWeekUTC: -1) == nil)
        print("ClaudeMaxxing default, custom reset, persistence, UTC date rollover, fixed UTC schedule and DST display checks passed")
    }
}
