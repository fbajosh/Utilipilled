import AppKit

enum MenuPill: String, CaseIterable {
    case notificationRot, keepAwake, powerYeeted, appSwitcher
    case clipboard, claudeTarget, batchTools, statistics, screenRuler

    func title(workMode: Bool) -> String {
        switch self {
        case .notificationRot: workMode ? "Mute notifications on video" : "NotificationRot"
        case .keepAwake: workMode ? "Keep screen awake" : "Screenina Cappuccina"
        case .powerYeeted: workMode ? "Hide battery info" : "PowerYeeted"
        case .appSwitcher: workMode ? "Organize switcher apps" : "SwitcherRizz"
        case .clipboard: workMode ? "Clipboard length" : SkibidiClipboard.label
        case .claudeTarget: workMode ? "Claude usage target" : "ClaudeMaxxing"
        case .batchTools: workMode ? "Batch tools" : "BatchPlease"
        case .statistics: workMode ? "Activity statistics" : "StatisticsSeven"
        case .screenRuler: workMode ? "Screen ruler" : "ScreenMogged"
        }
    }
}

final class PillMenuSelection: NSObject {
    let menu = NSMenu()
    var onChange: (() -> Void)?

    private let defaults: UserDefaults
    private let key = "hiddenMenuPills"
    private var hidden: Set<String>
    private var rows: [MenuPill: NSMenuItem] = [:]
    private var choices: [MenuPill: NSMenuItem] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hidden = Set(defaults.stringArray(forKey: key) ?? [])
        super.init()
    }

    func register(_ pill: MenuPill, row: NSMenuItem, workMode: Bool) {
        rows[pill] = row
        row.isHidden = hidden.contains(pill.rawValue)
        // Hiding a submenu is a presentation choice. Keep its shortcuts active.
        for entry in row.submenu?.items ?? [] where !entry.keyEquivalent.isEmpty {
            entry.allowsKeyEquivalentWhenHidden = true
        }

        let choice = menu.addItem(withTitle: pill.title(workMode: workMode),
                                  action: #selector(toggle(_:)), keyEquivalent: "")
        choice.target = self
        choice.representedObject = pill.rawValue
        choice.state = row.isHidden ? .off : .on
        choices[pill] = choice
    }

    func updateTitles(workMode: Bool) {
        for (pill, choice) in choices { choice.title = pill.title(workMode: workMode) }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let pill = MenuPill(rawValue: id),
              let row = rows[pill] else { return }
        row.isHidden.toggle()
        if row.isHidden { hidden.insert(id) }
        else { hidden.remove(id) }
        sender.state = row.isHidden ? .off : .on
        defaults.set(hidden.sorted(), forKey: key)
        onChange?()
    }
}
