import AppKit
import SwiftUI

final class MediaBatchModel: ObservableObject {
    let operation: MediaOperation
    private let queue = DispatchQueue(label: "Utilipilled.media-batch", qos: .userInitiated)
    private let urls: [URL]
    private var inputs: [MediaInput] = []
    private var engine: MediaBatch?
    private var revision = 0
    private var pendingPlan: DispatchWorkItem?
    private var cancellation: MediaCancellation?

    @Published var settings = MediaSettings() { didSet { refreshPlan() } }
    @Published private(set) var jobs: [MediaJob] = []
    @Published private(set) var results: [URL: MediaResult] = [:]
    @Published private(set) var busy = false
    @Published private(set) var checking = true
    @Published private(set) var issue: String?
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var activeFile: String?
    @Published private(set) var finished = false

    init(operation: MediaOperation, urls: [URL]) {
        self.operation = operation
        self.urls = urls
        queue.async { [weak self] in
            let inputs = Set(urls).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }.map(MediaInput.init)
            let engines = MediaEngines()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inputs = inputs
                self.engine = MediaBatch(engines: engines)
                for kind in MediaKind.allCases {
                    let formats = engines.formats(for: kind)
                    if let initial = formats.first, !formats.contains(self.settings.targets[kind] ?? initial) {
                        self.settings.targets[kind] = initial
                    }
                }
                self.refreshPlan()
            }
        }
    }

    var kinds: Set<MediaKind> { Set(inputs.compactMap(\.kind)) }
    var isEmpty: Bool { urls.isEmpty }
    var canStart: Bool { !checking && !busy && !finished && issue == nil && jobs.contains { $0.output != nil } }
    var availability: [String] {
        guard let engines = engine?.engines else { return [] }
        var notes: [String] = []
        if operation == .convert && kinds.contains(.vector) && engines.rsvg == nil {
            notes.append("SVG conversion requires librsvg.")
        }
        if operation == .convert && kinds.contains(.video) && !formats(.video).contains(.webm) {
            notes.append("WebM requires FFmpeg with VP9 and Opus.")
        }
        if operation == .convert && kinds.contains(.audio) && formats(.audio).count < 5 {
            let optional: [MediaFormat] = [.aac, .mp3, .flac]
            let names = optional.filter { !formats(.audio).contains($0) }.map(\.title)
            if !names.isEmpty { notes.append(names.joined(separator: ", ") + " require FFmpeg with the matching encoders.") }
        }
        if operation == .convert && kinds.contains(.image) && !formats(.image).contains(.webp) {
            notes.append("WebP requires an ImageIO or FFmpeg WebP encoder.")
        }
        if operation == .compress && kinds.contains(.video) && !hasCompatibility {
            notes.append("The compatibility preset requires FFmpeg with H.264 and AAC.")
        }
        return notes
    }
    var hasCompatibility: Bool {
        guard let engines = engine?.engines else { return false }
        return engines.canUse("libx264") && engines.canUse("aac")
    }
    func formats(_ kind: MediaKind) -> [MediaFormat] { engine?.engines.formats(for: kind) ?? [] }

    private func refreshPlan() {
        guard let engine, !busy else { return }
        pendingPlan?.cancel()
        revision += 1
        let token = revision
        let values = settings
        let items = inputs
        let operation = self.operation
        checking = true
        finished = false
        results = [:]
        let item = DispatchWorkItem { [weak self] in
            let plan = Result { try engine.plan(items, operation: operation, settings: values) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == token else { return }
                switch plan {
                case .success(let jobs): self.jobs = jobs; self.issue = nil
                case .failure(let error):
                    self.issue = error.localizedDescription
                    self.jobs = items.map { MediaJob(source: $0, output: nil, issue: nil) }
                }
                self.checking = false
            }
        }
        pendingPlan = item
        queue.asyncAfter(deadline: .now() + .milliseconds(65), execute: item)
    }

    func pickDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Batch Output Location"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Folder"
        panel.directoryURL = settings.directory
        if panel.runModal() == .OK, let url = panel.url { settings.directory = url }
    }

    func start() {
        guard canStart, let engine else { return }
        busy = true
        results = [:]
        completed = 0
        let jobs = self.jobs
        total = jobs.filter { $0.output != nil }.count
        let settings = self.settings
        let operation = self.operation
        let cancellation = MediaCancellation()
        self.cancellation = cancellation
        queue.async { [weak self] in
            for job in jobs {
                if job.output != nil && !cancellation.isCancelled {
                    DispatchQueue.main.async { [weak self] in self?.activeFile = job.source.url.lastPathComponent }
                }
                let result: MediaResult
                if cancellation.isCancelled, job.output != nil {
                    result = MediaResult(job: job, output: nil, bytes: nil, note: "Cancelled")
                } else {
                    result = engine.run(job, operation: operation, settings: settings, cancellation: cancellation)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.results[result.id] = result
                    if job.output != nil { self.completed += 1 }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.finished = true
                self.activeFile = nil
                self.cancellation = nil
            }
        }
    }

    func cancel() { cancellation?.cancel() }

    var summary: String {
        let complete = results.values.filter { $0.output != nil }.count
        let failed = results.values.filter { $0.output == nil && $0.job.output != nil && $0.note != "Cancelled" }.count
        return "\(complete) completed, \(failed) failed, \(results.count - complete - failed) skipped"
    }
}

