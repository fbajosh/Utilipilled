import AppKit
import UniformTypeIdentifiers

final class ClipboardSaveMenu: NSObject, NSMenuDelegate {
    private enum Destination { case quickDefault, quickFolder(URL), savePanel }
    let menu = NSMenu()
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "Utilipilled.clipboard-save", qos: .userInitiated)
    private var confirmation: NSPanel?
    private(set) var busy = false
    private var finderSaveItem: NSMenuItem!
    private var openLocationItem: NSMenuItem!
    private let locationKey = "skibidiClipboard.saveDirectory"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        menu.addItem(withTitle: "Quick save to default location", action: #selector(quickSave), keyEquivalent: "").target = self
        finderSaveItem = menu.addItem(withTitle: "Quick save to Finder location", action: #selector(quickSaveToFinder), keyEquivalent: "")
        finderSaveItem.target = self
        finderSaveItem.isHidden = true
        menu.addItem(withTitle: "Save as…", action: #selector(saveAs), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Set default location…", action: #selector(setLocation), keyEquivalent: "").target = self
        openLocationItem = menu.addItem(withTitle: "Open default location", action: #selector(openLocation), keyEquivalent: "")
        openLocationItem.target = self
    }

    private var location: URL? {
        defaults.string(forKey: locationKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func updateContext(frontmostBundleID: String?) {
        finderSaveItem.isHidden = frontmostBundleID != FinderContext.bundleIdentifier
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for entry in menu.items { entry.isEnabled = !busy }
        openLocationItem.isEnabled = !busy && location != nil
    }

    @objc private func quickSave() { prepare(.quickDefault) }
    @objc private func saveAs() { prepare(.savePanel) }

    @objc private func quickSaveToFinder() {
        guard !busy, !finderSaveItem.isHidden else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.busy else { return }
            do { self.prepare(.quickFolder(try FinderContext.visibleDirectory())) }
            catch { self.present(error) }
        }
    }

    @objc private func openLocation() {
        guard let location, !busy else { return }
        DispatchQueue.main.async { [weak self] in
            guard (try? location.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  NSWorkspace.shared.open(location) else {
                self?.present(FileOperationError("The default clipboard folder is unavailable. Choose a new location."),
                              title: "Default location could not be opened")
                return
            }
        }
    }

    @objc private func setLocation() {
        guard !busy else { return }
        DispatchQueue.main.async { [weak self] in _ = self?.pickLocation() }
    }

    private func pickLocation() -> URL? {
        let picker = NSOpenPanel()
        picker.title = "Clipboard Save Location"
        picker.prompt = "Set Location"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = location
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let destination = picker.url else { return nil }
        defaults.set(destination.path, forKey: locationKey)
        return destination
    }

    private func prepare(_ destination: Destination) {
        guard !busy else { return }
        busy = true
        queue.async { [weak self] in
            let snapshot = Result { try ClipboardFile.read(from: .general) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch snapshot {
                case .failure(let error):
                    self.busy = false
                    self.present(error)
                case .success(let file):
                    self.chooseDestination(file, destination: destination)
                }
            }
        }
    }

    static func filename(at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.timeZone = timeZone
        stamp.dateFormat = "yyMMddHHmmss"
        return "clipboard_" + stamp.string(from: date)
    }

    private func chooseDestination(_ file: ClipboardFile, destination: Destination) {
        let filename = Self.filename()
        switch destination {
        case .quickDefault:
            guard let folder = location ?? pickLocation() else { busy = false; return }
            quickWrite(file, filename: filename, folder: folder)
        case .quickFolder(let folder):
            quickWrite(file, filename: filename, folder: folder)
        case .savePanel:
            let panel = NSSavePanel()
            panel.title = "Save Clipboard"
            panel.canCreateDirectories = true
            panel.directoryURL = location
            panel.isExtensionHidden = false
            panel.nameFieldStringValue = filename + "." + file.detected.rawValue
            panel.allowedContentTypes = file.formats.map(\.type)
            panel.allowsOtherFileTypes = false
            let format = ClipboardFormatPicker(formats: file.formats, initial: file.detected, panel: panel)
            panel.accessoryView = format.view
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, var destination = panel.url else { busy = false; return }
            let chosen: ClipboardFormat
            if let manual = ClipboardFormat.from(destination.pathExtension), file.formats.contains(manual) {
                chosen = manual
            } else {
                chosen = format.selected
                destination.appendPathExtension(chosen.rawValue)
            }
            write(file, as: chosen, to: destination, automaticSuffix: false)
        }
    }

    private func quickWrite(_ file: ClipboardFile, filename: String, folder: URL) {
        let url = folder.appendingPathComponent(filename).appendingPathExtension(file.detected.rawValue)
        write(file, as: file.detected, to: url, automaticSuffix: true)
    }

    private func write(_ file: ClipboardFile, as format: ClipboardFormat, to url: URL, automaticSuffix: Bool) {
        queue.async { [weak self] in
            let result = Result {
                try OutputFiles.staging(in: url.deletingLastPathComponent()) { stage in
                    let temporary = stage.appendingPathComponent(url.lastPathComponent)
                    try file.data(for: format).write(to: temporary, options: .withoutOverwriting)
                    return try OutputFiles.publish(temporary, preferred: url, automaticSuffix: automaticSuffix)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                switch result {
                case .success(let saved): self.showConfirmation(saved)
                case .failure(let error): self.present(error)
                }
            }
        }
    }

    private func present(_ error: Error, title: String = "Clipboard could not be saved") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func showConfirmation(_ url: URL) {
        confirmation?.orderOut(nil)
        guard let screen = NSScreen.main else { return }
        let title = NSTextField(labelWithString: "Saved " + url.lastPathComponent)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let location = NSTextField(labelWithString: url.deletingLastPathComponent().path)
        location.textColor = .secondaryLabelColor
        location.font = .systemFont(ofSize: 11)
        for label in [title, location] {
            label.lineBreakMode = .byTruncatingMiddle
            label.maximumNumberOfLines = 1
        }
        let frame = screen.visibleFrame
        let width = min(420, frame.width - 24)
        let panel = NSPanel(contentRect: NSRect(x: frame.maxX - width - 12, y: frame.maxY - 76, width: width, height: 64),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        let stack = NSStackView(views: [title, location])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            title.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            location.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor)
        ])
        panel.contentView = background
        confirmation = panel
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: title.stringValue + ", " + location.stringValue,
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak panel] in
            guard let self, self.confirmation === panel else { return }
            panel?.orderOut(nil)
            self.confirmation = nil
        }
    }
}

private final class ClipboardFormatPicker: NSObject {
    let view: NSStackView
    private let button = NSPopUpButton()
    private let formats: [ClipboardFormat]
    private weak var panel: NSSavePanel?

    var selected: ClipboardFormat { formats[max(0, button.indexOfSelectedItem)] }

    init(formats: [ClipboardFormat], initial: ClipboardFormat, panel: NSSavePanel) {
        self.formats = formats
        self.panel = panel
        view = NSStackView(views: [NSTextField(labelWithString: "Format"), button])
        super.init()
        view.orientation = .horizontal
        view.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        button.addItems(withTitles: formats.map { "." + $0.rawValue })
        button.selectItem(at: formats.firstIndex(of: initial) ?? 0)
        button.target = self
        button.action = #selector(updateName)
    }

    @objc private func updateName() {
        guard let panel else { return }
        let existing = panel.nameFieldStringValue as NSString
        let stem = ClipboardFormat.from(existing.pathExtension) == nil ? existing as String : existing.deletingPathExtension
        panel.nameFieldStringValue = stem + "." + selected.rawValue
    }
}
