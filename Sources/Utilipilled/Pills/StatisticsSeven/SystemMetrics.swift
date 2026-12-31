import Darwin
import Foundation
import IOKit

enum MenuBarDisplay: String, CaseIterable, Identifiable {
    case original = "Default", network = "Network", signalStrength = "Signal strength", networkSpeed = "Network speed"
    case disk = "Disk Activity", compute = "Compute"
    case memory = "Memory", device = "Device", temperature = "Temperature", weather = "Weather"
    case airQuality = "Air Quality", power = "Power", cycle = "Cycle"

    var id: Self { self }
    static let metrics = Set(allCases.filter { $0 != .original && $0 != .cycle })
    static let core: Set<Self> = [.network, .disk, .compute, .memory]
    static let weatherModes: Set<Self> = [.weather, .airQuality]
    var sampleInterval: Int? {
        switch self {
        case .network, .signalStrength, .networkSpeed, .disk, .compute, .memory: return 1
        case .temperature, .power: return 5
        case .weather: return 900
        case .airQuality: return 1800
        default: return nil
        }
    }

    init?(storedValue: String) {
        switch storedValue {
        case "CPU Usage", "CPU and RAM": self = .compute
        case "Memory Usage": self = .memory
        default: self.init(rawValue: storedValue)
        }
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case fahrenheit = "Fahrenheit", celsius = "Celsius"
    var id: Self { self }
    var symbol: String { self == .fahrenheit ? "°F" : "°C" }
    func convert(_ value: Double) -> Double { self == .fahrenheit ? value * 9 / 5 + 32 : value }
}

struct DisplayPreferences {
    static let intervals = [3, 5, 10, 15, 30]
    let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var display: MenuBarDisplay {
        get { defaults.string(forKey: "statisticsSeven.display").flatMap(MenuBarDisplay.init(storedValue:)) ?? .original }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "statisticsSeven.display") }
    }

    var standalone: MenuBarDisplay {
        get {
            let saved = defaults.string(forKey: "statisticsSeven.standalone").flatMap(MenuBarDisplay.init(storedValue:))
            return saved == .cycle ? .original : saved ?? .original
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "statisticsSeven.standalone") }
    }

    var interval: Int {
        get {
            let value = defaults.integer(forKey: "statisticsSeven.interval")
            return Self.intervals.contains(value) ? value : 5
        }
        nonmutating set { defaults.set(newValue, forKey: "statisticsSeven.interval") }
    }

    var temperatureUnit: TemperatureUnit {
        get {
            defaults.string(forKey: "statisticsSeven.temperatureUnit").flatMap(TemperatureUnit.init(rawValue:))
                ?? (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "statisticsSeven.temperatureUnit") }
    }

    var participants: [MenuBarDisplay] {
        let saved = defaults.stringArray(forKey: "statisticsSeven.participants") ?? []
        var selected = Set(saved.compactMap(MenuBarDisplay.init(storedValue:))).subtracting([.cycle])
        if saved.contains("CPU and RAM") { selected.insert(.memory) }
        if selected.isEmpty { selected = MenuBarDisplay.core }
        return MenuBarDisplay.allCases.filter { selected.contains($0) }
    }

    func toggle(_ display: MenuBarDisplay, available: Set<MenuBarDisplay>) {
        var selection = Set(participants)
        guard display != .cycle else { return }
        if selection.contains(display) {
            guard selection.subtracting([display]).contains(where: { available.contains($0) }) else { return }
            selection.remove(display)
        } else if available.contains(display) {
            selection.insert(display)
        }
        defaults.set(MenuBarDisplay.allCases.filter { selection.contains($0) }.map(\.rawValue),
                     forKey: "statisticsSeven.participants")
    }
}

struct Traffic: Equatable {
    var first: UInt64
    var second: UInt64
}

struct Throughput {
    private var previous: (time: TimeInterval, counters: [String: Traffic])?

    mutating func rates(_ counters: [String: Traffic]?, now: TimeInterval) -> (Double, Double)? {
        let old = previous
        previous = counters.map { (now, $0) }
        guard let counters, let old, now > old.time else { return nil }
        var first = 0.0, second = 0.0
        for (key, current) in counters {
            guard let prior = old.counters[key],
                  current.first >= prior.first, current.second >= prior.second else { continue }
            first += Double(current.first - prior.first)
            second += Double(current.second - prior.second)
        }
        return (first / (now - old.time), second / (now - old.time))
    }
}

struct MetricReading {
    struct Row {
        let label: String
        let value: String
        init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }

    let first: Row
    let second: Row
    var detail: String? = nil

    static func placeholder(_ mode: MenuBarDisplay) -> Self {
        mode == .weather ? weatherStatus("NO DATA") : reading(mode)
    }

    static func weatherStatus(_ message: String, detail: String? = nil) -> Self {
        Self(first: Row("WEATHER HAS", ""), second: Row(message, ""), detail: detail)
    }

