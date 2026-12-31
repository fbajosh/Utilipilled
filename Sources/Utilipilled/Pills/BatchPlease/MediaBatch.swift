import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MediaOperation: String, CaseIterable, Identifiable {
    case compress = "Compress", convert = "Convert", strip = "Strip"
    var id: Self { self }
    var suffix: String {
        switch self {
        case .compress: return "compressed"
        case .convert: return "converted"
        case .strip: return "stripped"
        }
    }
}

enum MediaKind: String, CaseIterable, Identifiable {
    case image = "Image", vector = "SVG", video = "Video", audio = "Audio"
    var id: Self { self }

    init?(url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "svg" || ext == "svgz" { self = .vector; return }
        // Restrict external tools to media files with local, non-playlist containers.
        if ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpg", "mpeg", "ts"].contains(ext) { self = .video; return }
        if ["aac", "mp3", "wav", "wave", "flac", "m4a", "aif", "aiff", "caf", "ogg", "opus"].contains(ext) {
            self = .audio; return
        }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .image) { self = .image; return }
        return nil
    }
}

enum MediaFormat: String, CaseIterable, Identifiable {
    case png, jpg, heic, tiff, webp, pdf, mp4, mov, webm, aac, mp3, wav, flac, m4a
    var id: Self { self }
    var title: String { self == .jpg ? "JPEG" : rawValue.uppercased() }
    var type: UTType? {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .webp: return .webP
        default: return nil
        }
    }
}

enum MetadataCategory: String, CaseIterable, Identifiable {
    case exif = "EXIF and GPS", iptc = "IPTC and XMP", device = "Device and software"
    case credits = "Author and copyright", dates = "Creation timestamps", descriptive = "Descriptive tags"
    var id: Self { self }

    static func matches(_ key: String, selected: Set<Self>) -> Bool {
        let name = key.lowercased().filter { $0.isLetter || $0.isNumber }
        // Essential pixel or stream properties are independent of descriptive tags.
        let essential = ["orientation", "iccprofile", "colorspace", "colorrange", "colorprimaries",
                         "colortransfer", "colormatrix", "rotate", "pixelaspectratio", "language",
                         "alphamode", "stereomode", "gamma", "whitepoint", "transferfunction",
                         "pixelxdimension", "pixelydimension", "imagewidth", "imagelength"]
        if essential.contains(where: name.hasSuffix) { return false }
        if selected.count == allCases.count { return true }
        if name.hasSuffix("creatortool") { return selected.contains(.device) || selected.contains(.iptc) }
        let matches: [(Self, [String])] = [
            (.device, ["make", "model", "software", "encoder", "encodedby", "device", "lens", "serial", "makernote"]),
            (.credits, ["author", "artist", "copyright", "creator", "credit", "composer", "performer", "publisher", "rights"]),
            (.dates, ["date", "timestamp", "creationtime", "modifytime", "createtime", "year"]),
            (.exif, ["exif", "gps", "location", "geotag", "latitude", "longitude"]),
            (.iptc, ["iptc", "xmp", "photoshop", "keywords", "subject"]),
            (.descriptive, ["title", "album", "comment", "description", "genre", "synopsis", "lyrics", "track", "grouping", "summary"])
        ]
        return matches.contains { category, words in
            selected.contains(category) && words.contains { word in
                word == "make" ? name.hasSuffix(word) : name.contains(word)
            }
        }
    }
}

struct MediaSettings {
    var targets: [MediaKind: MediaFormat] = [.image: .jpg, .vector: .png, .video: .mp4, .audio: .m4a]
    var imageQuality = 75.0
    var videoQuality = 75.0
    var audioQuality = 70.0
    var imageTargetMB = ""
    var videoTargetMB = ""
    var resolution = 1080
    var bitrate = 128
    var compatibility = false
    var vectorWidth = ""
    var vectorHeight = ""
    var scale = 1
    var categories = Set(MetadataCategory.allCases)
    var directory: URL?

    func targetBytes(_ field: String) throws -> Int64? {
        let value = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard let size = Double(value), size.isFinite, size >= 0.01, size <= 100_000 else {
            throw FileOperationError("Enter a target size from 0.01 to 100,000 MB.")
        }
        return Int64(size * 1_000_000)
    }

    func dimension(_ field: String) throws -> Int? {
        let value = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard let pixels = Int(value), (1...8192).contains(pixels), pixels * scale <= 16384 else {
            throw FileOperationError("Enter dimensions from 1 to 8192, up to 16384 pixels after scaling.")
        }
        return pixels
    }
}

struct MediaInput: Identifiable {
    let url: URL
    let kind: MediaKind?
    let bytes: Int64?
    var id: URL { url }

    init(_ url: URL) {
        self.url = url
        let facts = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        let regular = facts?.isRegularFile == true && facts?.isSymbolicLink != true
        kind = regular ? MediaKind(url: url) : nil
        bytes = regular ? facts?.fileSize.map(Int64.init) : nil
    }
}

struct MediaJob: Identifiable {
    let source: MediaInput
    let output: URL?
    let issue: String?
    var id: URL { source.url }
}

struct MediaResult: Identifiable {
    let job: MediaJob
    let output: URL?
    let bytes: Int64?
    let note: String
    var id: URL { job.id }
    var change: String {
        guard let bytes, let before = job.source.bytes, before > 0 else { return "" }
        let percent = 100 * (1 - Double(bytes) / Double(before))
        return percent >= 0 ? String(format: "%.1f%% smaller", percent) : String(format: "%.1f%% larger", -percent)
    }
}

struct MediaBatch {
    let engines: MediaEngines

