import AppKit

final class MenuBarDisplayController: NSObject {
    private static let metricTextAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold),
        .foregroundColor: NSColor.black
    ]
    private static let itemPadding: CGFloat = 10
    private static let throughputWidth = measuredWidth(["↑ 999 MB/s", "↓ 999 MB/s", "R 999 MB/s", "W 999 MB/s"])
    private static let cpuAndRAMWidth = measuredWidth(["CPU 100 %", "RAM 100 %"])

    let menu = NSMenu(title: "Menu bar display")
    private weak var item: NSStatusItem?
    private var preferences: DisplayPreferences
    private let sampler = MetricSampler()
    private var readings: [MenuBarDisplay: MetricReading] = [:]
    private var generation = 0
    private var cyclePosition = 0
    private var sleep = false
    private var originalImage: NSImage?
    private var originalDescription = "Utilipilled"

    init(item: NSStatusItem, defaults: UserDefaults = .standard) {
        self.item = item
        self.preferences = DisplayPreferences(defaults: defaults)
        super.init()
        menu.autoenablesItems = false
        section("Menu bar")
        for (index, mode) in MenuBarDisplay.allCases.enumerated() {
            addChoice(title: mode.rawValue, tag: index, action: #selector(selectDisplay(_:)))
        }
        section("Interval")
        for interval in DisplayPreferences.intervals {
            addChoice(title: "\(interval) seconds", tag: interval, action: #selector(selectInterval(_:)))
        }
        section("Display")
        for (index, mode) in MenuBarDisplay.allCases.enumerated() where mode != .cycle {
            addChoice(title: mode.rawValue, tag: index, action: #selector(toggleParticipant(_:)))
        }
        section("Refresh rate")
        for rate in MetricRefreshRate.allCases {
            addChoice(title: rate.title, tag: rate.rawValue, action: #selector(selectRefreshRate(_:)))
        }
        applyConfiguration()
    }

    func updateOriginal(image: NSImage?, description: String) {
        originalImage = image
        originalDescription = description
        if currentDisplay == .original { render() }
    }

    func setSleeping(_ value: Bool) {
        sleep = value
        readings.removeAll()
        applyConfiguration()
    }

    private func section(_ title: String) {
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if #available(macOS 14.0, *) { menu.addItem(.sectionHeader(title: title)) }
        else { menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false }
    }

    private func addChoice(title: String, tag: Int, action: Selector) {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.tag = tag
        entry.target = self
    }

    @objc private func selectDisplay(_ entry: NSMenuItem) {
        let mode = MenuBarDisplay.allCases[entry.tag]
        guard preferences.display != mode else { return }
        preferences.display = mode
        applyConfiguration()
    }

    @objc private func selectInterval(_ entry: NSMenuItem) {
        guard preferences.interval != entry.tag else { return }
        preferences.interval = entry.tag
        applyConfiguration()
    }

    @objc private func toggleParticipant(_ entry: NSMenuItem) {
        preferences.toggle(MenuBarDisplay.allCases[entry.tag])
        applyConfiguration()
    }

    @objc private func selectRefreshRate(_ entry: NSMenuItem) {
        guard let rate = MetricRefreshRate(rawValue: entry.tag),
              preferences.availableRefreshRates.contains(rate), rate != preferences.refreshRate else { return }
        preferences.refreshRate = rate
        applyConfiguration()
    }

    private var currentDisplay: MenuBarDisplay { preferences.currentDisplay(position: cyclePosition) }

    private func applyConfiguration() {
        let selected = preferences.display
        let participating = Set(preferences.participants)
        let refreshRate = preferences.effectiveRefreshRate
        let availableRates = Set(preferences.availableRefreshRates)
        for entry in menu.items {
            switch entry.action {
            case #selector(selectDisplay(_:)):
                entry.state = MenuBarDisplay.allCases[entry.tag] == selected ? .on : .off
            case #selector(selectInterval(_:)):
                entry.state = entry.tag == preferences.interval ? .on : .off
            case #selector(toggleParticipant(_:)):
                let included = participating.contains(MenuBarDisplay.allCases[entry.tag])
                entry.state = included ? .on : .off
                entry.isEnabled = !included || participating.count > 1
            case #selector(selectRefreshRate(_:)):
                entry.isHidden = MetricRefreshRate(rawValue: entry.tag).map { !availableRates.contains($0) } ?? true
                entry.state = entry.tag == refreshRate.rawValue ? .on : .off
            default: break
            }
        }
        cyclePosition = 0
        item?.length = Self.width(for: selected)
        let modes = sleep ? [] : (selected == .cycle ? participating : [selected]).intersection(MenuBarDisplay.metrics)
        let rotation = !sleep && selected == .cycle && !modes.isEmpty ? preferences.interval : nil
        readings = readings.filter { modes.contains($0.key) }
        generation += 1
        let token = generation
        sampler.configure(modes, refreshRate: refreshRate, rotation: rotation) { [weak self] readings, rotates in
            guard let self, self.generation == token else { return }
            if rotates { self.cyclePosition = (self.cyclePosition + 1) % participating.count }
            if let readings { self.readings = readings }
            self.render()
        }
        render()
    }

    private func render() {
        guard let button = item?.button else { return }
        let mode = currentDisplay
        if mode == .original {
            button.image = originalImage
            button.toolTip = originalDescription
            button.setAccessibilityLabel(originalDescription)
            return
        }
        let reading = readings[mode] ?? .placeholder(mode)
        let description: String
        switch mode {
        case .network:
            description = "Network upload \(reading.first.value), download \(reading.second.value)"
        case .disk:
            description = "Disk read \(reading.first.value), write \(reading.second.value)"
        case .cpuAndRAM:
            description = "CPU usage \(reading.first.value), physical memory usage \(reading.second.value)"
        default:
            description = mode.rawValue
        }
        button.image = Self.image(reading, width: Self.width(for: preferences.display))
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    private static func measuredWidth(_ samples: [String]) -> CGFloat {
        let textWidth = samples.map { ($0 as NSString).size(withAttributes: metricTextAttributes).width }.max() ?? 0
        return ceil(textWidth) + itemPadding
    }

    static func width(for mode: MenuBarDisplay) -> CGFloat {
        switch mode {
        case .original: return NSStatusItem.variableLength
        case .cpuAndRAM: return cpuAndRAMWidth
        case .network, .disk: return throughputWidth
        case .cycle: return max(throughputWidth, cpuAndRAMWidth)
        }
    }

    static func image(_ reading: MetricReading, width: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: width - itemPadding, height: 22), flipped: true) { rect in
            let attributes = metricTextAttributes
            for (index, row) in [reading.first, reading.second].enumerated() {
                let y = CGFloat(10 * index + 1)
                (row.label as NSString).draw(at: NSPoint(x: rect.minX, y: y), withAttributes: attributes)
                let value = row.value as NSString
                let valueWidth = value.size(withAttributes: attributes).width
                value.draw(at: NSPoint(x: rect.maxX - valueWidth, y: y), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

private final class MetricSampler {
    private let queue = DispatchQueue(label: "Utilipilled.system-metrics", qos: .utility)
    private let metrics = SystemMetrics()
    private var refreshTimer: DispatchSourceTimer?
    private var rotationTimer: DispatchSourceTimer?
    private var active: Set<MenuBarDisplay> = []

    func configure(_ modes: Set<MenuBarDisplay>, refreshRate: MetricRefreshRate, rotation: Int?,
                   update: @escaping ([MenuBarDisplay: MetricReading]?, Bool) -> Void) {
        queue.async { [self] in
            refreshTimer?.cancel()
            rotationTimer?.cancel()
            refreshTimer = nil
            rotationTimer = nil
            metrics.reset(active.symmetricDifference(modes))
            active = modes
            guard !modes.isEmpty else { return }

            if refreshRate == .withCycle {
                // Establish a baseline for delta-based metrics before the first rotation.
                let readings = sample(modes)
                DispatchQueue.main.async { update(readings, false) }
            } else {
                refreshTimer = repeating(every: refreshRate.rawValue, startingAt: .now()) { [weak self] in
                    guard let self else { return }
                    let readings = self.sample(modes)
                    DispatchQueue.main.async { update(readings, false) }
                }
            }

            if let rotation {
                rotationTimer = repeating(every: rotation, startingAt: .now() + .seconds(rotation)) { [weak self] in
                    guard let self else { return }
                    let readings = refreshRate == .withCycle ? self.sample(modes) : nil
                    DispatchQueue.main.async { update(readings, true) }
                }
            }
        }
    }

    private func sample(_ modes: Set<MenuBarDisplay>) -> [MenuBarDisplay: MetricReading] {
        var readings: [MenuBarDisplay: MetricReading] = [:]
        for mode in MenuBarDisplay.allCases where modes.contains(mode) { readings[mode] = metrics.read(mode) }
        return readings
    }

    private func repeating(every interval: Int, startingAt deadline: DispatchTime,
                           event: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: deadline, repeating: .seconds(interval), leeway: .milliseconds(35))
        timer.setEventHandler(handler: event)
        timer.resume()
        return timer
    }

    deinit {
        refreshTimer?.cancel()
        rotationTimer?.cancel()
    }
}