    static func reading(_ mode: MenuBarDisplay, _ first: Double? = nil, _ second: Double? = nil,
                        _ third: Double? = nil, unit: TemperatureUnit = .celsius, detail: String? = nil) -> Self {
        let rows: (Row, Row)
        switch mode {
        case .network: rows = (Row("↑", rate(first)), Row("↓", rate(second)))
        case .signalStrength: rows = (Row("WFI", measured(first, suffix: "dBm")), Row("SNR", measured(second, suffix: "dB")))
        case .networkSpeed: rows = (Row("LNK", linkRate(first)), Row("PNG", measured(second, suffix: "ms")))
        case .disk: rows = (Row("R", rate(first)), Row("W", rate(second)))
        case .compute: rows = (Row("CPU", percent(first)), Row("GPU", percent(second)))
        case .memory: rows = (Row("MEM", percent(first)), Row("SWP", scaled(second, units: ["B", "KB", "MB", "GB", "TB", "PB", "EB"])))
        case .device: rows = (Row("PWR", percent(first)), Row("VOL", percent(second)))
        case .temperature: rows = (Row("CPU T", temperature(first, unit)), Row("GPU T", temperature(second, unit)))
        case .weather:
            let low = temperature(second, unit)
            let high = temperature(third, unit)
            rows = (Row("OAT", temperature(first, unit)), Row("", high + "/" + low))
        case .airQuality:
            let current = first.flatMap { (0...99).contains($0) ? $0 : nil }
            let maximum = second.flatMap { (0...99).contains($0) ? $0 : nil }
            rows = (Row("UV", current == nil && maximum == nil ? "—" : integer(current) + "/" + integer(maximum)),
                    Row("AQI", integer(third)))
        case .power: rows = (Row("SYS", watts(first)), Row("BAT", watts(second)))
        default: rows = (Row("", ""), Row("", ""))
        }
        return Self(first: rows.0, second: rows.1, detail: detail)
    }

    private static func integer(_ value: Double?) -> String {
        guard let value, value.isFinite, abs(value) <= 9999 else { return "—" }
        return String(Int(value.rounded()))
    }

    private static func measured(_ value: Double?, suffix: String) -> String {
        let number = integer(value)
        return number == "—" ? number : number + suffix
    }

    private static func linkRate(_ megabits: Double?) -> String {
        guard let megabits, megabits.isFinite, megabits > 0 else { return "—" }
        switch megabits {
        case ..<0.9995: return measured(megabits * 1000, suffix: "K/s")
        case ..<999.5: return measured(megabits, suffix: "M/s")
        default:
            let gigabits = megabits / 1000
            if (gigabits * 10).rounded() < 100 {
                return String(format: "%.1fG/s", locale: Locale(identifier: "en_US_POSIX"), gigabits)
            }
            return measured(gigabits, suffix: "G/s")
        }
    }

    private static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int(min(100, max(0, value)).rounded()))%"
    }

    private static func temperature(_ value: Double?, _ unit: TemperatureUnit) -> String {
        guard let value, (-120...160).contains(value) else { return "—" }
        return integer(unit.convert(value)) + "°"
    }

    private static func watts(_ value: Double?) -> String {
        guard let value, value.isFinite, abs(value) <= 4000 else { return "—" }
        let rounded = (value * 10).rounded() / 10
        return String(format: abs(rounded) >= 1000 ? "%.0fW" : "%.1fW",
                      locale: Locale(identifier: "en_US_POSIX"), rounded == 0 ? 0 : rounded)
    }

    static func rate(_ value: Double?) -> String {
        scaled(value, units: ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s", "EB/s", "ZB/s", "YB/s"])
    }

    private static func scaled(_ input: Double?, units: [String]) -> String {
        guard var value = input, value.isFinite, value >= 0 else { return "—" }
        var unit = 0
        while value >= 999.5 && unit < units.count - 1 { value /= 1000; unit += 1 }
        guard value < 999.5 else { return "—" }
        let showsDecimal = (value * 10).rounded() < 100
        return String(format: showsDecimal ? "%.1f %@" : "%.0f %@",
                      locale: Locale(identifier: "en_US_POSIX"), value, units[unit])
    }
}

final class SystemMetrics {
    private var network = Throughput()
    private var disk = Throughput()
    private var cpuPrevious: (busy: UInt64, idle: UInt64)?
    private let gpu = GPUMetrics()
    private let smc = SMCSensors()

    func reset(_ modes: Set<MenuBarDisplay>) {
        if modes.contains(.network) { network = Throughput() }
        if modes.contains(.disk) { disk = Throughput() }
        if modes.contains(.compute) { cpuPrevious = nil; gpu.reset() }
        if modes.contains(.temperature) || modes.contains(.power) { smc.close() }
    }

    func availability() -> Set<MenuBarDisplay> {
        var available = MenuBarDisplay.core.union(MenuBarDisplay.weatherModes)
        available.insert(.original)
        available.insert(.cycle)
        available.insert(.networkSpeed)
        if WiFiMetrics.supported { available.insert(.signalStrength) }
        if DeviceMetrics.batteryLevel() != nil || DeviceMetrics.volumeDevice() != nil && DeviceMetrics.volume() != nil {
            available.insert(.device)
        }
        if smc.supportsTemperature() { available.insert(.temperature) }
        if smc.supports("PSTR") || DeviceMetrics.hasSystemPowerTelemetry() || DeviceMetrics.batteryPowerSupported() {
            available.insert(.power)
        }
        return available
    }

