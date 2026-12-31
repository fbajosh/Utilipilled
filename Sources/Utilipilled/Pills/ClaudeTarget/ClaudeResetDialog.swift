import AppKit

enum ClaudeResetDialog {
    static func show(schedule: ClaudeResetSchedule, title: String, now: Date = Date()) -> ClaudeResetSchedule? {
        let timeZone = TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = timeZone
        let nextReset = schedule.nextReset(after: now)
        let initial = calendar.dateComponents([.weekday, .hour, .minute], from: nextReset)

        let weekdays = NSPopUpButton()
        let orderedDays = (0..<7).map { ($0 + calendar.firstWeekday - 1) % 7 + 1 }
        for day in orderedDays {
            weekdays.addItem(withTitle: calendar.weekdaySymbols[day - 1])
            weekdays.lastItem?.tag = day
        }
        if let day = initial.weekday { weekdays.selectItem(withTag: day) }

        let time = NSDatePicker()
        time.datePickerStyle = .textFieldAndStepper
        time.datePickerElements = [.hourMinute]
        time.calendar = calendar
        time.timeZone = timeZone
        time.locale = .current
        time.dateValue = nextReset

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Weekday"), weekdays],
            [NSTextField(labelWithString: "Time"), time]
        ])
        grid.columnSpacing = 12
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.frame.size = grid.fittingSize

        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = "The schedule is shown in local time. The saved UTC time stays fixed when daylight saving time changes."
        dialog.accessoryView = grid
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        let fields = calendar.dateComponents([.hour, .minute], from: time.dateValue)
        guard let hour = fields.hour, let minute = fields.minute else { return nil }
        let day = weekdays.selectedTag()
        if day == initial.weekday && hour == initial.hour && minute == initial.minute { return schedule }
        return ClaudeResetSchedule.local(weekday: day, hour: hour, minute: minute, after: now, timeZone: timeZone)
    }
}
