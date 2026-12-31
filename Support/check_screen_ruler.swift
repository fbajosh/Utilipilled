import AppKit
import Carbon

@main enum ScreenRulerChecks {
    static func main() {
        let suite = "local.Utilipilled.ScreenRulerChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        checkGeometry()
        checkCalibration(defaults)
        checkShortcuts()
        if CommandLine.arguments.contains("--desktop") { checkDesktop(defaults) }
        print("ScreenMogged unit conversion, scaled pixels, single-display selection, modifier movement and calibration checks passed")
    }

    private static func checkGeometry() {
        let scale = RulerScale(logical: CGSize(width: 1440, height: 900),
                               native: CGSize(width: 2880, height: 1800),
                               physicalMM: CGSize(width: 326.4, height: 204))
        let selection = CGRect(x: 25, y: 35, width: 400, height: 300)
        precondition(scale.dimensions(selection, unit: .points)?.dimensions == "400 × 300 pt")
        precondition(scale.dimensions(selection, unit: .pixels)?.dimensions == "800 × 600 px")
        let metric = scale.dimensions(selection, unit: .metric)!
        precondition(metric.symbol == "mm")
        let locale = Locale.current
        precondition(metric.horizontal == String(format: "%.1f", locale: locale, 90.7))
        precondition(metric.vertical == String(format: "%.1f", locale: locale, 68.0))
        let imperial = scale.dimensions(selection, unit: .imperial)!
        precondition(imperial.horizontal == String(format: "%.2f", locale: locale, 3.57))
        precondition(imperial.vertical == String(format: "%.2f", locale: locale, 2.68))
        precondition(scale.dimensions(CGRect(x: 0, y: 0, width: 600, height: 300), unit: .metric)?.symbol == "cm")
        let scaled = RulerScale(logical: CGSize(width: 1710, height: 1107),
                                native: CGSize(width: 2880, height: 1864), physicalMM: nil)
        let halfPanel = String(format: "%.0f", locale: locale, 1440.0)
        precondition(scaled.dimensions(CGRect(x: 0, y: 0, width: 855, height: 100), unit: .pixels)?.horizontal == halfPanel)
        precondition(scaled.coordinates(CGPoint(x: 855, y: 0), unit: .pixels)?.position == "1440, 0 px")
        precondition(scaled.coordinates(CGPoint(x: 1234, y: 1024), unit: .points)?.position == "1234, 1024 pt")
        precondition(scaled.dimensions(selection, unit: .metric) == nil)
        precondition(RulerScale(logical: scaled.logical, native: nil, physicalMM: nil).dimensions(selection, unit: .pixels) == nil)
        precondition(RulerUnit.points.next() == .pixels && RulerUnit.points.next(reverse: true) == .imperial)

        var drag = RulerDrag(start: CGPoint(x: 20, y: 20), bounds: CGRect(x: 0, y: 0, width: 200, height: 140))
        drag.update(CGPoint(x: 80, y: 60), move: false, constrain: false)
        precondition(drag.rect == CGRect(x: 20, y: 20, width: 60, height: 40))
        drag.update(CGPoint(x: 95, y: 65), move: false, constrain: true)
        precondition(drag.rect == CGRect(x: 20, y: 20, width: 75, height: 40))
        drag.update(CGPoint(x: 250, y: 155), move: true, constrain: false)
        precondition(drag.rect == CGRect(x: 125, y: 95, width: 75, height: 40))
        drag.update(CGPoint(x: 190, y: 130), move: false, constrain: false)
        precondition(drag.rect == CGRect(x: 125, y: 95, width: 65, height: 30))
        drag.update(CGPoint(x: -30, y: -40), move: false, constrain: false)
        precondition(drag.rect.minX == 0 && drag.rect.minY == 0)
    }

