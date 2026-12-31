import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import IOKit
import IOKit.ps

enum DeviceMetrics {
    static func batteryLevel() -> Double? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? NSNumber,
                  let max = details[kIOPSMaxCapacityKey] as? NSNumber, max.doubleValue > 0 else { continue }
            return current.doubleValue / max.doubleValue * 100
        }
        return nil
    }

    static func volumeDevice() -> AudioObjectID? {
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var count = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &count, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static let volumeProperties = [
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    ] + [0, 1, 2].map {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: UInt32($0))
    }

    static func volume() -> Double? {
        guard let device = volumeDevice() else { return nil }
        var values: [Double] = []
        for (index, address) in volumeProperties.enumerated() {
            var property = address
            var volume: Float32 = 0
            var count = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectHasProperty(device, &property),
                  AudioObjectGetPropertyData(device, &property, 0, nil, &count, &volume) == noErr,
                  volume.isFinite else { continue }
            if index < 2 { return Double(volume) * 100 }
            values.append(Double(volume))
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) * 100
    }

    static func batteryPowerSupported() -> Bool {
        guard let props = batteryProperties() else { return false }
        return batteryWatts(props) != nil
    }

    static func power(smc: SMCSensors) -> (Double?, Double?) {
        let props = batteryProperties()
        let telemetry = props?["PowerTelemetryData"] as? [String: NSNumber]
        let rawLoad = telemetry?["SystemLoad"]?.doubleValue
        let reportedLoad = rawLoad.flatMap { $0 > 0 ? $0 / 1000 : nil }
        let smcLoad = smc.value(for: "PSTR").flatMap { (0...4000).contains($0) ? $0 : nil }
        return (smcLoad ?? reportedLoad, props.flatMap(batteryWatts))
    }

    static func hasSystemPowerTelemetry() -> Bool {
        guard let telemetry = batteryProperties()?["PowerTelemetryData"] as? [String: NSNumber] else { return false }
        return telemetry["SystemLoad"] != nil
    }

    private static func batteryProperties() -> [String: Any]? {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return nil }
        defer { IOObjectRelease(battery) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(battery, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
        return properties?.takeRetainedValue() as? [String: Any]
    }

    private static func batteryWatts(_ properties: [String: Any]) -> Double? {
        guard let volts = (properties["Voltage"] as? NSNumber)?.doubleValue,
              let current = (properties["InstantAmperage"] ?? properties["Amperage"]) as? NSNumber,
              volts > 0 else { return nil }
        var milliamps = current.int64Value
        if milliamps > Int64(Int32.max) && milliamps <= Int64(UInt32.max) {
            milliamps = Int64(Int32(bitPattern: UInt32(milliamps)))
        }
        guard (-40_000...40_000).contains(milliamps) else { return nil }
        return volts * Double(milliamps) / 1_000_000
    }
}

/// Owns registrations only while Device is being shown or rotated.
final class DeviceMetricEvents {
    private var source: CFRunLoopSource?
    private var registered: [(AudioObjectID, AudioObjectPropertyAddress)] = []
    private var listener: AudioObjectPropertyListenerBlock?
    private var change: (() -> Void)?

    func start(change: @escaping () -> Void) {
        guard self.change == nil else { return }
        self.change = change
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            Unmanaged<DeviceMetricEvents>.fromOpaque(context).takeUnretainedValue().change?()
        }
        source = IOPSNotificationCreateRunLoopSource(callback, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        let block: AudioObjectPropertyListenerBlock = { [weak self] count, addresses in
            guard let self else { return }
            if (0..<Int(count)).contains(where: { addresses[$0].mSelector == kAudioHardwarePropertyDefaultOutputDevice }) {
                self.installAudioListeners()
            }
            self.change?()
        }
        listener = block
        installAudioListeners()
    }

    private func installAudioListeners() {
        guard let listener else { return }
        removeAudioListeners()
        var properties: [(AudioObjectID, AudioObjectPropertyAddress)] = [
            (AudioObjectID(kAudioObjectSystemObject),
             AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain))
        ]
        if let device = DeviceMetrics.volumeDevice() {
            properties += DeviceMetrics.volumeProperties.map { (device, $0) }
        }
        for (device, var address) in properties {
            if AudioObjectHasProperty(device, &address),
               AudioObjectAddPropertyListenerBlock(device, &address, .main, listener) == noErr {
                registered.append((device, address))
            }
        }
    }

    private func removeAudioListeners() {
        guard let listener else { return }
        for (device, var address) in registered {
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener)
        }
        registered.removeAll()
    }

    func stop() {
        change = nil
        removeAudioListeners()
        listener = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
    }

    deinit { stop() }
}

