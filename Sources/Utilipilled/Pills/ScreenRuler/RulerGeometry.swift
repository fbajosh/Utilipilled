import Foundation

enum RulerUnit: String, CaseIterable, Identifiable {
    case points = "Points", pixels = "Physical pixels", metric = "Metric", imperial = "Imperial"
    var id: Self { self }

    func next(reverse: Bool = false) -> Self {
        let modes = Self.allCases
        let index = modes.firstIndex(of: self) ?? 0
        return modes[(index + (reverse ? modes.count - 1 : 1)) % modes.count]
    }
}

struct RulerCalibration: Codable, Equatable {
    enum Method: String, Codable { case diagonal, reference }
    let method: Method
    // The saved dimensions always use the display's unrotated orientation.
    let widthMM: Double
    let heightMM: Double
    let referenceInches: Double?

    init(method: Method, dimensions: CGSize, referenceInches: Double? = nil) {
        self.method = method
        widthMM = dimensions.width
        heightMM = dimensions.height
        self.referenceInches = referenceInches
    }

    var dimensions: CGSize { CGSize(width: widthMM, height: heightMM) }
}

struct RulerPreferences {
    let defaults: UserDefaults
    private let unitKey = "screenRuler.unit"
    private let calibrationKey = "screenRuler.calibrations"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var unit: RulerUnit {
        get { defaults.string(forKey: unitKey).flatMap(RulerUnit.init(rawValue:)) ?? .points }
        nonmutating set { defaults.set(newValue.rawValue, forKey: unitKey) }
    }

    private var calibrations: [String: RulerCalibration] {
        guard let data = defaults.data(forKey: calibrationKey) else { return [:] }
        return (try? JSONDecoder().decode([String: RulerCalibration].self, from: data)) ?? [:]
    }

    func calibration(for display: String) -> RulerCalibration? { calibrations[display] }

    func setCalibration(_ calibration: RulerCalibration?, for display: String) {
        var values = calibrations
        values[display] = calibration
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: calibrationKey) }
    }
}

struct RulerScale {
    let logical: CGSize
    let native: CGSize?
    let physicalMM: CGSize?

    struct Reading: Equatable {
        let horizontal: String
        let vertical: String
        let symbol: String
        var dimensions: String { horizontal + " × " + vertical + " " + symbol }
        var position: String { horizontal + ", " + vertical + " " + symbol }
    }

    func dimensions(_ rect: CGRect, unit: RulerUnit) -> Reading? {
        if unit == .pixels, let native, valid(logical), valid(native) {
            let xScale = native.width / logical.width
            let yScale = native.height / logical.height
            // Map both edges so adjacent selections share the same pixel boundary.
            return format(CGSize(width: (rect.maxX * xScale).rounded() - (rect.minX * xScale).rounded(),
                                 height: (rect.maxY * yScale).rounded() - (rect.minY * yScale).rounded()),
                          symbol: "px", precision: 0)
        }
        return measurement(CGSize(width: rect.width, height: rect.height), unit: unit)
    }

    func coordinates(_ point: CGPoint, unit: RulerUnit) -> Reading? {
        measurement(CGSize(width: point.x, height: point.y), unit: unit, grouping: .never)
    }

    private func measurement(_ size: CGSize, unit: RulerUnit,
                             grouping: FloatingPointFormatStyle<Double>.Configuration.Grouping = .automatic) -> Reading? {
        guard valid(logical), size.width.isFinite, size.height.isFinite else { return nil }
        switch unit {
        case .points: return format(size, symbol: "pt", precision: 0, grouping: grouping)
        case .pixels:
            guard let native, valid(native) else { return nil }
            return format(mapped(size, to: native), symbol: "px", precision: 0, grouping: grouping)
        case .metric, .imperial:
            guard let physicalMM, valid(physicalMM) else { return nil }
            let millimeters = mapped(size, to: physicalMM)
            if unit == .imperial {
                return format(divide(millimeters, by: 25.4), symbol: "in", precision: 2, grouping: grouping)
            }
            if max(millimeters.width, millimeters.height) >= 100 {
                return format(divide(millimeters, by: 10), symbol: "cm", precision: 2, grouping: grouping)
            }
            return format(millimeters, symbol: "mm", precision: 1, grouping: grouping)
        }
    }

