import CoreLocation
import Foundation

struct WeatherCoordinates: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = (latitude * 100).rounded() / 100
        self.longitude = (longitude * 100).rounded() / 100
    }
}

struct WeatherResponse: Codable {
    let coordinates: WeatherCoordinates
    let fetched: Date
    let current: Double?
    let low: Double?
    let high: Double?
    let day: String?
    let timeZone: String?
    let offset: Int?
    let uv: Double?
    let maxUV: Double?
    let aqi: Double?

    private struct APIReply: Decodable {
        let current: Current?
        let daily: Daily?
        let hourly: Hourly?
        let timezone: String?
        let utc_offset_seconds: Int?
        struct Current: Decodable {
            let time: String?
            let temperature_2m: Double?
            let uv_index: Double?
            let us_aqi: Double?
        }
        struct Daily: Decodable {
            let time: [String]?
            let temperature_2m_min: [Double?]?
            let temperature_2m_max: [Double?]?
        }
        struct Hourly: Decodable {
            let time: [String]?
            let uv_index: [Double?]?
        }
    }

    static func url(for mode: MenuBarDisplay, at coordinates: WeatherCoordinates) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = mode == .weather ? "api.open-meteo.com" : "air-quality-api.open-meteo.com"
        parts.path = mode == .weather ? "/v1/forecast" : "/v1/air-quality"
        let weather = mode == .weather
        parts.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinates.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinates.longitude)),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "current", value: weather ? "temperature_2m" : "uv_index,us_aqi"),
            URLQueryItem(name: weather ? "daily" : "hourly",
                         value: weather ? "temperature_2m_min,temperature_2m_max" : "uv_index")
        ]
        return parts.url
    }

    static func decode(_ data: Data, mode: MenuBarDisplay, coordinates: WeatherCoordinates, now: Date) throws -> Self {
        let reply = try JSONDecoder().decode(APIReply.self, from: data)
        let day = reply.current?.time.map { String($0.prefix(10)) } ?? reply.daily?.time?.first
        let index = reply.daily?.time?.firstIndex(where: { $0 == day })
        func temperature(_ list: [Double?]?) -> Double? {
            guard let list, let index, list.indices.contains(index) else { return nil }
            return list[index]
        }
        let maximum = zip(reply.hourly?.time ?? [], reply.hourly?.uv_index ?? []).compactMap { time, value in
            guard let day, time.hasPrefix(day), let value, value >= 0 else { return nil as Double? }
            return value
        }.max()
        let response = Self(coordinates: coordinates, fetched: now, current: reply.current?.temperature_2m,
                            low: temperature(reply.daily?.temperature_2m_min), high: temperature(reply.daily?.temperature_2m_max),
                            day: day, timeZone: reply.timezone, offset: reply.utc_offset_seconds,
                            uv: reply.current?.uv_index, maxUV: maximum, aqi: reply.current?.us_aqi)
        let fields = mode == .weather ? [response.current, response.low, response.high] : [response.uv, response.maxUV, response.aqi]
        guard fields.contains(where: { $0 != nil }) else { throw URLError(.cannotParseResponse) }
        return response
    }

    func reading(_ mode: MenuBarDisplay, unit: TemperatureUnit, at now: Date = Date()) -> MetricReading {
        let age = max(0, now.timeIntervalSince(fetched))
        let interval = Double(mode.sampleInterval ?? 900)
        guard age < 4 * interval else {
            let detail = "Saved data has expired · Open-Meteo"
            return mode == .weather ? .weatherStatus("NO DATA", detail: detail) : .reading(mode, detail: detail)
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone.flatMap(TimeZone.init(identifier:)) ?? offset.flatMap(TimeZone.init(secondsFromGMT:))
            ?? TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let sameDay = day == formatter.string(from: now)
        let freshness = age >= interval ? " · Saved data" : ""
        if mode == .weather {
            return .reading(mode, current, sameDay ? low : nil, sameDay ? high : nil, unit: unit,
                            detail: unit.symbol + freshness + " · Open-Meteo")
        }
        return .reading(mode, uv, sameDay ? maxUV : nil, aqi, detail: freshness.isEmpty ? "Open-Meteo" : "Saved data · Open-Meteo")
    }
}

