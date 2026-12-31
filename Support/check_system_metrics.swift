import AppKit
import Foundation

@main enum SystemMetricChecks {
    static func main() throws {
        let suite = "local.Utilipilled.MetricChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DisplayPreferences(defaults: defaults)
        let all = Set(MenuBarDisplay.allCases)
        precondition(preferences.display == .original)
        precondition(preferences.interval == 5)
        precondition(MenuBarDisplay.metrics.count == 11)
        precondition(preferences.participants == [.network, .disk, .compute, .memory])
        defaults.set("Memory Usage", forKey: "statisticsSeven.display")
        defaults.set(["CPU and RAM", "CPU Usage", "Disk Activity"], forKey: "statisticsSeven.participants")
        precondition(preferences.display == .memory)
        precondition(preferences.participants == [.disk, .compute, .memory])
        defaults.removeObject(forKey: "statisticsSeven.participants")
        preferences.standalone = .network
        preferences.display = .cycle
        preferences.interval = 3
        for mode in [.network, .disk, .compute] as [MenuBarDisplay] { preferences.toggle(mode, available: all) }
        preferences.toggle(.memory, available: all)
        precondition(preferences.participants == [.memory])
        preferences.toggle(.temperature, available: all.subtracting([.temperature]))
        precondition(preferences.participants == [.memory])
        preferences.toggle(.airQuality, available: all)
        preferences.display = preferences.standalone
        let reloaded = DisplayPreferences(defaults: defaults)
        precondition(reloaded.display == .network && reloaded.interval == 3 && reloaded.participants == [.memory, .airQuality])

        precondition(MenuBarDisplay.compute.sampleInterval == 1)
        precondition(MenuBarDisplay.signalStrength.sampleInterval == 1 && MenuBarDisplay.networkSpeed.sampleInterval == 1)
        precondition(MenuBarDisplay.memory.sampleInterval == 1)
        precondition(MenuBarDisplay.device.sampleInterval == nil)
        precondition(MenuBarDisplay.temperature.sampleInterval == 5 && MenuBarDisplay.power.sampleInterval == 5)
        precondition(MenuBarDisplay.weather.sampleInterval == 900 && MenuBarDisplay.airQuality.sampleInterval == 1800)
        precondition(SMCSensors.decode(type: "sp78", data: [0x37, 0x80]) == 55.5)
        precondition(SMCSensors.decode(type: "flt ", data: [0, 0, 0x54, 0x42]) == 53)
        precondition(SMCSensors.decode(type: "sp78", data: [0xFF, 0]) == -1)
        precondition(MetricReading.reading(.temperature, 40, nil, unit: .fahrenheit).first.value == "104°")
        precondition(MetricReading.reading(.power, 8.2, -6.4).second.value == "-6.4W")
        precondition(MetricReading.reading(.device, 100, 33).second.value == "33%")
        precondition(MetricReading.placeholder(.compute).second.value == "—")
        let wifi = MetricReading.reading(.signalStrength, -99, 100)
        precondition(wifi.first.label == "WFI" && wifi.first.value == "-99dBm")
        precondition(wifi.second.label == "SNR" && wifi.second.value == "100dB")
        let speed = MetricReading.reading(.networkSpeed, 999, 999)
        precondition(speed.first.label == "LNK" && speed.first.value == "999M/s")
        precondition(speed.second.label == "PNG" && speed.second.value == "999ms")
        precondition(MetricReading.reading(.networkSpeed, 1500).first.value == "1.5G/s")
        precondition(NetworkRoute.Gateway(address: "192.168.1.1", interface: "en0")?.isIPv6 == false)
        precondition(NetworkRoute.Gateway(address: "fe80::1", interface: "en0")?.address == "fe80::1%en0")
        precondition(NetworkRoute.Gateway(address: "fe80::1%en1", interface: "en0") == nil)
        precondition(NetworkRoute.Gateway(address: "-bad", interface: "en0") == nil)
        precondition(GatewayLatency.replyTime("64 bytes from 127.0.0.1: icmp_seq=0 ttl=64 time=0.238 ms") == 0.238)
        precondition(GatewayLatency.replyTime("Request timeout for icmp_seq 0") == nil)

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
        for mode in MenuBarDisplay.core { _ = native.read(mode) }
        Thread.sleep(forTimeInterval: 0.15)
        precondition(native.read(.compute).first.value.hasSuffix("%"))
        precondition(native.read(.memory).first.value.hasSuffix("%"))
        try weatherChecks(defaults)
        print("StatisticsSeven legacy settings, independent cadences, alignment formats, hardware values, weather parsing and request checks passed")
    }