    func plan(_ inputs: [MediaInput], operation: MediaOperation, settings: MediaSettings) throws -> [MediaJob] {
        let kinds = Set(inputs.compactMap(\.kind))
        if operation == .compress {
            if kinds.contains(.image) { _ = try settings.targetBytes(settings.imageTargetMB) }
            if kinds.contains(.video) { _ = try settings.targetBytes(settings.videoTargetMB) }
        }
        if operation == .convert && kinds.contains(.vector) && settings.targets[.vector] == .png {
            _ = try settings.dimension(settings.vectorWidth)
            _ = try settings.dimension(settings.vectorHeight)
        }
        if operation == .strip && settings.categories.isEmpty {
            throw FileOperationError("Choose at least one metadata category.")
        }
        var reserved = OutputFiles.Reservations()
        return inputs.map { input in
            do {
                let ext = try destinationExtension(input, operation: operation, settings: settings)
                let folder = settings.directory ?? input.url.deletingLastPathComponent()
                let stem = input.url.deletingPathExtension().lastPathComponent
                let base = folder.appendingPathComponent(stem + " " + operation.suffix).appendingPathExtension(ext)
                let url = reserved.available(base)
                return MediaJob(source: input, output: url, issue: nil)
            } catch {
                return MediaJob(source: input, output: nil, issue: error.localizedDescription)
            }
        }
    }

    private func destinationExtension(_ input: MediaInput, operation: MediaOperation, settings: MediaSettings) throws -> String {
        guard let kind = input.kind else { throw FileOperationError("Unsupported file or folder") }
        switch operation {
        case .compress:
            switch kind {
            case .image:
                if let source = CGImageSourceCreateWithURL(input.url as CFURL, nil),
                   let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                   properties[kCGImagePropertyHasAlpha] as? Bool == true {
                    return "png"
                }
                return MediaFormat.heic.type.map(engines.canWrite) == true ? "heic" : "jpg"
            case .video:
                if settings.compatibility && !(engines.canUse("libx264") && engines.canUse("aac")) {
                    throw FileOperationError("The compatibility preset requires FFmpeg with H.264 and AAC.")
                }
                return "mp4"
            case .audio: return "m4a"
            case .vector: throw FileOperationError("Convert SVG to a raster image before compressing.")
            }
        case .convert:
            guard let format = settings.targets[kind], engines.formats(for: kind).contains(format) else {
                throw FileOperationError(kind == .vector ? "SVG conversion requires librsvg." : "No supported output format selected")
            }
            return format.rawValue
        case .strip:
            let ext = input.url.pathExtension.lowercased()
            switch kind {
            case .image:
                guard let type = UTType(filenameExtension: ext),
                      [.jpeg, .png, .tiff].contains(type), engines.canWrite(type) else {
                    throw FileOperationError("Lossless image stripping supports JPEG, PNG, and TIFF.")
                }
            case .video, .audio:
                let native = ["mp4", "mov", "m4v", "m4a"].contains(ext)
                guard native || (engines.ffmpeg != nil && engines.ffprobe != nil) else {
                    throw FileOperationError("Lossless stripping for this format requires FFmpeg and ffprobe.")
                }
            case .vector:
                throw FileOperationError("SVG metadata stripping is unavailable.")
            }
            return ext
        }
    }

    func run(_ job: MediaJob, operation: MediaOperation, settings: MediaSettings,
             cancellation: MediaCancellation) -> MediaResult {
        guard let destination = job.output, let kind = job.source.kind else {
            return MediaResult(job: job, output: nil, bytes: nil, note: job.issue ?? "Skipped")
        }
        do {
            var bytes: Int64?
            let result = try OutputFiles.staging(in: destination.deletingLastPathComponent()) { stage in
                let output = stage.appendingPathComponent(destination.lastPathComponent)
                try cancellation.check()
                let input = job.source.url
                switch (operation, kind) {
                case (.compress, .image), (.convert, .image):
                    try engines.image(input, to: output, operation: operation, settings: settings, cancellation: cancellation)
                case (.convert, .vector):
                    try engines.vector(input, to: output, settings: settings, cancellation: cancellation)
                case (.strip, .image):
                    try engines.stripImage(input, to: output, selected: settings.categories)
                case (.strip, .video), (.strip, .audio):
                    try engines.stripMedia(input, to: output, selected: settings.categories, cancellation: cancellation)
                case (_, .video):
                    try engines.video(input, to: output, operation: operation, settings: settings, cancellation: cancellation)
                case (_, .audio):
                    try engines.audio(input, to: output, operation: operation, settings: settings, cancellation: cancellation)
                default: throw FileOperationError("Unsupported operation")
                }
                try cancellation.check()
                let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0 else { throw FileOperationError("The engine produced an empty file.") }
                bytes = Int64(size)
                if operation == .compress {
                    if let original = job.source.bytes, size >= original {
                        throw FileOperationError("The compressed result would be no smaller than the original.")
                    }
                    let target = kind == .image ? settings.imageTargetMB : kind == .video ? settings.videoTargetMB : ""
                    if let limit = try settings.targetBytes(target), size > limit {
                        throw FileOperationError("The engine could not meet the target size.")
                    }
                }
                try cancellation.check()
                return try OutputFiles.publish(output, preferred: destination, automaticSuffix: true)
            }
            return MediaResult(job: job, output: result, bytes: bytes, note: "Completed")
        } catch {
            let note = cancellation.isCancelled ? "Cancelled" : error.localizedDescription
            return MediaResult(job: job, output: nil, bytes: nil, note: note)
        }
    }
}
