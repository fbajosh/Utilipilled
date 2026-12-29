import AppKit
import SwiftUI

final class BatchPlease: NSObject, NSWindowDelegate, NSMenuDelegate {
    let menu = NSMenu()
    private let model = BatchRenameModel()
    private var window: NSWindow?
    private var mediaWindow: NSWindow?
    private var media: MediaBatchModel?
    var isBusy: Bool { model.busy || media?.busy == true }

    override init() {
        super.init()
        let rename = menu.addItem(withTitle: "Rename…", action: #selector(openRename), keyEquivalent: "")
        rename.target = self
        for (index, operation) in MediaOperation.allCases.enumerated() {
            let entry = menu.addItem(withTitle: operation.rawValue + "…", action: #selector(openMedia(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
        }
        menu.autoenablesItems = false
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for entry in menu.items { entry.isEnabled = !isBusy }
    }

    @objc private func openRename() {
        guard !isBusy else { return }
        DispatchQueue.main.async { [weak self] in self?.showRename() }
    }

    private func showRename() {
        guard !isBusy else { return }
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        do {
            let urls = try FinderContext.selection()
            model.load(try model.engine.items(at: urls))
            mediaWindow?.close()
            let content = BatchRenameView(model: model) { [weak self] in self?.window?.close() }
            let panel = NSWindow(contentViewController: NSHostingController(rootView: content))
            panel.title = "Batch Rename"
            panel.styleMask = [.titled, .closable, .resizable]
            panel.setContentSize(NSSize(width: 760, height: 460))
            panel.contentMinSize = NSSize(width: 680, height: 360)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            window = panel
            panel.center()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } catch {
            let alert = NSAlert(error: error)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func openMedia(_ entry: NSMenuItem) {
        guard !isBusy else { return }
        let operation = MediaOperation.allCases[entry.tag]
        DispatchQueue.main.async { [weak self] in self?.showMedia(operation) }
    }

    private func showMedia(_ operation: MediaOperation) {
        guard !isBusy else { return }
        do {
            let urls = try FinderContext.selection()
            window?.close()
            mediaWindow?.close()
            let model = MediaBatchModel(operation: operation, urls: urls)
            let content = MediaBatchView(model: model) { [weak self] in self?.mediaWindow?.close() }
            let panel = NSWindow(contentViewController: NSHostingController(rootView: content))
            panel.title = "Batch " + operation.rawValue
            panel.styleMask = [.titled, .closable, .resizable]
            panel.setContentSize(NSSize(width: 920, height: 520))
            panel.contentMinSize = NSSize(width: 780, height: 400)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            media = model
            mediaWindow = panel
            panel.center()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } catch {
            let alert = NSAlert(error: error)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender === mediaWindow ? media?.busy != true : !model.busy
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === mediaWindow {
            mediaWindow = nil
            media = nil
        } else {
            model.load([])
            window = nil
        }
    }

}

private enum RenameAction: String, CaseIterable {
    case replace = "Replace text", add = "Add text", format = "Format"
}

private final class BatchRenameModel: ObservableObject {
    let engine = RenameEngine()
    private let queue = DispatchQueue(label: "Utilipilled.batch-rename", qos: .userInitiated)
    private var items: [RenameItem] = []
    private var undo: [RenameEntry] = []
    private var pendingPreview: DispatchWorkItem?
    private var revision = 0
    private var batchDate = Date()

    @Published var action = RenameAction.replace { didSet { updatePreview() } }
    @Published var match = RenameMatch.literal { didSet { updatePreview() } }
    @Published var find = "" { didSet { updatePreview() } }
    @Published var replacement = "" { didSet { updatePreview() } }
    @Published var addedText = "" { didSet { updatePreview() } }
    @Published var customName = "" { didSet { updatePreview() } }
    @Published var format = RenameFormat.index { didSet { updatePreview() } }
    @Published var start = "1" { didSet { updatePreview() } }
    @Published var before = false { didSet { updatePreview() } }
    @Published var caseSensitive = false { didSet { updatePreview() } }
    @Published var includeExtensions = false { didSet { updatePreview() } }
    @Published var numberDuplicates = false { didSet { updatePreview() } }
    @Published private(set) var entries: [RenameEntry] = []
    @Published private(set) var busy = false
    @Published private(set) var previewing = false
    @Published private(set) var issue: String?
    @Published private(set) var result: String?

    var affected: Int { entries.lazy.filter(\.changed).count }
    var canApply: Bool { !busy && !previewing && issue == nil && affected > 0 }
    var canUndo: Bool { !busy && !undo.isEmpty }

    func load(_ items: [RenameItem]) {
        self.items = items
        batchDate = Date()
        result = nil
        updatePreview()
    }

    private func updatePreview() {
        pendingPreview?.cancel()
        revision += 1
        let token = revision
        let items = self.items
        let date = batchDate
        let engine = self.engine
        let operation: RenameOperation
        switch action {
        case .replace: operation = .replace(find: find, replacement: replacement, match: match, caseSensitive: caseSensitive)
        case .add: operation = .add(addedText, before: before)
        case .format: operation = .format(customName, style: format, before: before, start: Int(start) ?? -1)
        }
        let options = RenameOptions(operation: operation, includeExtensions: includeExtensions,
                                    numberDuplicates: numberDuplicates)
        previewing = true
        let work = DispatchWorkItem { [weak self] in
            var rows = items.map { RenameEntry(source: $0, destination: $0.url) }
            var errorText: String?
            do {
                rows = try engine.preview(items, options: options, date: date)
                try engine.validate(rows)
            } catch { errorText = error.localizedDescription }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == token else { return }
                self.entries = rows
                self.issue = errorText
                self.previewing = false
            }
        }
        pendingPreview = work
        queue.asyncAfter(deadline: .now() + .milliseconds(40), execute: work)
    }

    func apply() {
        guard canApply else { return }
        perform(entries, undoing: false)
    }

    func undoLast() {
        guard canUndo else { return }
        perform(undo, undoing: true)
    }

    private func perform(_ entries: [RenameEntry], undoing: Bool) {
        busy = true
        result = nil
        let engine = self.engine
        queue.async { [weak self] in
            let outcome = Result { try engine.execute(entries) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch outcome {
                case let .success(inverse):
                    self.undo = undoing ? [] : inverse
                    self.result = undoing ? "Restored \(inverse.count) original names." : "Renamed \(inverse.count) items."
                    self.items = []
                    self.updatePreview()
                case let .failure(error):
                    self.result = error.localizedDescription
                }
                self.busy = false
            }
        }
    }
}

private struct BatchRenameView: View {
    @ObservedObject var model: BatchRenameModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Rename rule").font(.headline)
                    Picker("Operation", selection: $model.action) {
                        ForEach(RenameAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    switch model.action {
                    case .replace:
                        Picker("Match", selection: $model.match) {
                            ForEach(RenameMatch.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        field("Find", text: $model.find)
                        field("Replace with", text: $model.replacement)
                        Toggle("Case-sensitive", isOn: $model.caseSensitive)
                        if model.match != .literal {
                            Text(model.match == .wildcard ? "* matches any text, ? matches one character. Use $1, $2 to reuse matches."
                                 : "Use $1, $2 to reuse capture groups.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    case .add:
                        field("Text to add", text: $model.addedText)
                        placement(before: "Before name", after: "After name")
                    case .format:
                        Picker("Name format", selection: $model.format) {
                            ForEach(RenameFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        field("Custom name", text: $model.customName)
                        if model.format != .date { field("Start at", text: $model.start) }
                        placement(before: "Before custom name", after: "After custom name")
                    }
                    Toggle("Include file extensions", isOn: $model.includeExtensions)
                    Toggle("Number duplicate names", isOn: $model.numberDuplicates)
                    Spacer(minLength: 0)
                }
                .frame(width: 220, alignment: .leading)
                .disabled(model.busy)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview").font(.headline)
                    if model.entries.isEmpty {
                        Text(model.result == nil ? "Select files or folders in Finder, then reopen Batch Rename." : "Select another batch in Finder to continue.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        Table(model.entries) {
                            TableColumn("Original name") { entry in
                                Text(entry.source.url.lastPathComponent).lineLimit(1).help(entry.source.url.path)
                            }
                            TableColumn("New name") { entry in
                                Text(entry.destination.lastPathComponent)
                                    .foregroundStyle(entry.changed ? Color.primary : Color.secondary)
                                    .lineLimit(1).help(entry.destination.path)
                            }
                        }
                    }
                    Text("\(model.affected) of \(model.entries.count) items will be renamed")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let text = model.issue ?? model.result {
                ScrollView {
                    Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 74)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(model.issue == nil ? Color.primary : Color.red)
                .font(.callout)
            }
            Divider()
            HStack {
                Button("Undo last rename", action: model.undoLast).disabled(!model.canUndo)
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel("Renaming") }
                Spacer()
                Button(model.result == nil ? "Cancel" : "Close", action: close)
                    .keyboardShortcut(.cancelAction).disabled(model.busy)
                Button("Rename", action: model.apply)
                    .keyboardShortcut(.defaultAction).disabled(!model.canApply)
            }
        }
        .padding(20)
        .frame(minWidth: 680, minHeight: 360)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout)
            TextField(label, text: text).labelsHidden()
        }
    }

    private func placement(before: String, after: String) -> some View {
        Picker("Position", selection: $model.before) {
            Text(before).tag(true)
            Text(after).tag(false)
        }
    }
}