    private func mapped(_ size: CGSize, to target: CGSize) -> CGSize {
        CGSize(width: size.width * target.width / logical.width, height: size.height * target.height / logical.height)
    }

    private func divide(_ size: CGSize, by divisor: CGFloat) -> CGSize {
        CGSize(width: size.width / divisor, height: size.height / divisor)
    }

    private func format(_ size: CGSize, symbol: String, precision: Int,
                        grouping: FloatingPointFormatStyle<Double>.Configuration.Grouping = .automatic) -> Reading {
        let locale = Locale.current
        func number(_ value: CGFloat) -> String {
            if grouping == .never {
                return Double(value).formatted(.number.grouping(.never).precision(.fractionLength(precision)))
            }
            return String(format: "%.*f", locale: locale, precision, Double(value))
        }
        return Reading(horizontal: number(size.width), vertical: number(size.height), symbol: symbol)
    }

    private func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    static func calibratedSize(diagonalInches: Double, aspect: CGSize) -> CGSize? {
        guard (1...400).contains(diagonalInches), aspect.width > 0, aspect.height > 0 else { return nil }
        let ratio = diagonalInches * 25.4 / hypot(aspect.width, aspect.height)
        return CGSize(width: aspect.width * ratio, height: aspect.height * ratio)
    }

    static func calibratedSize(referenceMM: Double, linePoints: CGFloat, logical: CGSize, aspect: CGSize) -> CGSize? {
        guard (1...1_000).contains(referenceMM), linePoints.isFinite, linePoints >= 10, linePoints <= logical.width,
              aspect.width > 0, aspect.height > 0 else { return nil }
        let width = logical.width * referenceMM / linePoints
        let height = width * aspect.height / aspect.width
        guard (20...8000).contains(width), (20...8000).contains(height) else { return nil }
        return CGSize(width: width, height: height)
    }

    static func reportedSize(_ size: CGSize, bounds: CGSize) -> CGSize? {
        guard (20...8000).contains(size.width), (20...8000).contains(size.height),
              bounds.width > 0, bounds.height > 0 else { return nil }
        // Core Graphics substitutes a 72 dpi estimate when EDID is missing.
        let xDPI = bounds.width * 25.4 / size.width
        let yDPI = bounds.height * 25.4 / size.height
        guard abs(xDPI - 72) > 0.6 || abs(yDPI - 72) > 0.6 else { return nil }
        let ratio = (size.width / size.height) / (bounds.width / bounds.height)
        guard (0.85...1.15).contains(ratio) else { return nil }
        return size
    }
}

struct RulerDrag {
    private enum Axis { case horizontal, vertical }

    private(set) var anchor: CGPoint
    private(set) var edge: CGPoint
    private var previous: CGPoint
    private var axis: Axis?
    private let bounds: CGRect

    init(start: CGPoint, bounds: CGRect) {
        let point = Self.clamp(start, in: bounds)
        anchor = point
        edge = point
        previous = point
        self.bounds = bounds
    }

    var rect: CGRect {
        CGRect(x: min(anchor.x, edge.x), y: min(anchor.y, edge.y),
               width: abs(anchor.x - edge.x), height: abs(anchor.y - edge.y))
    }

    mutating func update(_ point: CGPoint, move: Bool, constrain: Bool) {
        let now = Self.clamp(point, in: bounds)
        var dx = now.x - previous.x
        var dy = now.y - previous.y
        previous = now
        if constrain {
            if axis == nil, dx != 0 || dy != 0 { axis = abs(dx) >= abs(dy) ? .horizontal : .vertical }
            if axis == .horizontal { dy = 0 }
            if axis == .vertical { dx = 0 }
        } else {
            axis = nil
        }
        if move {
            let selection = rect
            dx = min(bounds.maxX - selection.maxX, max(bounds.minX - selection.minX, dx))
            dy = min(bounds.maxY - selection.maxY, max(bounds.minY - selection.minY, dy))
            anchor = CGPoint(x: anchor.x + dx, y: anchor.y + dy)
        }
        edge = Self.clamp(CGPoint(x: edge.x + dx, y: edge.y + dy), in: bounds)
    }

    static func clamp(_ point: CGPoint, in bounds: CGRect) -> CGPoint {
        CGPoint(x: min(bounds.maxX, max(bounds.minX, point.x)),
                y: min(bounds.maxY, max(bounds.minY, point.y)))
    }
}