/// The read-only 80-byte AppleSMC frame is documented by the open-source
/// macos-smc and fand projects. No write or privileged service is used.
final class SMCSensors {
    private var connection: io_connect_t = 0
    private var cachedKeys: [String]?
    private var keyInfo: [String: (UInt32, String)] = [:]
    private var lastOpenAttempt: TimeInterval = -.infinity
    private static let frameSize = 80

    private func open() -> Bool {
        if connection != 0 { return true }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastOpenAttempt >= 5 else { return false }
        lastOpenAttempt = now
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS
    }

    func close() {
        if connection != 0 { IOServiceClose(connection); connection = 0 }
        lastOpenAttempt = -.infinity
        cachedKeys = nil
        keyInfo.removeAll()
    }

    private func frame(key: String = "", command: UInt8, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
        guard open() else { return nil }
        var input = [UInt8](repeating: 0, count: Self.frameSize)
        var output = input
        let code = key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        input.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: code, toByteOffset: 0, as: UInt32.self)
            bytes.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            bytes.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
            bytes[42] = command
        }
        var count = output.count
        let status = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                IOConnectCallStructMethod(connection, 2, source.baseAddress, source.count, destination.baseAddress, &count)
            }
        }
        if status == kIOReturnNoDevice || status == kIOReturnNotOpen { close() }
        return status == KERN_SUCCESS && count == Self.frameSize && output[40] == 0 ? output : nil
    }

    private func info(for key: String) -> (UInt32, String)? {
        if let info = keyInfo[key] { return info }
        guard key.utf8.count == 4, let response = frame(key: key, command: 9) else { return nil }
        let size = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
        let type = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) }
        guard (1...32).contains(size) else { return nil }
        let info = (size, Self.name(type))
        keyInfo[key] = info
        return info
    }

    func supports(_ key: String) -> Bool { info(for: key) != nil }

    func value(for key: String) -> Double? {
        guard let (size, type) = info(for: key), let bytes = frame(key: key, command: 5, size: size) else { return nil }
        let data = Array(bytes[48..<(48 + Int(size))])
        return Self.decode(type: type, data: data)
    }

    static func decode(type: String, data: [UInt8]) -> Double? {
        let big = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let value: Double
        switch (type, data.count) {
        case ("flt ", 4):
            let bits = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            value = Double(Float(bitPattern: UInt32(littleEndian: bits)))
        case ("sp78", 2): value = Double(Int16(bitPattern: UInt16(big))) / 256
        case ("sp87", 2): value = Double(Int16(bitPattern: UInt16(big))) / 128
        case ("sp96", 2): value = Double(Int16(bitPattern: UInt16(big))) / 64
        case ("fpe2", 2): value = Double(big) / 4
        case ("ui8 ", 1), ("ui16", 2), ("ui32", 4): value = Double(big)
        default: return nil
        }
        return value.isFinite ? value : nil
    }

    private static func name(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, encoding: .ascii) ?? ""
    }

    private func temperatureKeys() -> [String] {
        if let cachedKeys { return cachedKeys }
        guard open() else { return [] }
        if let count = value(for: "#KEY"), (1...8192).contains(count) {
            let keys = (0..<UInt32(count)).compactMap { index -> String? in
                guard let bytes = frame(command: 8, index: index) else { return nil }
                return Self.name(bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            }.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") || $0.hasPrefix("Tg") }
            if !keys.isEmpty { cachedKeys = keys; return keys }
        }
        let known = ["TC0D", "TC0P", "TC0H", "TC0E", "TC1C", "TC2C", "TC3C", "TC4C",
                     "TG0D", "TG0P", "TG1D", "TG1P", "Tp01", "Tp05", "Tp09", "Te04", "Tg05", "Tg0f", "Tg0j"]
        let keys = known.filter(supports)
        if !keys.isEmpty { cachedKeys = keys }
        return keys
    }

    func supportsTemperature() -> Bool { !temperatureKeys().isEmpty }

    func temperatures() -> (Double?, Double?) {
        var cpu: [Double] = [], gpu: [Double] = []
        for key in temperatureKeys() {
            guard let temperature = value(for: key), (1...130).contains(temperature) else { continue }
            if key.lowercased().hasPrefix("tg") { gpu.append(temperature) }
            else { cpu.append(temperature) }
        }
        return (cpu.max(), gpu.max())
    }

    deinit { close() }
}
