import AppKit

final class MenuBarDisplayController: NSObject, NSMenuDelegate {
    private static let metricTextAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold),
        .foregroundColor: NSColor.black
    ]
    private static let itemPadding: CGFloat = 10
    static let width: CGFloat = {
        let samples = ["↑ 999 MB/s", "W 999 MB/s", "CPU T 266°", "GPU T 266°", "BAT -999.9W", "NO LOCATION"]
        return ceil(samples.map { ($0 as NSString).size(withAttributes: metricTextAttributes).width }.max() ?? 0) + itemPadding
    }()

    let menu = NSMenu(title: "StatisticsSeven")
    private let cycleMenu = NSMenu(title: "Cycle")
    private let weatherMenu = NSMenu(title: "Weather")
    private weak var item: NSStatusItem?
    private let statusTooltip: StatusItemTooltip?
    private let preferences: DisplayPreferences
    private let sampler = MetricSampler()
    private let weather: WeatherMetrics
    private var available = Set(MenuBarDisplay.allCases)
    private var activeModes: Set<MenuBarDisplay> = []
    private var readings: [MenuBarDisplay: MetricReading] = [:]
    private var cycleDisplays: [MenuBarDisplay] = []
    private var cyclePosition = 0
    private var rotation: Timer?
    private var rotationInterval: Int?
    private var sleep = false
    private var originalImage: NSImage?
    private var originalDescription = "Utilipilled"
    private var displayItems: [MenuBarDisplay: NSMenuItem] = [:]
    private var weatherItem: NSMenuItem?
    private var participantItems: [MenuBarDisplay: NSMenuItem] = [:]
    private var cycleToggle: NSMenuItem!
    private var cycleItem: NSMenuItem!
    private var intervalItems: [Int: NSMenuItem] = [:]
    private var unitItems: [TemperatureUnit: NSMenuItem] = [:]
    private weak var highlighted: NSMenuItem?
    private var checkingAvailability = false

    init(item: NSStatusItem, defaults: UserDefaults = .standard) {
        self.item = item
        statusTooltip = item.button.map { StatusItemTooltip(button: $0) }
        preferences = DisplayPreferences(defaults: defaults)
        weather = WeatherMetrics(defaults: defaults)
        super.init()
        menu.autoenablesItems = false
        cycleMenu.autoenablesItems = false
        weatherMenu.autoenablesItems = false
        menu.delegate = self
        cycleMenu.delegate = self
        weatherMenu.delegate = self
        section("Menu bar")
        for mode in MenuBarDisplay.allCases where mode != .cycle {
            let destination = mode == .weather ? weatherMenu : menu
            if mode == .weather {
                let parent = menu.addItem(withTitle: mode.rawValue, action: nil, keyEquivalent: "")
                parent.submenu = weatherMenu
                weatherItem = parent
            }
            let title = mode == .weather ? "Show weather" : mode.rawValue
            let entry = destination.addItem(withTitle: title, action: #selector(selectDisplay(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = mode
            displayItems[mode] = entry
        }
        cycleItem = menu.addItem(withTitle: "Cycle", action: nil, keyEquivalent: "")
        cycleItem.submenu = cycleMenu
        cycleToggle = addSticky(to: cycleMenu, title: "Cycle off", action: #selector(toggleCycle(_:)), represented: nil) { [weak self] in
            self?.toggleCycle()
        }
        cycleMenu.addItem(.separator())
        for mode in MenuBarDisplay.allCases where mode != .cycle {
            let entry = addSticky(to: cycleMenu, title: mode.rawValue, action: #selector(toggleParticipant(_:)), represented: mode) { [weak self] in
                self?.toggle(mode)
            }
            participantItems[mode] = entry
        }
        section("Interval")
        for interval in DisplayPreferences.intervals {
            let entry = menu.addItem(withTitle: "\(interval) seconds", action: #selector(selectInterval(_:)), keyEquivalent: "")
            entry.tag = interval
            entry.target = self
            intervalItems[interval] = entry
        }
        section("Conditions", in: weatherMenu)
        for unit in TemperatureUnit.allCases {
            let entry = weatherMenu.addItem(withTitle: unit.rawValue + " (" + unit.symbol + ")",
                                     action: #selector(selectUnit(_:)), keyEquivalent: "")
            entry.representedObject = unit
            entry.target = self
            unitItems[unit] = entry
        }
        weatherMenu.addItem(withTitle: "Weather location…", action: #selector(editWeatherLocation), keyEquivalent: "").target = self
        sampler.onReading = { [weak self] mode, reading in self?.receive(mode, reading) }
        weather.onReading = { [weak self] mode, reading in self?.receive(mode, reading) }
        applyConfiguration()
        if preferences.display != .original { refreshAvailability() }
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
        if !value, preferences.display != .original { refreshAvailability() }
    }

    func menuWillOpen(_ menu: NSMenu) { refreshAvailability() }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        highlighted?.view?.needsDisplay = true
        highlighted = item
        highlighted?.view?.needsDisplay = true
    }

    private func refreshAvailability() {
        guard !checkingAvailability else { return }
        checkingAvailability = true
        sampler.checkAvailability { [weak self] supported in
            guard let self else { return }
            self.checkingAvailability = false
            if supported != self.available {
                self.available = supported
                self.applyConfiguration()
            }
        }
    }

    private func section(_ title: String, in destination: NSMenu? = nil) {
        let menu = destination ?? self.menu
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if #available(macOS 14.0, *) { menu.addItem(.sectionHeader(title: title)) }
        else { menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false }
    }

    private func addSticky(to menu: NSMenu, title: String, action: Selector, represented: MenuBarDisplay?,
                           handler: @escaping () -> Void) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.representedObject = represented
        entry.view = PersistentMetricMenuRow(handler: handler)
        return entry
    }

    @objc private func selectDisplay(_ item: NSMenuItem) {
        if let mode = item.representedObject as? MenuBarDisplay { select(mode) }
    }

    private func select(_ mode: MenuBarDisplay) {
        guard available.contains(mode), preferences.display != mode else { return }
        preferences.standalone = mode
        preferences.display = mode
        applyConfiguration()
    }

    @objc private func toggleCycle(_ item: NSMenuItem) { toggleCycle() }

    private func toggleCycle() {
        if preferences.display == .cycle {
            preferences.display = preferences.standalone
        } else {
            preferences.standalone = preferences.display
            preferences.display = .cycle
        }
        applyConfiguration()
    }

    @objc private func toggleParticipant(_ item: NSMenuItem) {
        if let mode = item.representedObject as? MenuBarDisplay { toggle(mode) }
    }

    private func toggle(_ mode: MenuBarDisplay) {
        preferences.toggle(mode, available: available)
        applyConfiguration()
    }

    @objc private func selectInterval(_ item: NSMenuItem) {
        guard preferences.interval != item.tag else { return }
        preferences.interval = item.tag
        applyConfiguration()
    }

    @objc private func selectUnit(_ item: NSMenuItem) {
        guard let unit = item.representedObject as? TemperatureUnit, preferences.temperatureUnit != unit else { return }
        preferences.temperatureUnit = unit
        applyConfiguration()
    }

    @objc private func editWeatherLocation() {
        DispatchQueue.main.async { [weak self] in self?.showWeatherLocation() }
    }

    private func showWeatherLocation() {
        let latitude = NSTextField(string: weather.manualCoordinates.map { String($0.latitude) } ?? "")
        latitude.placeholderString = "e.g. 40.71"
        let longitude = NSTextField(string: weather.manualCoordinates.map { String($0.longitude) } ?? "")
        longitude.placeholderString = "e.g. −74.01"
        for field in [latitude, longitude] { field.widthAnchor.constraint(equalToConstant: 115).isActive = true }
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Latitude"), latitude],
                                     [NSTextField(labelWithString: "Longitude"), longitude]])
        grid.columnSpacing = 10
        grid.rowSpacing = 8
        grid.frame.size = grid.fittingSize
        let alert = NSAlert()
        alert.messageText = "Weather location"
        alert.informativeText = "Open-Meteo uses your coordinates for Weather and Air Quality. Enter coordinates or use your Mac’s location."
        alert.accessoryView = grid
        alert.addButton(withTitle: "Use Manual Location")
        alert.addButton(withTitle: "Use Automatic Location")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                let lat = Self.coordinate(latitude.stringValue)
                let lon = Self.coordinate(longitude.stringValue)
                if let lat, let lon, let coordinates = WeatherCoordinates(latitude: lat, longitude: lon) {
                    weather.setManual(coordinates)
                    return
                }
                alert.informativeText = "Enter latitude from −90 to 90 and longitude from −180 to 180."
            case .alertSecondButtonReturn:
                weather.setAutomatic()
                return
            default: return
            }
        }
    }

    private static func coordinate(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: "."))
    }

    private var currentDisplay: MenuBarDisplay {
        if preferences.display == .cycle {
            return cycleDisplays.indices.contains(cyclePosition) ? cycleDisplays[cyclePosition] : .original
        }
        return available.contains(preferences.display) ? preferences.display : .original
    }

    private func updateRows() {
        let selected = preferences.display
        let participants = Set(preferences.participants)
        let availableParticipants = participants.intersection(available)
        for (mode, entry) in displayItems {
            refresh(entry, checked: mode == selected, enabled: available.contains(mode))
        }
        weatherItem?.state = selected == .weather ? .on : .off
        cycleToggle.title = selected == .cycle ? "Cycle on" : "Cycle off"
        refresh(cycleToggle, checked: selected == .cycle, enabled: true)
        cycleItem.state = selected == .cycle ? .on : .off
        for (mode, entry) in participantItems {
            let checked = participants.contains(mode)
            let enabled = checked ? !availableParticipants.subtracting([mode]).isEmpty : available.contains(mode)
            refresh(entry, checked: checked, enabled: enabled)
        }
        for (seconds, entry) in intervalItems { entry.state = seconds == preferences.interval ? .on : .off }
        for (unit, entry) in unitItems { entry.state = unit == preferences.temperatureUnit ? .on : .off }
    }

    private func refresh(_ entry: NSMenuItem, checked: Bool, enabled: Bool) {
        entry.state = checked ? .on : .off
        entry.isEnabled = enabled
        (entry.view as? PersistentMetricMenuRow)?.update()
    }

    private func applyConfiguration() {
        let selected = preferences.display
        let oldDisplay = currentDisplay
        let oldCycle = cycleDisplays
        let validParticipants = preferences.participants.filter { available.contains($0) }
        cycleDisplays = selected == .cycle ? (validParticipants.isEmpty ? [.original] : validParticipants) : []
        cyclePosition = cycleDisplays.firstIndex(of: oldDisplay) ?? 0
        let modes = Set(selected == .cycle ? cycleDisplays : [currentDisplay]).intersection(MenuBarDisplay.metrics)
        activeModes = sleep ? [] : modes
        readings = readings.filter { activeModes.contains($0.key) }
        item?.length = selected == .cycle || currentDisplay != .original ? Self.width : NSStatusItem.variableLength
        let seconds = !sleep && cycleDisplays.count > 1 ? preferences.interval : nil
        if seconds != rotationInterval || oldCycle != cycleDisplays { configureRotation(seconds) }
        sampler.configure(activeModes.subtracting(MenuBarDisplay.weatherModes), unit: preferences.temperatureUnit)
        weather.configure(activeModes, unit: preferences.temperatureUnit)
        updateRows()
        render()
    }

    private func configureRotation(_ interval: Int?) {
        rotation?.invalidate()
        rotation = nil
        rotationInterval = interval
        guard let interval else { return }
        let timer = Timer(timeInterval: Double(interval), repeats: true) { [weak self] _ in
            guard let self, self.cycleDisplays.count > 1 else { return }
            self.cyclePosition = (self.cyclePosition + 1) % self.cycleDisplays.count
            self.render()
        }
        rotation = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    private func receive(_ mode: MenuBarDisplay, _ reading: MetricReading) {
        guard activeModes.contains(mode) else { return }
        readings[mode] = reading
        if currentDisplay == mode { render() }
    }

    private func render() {
        guard let button = item?.button else { return }
        let mode = currentDisplay
        if mode == .original {
            button.image = originalImage
            statusTooltip?.text = originalDescription
            button.setAccessibilityLabel(originalDescription)
            return
        }
        let reading = readings[mode] ?? .placeholder(mode)
        var description: String
        switch mode {
        case .network: description = "Upload \(reading.first.value), download \(reading.second.value)"
        case .signalStrength: description = "Wi-Fi signal \(reading.first.value), signal-to-noise ratio \(reading.second.value)"
        case .networkSpeed: description = "Negotiated link rate \(reading.first.value), gateway latency \(reading.second.value)"
        case .disk: description = "Disk read \(reading.first.value), write \(reading.second.value)"
        case .device: description = "Battery \(reading.first.value), volume \(reading.second.value)"
        case .weather:
            description = reading.first.value.isEmpty ? "Weather" : "Outside \(reading.first.value), high/low \(reading.second.value)"
        case .airQuality: description = "UV current/maximum \(reading.first.value), US AQI \(reading.second.value)"
        default: description = "\(reading.first.label) \(reading.first.value), \(reading.second.label) \(reading.second.value)"
        }
        if let detail = reading.detail { description += " · " + detail }
        button.image = Self.image(reading)
        statusTooltip?.text = description
        button.setAccessibilityLabel(description)
    }

    static func image(_ reading: MetricReading) -> NSImage {
        let image = NSImage(size: NSSize(width: width - itemPadding, height: 22), flipped: true) { rect in
            for (index, row) in [reading.first, reading.second].enumerated() {
                let y = CGFloat(index * 10 + 1)
                let label = row.label as NSString
                let value = row.value as NSString
                let attrs = metricTextAttributes
                label.draw(at: NSPoint(x: rect.minX, y: y), withAttributes: attrs)
                let valueWidth = value.size(withAttributes: attrs).width
                value.draw(at: NSPoint(x: rect.maxX - valueWidth, y: y), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    deinit { rotation?.invalidate() }
}

private final class PersistentMetricMenuRow: NSView {
    private let handler: () -> Void

    init(handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: NSRect(x: 0, y: 0, width: 162, height: 24))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
    }

    required init?(coder: NSCoder) { nil }

    func update() {
        if let item = enclosingMenuItem {
            setAccessibilityLabel(item.title)
            setAccessibilityValue(NSNumber(value: item.state == .on))
            setAccessibilityEnabled(item.isEnabled)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item = enclosingMenuItem else { return }
        let highlighted = item.isHighlighted && item.isEnabled
        if highlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let textColor: NSColor = item.isEnabled ? (highlighted ? .alternateSelectedControlTextColor : .labelColor) : .disabledControlTextColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: textColor
        ]
        let text = item.title as NSString
        let y = floor((bounds.height - text.size(withAttributes: attrs).height) / 2)
        text.draw(at: NSPoint(x: 27, y: y), withAttributes: attrs)
        if item.state == .on {
            ("✓" as NSString).draw(at: NSPoint(x: 10, y: y), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard enclosingMenuItem?.isEnabled == true else { return }
        handler()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if [UInt16(36), 49, 76].contains(event.keyCode), enclosingMenuItem?.isEnabled == true {
            handler()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard enclosingMenuItem?.isEnabled == true else { return false }
        handler()
        return true
    }
}

private final class MetricSampler {
    private let queue = DispatchQueue(label: "Utilipilled.system-metrics", qos: .utility)
    private let metrics = SystemMetrics()
    private let deviceEvents = DeviceMetricEvents()
    private lazy var gatewayLatency = GatewayLatency(queue: queue)
    private var timers: [MenuBarDisplay: DispatchSourceTimer] = [:]
    private var active: Set<MenuBarDisplay> = []
    private var unit = TemperatureUnit.celsius
    var onReading: ((MenuBarDisplay, MetricReading) -> Void)?

    func checkAvailability(_ completion: @escaping (Set<MenuBarDisplay>) -> Void) {
        queue.async {
            // Probe on demand without leaving an SMC connection open in Default.
            let probe = SystemMetrics()
            let result = probe.availability()
            DispatchQueue.main.async { completion(result) }
        }
    }

    func configure(_ modes: Set<MenuBarDisplay>, unit: TemperatureUnit) {
        if modes.contains(.device) { deviceEvents.start { [weak self] in self?.deviceChanged() } }
        else { deviceEvents.stop() }
        queue.async { [self] in
            let added = modes.subtracting(active)
            let removed = active.subtracting(modes)
            metrics.reset(removed)
            if removed.contains(.networkSpeed) { gatewayLatency.stop() }
            for mode in removed { timers.removeValue(forKey: mode)?.cancel() }
            active = modes
            let unitsChanged = self.unit != unit
            self.unit = unit
            for mode in added {
                read(mode)
                guard let interval = mode.sampleInterval else { continue }
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + .seconds(interval), repeating: .seconds(interval), leeway: .milliseconds(60))
                timer.setEventHandler { [weak self] in self?.read(mode) }
                timers[mode] = timer
                timer.resume()
            }
            if unitsChanged && modes.contains(.temperature) && !added.contains(.temperature) { read(.temperature) }
        }
    }

    private func deviceChanged() {
        queue.async { [weak self] in self?.read(.device) }
    }

    private func read(_ mode: MenuBarDisplay) {
        guard active.contains(mode) else { return }
        if mode == .networkSpeed {
            let route = NetworkRoute.current()
            let link = SystemMetrics.linkRate(for: route)
            gatewayLatency.sample(route) { [weak self] latency in
                self?.publish(mode, .reading(mode, link, latency))
            }
            publish(mode, .reading(mode, link, gatewayLatency.milliseconds))
        } else {
            publish(mode, metrics.read(mode, unit: unit))
        }
    }

    private func publish(_ mode: MenuBarDisplay, _ reading: MetricReading) {
        RunLoop.main.perform(inModes: [.common, .eventTracking]) { [weak self] in self?.onReading?(mode, reading) }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    deinit { for timer in timers.values { timer.cancel() } }
}
