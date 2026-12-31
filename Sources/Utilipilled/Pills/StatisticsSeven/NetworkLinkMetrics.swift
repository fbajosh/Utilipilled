import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

struct NetworkRoute: Equatable {
    let interface: String
    let gateway: Gateway?

    struct Gateway: Equatable {
        let address: String
        let isIPv6: Bool

        init?(address: String, interface: String) {
            var ipv4 = in_addr()
            if inet_pton(AF_INET, address, &ipv4) == 1 {
                self.address = address
                isIPv6 = false
                return
            }

            let pieces = address.split(separator: "%", omittingEmptySubsequences: false)
            guard pieces.count <= 2, let host = pieces.first else { return nil }
            let literal = String(host)
            var ipv6 = in6_addr()
            guard inet_pton(AF_INET6, literal, &ipv6) == 1 else { return nil }
            let local = withUnsafeBytes(of: ipv6) { $0[0] == 0xFE && ($0[1] & 0xC0) == 0x80 }
            if local {
                guard !interface.isEmpty, interface.utf8.count < Int(IFNAMSIZ),
                      interface.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
                      pieces.count == 1 || pieces[1] == interface else { return nil }
                self.address = literal + "%" + interface
            } else {
                guard pieces.count == 1 else { return nil }
                self.address = literal
            }
            isIPv6 = true
        }
    }

    static func current() -> Self? {
        var fallback: Self?
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            guard let state = SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any],
                  let interface = state["PrimaryInterface"] as? String, !interface.isEmpty else { continue }
            let gateway = (state["Router"] as? String).flatMap { Gateway(address: $0, interface: interface) }
            let route = Self(interface: interface, gateway: gateway)
            if gateway != nil { return route }
            if fallback == nil { fallback = route }
        }
        return fallback
    }
}

enum WiFiMetrics {
    static var supported: Bool { CWWiFiClient.shared().interface() != nil }

    static func signal() -> (Double?, Double?) {
        if let name = NetworkRoute.current()?.interface,
           let interface = CWWiFiClient.shared().interface(withName: name) {
            let signal = signal(interface)
            if signal.0 != nil { return signal }
        }
        guard let interface = CWWiFiClient.shared().interface() else { return (nil, nil) }
        return signal(interface)
    }

    private static func signal(_ interface: CWInterface) -> (Double?, Double?) {
        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        guard (-160..<0).contains(rssi) else { return (nil, nil) }
        return (Double(rssi), (-160..<0).contains(noise) ? Double(rssi - noise) : nil)
    }

    static func linkRate(interface name: String) -> Double? {
        let rate = CWWiFiClient.shared().interface(withName: name)?.transmitRate() ?? 0
        return rate.isFinite && rate > 0 ? rate : nil
    }
}

/// One bounded probe at a time, for the active default gateway only.
/// Accessed exclusively on the metric sampler's serial queue.
final class GatewayLatency {
    private let queue: DispatchQueue
    private var route: NetworkRoute?
    private var process: Process?
    private var lastProbe: TimeInterval = -.infinity
    private(set) var milliseconds: Double?

    init(queue: DispatchQueue) { self.queue = queue }

    func sample(_ route: NetworkRoute?, onResult: @escaping (Double?) -> Void) {
        if route != self.route {
            stop()
            self.route = route
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let gateway = route?.gateway, process == nil, now - lastProbe >= 5 else { return }
        lastProbe = now

        let child = Process()
        let output = Pipe()
        child.executableURL = URL(fileURLWithPath: gateway.isIPv6 ? "/sbin/ping6" : "/sbin/ping")
        child.arguments = gateway.isIPv6
            ? ["-n", "-c", "1", gateway.address]
            : ["-n", "-c", "1", "-t", "1", gateway.address]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let queue = self.queue
        child.terminationHandler = { [weak self] finished in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let value = finished.terminationStatus == 0 ? Self.replyTime(String(decoding: data, as: UTF8.self)) : nil
            queue.async { [weak self] in
                guard let self, self.process === finished else { return }
                self.process = nil
                self.milliseconds = value
                onResult(value)
            }
        }
        do {
            try child.run()
            process = child
            queue.asyncAfter(deadline: .now() + 1.5) { [weak self, weak child] in
                guard let child, self?.process === child, child.isRunning else { return }
                child.terminate()
            }
        } catch {
            milliseconds = nil
        }
    }

    static func replyTime(_ output: String) -> Double? {
        for line in output.split(whereSeparator: \.isNewline) {
            guard let start = line.range(of: "time=")?.upperBound else { continue }
            let number = line[start...].prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
            if let value = Double(number), (0...1500).contains(value),
               line[start...].dropFirst(number.count).hasPrefix(" ms") { return value }
        }
        return nil
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        process = nil
        route = nil
        lastProbe = -.infinity
        milliseconds = nil
    }

    deinit { stop() }
}