    func read(_ mode: MenuBarDisplay, unit: TemperatureUnit = .celsius) -> MetricReading {
        switch mode {
        case .network:
            let counters = Self.networkCounters()
            let rates = network.rates(counters, now: ProcessInfo.processInfo.systemUptime)
            return .reading(mode, rates?.0, rates?.1)
        case .signalStrength:
            let signal = WiFiMetrics.signal()
            return .reading(mode, signal.0, signal.1)
        case .networkSpeed:
            return .reading(mode, Self.linkRate(for: NetworkRoute.current()))
        case .disk:
            let counters = Self.diskCounters()
            let rates = disk.rates(counters, now: ProcessInfo.processInfo.systemUptime)
            return .reading(mode, rates?.0, rates?.1)
        case .compute:
            return .reading(mode, cpuPercent(), gpu.usage())
        case .memory:
            return .reading(mode, Self.memoryPercent(), Self.swapBytes())
        case .device:
            return .reading(mode, DeviceMetrics.batteryLevel(), DeviceMetrics.volume())
        case .temperature:
            let temperatures = smc.temperatures()
            return .reading(mode, temperatures.0, temperatures.1, unit: unit, detail: unit.symbol)
        case .power:
            let power = DeviceMetrics.power(smc: smc)
            return .reading(mode, power.0, power.1)
        default:
            return .placeholder(mode)
        }
    }

    private static func swapBytes() -> Double? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        return Double(swap.xsu_used)
    }

    static func linkRate(for route: NetworkRoute?) -> Double? {
        guard let interface = route?.interface else { return nil }
        if let wifi = WiFiMetrics.linkRate(interface: interface) { return wifi }
        guard let stats = networkInterfaces()?.first(where: { $0.name == interface }),
              stats.data.ifi_baudrate > 0 else { return nil }
        return Double(stats.data.ifi_baudrate) / 1_000_000
    }

    private static func networkCounters() -> [String: Traffic]? {
        guard let interfaces = networkInterfaces() else { return nil }
        // These interfaces mirror or encapsulate traffic already counted on the uplink.
        let virtual = ["utun", "ipsec", "bridge", "gif", "stf", "awdl", "llw", "anpi"]
        var result: [String: Traffic] = [:]
        for interface in interfaces where !virtual.contains(where: { interface.name.hasPrefix($0) }) {
            result["\(interface.index):\(interface.name)"] =
                Traffic(first: interface.data.ifi_obytes, second: interface.data.ifi_ibytes)
        }
        return result
    }

    private static func networkInterfaces() -> [(index: UInt16, name: String, data: if_data64)]? {
        var name = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var count = 0
        guard sysctl(&name, u_int(name.count), nil, &count, nil, 0) == 0, count > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: count + 4096)
        count = bytes.count
        guard sysctl(&name, u_int(name.count), &bytes, &count, nil, 0) == 0 else { return nil }
        return bytes.withUnsafeBytes { buffer in
            var result: [(UInt16, String, if_data64)] = []
            var offset = 0
            while count - offset >= 4 {
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= count - offset else { return nil }
                if buffer[offset + 3] == UInt8(RTM_IFINFO2), length >= MemoryLayout<if_msghdr2>.size {
                    let header = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var ifName = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if header.ifm_flags & (IFF_UP | IFF_LOOPBACK) == IFF_UP,
                       if_indextoname(UInt32(header.ifm_index), &ifName) != nil {
                        result.append((header.ifm_index, String(cString: ifName), header.ifm_data))
                    }
                }
                offset += length
            }
            return result
        }
    }

    private static func diskCounters() -> [String: Traffic]? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: [String: Traffic] = [:]
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                      .takeRetainedValue() as? [String: NSNumber],
                  let read = stats["Bytes (Read)"], let written = stats["Bytes (Write)"] else { continue }
            result[String(id)] = Traffic(first: read.uint64Value, second: written.uint64Value)
        }
        return result.isEmpty ? nil : result
    }

    private func cpuPercent() -> Double? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info()
        let capacity = MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        let old = cpuPrevious
        guard status == KERN_SUCCESS else { cpuPrevious = nil; return nil }
        let busy = UInt64(info.cpu_ticks.0) + UInt64(info.cpu_ticks.1) + UInt64(info.cpu_ticks.3)
        let idle = UInt64(info.cpu_ticks.2)
        cpuPrevious = (busy, idle)
        guard let old, busy >= old.busy, idle >= old.idle else { return nil }
        let used = Double(busy - old.busy)
        let total = used + Double(idle - old.idle)
        return total > 0 ? 100 * used / total : nil
    }

    private static func memoryPercent() -> Double? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var vm = vm_statistics64()
        let capacity = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let application = max(0, Int64(vm.internal_page_count) - Int64(vm.purgeable_count))
        let used = Double(application + Int64(vm.wire_count) + Int64(vm.compressor_page_count)) * Double(vm_kernel_page_size)
        return 100 * used / Double(ProcessInfo.processInfo.physicalMemory)
    }
}