struct MediaBatchView: View {
    @ObservedObject var model: MediaBatchModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        settings
                        Divider()
                        Text("Output folder").font(.headline)
                        if let directory = model.settings.directory {
                            Text(directory.path).lineLimit(2).help(directory.path)
                        } else { Text("Same folder as each source file") }
                        HStack {
                            Button("Choose…", action: model.pickDirectory)
                            if model.settings.directory != nil {
                                Button("Use source folder") { model.settings.directory = nil }
                            }
                        }
                        Text("Originals are kept.").foregroundStyle(.secondary)
                        ForEach(model.availability, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 4)
                }
                .frame(width: 254)
                .disabled(model.busy)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Files").font(.headline)
                    if model.isEmpty {
                        Text("Select files in Finder, then reopen this command.")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .foregroundStyle(.secondary)
                    } else {
                        Table(model.jobs) {
                            TableColumn("Original") { job in
                                Text(job.source.url.lastPathComponent).lineLimit(1).help(job.source.url.path)
                            }
                            TableColumn("Original size") { job in
                                Text(job.source.bytes.map(size) ?? "—").monospacedDigit()
                            }
                            .width(87)
                            TableColumn("Output") { job in
                                if let url = model.results[job.id]?.output ?? job.output {
                                    Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
                                } else { Text("—").foregroundStyle(.secondary) }
                            }
                            TableColumn("Status") { job in
                                if let result = model.results[job.id] {
                                    if let bytes = result.bytes {
                                        Text(size(bytes) + " · " + result.change).monospacedDigit()
                                    } else {
                                        Text(result.note).lineLimit(2).help(result.note)
                                    }
                                } else {
                                    Text(job.issue ?? (job.output == nil ? "—" : "Ready")).lineLimit(2).help(job.issue ?? "")
                                }
                            }
                        }
                    }
                    if let issue = model.issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
                    if model.checking { Text("Checking files…").foregroundStyle(.secondary) }
                    if model.busy {
                        ProgressView(value: Double(model.completed), total: Double(max(1, model.total)))
                        Text(model.activeFile ?? "Preparing…").lineLimit(1).foregroundStyle(.secondary)
                    }
                    if model.finished { Text(model.summary).fontWeight(.semibold) }
                }
            }
            Divider()
            HStack {
                Spacer()
                if model.busy {
                    Button("Cancel Processing", action: model.cancel)
                } else {
                    Button("Close", action: close).keyboardShortcut(.cancelAction)
                    Button(model.operation.rawValue, action: model.start)
                        .keyboardShortcut(.defaultAction).disabled(!model.canStart)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 780, minHeight: 400)
    }

    @ViewBuilder private var settings: some View {
        switch model.operation {
        case .compress:
            if model.kinds.contains(.image) {
                Text("Images").font(.headline)
                quality($model.settings.imageQuality)
                TextField("Target size (MB, optional)", text: $model.settings.imageTargetMB)
            }
            if model.kinds.contains(.video) {
                Text("Video").font(.headline)
                quality($model.settings.videoQuality)
                TextField("Target size (MB, optional)", text: $model.settings.videoTargetMB)
                Picker("Maximum resolution", selection: $model.settings.resolution) {
                    Text("Original").tag(0)
                    ForEach([480, 720, 1080, 2160], id: \.self) { resolution in
                        Text(verbatim: "\(resolution)p").tag(resolution)
                    }
                }
                Toggle("Compatibility preset", isOn: $model.settings.compatibility)
                    .disabled(!model.hasCompatibility)
                    .help("MP4 with H.264, AAC, 4:2:0 pixel format, and fast start")
            }
            if model.kinds.contains(.audio) {
                Text("Audio").font(.headline)
                quality($model.settings.audioQuality)
                Picker("Bitrate", selection: $model.settings.bitrate) {
                    ForEach([64, 96, 128, 160, 192, 256, 320], id: \.self) { Text("\($0) kbps").tag($0) }
                }
            }
        case .convert:
            Text("Output formats").font(.headline)
            ForEach(MediaKind.allCases.filter { model.kinds.contains($0) && !model.formats($0).isEmpty }) { kind in
                Picker(kind.rawValue, selection: Binding(get: { model.settings.targets[kind] ?? model.formats(kind)[0] },
                                                          set: { model.settings.targets[kind] = $0 })) {
                    ForEach(model.formats(kind)) { Text($0.title).tag($0) }
                }
            }
            if model.kinds.contains(.vector) && model.settings.targets[.vector] == .png && !model.formats(.vector).isEmpty {
                TextField("SVG width (optional)", text: $model.settings.vectorWidth)
                TextField("SVG height (optional)", text: $model.settings.vectorHeight)
                Picker("SVG scale", selection: $model.settings.scale) {
                    ForEach(1...3, id: \.self) { Text("\($0)x").tag($0) }
                }
            }
        case .strip:
            Text("Metadata to remove").font(.headline)
            Toggle("All nonessential metadata", isOn: Binding(
                get: { model.settings.categories == Set(MetadataCategory.allCases) },
                set: { model.settings.categories = $0 ? Set(MetadataCategory.allCases) : [] }))
            ForEach(MetadataCategory.allCases) { category in
                Toggle(category.rawValue, isOn: Binding(
                    get: { model.settings.categories.contains(category) },
                    set: { selected in
                        if selected { model.settings.categories.insert(category) }
                        else { model.settings.categories.remove(category) }
                    }))
            }
        }
    }

    private func quality(_ value: Binding<Double>) -> some View {
        HStack {
            Slider(value: value, in: 5...100, step: 1) { Text("Quality") }
            Text("\(Int(value.wrappedValue))%").monospacedDigit()
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
