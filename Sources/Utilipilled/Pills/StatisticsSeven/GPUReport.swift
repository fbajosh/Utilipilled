import Foundation
import IOKit

final class GPUMetrics {
    private var report: GPUResidencyReport?
    private var attemptedReport = false

    func reset() { report = nil; attemptedReport = false }

    func usage() -> Double? {
        if let value = Self.acceleratorUsage() {
            if attemptedReport { reset() }
            return value
        }
        if !attemptedReport {
            attemptedReport = true
            report = GPUResidencyReport()
        }
        return report?.sample()
    }

    private static func acceleratorUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var total = 0.0, count = 0.0
        while true {
            let device = IOIteratorNext(iterator)
            if device == 0 { break }
            defer { IOObjectRelease(device) }
            guard let stats = IORegistryEntryCreateCFProperty(device, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            let raw = ["Device Utilization %", "GPU Activity(%)", "GPU Core Utilization"].lazy
                .compactMap { (stats[$0] as? NSNumber)?.doubleValue }.first
            if let raw, (0...100).contains(raw) { total += raw; count += 1 }
        }
        return count > 0 ? total / count : nil
    }
}

/// Use GPU state residency only when IOAccelerator doesn't publish utilization.
/// Netdata and macos-smc document the GPU Stats / GPUPH channel and state APIs.
private final class GPUResidencyReport {
    typealias CopyChannels = @convention(c) (CFString, CFString, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>,
                                         UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    typealias Samples = @convention(c) (CFTypeRef, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias ChannelName = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias StateCount = @convention(c) (CFDictionary) -> Int32
    typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    typealias Residency = @convention(c) (CFDictionary, Int32) -> Int64

    private static let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL)
    private let subscription: CFTypeRef
    private let channels: CFDictionary
    private let samples: Samples
    private let delta: Delta
    private let channelName: ChannelName
    private let count: StateCount
    private let name: StateName
    private let residency: Residency
    private var previous: CFDictionary?

    init?() {
        guard let handle = Self.library else { return nil }
        func symbol<T>(_ name: String, _: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let copy = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let channels = copy("GPU Stats" as CFString, "GPU Performance States" as CFString, 0, 0, 0)?.takeRetainedValue(),
              let samples = symbol("IOReportCreateSamples", Samples.self),
              let delta = symbol("IOReportCreateSamplesDelta", Delta.self),
              let channelName = symbol("IOReportChannelGetChannelName", ChannelName.self),
              let count = symbol("IOReportStateGetCount", StateCount.self),
              let name = symbol("IOReportStateGetNameForIndex", StateName.self),
              let residency = symbol("IOReportStateGetResidency", Residency.self),
              let subscription = subscribe(nil, channels, &subscribed, 0, nil)?.takeRetainedValue() else { return nil }
        self.subscription = subscription
        self.channels = subscribed?.takeRetainedValue() ?? channels
        self.samples = samples
        self.delta = delta
        self.channelName = channelName
        self.count = count
        self.name = name
        self.residency = residency
    }

    func sample() -> Double? {
        guard let next = samples(subscription, channels, nil)?.takeRetainedValue() else { previous = nil; return nil }
        let old = previous
        previous = next
        guard let old, let difference = delta(old, next, nil)?.takeRetainedValue() as? [String: Any],
              let rows = difference["IOReportChannels"] as? [NSDictionary] else { return nil }
        var busy = 0.0, total = 0.0
        for row in rows {
            let channel = row as CFDictionary
            guard channelName(channel)?.takeUnretainedValue() as String? == "GPUPH" else { continue }
            let states = count(channel)
            guard (1...128).contains(states) else { continue }
            for index in 0..<states {
                guard let title = name(channel, index)?.takeUnretainedValue() as String? else { continue }
                let ticks = residency(channel, index)
                guard ticks >= 0 else { return nil }
                total += Double(ticks)
                if !["IDLE", "OFF", "DOWN", "PARK", "SLEEP"].contains(where: { title.uppercased().hasPrefix($0) }) {
                    busy += Double(ticks)
                }
            }
        }
        return total > 0 ? 100 * busy / total : nil
    }
}
