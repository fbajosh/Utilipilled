import Darwin
import Foundation
import IOKit

enum MenuBarDisplay: String, CaseIterable {
    case original = "Default", network = "Network", disk = "Disk Activity"
    case cpuAndRAM = "CPU and RAM", cycle = "Cycle"

    static let metrics: Set<Self> = [.network, .disk, .cpuAndRAM]

    init?(storedValue: String) {
        switch storedValue {
        case "CPU Usage", "Memory Usage": self = .cpuAndRAM
        default: self.init(rawValue: storedValue)
        }
    }

}

enum MetricRefreshRate: Int, CaseIterable {
    case one = 1, three = 3, five = 5, ten = 10, fifteen = 15, thirty = 30, withCycle = 0

    var title: String {
        switch self {
        case .one: return "1 second"
        case .withCycle: return "With cycle"
        default: return "\(rawValue) seconds"
        }
    }
}

struct DisplayPreferences {
    static let intervals = [3, 5, 10, 15, 30]
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var display: MenuBarDisplay {
        get { defaults.string(forKey: "statisticsSeven.display").flatMap(MenuBarDisplay.init(storedValue:)) ?? .original }
        set { defaults.set(newValue.rawValue, forKey: "statisticsSeven.display") }
    }

    var interval: Int {
        get {
            let value = defaults.integer(forKey: "statisticsSeven.interval")
            return Self.intervals.contains(value) ? value : 5
        }
        set { defaults.set(newValue, forKey: "statisticsSeven.interval") }
    }

    var refreshRate: MetricRefreshRate {
        get {
            let stored = defaults.object(forKey: "statisticsSeven.refreshRate") as? Int
            return stored.flatMap(MetricRefreshRate.init(rawValue:)) ?? .one
        }
        set { defaults.set(newValue.rawValue, forKey: "statisticsSeven.refreshRate") }
    }

    var availableRefreshRates: [MetricRefreshRate] {
        MetricRefreshRate.allCases.filter { rate in
            if display == .cycle { return rate == .withCycle || rate.rawValue < interval }
            return rate != .withCycle
        }
    }

    var effectiveRefreshRate: MetricRefreshRate {
        availableRefreshRates.contains(refreshRate) ? refreshRate : .one
    }

    var participants: [MenuBarDisplay] {
        let saved = defaults.stringArray(forKey: "statisticsSeven.participants")?.compactMap(MenuBarDisplay.init(storedValue:))
        let selected = Set(saved ?? []).subtracting([.cycle])
        let valid = selected.isEmpty ? MenuBarDisplay.metrics : selected
        return MenuBarDisplay.allCases.filter { valid.contains($0) }
    }

    mutating func toggle(_ display: MenuBarDisplay) {
        var selection = Set(participants)
        guard display != .cycle, !selection.contains(display) || selection.count > 1 else { return }
        if selection.remove(display) == nil { selection.insert(display) }
        defaults.set(MenuBarDisplay.allCases.filter { selection.contains($0) }.map(\.rawValue),
                     forKey: "statisticsSeven.participants")
    }

    func currentDisplay(position: Int) -> MenuBarDisplay {
        guard display == .cycle else { return display }
        let available = participants
        return available[position % available.count]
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
    }

    let first: Row
    let second: Row

    static func placeholder(_ mode: MenuBarDisplay) -> Self { reading(mode) }

    static func reading(_ mode: MenuBarDisplay, rates: (Double, Double)? = nil,
                        cpu: Double? = nil, ram: Double? = nil) -> Self {
        switch mode {
        case .network:
            return Self(first: Row(label: "↑", value: rate(rates?.0)), second: Row(label: "↓", value: rate(rates?.1)))
        case .disk:
            return Self(first: Row(label: "R", value: rate(rates?.0)), second: Row(label: "W", value: rate(rates?.1)))
        case .cpuAndRAM:
            return Self(first: Row(label: "CPU", value: percentage(cpu)), second: Row(label: "RAM", value: percentage(ram)))
        default:
            return Self(first: Row(label: "", value: ""), second: Row(label: "", value: ""))
        }
    }

    private static func percentage(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int(min(100, max(0, value)).rounded())) %"
    }

    static func rate(_ value: Double?) -> String {
        guard var value, value.isFinite else { return "—" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s"]
        var unit = 0
        while value >= 999.5 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        // A value that rounds to 10.0 also uses the integer form.
        let showsDecimal = (value * 10).rounded() < 100
        return String(format: showsDecimal ? "%.1f %@" : "%.0f %@",
                      locale: Locale(identifier: "en_US_POSIX"), value, units[unit])
    }
}

final class SystemMetrics {
    private var network = Throughput()
    private var disk = Throughput()
    private var cpuPrevious: (busy: UInt64, idle: UInt64)?

    func reset(_ modes: Set<MenuBarDisplay>) {
        if modes.contains(.network) { network = Throughput() }
        if modes.contains(.disk) { disk = Throughput() }
        if modes.contains(.cpuAndRAM) { cpuPrevious = nil }
    }

    func read(_ mode: MenuBarDisplay) -> MetricReading {
        switch mode {
        case .network:
            let counters = Self.networkCounters()
            return .reading(mode, rates: network.rates(counters, now: ProcessInfo.processInfo.systemUptime))
        case .disk:
            let counters = Self.diskCounters()
            return .reading(mode, rates: disk.rates(counters, now: ProcessInfo.processInfo.systemUptime))
        case .cpuAndRAM: return .reading(mode, cpu: cpuPercent(), ram: Self.memoryPercent())
        default: return .placeholder(mode)
        }
    }

    private static func networkCounters() -> [String: Traffic]? {
        var name = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var count = 0
        guard sysctl(&name, u_int(name.count), nil, &count, nil, 0) == 0, count > 0 else { return nil }
        // Leave room for new interfaces between the sizing and reading calls.
        var bytes = [UInt8](repeating: 0, count: count + 4096)
        count = bytes.count
        guard sysctl(&name, u_int(name.count), &bytes, &count, nil, 0) == 0 else { return nil }
        return bytes.withUnsafeBytes { buffer in
            var result: [String: Traffic] = [:]
            var offset = 0
            while count - offset >= 4 {
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= count - offset else { return nil }
                if buffer[offset + 3] == UInt8(RTM_IFINFO2), length >= MemoryLayout<if_msghdr2>.size {
                    let header = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var ifName = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if header.ifm_flags & (IFF_UP | IFF_LOOPBACK) == IFF_UP,
                       if_indextoname(UInt32(header.ifm_index), &ifName) != nil {
                        let interface = String(cString: ifName)
                        // These interfaces mirror or encapsulate traffic already counted on the uplink.
                        let virtual = ["utun", "ipsec", "bridge", "gif", "stf", "awdl", "llw", "anpi"]
                        if !virtual.contains(where: { interface.hasPrefix($0) }) {
                            result["\(header.ifm_index):\(interface)"] = Traffic(
                                first: header.ifm_data.ifi_obytes, second: header.ifm_data.ifi_ibytes)
                        }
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