    private static func checkCalibration(_ defaults: UserDefaults) {
        let prefs = RulerPreferences(defaults: defaults)
        precondition(prefs.unit == .points)
        prefs.unit = .imperial
        precondition(RulerPreferences(defaults: defaults).unit == .imperial)
        let dimensions = RulerScale.calibratedSize(diagonalInches: 25, aspect: CGSize(width: 4, height: 3))!
        precondition(abs(dimensions.width - 508) < 0.001 && abs(dimensions.height - 381) < 0.001)
        let reference = RulerScale.calibratedSize(referenceMM: 100, linePoints: 200,
                                                  logical: CGSize(width: 1200, height: 900),
                                                  aspect: CGSize(width: 4, height: 3))!
        precondition(reference == CGSize(width: 600, height: 450))
        precondition(RulerScale.calibratedSize(referenceMM: 100, linePoints: 1, logical: .zero, aspect: .zero) == nil)
        let a = RulerCalibration(method: .diagonal, dimensions: dimensions, referenceInches: 25)
        let b = RulerCalibration(method: .reference, dimensions: reference)
        prefs.setCalibration(a, for: "display A")
        prefs.setCalibration(b, for: "display B")
        let reloaded = RulerPreferences(defaults: defaults)
        precondition(reloaded.calibration(for: "display A") == a && reloaded.calibration(for: "display B") == b)
        reloaded.setCalibration(nil, for: "display A")
        precondition(reloaded.calibration(for: "display A") == nil && reloaded.calibration(for: "display B") == b)
        let logical = CGSize(width: 1440, height: 900)
        let fallback = CGSize(width: logical.width / 72 * 25.4, height: logical.height / 72 * 25.4)
        precondition(RulerScale.reportedSize(fallback, bounds: logical) == nil)
        precondition(RulerScale.reportedSize(CGSize(width: 326.4, height: 204), bounds: logical) != nil)
    }

    private static func checkShortcuts() {
        func key(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false,
                             keyCode: UInt16(kVK_ANSI_R))!
        }
        precondition(RulerShortcut(event: key([])) == nil)
        precondition(RulerShortcut(event: key([.shift])) == nil)
        let shortcut = RulerShortcut(event: key([.control, .option, .command]))
        precondition(shortcut?.label == "⌃⌥⌘R")
    }

    private static func checkDesktop(_ defaults: UserDefaults) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let hotKey = RulerHotKey(defaults: defaults)
        let combo = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .shift, .command],
                                     timestamp: 0, windowNumber: 0, context: nil, characters: "6",
                                     charactersIgnoringModifiers: "6", isARepeat: false, keyCode: UInt16(kVK_ANSI_6))!
        let shortcut = RulerShortcut(event: combo)!
        if hotKey.save(shortcut) {
            precondition(hotKey.shortcut == shortcut)
            precondition(hotKey.save(nil) && hotKey.shortcut == nil)
            print("Global shortcut registration and cleanup passed")
        } else {
            print("Test shortcut unavailable on this Mac")
        }
        let displays = RulerDisplay.connected()
        precondition(!displays.isEmpty)
        for display in displays {
            print("Display \(display.name): \(display.logical), native \(String(describing: display.native)), physical \(String(describing: display.reportedMM))")
        }
        let display = displays[0]
        let preferences = RulerPreferences(defaults: defaults)
        preferences.unit = .points
        let overlay = RulerOverlay(preferences: preferences)
        overlay.begin()
        precondition(overlay.isVisible)
        overlay.point(CGPoint(x: 90, y: 65), on: display.id)
        precondition(overlay.appearance(for: display.id).readout == "90, 65 pt")
        overlay.startDrag(CGPoint(x: 20, y: 30), on: display.id)
        overlay.finishDrag(CGPoint(x: 120, y: 100), on: display.id, constrain: false)
        precondition(overlay.appearance(for: display.id).readout == "100 × 70 pt")
        let frozen = overlay.appearance(for: display.id).selection
        preferences.unit = .metric
        if let frozen, let physical = display.scale(calibration: nil).dimensions(frozen, unit: .metric) {
            precondition(overlay.appearance(for: display.id).readout == physical.dimensions)
        }
        preferences.unit = .pixels
        precondition(overlay.appearance(for: display.id).selection == frozen)
        if let alternate = displays.dropFirst().first {
            overlay.point(CGPoint(x: 15, y: 15), on: alternate.id)
            precondition(overlay.appearance(for: alternate.id).selection == nil)
            precondition(overlay.appearance(for: display.id).selection == frozen)
        }
        overlay.dismiss()
        precondition(!overlay.isVisible)
    }
}
