import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class MediaCancellation {
    private let lock = NSLock()
    private var cancelled = false
    private var onCancel: (() -> Void)?

    var isCancelled: Bool { lock.withLock { cancelled } }
    func check() throws { if isCancelled { throw CancellationError() } }

    func cancel() {
        let action = lock.withLock {
            cancelled = true
            return onCancel
        }
        action?()
    }

    func during(_ action: @escaping () -> Void) {
        let alreadyCancelled = lock.withLock {
            onCancel = action
            return cancelled
        }
        if alreadyCancelled { action() }
    }

    func finished() { lock.withLock { onCancel = nil } }
}

struct MediaEngines {
    let ffmpeg: URL?
    let ffprobe: URL?
    let rsvg: URL?
    private let encoders: Set<String>
    private let imageTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    init(discoverTools: Bool = true) {
        ffmpeg = discoverTools ? Self.tool("ffmpeg") : nil
        ffprobe = discoverTools ? Self.tool("ffprobe") : nil
        rsvg = discoverTools ? Self.tool("rsvg-convert") : nil
        if let ffmpeg, let data = try? Self.command(ffmpeg, ["-hide_banner", "-encoders"], cancellation: MediaCancellation()) {
            encoders = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count > 1, parts[0].count == 6, parts[0].first?.isLetter == true else { return nil }
                return String(parts[1])
            })
        } else {
            encoders = []
        }
    }

    func canUse(_ encoder: String) -> Bool { encoders.contains(encoder) }
    func canWrite(_ type: UTType) -> Bool { imageTypes.contains(type.identifier) }

    func formats(for kind: MediaKind) -> [MediaFormat] {
        switch kind {
        case .image:
            return [.png, .jpg, .heic, .tiff, .webp].filter { format in
                format.type.map(canWrite) == true || (format == .webp && canUse("libwebp"))
            }
        case .vector: return rsvg == nil ? [] : [.png, .pdf]
        case .video: return canUse("libvpx-vp9") && canUse("libopus") ? [.mp4, .mov, .webm] : [.mp4, .mov]
        case .audio:
            return [.aac, .mp3, .wav, .flac, .m4a].filter { format in
                switch format {
                case .aac: return canUse("aac")
                case .mp3: return canUse("libmp3lame")
                case .flac: return canUse("flac")
                default: return true
                }
            }
        }
    }

    private static func tool(_ name: String) -> URL? {
        let base = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/opt/local/bin"]
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        return (base + path).lazy.filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    @discardableResult
    private static func command(_ tool: URL, _ args: [String], cancellation: MediaCancellation) throws -> Data {
        try cancellation.check()
        let files = FileManager.default
        let logURL = files.temporaryDirectory.appendingPathComponent("Utilipilled-media-\(UUID().uuidString).log")
        try Data().write(to: logURL, options: .withoutOverwriting)
        defer { try? files.removeItem(at: logURL) }
        let log = try FileHandle(forWritingTo: logURL)
        defer { try? log.close() }
        let process = Process()
        process.executableURL = tool
        process.arguments = args
        process.standardOutput = log
        process.standardError = log
        process.standardInput = FileHandle.nullDevice
        try process.run()
        cancellation.during { if process.isRunning { process.terminate() } }
        defer { cancellation.finished() }
        process.waitUntilExit()
        try cancellation.check()
        if process.terminationStatus != 0 {
            let tail = try? FileHandle(forReadingFrom: logURL)
            defer { try? tail?.close() }
            if let tail, let end = try? tail.seekToEnd() {
                try? tail.seek(toOffset: end > 1500 ? end - 1500 : 0)
            }
            let bytes = (try? tail?.readToEnd()) ?? Data()
            let message = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileOperationError(message.isEmpty ? "\(tool.lastPathComponent) could not process the file." : message)
        }
        return try Data(contentsOf: logURL, options: .mappedIfSafe)
    }

    private func runFFmpeg(_ input: URL, output: URL, options: [String], cancellation: MediaCancellation) throws {
        guard let ffmpeg else { throw FileOperationError("This format requires FFmpeg.") }
        try Self.command(ffmpeg, ["-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                                 "-protocol_whitelist", "file", "-i", input.path] + options + [output.path],
                         cancellation: cancellation)
    }

    func image(_ input: URL, to output: URL, operation: MediaOperation, settings: MediaSettings,
               cancellation: MediaCancellation) throws {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw FileOperationError("Only decodable single-image files are supported for compression and conversion.")
        }
        let format = MediaFormat(rawValue: output.pathExtension)
        guard let type = format?.type else { throw FileOperationError("Unsupported image output.") }
        if !canWrite(type), format == .webp {
            try runFFmpeg(input, output: output, options: ["-c:v", "libwebp", "-lossless", "1"], cancellation: cancellation)
            return
        }
        let target = operation == .compress ? try settings.targetBytes(settings.imageTargetMB) : nil
        let initialQuality = operation == .compress ? settings.imageQuality / 100 : 0.95
        var resolution = max(width, height)
        if operation == .compress && type == .png {
            // PNG preserves transparency and pixels losslessly at its output size.
            // Use the quality setting to control dimensions instead of quantization.
            resolution = max(1, Int(Double(resolution) * sqrt(initialQuality)))
        }
        for _ in 0..<7 {
            try cancellation.check()
            let decode = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: resolution] as [CFString: Any]
            guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, decode as CFDictionary) else {
                throw FileOperationError("Image could not be decoded.")
            }
            try encode(frame, type: type, quality: initialQuality, to: output)
            guard let target else { return }
            if try Self.bytes(output) <= target { return }
            if type != .png && initialQuality > 0.1 {
                var low = 0.1, high = initialQuality
                try encode(frame, type: type, quality: low, to: output)
                if try Self.bytes(output) <= target {
                    for _ in 0..<6 {
                        try cancellation.check()
                        let trial = (low + high) / 2
                        try encode(frame, type: type, quality: trial, to: output)
                        if try Self.bytes(output) <= target { low = trial } else { high = trial }
                    }
                    try encode(frame, type: type, quality: low, to: output)
                    if try Self.bytes(output) <= target { return }
                }
            }
            let next = max(1, Int(Double(resolution) * 0.72))
            if next == resolution { break }
            resolution = next
        }
        throw FileOperationError("The image could not be compressed to the target size.")
    }

    private func encode(_ image: CGImage, type: UTType, quality: Double, to url: URL) throws {
        if OutputFiles.exists(url) { try FileManager.default.removeItem(at: url) }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw FileOperationError("The image encoder could not create the output file.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FileOperationError("Image encoding failed.") }
    }

    func vector(_ input: URL, to output: URL, settings: MediaSettings, cancellation: MediaCancellation) throws {
        guard let rsvg else { throw FileOperationError("SVG conversion requires librsvg.") }
        var args = ["--format", output.pathExtension, "--output", output.path]
        if output.pathExtension == "png" {
            let width = try settings.dimension(settings.vectorWidth)
            let height = try settings.dimension(settings.vectorHeight)
            if let width { args += ["--width", String(width * settings.scale)] }
            if let height { args += ["--height", String(height * settings.scale)] }
            if width == nil && height == nil { args += ["--zoom", String(settings.scale)] }
        }
        try Self.command(rsvg, args + ["--", input.path], cancellation: cancellation)
    }

    func video(_ input: URL, to output: URL, operation: MediaOperation, settings: MediaSettings,
               cancellation: MediaCancellation) throws {
        if output.pathExtension == "webm" {
            try runFFmpeg(input, output: output, options: ["-c:v", "libvpx-vp9", "-crf", "28", "-b:v", "0",
                                                        "-c:a", "libopus"], cancellation: cancellation)
            return
        }
        let asset = AVURLAsset(url: input)
        let fileType: AVFileType = output.pathExtension == "mov" ? .mov : .mp4
        if operation == .compress && canUse("libx264") && canUse("aac") {
            var options = ["-c:v", "libx264", "-preset", "medium", "-pix_fmt", "yuv420p", "-c:a", "aac",
                           "-b:a", "96k", "-movflags", "+faststart"]
            if settings.resolution > 0 {
                let size = settings.resolution
                options += ["-vf", "scale=w='min(iw,\(size * 16 / 9))':h='min(ih,\(size))':force_original_aspect_ratio=decrease:force_divisible_by=2"]
            } else {
                options += ["-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2"]
            }
            if let target = try settings.targetBytes(settings.videoTargetMB) {
                let characteristics = try videoCharacteristics(input, asset: asset, cancellation: cancellation)
                let duration = characteristics.duration
                guard duration.isFinite, duration > 0 else { throw FileOperationError("The video duration is unavailable.") }
                let budget = Double(target) * 8 / duration * 0.94
                let audio = characteristics.hasAudio ? min(96_000, budget / 5) : 0.0
                guard budget - audio >= 25_000 else { throw FileOperationError("The target is too small for this video.") }
                let bitrate = Int(budget - audio)
                var adjusted = options
                if let index = adjusted.firstIndex(of: "-b:a"), audio > 0 { adjusted[index + 1] = String(Int(audio)) }
                let log = output.deletingLastPathComponent().appendingPathComponent("video-pass").path
                try runFFmpeg(input, output: URL(fileURLWithPath: "/dev/null"),
                              options: adjusted + ["-b:v", String(bitrate), "-pass", "1", "-passlogfile", log,
                                                   "-an", "-f", "null"], cancellation: cancellation)
                try runFFmpeg(input, output: output,
                              options: adjusted + ["-b:v", String(bitrate), "-pass", "2", "-passlogfile", log],
                              cancellation: cancellation)
            } else {
                let crf = Int((38 - settings.videoQuality * 0.24).rounded())
                try runFFmpeg(input, output: output, options: options + ["-crf", String(crf)], cancellation: cancellation)
            }
            return
        }
        if settings.compatibility && operation == .compress {
            throw FileOperationError("The compatibility preset requires FFmpeg with H.264 and AAC.")
        }
        let preset: String
        if operation == .convert {
            preset = AVAssetExportPresetHighestQuality
        } else {
            switch settings.resolution {
            case 480: preset = AVAssetExportPreset640x480
            case 720: preset = settings.videoQuality < 40 ? AVAssetExportPreset640x480 : AVAssetExportPreset1280x720
            case 1080: preset = settings.videoQuality < 50 ? AVAssetExportPreset1280x720 : AVAssetExportPreset1920x1080
            case 2160: preset = settings.videoQuality < 60 ? AVAssetExportPreset1920x1080 : AVAssetExportPreset3840x2160
            default: preset = settings.videoQuality < 40 ? AVAssetExportPresetLowQuality :
                (settings.videoQuality < 75 ? AVAssetExportPresetMediumQuality : AVAssetExportPresetHighestQuality)
            }
        }
        let limit = operation == .compress ? try settings.targetBytes(settings.videoTargetMB) : nil
        do {
            try export(asset, to: output, type: fileType, preset: preset, limit: limit, cancellation: cancellation)
            if operation == .compress {
                let expected = CMTimeGetSeconds(asset.duration)
                let actual = CMTimeGetSeconds(AVURLAsset(url: output).duration)
                if expected.isFinite && expected > 0 && (!actual.isFinite || actual + 0.25 < expected) {
                    throw FileOperationError("The native export did not preserve the full video duration.")
                }
            }
        } catch {
            try cancellation.check()
            guard operation == .convert, canUse("libx264"), canUse("aac") else { throw error }
            try runFFmpeg(input, output: output,
                          options: ["-c:v", "libx264", "-c:a", "aac", "-pix_fmt", "yuv420p", "-movflags", "+faststart"],
                          cancellation: cancellation)
        }
    }

    private func videoCharacteristics(_ input: URL, asset: AVAsset,
                                      cancellation: MediaCancellation) throws -> (duration: Double, hasAudio: Bool) {
        if let ffprobe {
            let response = try Self.command(ffprobe, ["-v", "error", "-protocol_whitelist", "file",
                "-show_entries", "format=duration:stream=codec_type", "-of", "json", input.path], cancellation: cancellation)
            if let document = try JSONSerialization.jsonObject(with: response) as? [String: Any],
               let format = document["format"] as? [String: Any], let value = format["duration"] as? String,
               let duration = Double(value) {
                let streams = document["streams"] as? [[String: Any]] ?? []
                return (duration, streams.contains { $0["codec_type"] as? String == "audio" })
            }
        }
        return (CMTimeGetSeconds(asset.duration), !asset.tracks(withMediaType: .audio).isEmpty)
    }

    func audio(_ input: URL, to output: URL, operation: MediaOperation, settings: MediaSettings,
               cancellation: MediaCancellation) throws {
        let sameSettings = operation == .compress
        let bitrate = sameSettings ? settings.bitrate : 192
        switch output.pathExtension {
        case "aac":
            try runFFmpeg(input, output: output, options: ["-vn", "-c:a", "aac", "-b:a", "\(bitrate)k"], cancellation: cancellation)
        case "mp3":
            try runFFmpeg(input, output: output, options: ["-vn", "-c:a", "libmp3lame", "-q:a", "2"], cancellation: cancellation)
        case "flac":
            try runFFmpeg(input, output: output, options: ["-vn", "-c:a", "flac"], cancellation: cancellation)
        default:
            do {
                let original = try AVAudioFile(forReading: input)
                let format = original.processingFormat
                let wav = output.pathExtension == "wav"
                var properties: [String: Any] = [
                    AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
                    AVFormatIDKey: wav ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC
                ]
                if wav { properties[AVLinearPCMBitDepthKey] = 24 }
                else {
                    properties[AVEncoderBitRateKey] = bitrate * 1000
                    properties[AVEncoderAudioQualityKey] = Int(settings.audioQuality)
                }
                let writer = try AVAudioFile(forWriting: output, settings: properties,
                                             commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
                    throw FileOperationError("The audio buffer could not be created.")
                }
                let frames = original.length
                while original.framePosition < frames {
                    try cancellation.check()
                    let count = min(AVAudioFramePosition(buffer.frameCapacity), frames - original.framePosition)
                    try original.read(into: buffer, frameCount: AVAudioFrameCount(count))
                    if buffer.frameLength == 0 { break }
                    try writer.write(from: buffer)
                }
            } catch {
                try cancellation.check()
                guard ffmpeg != nil else { throw error }
                let options = output.pathExtension == "wav" ? ["-vn", "-c:a", "pcm_s24le"] :
                    ["-vn", "-c:a", "aac", "-b:a", "\(bitrate)k", "-compression_level", "\(Int(settings.audioQuality / 12.5))"]
                try runFFmpeg(input, output: output, options: options, cancellation: cancellation)
            }
        }
    }

    private func export(_ asset: AVAsset, to output: URL, type: AVFileType, preset: String, limit: Int64? = nil,
                        metadata: [AVMetadataItem]? = nil, cancellation: MediaCancellation) throws {
        try cancellation.check()
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(type) else {
            throw FileOperationError("The native media engine cannot write this container for the selected file.")
        }
        session.outputURL = output
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = type == .mp4 || type == .mov
        if let limit { session.fileLengthLimit = limit }
        if let metadata { session.metadata = metadata }
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        cancellation.during { session.cancelExport() }
        defer { cancellation.finished() }
        done.wait()
        try cancellation.check()
        guard session.status == .completed else {
            throw session.error ?? FileOperationError("The native media export did not finish.")
        }
    }

    func stripImage(_ input: URL, to output: URL, selected: Set<MetadataCategory>) throws {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil), let type = CGImageSourceGetType(source),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, type, CGImageSourceGetCount(source), nil) else {
            throw FileOperationError("Image metadata could not be read.")
        }
        let original = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        let metadata = original.flatMap(CGImageMetadataCreateMutableCopy) ?? CGImageMetadataCreateMutable()
        if let original {
            var paths: [CFString] = []
            CGImageMetadataEnumerateTagsUsingBlock(original, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, tag in
                let name = (CGImageMetadataTagCopyName(tag) as String?) ?? ""
                let prefix = (CGImageMetadataTagCopyPrefix(tag) as String?) ?? ""
                if MetadataCategory.matches(prefix + ":" + name, selected: selected) { paths.append(path) }
                return true
            }
            for path in paths.reversed() { CGImageMetadataRemoveTagWithPath(metadata, nil, path) }
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let orientation = properties?[kCGImagePropertyOrientation] as? Int {
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary,
                                                         kCGImagePropertyTIFFOrientation, String(orientation) as CFString)
        }
        var options: [CFString: Any] = [kCGImageDestinationMetadata: metadata]
        if selected.contains(.exif) { options[kCGImageMetadataShouldExcludeGPS] = true }
        if selected.contains(.iptc) { options[kCGImageMetadataShouldExcludeXMP] = true }
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else {
            if let error { throw FileOperationError(CFErrorCopyDescription(error.takeRetainedValue()) as String) }
            throw FileOperationError("This image cannot be stripped without recompressing it.")
        }
    }

    func stripMedia(_ input: URL, to output: URL, selected: Set<MetadataCategory>,
                    cancellation: MediaCancellation) throws {
        if ffmpeg != nil, let ffprobe {
            var options = ["-map", "0", "-c", "copy"]
            do {
                let reply = try Self.command(ffprobe, ["-v", "error", "-protocol_whitelist", "file",
                                                       "-show_entries", "format_tags:stream=index:stream_tags:chapter=id:chapter_tags",
                                                       "-of", "json", input.path], cancellation: cancellation)
                guard let info = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
                    throw FileOperationError("The media tags could not be read.")
                }
                let global = info["format"] as? [String: Any]
                let scopes = [(global, "-metadata")] + (info["streams"] as? [[String: Any]] ?? []).enumerated().map {
                    ($0.element, "-metadata:s:\($0.offset)")
                } + (info["chapters"] as? [[String: Any]] ?? []).enumerated().map {
                    ($0.element, "-metadata:c:\($0.offset)")
                }
                for (scope, flag) in scopes {
                    for tag in (scope?["tags"] as? [String: Any] ?? [:]).keys.sorted()
                        where MetadataCategory.matches(tag, selected: selected) {
                        options += [flag, tag + "="]
                    }
                }
            }
            // FFmpeg treats .m4v as raw MPEG-4 by extension; use the MP4 container.
            if output.pathExtension == "m4v" { options += ["-f", "mp4"] }
            try runFFmpeg(input, output: output, options: options, cancellation: cancellation)
            return
        }
        let asset = AVURLAsset(url: input)
        let type: AVFileType
        switch output.pathExtension {
        case "mov": type = .mov
        case "mp4": type = .mp4
        case "m4v": type = .m4v
        case "m4a": type = .m4a
        default: throw FileOperationError("Lossless stripping for this file type requires FFmpeg.")
        }
        let tags = asset.metadata.filter {
            let key = $0.identifier?.rawValue ?? $0.commonKey?.rawValue ?? ($0.key as? String ?? "")
            return !MetadataCategory.matches(key, selected: selected)
        }
        try export(asset, to: output, type: type, preset: AVAssetExportPresetPassthrough,
                   metadata: tags, cancellation: cancellation)
    }

    private static func bytes(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max)
    }
}
