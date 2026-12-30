import AppKit
import SwiftUI

final class RulerCalibrationModel: ObservableObject {
    enum Choice: String, CaseIterable {
        case automatic = "Automatic", manual = "Manual diagonal", reference = "Reference line"
    }

    enum LengthUnit: String, CaseIterable { case mm, inches = "in" }

    let displays: [RulerDisplay]
    private let preferences: RulerPreferences
    @Published var selectedID: CGDirectDisplayID
    @Published var choice: Choice = .automatic
    @Published var diagonal = ""
    @Published var referenceLength = "85.6"
    @Published var referenceUnit: LengthUnit = .mm
    @Published var linePoints: Double = 240
    @Published private(set) var error: String?
    @Published private(set) var saved = false

    init(displays: [RulerDisplay], selectedID: CGDirectDisplayID, preferences: RulerPreferences) {
        self.displays = displays
        self.selectedID = selectedID
        self.preferences = preferences
        load()
    }

    var display: RulerDisplay? { displays.first { $0.id == selectedID } }
    var physical: CGSize? { display.map { $0.scale(calibration: preferences.calibration(for: $0.key)) }?.physicalMM }
    var density: CGSize? {
        guard let display else { return nil }
        return display.pixelsPerInch(calibration: preferences.calibration(for: display.key))
    }

    var maximumLine: Double { min(520, max(40, Double(display?.screen.visibleFrame.width ?? 500) - 74)) }

    func load() {
        saved = false
        error = nil
        linePoints = min(240, maximumLine)
        guard let display, let calibration = preferences.calibration(for: display.key) else {
            choice = .automatic
            diagonal = ""
            return
        }
        switch calibration.method {
        case .diagonal:
            choice = .manual
            diagonal = calibration.referenceInches.map { String(format: "%.2f", locale: .current, $0) } ?? ""
        case .reference:
            choice = .reference
            if let width = display.scale(calibration: calibration).physicalMM?.width,
               let length = number(referenceLength), width > 0 {
                let millimeters = referenceUnit == .mm ? length : length * 25.4
                linePoints = min(maximumLine, max(10, Double(display.logical.width) * millimeters / width))
            }
        }
    }

    func reset() {
        guard let display else { return }
        preferences.setCalibration(nil, for: display.key)
        load()
        saved = true
    }

    func save() {
        guard let display else { return }
        let calibration: RulerCalibration?
        switch choice {
        case .automatic: calibration = nil
        case .manual:
            guard let inches = number(diagonal),
                  let size = RulerScale.calibratedSize(diagonalInches: inches, aspect: display.aspect) else {
                error = "Enter a display diagonal from 1 to 400 inches."
                return
            }
            calibration = display.store(size, method: .diagonal, inches: inches)
        case .reference:
            guard let length = number(referenceLength),
                  let size = RulerScale.calibratedSize(referenceMM: referenceUnit == .mm ? length : length * 25.4,
                                                       linePoints: linePoints, logical: display.logical, aspect: display.aspect) else {
                error = "Enter a known length and adjust the line to a realistic size for this display."
                return
            }
            calibration = display.store(size, method: .reference)
        }
        preferences.setCalibration(calibration, for: display.key)
        error = nil
        saved = true
    }

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }
}