final class WeatherMetrics: NSObject, CLLocationManagerDelegate {
    private let defaults: UserDefaults
    private let session: URLSession
    private var manager: CLLocationManager?
    private var autoCoordinates: WeatherCoordinates?
    private var active: Set<MenuBarDisplay> = []
    private var timers: [MenuBarDisplay: Timer] = [:]
    private var requests: [MenuBarDisplay: URLSessionDataTask] = [:]
    private var requestIDs: [MenuBarDisplay: UUID] = [:]
    private var lastAttempts: [MenuBarDisplay: (coordinates: WeatherCoordinates, date: Date)] = [:]
    private var cache: [MenuBarDisplay: WeatherResponse] = [:]
    private var generation = 0
    private var lastLocationRequest: Date?
    private var authorizationRequested = false
    private var unit = TemperatureUnit.celsius
    var onReading: ((MenuBarDisplay, MetricReading) -> Void)?

    init(defaults: UserDefaults, session: URLSession = WeatherMetrics.makeSession()) {
        self.defaults = defaults
        self.session = session
        super.init()
        for mode in MenuBarDisplay.weatherModes {
            if let bytes = defaults.data(forKey: cacheKey(mode)),
               let response = try? JSONDecoder().decode(WeatherResponse.self, from: bytes),
               let coordinates = WeatherCoordinates(latitude: response.coordinates.latitude, longitude: response.coordinates.longitude),
               coordinates == response.coordinates {
                cache[mode] = response
            }
        }
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    var automatic: Bool { defaults.bool(forKey: "statisticsSeven.weatherAutomatic") }
    var manualCoordinates: WeatherCoordinates? {
        guard let data = defaults.data(forKey: "statisticsSeven.weatherLocation"),
              let value = try? JSONDecoder().decode(WeatherCoordinates.self, from: data) else { return nil }
        return WeatherCoordinates(latitude: value.latitude, longitude: value.longitude)
    }
    private var coordinates: WeatherCoordinates? {
        automatic ? autoCoordinates : manualCoordinates
    }

    func setAutomatic() {
        defaults.set(true, forKey: "statisticsSeven.weatherAutomatic")
        restart()
    }

    func setManual(_ location: WeatherCoordinates) {
        defaults.set(try? JSONEncoder().encode(location), forKey: "statisticsSeven.weatherLocation")
        defaults.set(false, forKey: "statisticsSeven.weatherAutomatic")
        autoCoordinates = nil
        manager?.stopUpdatingLocation()
        manager = nil
        authorizationRequested = false
        lastLocationRequest = nil
        restart()
    }

    func configure(_ modes: Set<MenuBarDisplay>, unit: TemperatureUnit) {
        let selected = modes.intersection(MenuBarDisplay.weatherModes)
        let removed = active.subtracting(selected)
        let added = selected.subtracting(active)
        let wasEmpty = active.isEmpty
        let unitChanged = self.unit != unit
        self.unit = unit
        active = selected
        if !removed.isEmpty, active.isEmpty {
            restart()
            return
        }
        for mode in removed {
            timers.removeValue(forKey: mode)?.invalidate()
            requests.removeValue(forKey: mode)?.cancel()
            requestIDs.removeValue(forKey: mode)
        }
        if wasEmpty && !added.isEmpty && automatic { startLocation() }
        for mode in added { schedule(mode) }
        if unitChanged { for mode in active.subtracting(added) { publish(mode) } }
    }

    private func restart() {
        generation += 1
        for timer in timers.values { timer.invalidate() }
        for task in requests.values { task.cancel() }
        timers.removeAll()
        requests.removeAll()
        requestIDs.removeAll()
        if active.isEmpty {
            manager?.stopUpdatingLocation()
            manager = nil
            autoCoordinates = nil
            lastLocationRequest = nil
            authorizationRequested = false
            return
        }
        if automatic { startLocation() }
        for mode in active { schedule(mode) }
    }

    private func startLocation() {
        if manager == nil {
            let location = CLLocationManager()
            location.desiredAccuracy = kCLLocationAccuracyKilometer
            location.delegate = self
            manager = location
            requestLocation(location)
        }
    }

    private func schedule(_ mode: MenuBarDisplay) {
        publish(mode)
        let interval = Double(mode.sampleInterval ?? 900)
        let now = Date()
        let saved = coordinates == nil || cache[mode]?.coordinates != coordinates ? nil : cache[mode]?.fetched
        let attempted = lastAttempts[mode].flatMap { $0.coordinates == coordinates ? $0.date : nil }
        let latest = [saved, attempted].compactMap { $0 }.max()
        let elapsed = latest.map { max(0, now.timeIntervalSince($0)) } ?? interval
        let delay = max(0, interval - elapsed)
        if delay == 0 { tick(mode) }
        else {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.tick(mode) }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            timers[mode] = timer
        }
    }

