import AppKit
import Carbon

final class RulerOverlay {
    private let preferences: RulerPreferences
    private var windows: [CGDirectDisplayID: RulerOverlayWindow] = [:]
    private var displays: [CGDirectDisplayID: RulerDisplay] = [:]
    private var hover: (display: CGDirectDisplayID, point: CGPoint)?
    private var selectionDisplay: CGDirectDisplayID?
    private var drag: RulerDrag?
    private var frozen = false
    private var space = false
    private var keyboard: Any?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var previousApp: NSRunningApplication?
    private var cursorHidden = false
    var isVisible: Bool { !windows.isEmpty }

    init(preferences: RulerPreferences) { self.preferences = preferences }

    func begin() {
        guard windows.isEmpty else { return }
        let connected = RulerDisplay.connected()
        guard !connected.isEmpty else { NSSound.beep(); return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let mouse = NSEvent.mouseLocation
        let front = connected.first { $0.screen.frame.contains(mouse) } ?? connected[0]
        NSApp.activate(ignoringOtherApps: true)
        for display in connected {
            let window = RulerOverlayWindow(contentRect: display.screen.frame, styleMask: .borderless,
                                            backing: .buffered, defer: false, screen: display.screen)
            let view = RulerOverlayView(display: display.id, owner: self)
            window.contentView = view
            window.acceptsMouseMovedEvents = true
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            // A faint tint keeps the whole overlay hit-testable, including the clear space.
            window.backgroundColor = NSColor.black.withAlphaComponent(0.02)
            window.hasShadow = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            windows[display.id] = window
            displays[display.id] = display
            window.orderFrontRegardless()
        }
        if let window = windows[front.id], let view = window.contentView as? RulerOverlayView {
            window.makeKeyAndOrderFront(nil)
            point(view.convert(window.convertPoint(fromScreen: mouse), from: nil), on: front.id)
        }
        NSCursor.hide()
        cursorHidden = true
        keyboard = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return self.handleKey(event) ? nil : event
        }
        let center = NotificationCenter.default
        observers = [NSApplication.didResignActiveNotification, NSApplication.didChangeScreenParametersNotification].map { name in
            center.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
                self?.dismiss(restoreFocus: false)
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification].map { name in
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.dismiss(restoreFocus: false)
            }
        }
    }

    func dismiss(restoreFocus: Bool = true) {
        if let keyboard { NSEvent.removeMonitor(keyboard) }
        keyboard = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        for window in windows.values { window.orderOut(nil); window.close() }
        windows.removeAll()
        displays.removeAll()
        hover = nil
        selectionDisplay = nil
        drag = nil
        frozen = false
        space = false
        if cursorHidden { NSCursor.unhide(); cursorHidden = false }
        let previous = previousApp
        previousApp = nil
        if restoreFocus, NSApp.isActive, let previous,
           previous.processIdentifier != ProcessInfo.processInfo.processIdentifier, !previous.isTerminated {
            previous.activate(options: [])
        }
    }

    func point(_ point: CGPoint, on display: CGDirectDisplayID) {
        guard drag == nil || frozen, let screen = displays[display] else { return }
        hover = (display, RulerDrag.clamp(point, in: CGRect(origin: .zero, size: screen.logical)))
        redraw()
    }

    func startDrag(_ point: CGPoint, on display: CGDirectDisplayID) {
        guard let screen = displays[display] else { return }
        let drag = RulerDrag(start: point, bounds: CGRect(origin: .zero, size: screen.logical))
        self.drag = drag
        hover = (display, drag.edge)
        selectionDisplay = display
        frozen = false
        redraw()
    }

    func trackDrag(_ point: CGPoint, on display: CGDirectDisplayID, constrain: Bool) {
        guard !frozen, selectionDisplay == display, var drag else { return }
        drag.update(point, move: space, constrain: constrain)
        self.drag = drag
        if let screen = displays[display] {
            hover = (display, RulerDrag.clamp(point, in: CGRect(origin: .zero, size: screen.logical)))
        }
        redraw()
    }

    func finishDrag(_ point: CGPoint, on display: CGDirectDisplayID, constrain: Bool) {
        trackDrag(point, on: display, constrain: constrain)
        guard let rect = drag?.rect, !rect.isEmpty else {
            drag = nil
            selectionDisplay = nil
            redraw()
            return
        }
        frozen = true
        redraw()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let down = event.type == .keyDown
        switch Int(event.keyCode) {
        case kVK_Escape:
            if down { dismiss() }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if down && !event.isARepeat { copySelection() }
        case kVK_Tab:
            if down && !event.isARepeat {
                preferences.unit = preferences.unit.next(reverse: event.modifierFlags.contains(.shift))
                redraw()
            }
        case kVK_Space:
            space = down
        default:
            return false
        }
        return true
    }

    private func copySelection() {
        guard frozen, let displayID = selectionDisplay, let display = displays[displayID], let rect = drag?.rect,
              let reading = scale(for: display).dimensions(rect, unit: preferences.unit) else {
            NSSound.beep()
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(markEstimate(reading.dimensions, on: display), forType: .string) { dismiss() }
        else { NSSound.beep() }
    }

    private func scale(for display: RulerDisplay) -> RulerScale {
        display.scale(calibration: preferences.calibration(for: display.key))
    }

    private func markEstimate(_ text: String, on display: RulerDisplay) -> String {
        let unit = preferences.unit
        return (unit == .metric || unit == .imperial) && preferences.calibration(for: display.key) == nil
            ? "≈ " + text : text
    }

    struct Appearance {
        let pointer: CGPoint?
        let selection: CGRect?
        let labelPoint: CGPoint?
        let readout: String?
        let instruction: String?
    }

    func appearance(for id: CGDirectDisplayID) -> Appearance {
        let pointer = hover.flatMap { $0.display == id ? $0.point : nil }
        guard let display = displays[id] else {
            return Appearance(pointer: pointer, selection: nil, labelPoint: nil, readout: nil, instruction: nil)
        }
        let unit = preferences.unit
        if selectionDisplay == id, let drag {
            let reading = scale(for: display).dimensions(drag.rect, unit: unit)
            let text = reading.map { markEstimate($0.dimensions, on: display) }
            let hint = text == nil ? unavailableHint(unit) : (frozen ? "Return to copy   ·   Tab for units" : nil)
            return Appearance(pointer: pointer, selection: drag.rect, labelPoint: drag.edge,
                              readout: text ?? "Measurement unavailable", instruction: hint)
        }
        if let pointer, selectionDisplay == nil {
            let reading = scale(for: display).coordinates(pointer, unit: unit)
            let text = reading.map { markEstimate("X \($0.horizontal)   Y \($0.vertical) \($0.symbol)", on: display) }
            return Appearance(pointer: pointer, selection: nil, labelPoint: pointer,
                              readout: text ?? "Measurement unavailable", instruction: text == nil ? unavailableHint(unit) : nil)
        }
        return Appearance(pointer: pointer, selection: nil, labelPoint: nil, readout: nil, instruction: nil)
    }

    private func unavailableHint(_ unit: RulerUnit) -> String {
        unit == .pixels ? "Native resolution unavailable   ·   Tab for units" : "Calibrate this display   ·   Tab for units"
    }

    private func redraw() {
        for window in windows.values { (window.contentView as? RulerOverlayView)?.refresh() }
    }

    deinit { dismiss(restoreFocus: false) }
}