struct RulerCalibrationView: View {
    @ObservedObject var model: RulerCalibrationModel
    var moveWindow: (RulerDisplay) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Display", selection: $model.selectedID) {
                    ForEach(model.displays) { Text($0.name).tag($0.id) }
                }
                .onChange(of: model.selectedID) { _ in
                    model.load()
                    if let display = model.display { moveWindow(display) }
                }

                if let display = model.display {
                    let physical = model.physical
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                        info("Display", display.manufacturer.map { manufacturer in
                            display.model.map { "\(manufacturer) · Model \($0)" } ?? manufacturer
                        } ?? display.name)
                        info("Logical resolution", pair(display.logical, unit: "pt"))
                        info("Backing resolution", pair(display.backing, unit: "px") + " · \(display.screen.backingScaleFactor.formatted())×")
                        info("Native resolution", display.native.map { pair($0, unit: "px") } ?? "Unavailable")
                        info("Physical size", physical.map(physicalSize) ?? "Calibration required")
                        info("Diagonal", physical.map(physicalDiagonal) ?? "Unavailable")
                        info("Physical density", model.density.map { pair($0, unit: "ppi", precision: 1) } ?? "Unavailable")
                    }
                    .font(.callout)
                }

                Divider()

                Picker("Calibration", selection: $model.choice) {
                    ForEach(RulerCalibrationModel.Choice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)

                switch model.choice {
                case .automatic:
                    Text(model.display?.reportedMM != nil ? "Uses the display’s reported physical size. For precise measurements, check it against a known length."
                         : "macOS did not report a reliable physical size for this display. Choose manual diagonal or reference line.")
                        .foregroundStyle(.secondary)
                case .manual:
                    TextField("Display diagonal in inches", text: $model.diagonal)
                    Text("Use the diagonal of the active image area.").font(.caption).foregroundStyle(.secondary)
                case .reference:
                    HStack {
                        TextField("Known length", text: $model.referenceLength)
                        Picker("Unit", selection: $model.referenceUnit) {
                            ForEach(RulerCalibrationModel.LengthUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden()
                    }
                    Text("Hold an object of known length against the display and adjust the line to match.")
                        .font(.caption).foregroundStyle(.secondary)
                    GeometryReader { geometry in
                        let maxPoints = min(model.maximumLine, geometry.size.width - 10)
                        let width = min(model.linePoints, maxPoints)
                        Path { path in
                            let y: CGFloat = 22
                            path.move(to: CGPoint(x: 5, y: y))
                            path.addLine(to: CGPoint(x: 5 + width, y: y))
                            for x in [CGFloat(5), 5 + width] {
                                path.move(to: CGPoint(x: x, y: y - 9))
                                path.addLine(to: CGPoint(x: x, y: y + 9))
                            }
                        }
                        .stroke(Color.accentColor, lineWidth: 1.5)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            model.linePoints = max(10, min(maxPoints, drag.location.x - 5))
                        })
                        .accessibilityHidden(true)
                        .onAppear { model.linePoints = max(10, width) }
                        .onChange(of: maxPoints) { maximum in model.linePoints = max(10, min(maximum, model.linePoints)) }
                    }
                    .frame(height: 44)
                    Slider(value: $model.linePoints, in: 10...model.maximumLine, step: 0.5) { Text("Reference line length") }
                }
                if let error = model.error { Text(error).foregroundStyle(.red) }
                HStack {
                    Button("Reset to automatic", action: model.reset)
                    Spacer()
                    if model.saved { Text("Calibration saved").foregroundStyle(.secondary) }
                    Button("Save calibration", action: model.save).keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func info(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
    }

    private func pair(_ size: CGSize, unit: String, precision: Int = 0) -> String {
        let width = number(size.width, precision: precision)
        let height = number(size.height, precision: precision)
        return "\(width) × \(height) \(unit)"
    }

    private func physicalSize(_ millimeters: CGSize) -> String {
        let inches = CGSize(width: millimeters.width / 25.4, height: millimeters.height / 25.4)
        return pair(millimeters, unit: "mm", precision: 1) + " · " + pair(inches, unit: "in", precision: 2)
    }

    private func physicalDiagonal(_ millimeters: CGSize) -> String {
        let diagonal = hypot(millimeters.width, millimeters.height)
        return "\(number(diagonal, precision: 1)) mm · \(number(diagonal / 25.4, precision: 2)) in"
    }

    private func number(_ value: CGFloat, precision: Int) -> String {
        String(format: "%.*f", locale: .current, precision, Double(value))
    }
}