    static func weatherChecks(_ defaults: UserDefaults) throws {
        let coordinate = WeatherCoordinates(latitude: 40.7128, longitude: -74.006)!
        precondition(coordinate.latitude == 40.71)
        precondition(WeatherCoordinates(latitude: 91, longitude: 0) == nil)
        let now = ISO8601DateFormatter().date(from: "2026-07-19T12:00:00Z")!
        let forecast = try WeatherResponse.decode(StubWeather.forecast, mode: .weather, coordinates: coordinate, now: now)
        let weather = forecast.reading(.weather, unit: .fahrenheit, at: now)
        precondition(weather.first.label == "OAT" && weather.first.value == "77°")
        precondition(weather.second.label.isEmpty && weather.second.value == "86°/68°")
        let cold = MetricReading.reading(.weather, 0, -7, 4)
        precondition(cold.second.label.isEmpty && cold.second.value == "4°/-7°")
        let expired = forecast.reading(.weather, unit: .celsius, at: now.addingTimeInterval(3601))
        precondition(expired.first.label == "WEATHER HAS" && expired.second.label == "NO DATA")
        let air = try WeatherResponse.decode(StubWeather.air, mode: .airQuality, coordinates: coordinate, now: now)
        let quality = air.reading(.airQuality, unit: .celsius, at: now)
        precondition(quality.first.value == "4/9" && quality.second.value == "42")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubWeather.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let metrics = WeatherMetrics(defaults: defaults, session: session)
        var weatherReading: MetricReading?
        metrics.onReading = { mode, reading in
            if mode == .weather { weatherReading = reading }
        }
        metrics.configure([.weather], unit: .celsius)
        precondition(weatherReading?.first.label == "WEATHER HAS" && weatherReading?.second.label == "NO LOCATION")
        precondition(StubWeather.hosts.isEmpty)
        metrics.configure([], unit: .celsius)
        metrics.setManual(coordinate)
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        wait(0.05)
        precondition(StubWeather.hosts.isEmpty)
        metrics.configure([.weather], unit: .celsius)
        precondition(weatherReading?.second.label == "NO DATA")
        for _ in 0..<20 where StubWeather.hosts.count < 1 { wait(0.05) }
        metrics.configure([.weather], unit: .fahrenheit)
        metrics.configure([.weather, .airQuality], unit: .fahrenheit)
        for _ in 0..<20 where StubWeather.hosts.count < 2 { wait(0.05) }
        metrics.configure([], unit: .fahrenheit)
        wait(0.1)
        precondition(StubWeather.hosts == ["api.open-meteo.com", "air-quality-api.open-meteo.com"])
    }
}

private final class StubWeather: URLProtocol {
    private static let lock = NSLock()
    private static var received: [String] = []
    static var hosts: [String] { lock.withLock { received } }
    static let forecast = Data(#"{"timezone":"America/New_York","current":{"time":"2026-07-19T08:00","temperature_2m":25},"daily":{"time":["2026-07-19"],"temperature_2m_min":[20],"temperature_2m_max":[30]}}"#.utf8)
    static let air = Data(#"{"timezone":"America/New_York","current":{"time":"2026-07-19T08:00","uv_index":4,"us_aqi":42},"hourly":{"time":["2026-07-19T07:00","2026-07-19T15:00","2026-07-20T00:00"],"uv_index":[2,9,11]}}"#.utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let host = url.host!
        Self.lock.withLock { Self.received.append(host) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: host == "api.open-meteo.com" ? Self.forecast : Self.air)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