private final class RulerOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class RulerOverlayView: NSView {
    let display: CGDirectDisplayID
    private weak var owner: RulerOverlay?
    private var cursorTracking: NSTrackingArea?
    private var previousInk = CGRect.null

    init(display: CGDirectDisplayID, owner: RulerOverlay) {
        self.display = display
        self.owner = owner
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTracking { removeTrackingArea(cursorTracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        cursorTracking = tracking
    }

    private func local(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseEntered(with event: NSEvent) { owner?.point(local(event), on: display) }
    override func mouseMoved(with event: NSEvent) { owner?.point(local(event), on: display) }
    override func mouseDown(with event: NSEvent) { owner?.startDrag(local(event), on: display) }
    override func mouseDragged(with event: NSEvent) {
        owner?.trackDrag(local(event), on: display, constrain: event.modifierFlags.contains(.shift))
    }
    override func mouseUp(with event: NSEvent) {
        owner?.finishDrag(local(event), on: display, constrain: event.modifierFlags.contains(.shift))
    }

    func refresh() {
        guard let look = owner?.appearance(for: display) else { return }
        var ink = look.selection.map { $0.insetBy(dx: -3, dy: -3) } ?? .null
        if let pointer = look.pointer {
            ink = ink.union(CGRect(x: pointer.x - 14, y: pointer.y - 14, width: 28, height: 28))
        }
        if let point = look.labelPoint, look.readout != nil {
            ink = ink.union(CGRect(x: point.x - 340, y: point.y - 65, width: 680, height: 130))
        }
        let dirty = ink.union(previousInk).intersection(bounds)
        previousInk = ink
        if !dirty.isNull && !dirty.isEmpty { setNeedsDisplay(dirty) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let look = owner?.appearance(for: display) else { return }
        let accent = NSColor.controlAccentColor
        if let selection = look.selection {
            accent.withAlphaComponent(0.12).setFill()
            NSBezierPath(rect: selection).fill()
            let outline = NSBezierPath(rect: selection)
            outline.lineWidth = 2.5
            NSColor.black.withAlphaComponent(0.75).setStroke()
            outline.stroke()
            outline.lineWidth = 1
            accent.setStroke()
            outline.stroke()
        }
        if let pointer = look.pointer { drawCrosshair(at: pointer, accent: accent) }
        if let point = look.labelPoint, let readout = look.readout {
            drawLabel(readout, instruction: look.instruction, near: point)
        }
    }

    private func drawCrosshair(at point: CGPoint, accent: NSColor) {
        let path = NSBezierPath()
        for offset in [CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 0, y: -1)] {
            path.move(to: CGPoint(x: point.x + offset.x * 3, y: point.y + offset.y * 3))
            path.line(to: CGPoint(x: point.x + offset.x * 12, y: point.y + offset.y * 12))
        }
        path.lineWidth = 3
        NSColor.black.withAlphaComponent(0.75).setStroke()
        path.stroke()
        path.lineWidth = 1
        NSColor.white.setStroke()
        path.stroke()
        accent.setFill()
        NSBezierPath(ovalIn: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3)).fill()
    }

    private func drawLabel(_ readout: String, instruction: String?, near point: CGPoint) {
        let primary: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let secondary: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.white.withAlphaComponent(0.87)
        ]
        let text = readout as NSString
        let hint = instruction.map { $0 as NSString }
        let textSize = text.size(withAttributes: primary)
        let hintSize = hint?.size(withAttributes: secondary) ?? .zero
        let padding: CGFloat = 7
        let width = ceil(max(textSize.width, hintSize.width)) + padding * 2
        let height = ceil(textSize.height + hintSize.height) + padding * 2 + (hint == nil ? 0 : 2)
        let x = point.x + 16 + width <= bounds.maxX ? point.x + 16 : point.x - width - 16
        let y = point.y + 12 + height <= bounds.maxY ? point.y + 12 : point.y - height - 12
        let bubble = CGRect(x: max(bounds.minX + 2, min(bounds.maxX - width - 2, x)),
                            y: max(bounds.minY + 2, min(bounds.maxY - height - 2, y)),
                            width: width, height: height)
        NSColor.black.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).fill()
        text.draw(at: CGPoint(x: bubble.minX + padding, y: bubble.minY + padding), withAttributes: primary)
        hint?.draw(at: CGPoint(x: bubble.minX + padding, y: bubble.minY + padding + textSize.height + 2),
                   withAttributes: secondary)
    }
}
