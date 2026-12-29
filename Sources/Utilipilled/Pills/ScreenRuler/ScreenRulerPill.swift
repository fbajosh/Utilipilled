import AppKit
import SwiftUI

final class ScreenRulerPill: NSObject, NSMenuDelegate, NSWindowDelegate {
    let menu = NSMenu()
    private let preferences: RulerPreferences
    private let overlay: RulerOverlay
    private let hotKey: RulerHotKey
    private let unitMenu = NSMenu(title: "Measurement units")
    private var calibrationWindow: NSWindow?
    private var measureItem: NSMenuItem!

    init(defaults: UserDefaults = .standard) {
        let preferences = RulerPreferences(defaults: defaults)
        self.preferences = preferences
        overlay = RulerOverlay(preferences: preferences)
        hotKey = RulerHotKey(defaults: defaults)
        super.init()
        menu.delegate = self
        unitMenu.delegate = self
        measureItem = menu.addItem(withTitle: "Measure screen…", action: #selector(measure), keyEquivalent: "")
        measureItem.target = self
        let units = menu.addItem(withTitle: "Measurement units", action: nil, keyEquivalent: "")
        units.submenu = unitMenu
        for unit in RulerUnit.allCases {
            let entry = unitMenu.addItem(withTitle: unit.rawValue, action: #selector(selectUnit(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = unit
        }
        menu.addItem(withTitle: "Display calibration…", action: #selector(calibrate), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Keyboard shortcut…", action: #selector(configureShortcut), keyEquivalent: "").target = self
        hotKey.onTrigger = { [weak self] in self?.toggleMeasurement() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        measureItem.toolTip = hotKey.shortcut.map { "Global shortcut \($0.label)" }
        for entry in unitMenu.items {
            entry.state = entry.representedObject as? RulerUnit == preferences.unit ? .on : .off
        }
    }

    @objc private func selectUnit(_ entry: NSMenuItem) {
        if let unit = entry.representedObject as? RulerUnit { preferences.unit = unit }
    }

    @objc private func measure() {
        DispatchQueue.main.async { [weak self] in self?.toggleMeasurement() }
    }

    private func toggleMeasurement() {
        if overlay.isVisible { overlay.dismiss(); return }
        guard NSApp.modalWindow == nil else { return }
        calibrationWindow?.close()
        overlay.begin()
    }

    @objc private func calibrate() {
        DispatchQueue.main.async { [weak self] in self?.showCalibration() }
    }

    private func showCalibration() {
        if let calibrationWindow {
            NSApp.activate(ignoringOtherApps: true)
            calibrationWindow.makeKeyAndOrderFront(nil)
            return
        }
        let displays = RulerDisplay.connected()
        let mouse = NSEvent.mouseLocation
        guard let selected = displays.first(where: { $0.screen.frame.contains(mouse) }) ?? displays.first else { return }
        let model = RulerCalibrationModel(displays: displays, selectedID: selected.id, preferences: preferences)
        let view = RulerCalibrationView(model: model) { [weak self] in self?.positionCalibration(on: $0) }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "ScreenMogged calibration"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        calibrationWindow = window
        positionCalibration(on: selected)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func positionCalibration(on display: RulerDisplay) {
        guard let window = calibrationWindow else { return }
        let available = display.screen.visibleFrame
        let size = NSSize(width: min(580, available.width - 24), height: min(450, available.height - 32))
        window.setContentSize(size)
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: available.midX - frame.width / 2, y: available.midY - frame.height / 2))
    }

    func windowWillClose(_ notification: Notification) { calibrationWindow = nil }

    @objc private func configureShortcut() {
        DispatchQueue.main.async { [weak self] in self?.editShortcut() }
    }

    private func editShortcut() {
        let alert = NSAlert()
        alert.messageText = "ScreenMogged shortcut"
        alert.informativeText = "Press a key combination using Command, Option, or Control."
        let field = RulerShortcutField(current: hotKey.shortcut)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Remove shortcut")
        alert.layout()
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard let choice = field.recorded else {
                    alert.informativeText = "Press a key combination before saving."
                    continue
                }
                if hotKey.save(choice) { return }
                alert.informativeText = "That shortcut is unavailable. Try a different key combination."
            case .alertThirdButtonReturn:
                hotKey.save(nil)
                return
            default: return
            }
        }
    }

    func stop() { overlay.dismiss(restoreFocus: false) }
}
