import AppKit

/// AppKit presents the tooltip. Check the live pointer before supplying it and
/// withdraw the tooltip region if AppKit misses an exit from the status item.
final class StatusItemTooltip: NSObject, NSViewToolTipOwner {
    var text = ""

    private weak var button: NSStatusBarButton?
    private var tag: NSView.ToolTipTag?
    private var registeredBounds = CGRect.null
    private var trackingTimer: Timer?

    init(button: NSStatusBarButton) {
        self.button = button
        super.init()
        button.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateRegion),
                                               name: NSView.frameDidChangeNotification, object: button)
        updateRegion()
    }

    @objc private func updateRegion() {
        guard let button, button.bounds != registeredBounds else { return }
        removeRegion()
        registeredBounds = button.bounds
        if !registeredBounds.isEmpty {
            tag = button.addToolTip(registeredBounds, owner: self, userData: nil)
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData: UnsafeMutableRawPointer?) -> String {
        guard tag == self.tag, pointerIsOverButton, !text.isEmpty else { return "" }
        if trackingTimer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self, !self.pointerIsOverButton else { return }
                self.removeRegion()
                self.updateRegion()
            }
            RunLoop.main.add(timer, forMode: .common)
            trackingTimer = timer
        }
        return text
    }

    private var pointerIsOverButton: Bool {
        guard let button, let window = button.window, window.isVisible, !button.isHiddenOrHasHiddenAncestor else {
            return false
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return button.visibleRect.contains(button.convert(windowPoint, from: nil))
    }

    private func removeRegion() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        if let tag { button?.removeToolTip(tag) }
        tag = nil
        registeredBounds = .null
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        removeRegion()
    }
}