    private func tick(_ mode: MenuBarDisplay) {
        guard active.contains(mode) else { return }
        if let manager, lastLocationRequest.map({ Date().timeIntervalSince($0) >= 3600 }) ?? true {
            requestLocation(manager)
        }
        let interval = Double(mode.sampleInterval ?? 900)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in self?.tick(mode) }
        timer.tolerance = min(10, interval * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        timers[mode] = timer
        publish(mode)
        guard requests[mode] == nil, let location = coordinates,
              let url = WeatherResponse.url(for: mode, at: location) else { return }
        lastAttempts[mode] = (location, Date())
        let token = generation
        let requestID = UUID()
        requestIDs[mode] = requestID
        let task = session.dataTask(with: url) { [weak self] data, response, _ in
            let valid = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } == true
            let result = valid ? data.flatMap { try? WeatherResponse.decode($0, mode: mode, coordinates: location, now: Date()) } : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.active.contains(mode),
                      self.requestIDs[mode] == requestID else { return }
                self.requests[mode] = nil
                self.requestIDs[mode] = nil
                if let result {
                    self.cache[mode] = result
                    self.defaults.set(try? JSONEncoder().encode(result), forKey: self.cacheKey(mode))
                }
                self.publish(mode, failed: result == nil)
            }
        }
        requests[mode] = task
        task.resume()
    }

    private func cacheKey(_ mode: MenuBarDisplay) -> String { "statisticsSeven.cache." + mode.rawValue }

    private func publish(_ mode: MenuBarDisplay, failed: Bool = false) {
        if let location = coordinates, let response = cache[mode], response.coordinates == location {
            onReading?(mode, response.reading(mode, unit: unit))
        } else if mode == .weather && !automatic && manualCoordinates == nil {
            onReading?(mode, .weatherStatus("NO LOCATION", detail: "Set a weather location"))
        } else {
            let message: String
            if failed { message = "Open-Meteo data unavailable" }
            else if !automatic && manualCoordinates == nil { message = "Set a weather location" }
            else if automatic && (manager?.authorizationStatus == .denied || manager?.authorizationStatus == .restricted) {
                message = "Location access is unavailable. Set a manual location or allow Location Services."
            } else if coordinates == nil { message = "Waiting for location" }
            else { message = "Waiting for Open-Meteo" }
            onReading?(mode, unavailableReading(mode, detail: message))
        }
    }

    private func unavailableReading(_ mode: MenuBarDisplay, detail: String) -> MetricReading {
        mode == .weather ? .weatherStatus("NO DATA", detail: detail) : .reading(mode, detail: detail)
    }

    private func requestLocation(_ manager: CLLocationManager) {
        guard automatic, !active.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            if !authorizationRequested {
                authorizationRequested = true
                manager.requestWhenInUseAuthorization()
            }
        case .authorizedAlways, .authorizedWhenInUse:
            lastLocationRequest = Date()
            manager.requestLocation()
        default: break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager, !active.isEmpty else { return }
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            if autoCoordinates != nil { autoCoordinates = nil; restart(); return }
            for mode in active { publish(mode) }
        } else if lastLocationRequest == nil {
            requestLocation(manager)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, automatic, !active.isEmpty,
              let location = locations.last, location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSinceNow) <= 600,
              let next = WeatherCoordinates(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) else { return }
        if autoCoordinates != next {
            autoCoordinates = next
            lastAttempts.removeAll()
            restart()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager else { return }
        if autoCoordinates == nil {
            for mode in active { onReading?(mode, unavailableReading(mode, detail: "Location unavailable. Try a manual location.")) }
        }
    }

    deinit {
        for timer in timers.values { timer.invalidate() }
        for task in requests.values { task.cancel() }
    }
}
