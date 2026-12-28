import Foundation

@main enum SystemMetricChecks {
    static func main() {
        let suite = "local.Utilipilled.MetricChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = DisplayPreferences(defaults: defaults)
        precondition(preferences.display == .original)
        precondition(preferences.interval == 5)
        precondition(preferences.participants == [.network, .disk, .cpuAndRAM])
        defaults.set("Memory Usage", forKey: "statisticsSeven.display")
        defaults.set(["CPU Usage", "Memory Usage", "Disk Activity"], forKey: "statisticsSeven.participants")
        precondition(preferences.display == .cpuAndRAM)
        precondition(preferences.participants == [.disk, .cpuAndRAM])
        defaults.removeObject(forKey: "statisticsSeven.display")
        defaults.removeObject(forKey: "statisticsSeven.participants")
        precondition(preferences.effectiveRefreshRate == .one)
        precondition(preferences.availableRefreshRates == [.one, .three, .five, .ten, .fifteen, .thirty])
        preferences.refreshRate = .five
        precondition(preferences.effectiveRefreshRate == .five)
        preferences.display = .cycle
        precondition(preferences.availableRefreshRates == [.one, .three, .withCycle])
        precondition(preferences.effectiveRefreshRate == .one)
        preferences.interval = 10
        precondition(preferences.effectiveRefreshRate == .five)
        preferences.interval = 5
        preferences.refreshRate = .withCycle
        precondition(preferences.effectiveRefreshRate == .withCycle)
        precondition(preferences.currentDisplay(position: 0) == .network)
        precondition(preferences.currentDisplay(position: 1) == .disk)
        precondition(preferences.currentDisplay(position: 2) == .cpuAndRAM)
        precondition(preferences.currentDisplay(position: 3) == .network)
        preferences.interval = 3
        precondition(preferences.availableRefreshRates == [.one, .withCycle])
        preferences.toggle(.original)
        precondition(preferences.currentDisplay(position: 0) == .original)
        precondition(preferences.currentDisplay(position: 1) == .network)
        for mode in [.original, .network, .disk, .cpuAndRAM] as [MenuBarDisplay] { preferences.toggle(mode) }
        precondition(preferences.participants == [.cpuAndRAM])
        let reloaded = DisplayPreferences(defaults: defaults)
        precondition(reloaded.display == .cycle && reloaded.interval == 3 && reloaded.participants == [.cpuAndRAM])
        precondition(reloaded.effectiveRefreshRate == .withCycle)
        preferences.display = .disk
        precondition(preferences.effectiveRefreshRate == .one)

        var delta = Throughput()
        precondition(delta.rates(["disk1": Traffic(first: 100, second: 200)], now: 10) == nil)
        let rate = delta.rates(["disk1": Traffic(first: 400, second: 350),
                                "disk2": Traffic(first: 10_000, second: 30_000)], now: 11.5)
        precondition(rate?.0 == 200 && rate?.1 == 100)
        let reset = delta.rates(["disk1": Traffic(first: 30, second: 30)], now: 12.5)
        precondition(reset?.0 == 0 && reset?.1 == 0)
        precondition(delta.rates(nil, now: 13) == nil)
        precondition(delta.rates(["disk1": Traffic(first: 50, second: 80)], now: 14) == nil)
        precondition(MetricReading.rate(500) == "500 B/s")
        precondition(MetricReading.rate(1_500_000) == "1.5 MB/s")
        precondition(MetricReading.rate(4.1) == "4.1 B/s")
        precondition(MetricReading.rate(9_940) == "9.9 KB/s")
        precondition(MetricReading.rate(9_960) == "10 KB/s")
        precondition(MetricReading.rate(10_000) == "10 KB/s")
        precondition(MetricReading.rate(87_600) == "88 KB/s")
        precondition(MetricReading.rate(999_000) == "999 KB/s")
        precondition(MetricReading.rate(999_600) == "1.0 MB/s")
        let native = SystemMetrics()
        for mode in MenuBarDisplay.metrics { _ = native.read(mode) }
        Thread.sleep(forTimeInterval: 0.15)
        let combined = native.read(.cpuAndRAM)
        precondition(combined.first.label == "CPU" && combined.first.value.hasSuffix(" %"))
        precondition(combined.second.label == "RAM" && combined.second.value.hasSuffix(" %"))
        let bounded = MetricReading.reading(.cpuAndRAM, cpu: 99.8, ram: 6)
        precondition(bounded.first.value == "100 %" && bounded.second.value == "6 %")
        print("Metrics settings, cycle sequence, minimum selection, counter deltas, units and native CPU/memory checks passed")
    }
}
