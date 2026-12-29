import AppKit
import CoreGraphics
import IOKit

struct RulerDisplay: Identifiable {
    let id: CGDirectDisplayID
    let key: String
    let screen: NSScreen
    let logical: CGSize
    let backing: CGSize
    let native: CGSize?
    let reportedMM: CGSize?
    let rotated: Bool
    let manufacturer: String?
    let model: UInt32?

    var name: String { screen.localizedName }
    var aspect: CGSize { native ?? logical }

    static func connected() -> [Self] {
        NSScreen.screens.compactMap(Self.init)
    }

    init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let id = number.uint32Value
        self.id = id
        self.screen = screen
        logical = screen.frame.size
        backing = screen.convertRectToBacking(CGRect(origin: .zero, size: screen.frame.size)).size
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            key = CFUUIDCreateString(nil, uuid) as String
        } else {
            key = "display-\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))-\(id)"
        }
        let angle = abs(CGDisplayRotation(id).truncatingRemainder(dividingBy: 180))
        rotated = angle > 45 && angle < 135

        let nativeFlag = UInt32(kDisplayModeNativeFlag)
        let modes = CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary)
            as? [CGDisplayMode] ?? []
        let panel = modes.lazy.filter { $0.ioFlags & nativeFlag != 0 && $0.pixelWidth > 0 && $0.pixelHeight > 0 }.max {
            $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight
        }
        let logicalSize = screen.frame.size
        native = panel.map { Self.matchOrientation(CGSize(width: $0.pixelWidth, height: $0.pixelHeight), to: logicalSize) }
        let physical = Self.matchOrientation(CGDisplayScreenSize(id), to: logicalSize)
        // Use the reported logical display bounds to detect Core Graphics' 72 dpi fallback.
        let bounds = Self.matchOrientation(CGDisplayBounds(id).size, to: logicalSize)
        reportedMM = RulerScale.reportedSize(physical, bounds: bounds)
        manufacturer = Self.vendorName(CGDisplayVendorNumber(id))
        let numberModel = CGDisplayModelNumber(id)
        model = numberModel == 0 || numberModel == UInt32.max ? nil : numberModel
    }

    func scale(calibration: RulerCalibration?) -> RulerScale {
        let calibrated = calibration.map { rotated ? Self.swap($0.dimensions) : $0.dimensions }
        return RulerScale(logical: logical, native: native, physicalMM: calibrated ?? reportedMM)
    }

    func store(_ size: CGSize, method: RulerCalibration.Method, inches: Double? = nil) -> RulerCalibration {
        RulerCalibration(method: method, dimensions: rotated ? Self.swap(size) : size, referenceInches: inches)
    }

    func pixelsPerInch(calibration: RulerCalibration?) -> CGSize? {
        guard let native, let mm = scale(calibration: calibration).physicalMM else { return nil }
        return CGSize(width: native.width * 25.4 / mm.width, height: native.height * 25.4 / mm.height)
    }

    private static func matchOrientation(_ size: CGSize, to logical: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, logical.width > 0, logical.height > 0 else { return size }
        let ratio = logical.width / logical.height
        let normal = abs(log(size.width / size.height / ratio))
        let inverted = abs(log(size.height / size.width / ratio))
        return inverted < normal ? swap(size) : size
    }

    private static func swap(_ size: CGSize) -> CGSize { CGSize(width: size.height, height: size.width) }

    private static func vendorName(_ number: UInt32) -> String? {
        guard number > 0, number <= 0x7fff else { return nil }
        let letters = [10, 5, 0].map { (number >> $0) & 31 }
        guard letters.allSatisfy({ (1...26).contains($0) }) else { return nil }
        let abbreviation = String(decoding: letters.map { UInt8($0 + 64) }, as: UTF8.self)
        let manufacturers = ["APP": "Apple", "DEL": "Dell", "GSM": "LG", "SAM": "Samsung",
                             "GBT": "Gigabyte", "AUS": "ASUS", "ACR": "Acer", "LEN": "Lenovo",
                             "HWP": "HP", "BNQ": "BenQ", "VSC": "ViewSonic", "PHL": "Philips"]
        return manufacturers[abbreviation] ?? abbreviation
    }
}
