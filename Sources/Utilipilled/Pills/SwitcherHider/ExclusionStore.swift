import Foundation

enum HiddenAppReveal: Int, CaseIterable {
    // Preserve existing raw values; the additional timing gets a new value.
    case always = 4, endOfFirstCycle = 1, startOfSecondCycle = 3, endOfSecondCycle = 2, never = 0

    var title: String {
        switch self {
        case .always: return "Always"
        case .endOfFirstCycle: return "At end of first cycle"
        case .startOfSecondCycle: return "After start of second cycle"
        case .endOfSecondCycle: return "At end of second cycle"
        case .never: return "Never"
        }
    }

    var completedCyclesBeforeReveal: Int {
        switch self {
        case .always: return 0
        case .endOfSecondCycle: return 2
        default: return 1
        }
    }
}

enum HiddenAppDelay: Int, CaseIterable {
    case immediate = 0, tenSeconds = 10, thirtySeconds = 30

    var title: String { "\(rawValue) seconds" }
}

struct HiddenAppGrace {
    private var frontmost: String?
    private var departures: [String: TimeInterval] = [:]

    mutating func updateFrontmost(_ identifier: String?, at now: TimeInterval) {
        guard identifier != frontmost else { return }
        if let frontmost { departures[frontmost] = now }
        frontmost = identifier
    }

    mutating func forget(_ identifier: String) {
        departures.removeValue(forKey: identifier)
        if frontmost == identifier { frontmost = nil }
    }

    func visible(among marked: Set<String>, delay: HiddenAppDelay, at now: TimeInterval) -> Set<String> {
        guard delay != .immediate else { return [] }
        return Set(marked.filter { identifier in
            if identifier == frontmost { return true }
            guard let departure = departures[identifier] else { return false }
            return now - departure < Double(delay.rawValue)
        })
    }
}

struct ExcludedApplication: Codable, Equatable {
    let bundleIdentifier: String
    var displayName: String
    var applicationURL: URL?
}

final class ExclusionStore {
    private let defaults: UserDefaults
    private(set) var records: [String: ExcludedApplication] = [:]
    var identifiers: Set<String> { Set(records.keys) }
    var hideAfter: HiddenAppDelay {
        get { HiddenAppDelay(rawValue: defaults.integer(forKey: "switcherHider.hideAfter")) ?? .immediate }
        set { defaults.set(newValue.rawValue, forKey: "switcherHider.hideAfter") }
    }
    var showAfter: HiddenAppReveal {
        get { HiddenAppReveal(rawValue: defaults.integer(forKey: "switcherHider.showAfter")) ?? .never }
        set { defaults.set(newValue.rawValue, forKey: "switcherHider.showAfter") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "switcherHider.excludedApps"),
           let saved = try? JSONDecoder().decode([ExcludedApplication].self, from: data) {
            for record in saved where !record.bundleIdentifier.isEmpty {
                records[record.bundleIdentifier] = record
            }
        }
    }

    func toggle(_ application: ExcludedApplication) {
        if records.removeValue(forKey: application.bundleIdentifier) == nil {
            records[application.bundleIdentifier] = application
        }
        save()
    }

    func refresh(_ applications: [ExcludedApplication]) {
        var changed = false
        for application in applications where records[application.bundleIdentifier] != nil {
            if records[application.bundleIdentifier] != application {
                records[application.bundleIdentifier] = application; changed = true
            }
        }
        if changed { save() }
    }

    private func save() {
        let sorted = records.values.sorted { $0.bundleIdentifier < $1.bundleIdentifier }
        if let data = try? JSONEncoder().encode(sorted) {
            defaults.set(data, forKey: "switcherHider.excludedApps")
        }
    }
}
