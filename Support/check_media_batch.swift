import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main enum MediaBatchChecks {
    static func main() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("Utilipilled-Media-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        func url(_ filename: String) -> URL { folder.appendingPathComponent(filename) }
        let engine = MediaBatch(engines: MediaEngines(discoverTools: false))
        let native = engine.engines
        precondition(native.formats(for: .audio) == [.wav, .m4a])
        precondition(native.formats(for: .vector).isEmpty)
        precondition(!native.formats(for: .video).contains(.webm))

        let context = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for index in 0..<640 {
            let tone = CGFloat(index % 31) / 31
            context.setFillColor(red: tone, green: 0.55, blue: 1 - tone, alpha: 1)
            context.fill(CGRect(x: index, y: 0, width: 1, height: 480))
        }
        let frame = context.makeImage()!
        let image = url("Sample.jpg")
        let jpeg = CGImageDestinationCreateWithURL(image as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 1.0,
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Example author", kCGImagePropertyTIFFSoftware: "Example software"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 25.5, kCGImagePropertyGPSLatitudeRef: "N",
                                             kCGImagePropertyGPSLongitude: 31.5, kCGImagePropertyGPSLongitudeRef: "E"]
        ]
        CGImageDestinationAddImage(jpeg, frame, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(jpeg))
        let sourceBytes = try Data(contentsOf: image)
        let bad = url("Broken.jpg")
        try Data("invalid".utf8).write(to: bad)
        let unsupported = url("notes.txt")
        try Data("text".utf8).write(to: unsupported)
        let inputs = [bad, unsupported, image].map(MediaInput.init)
        var settings = MediaSettings()
        settings.targets[.image] = .png
        let collision = url("Sample converted.png")
        try Data("existing".utf8).write(to: collision)
        let conversions = try engine.plan(inputs, operation: .convert, settings: settings)
        precondition(conversions[1].output == nil && conversions[2].output?.lastPathComponent == "Sample converted (1).png")
        let converted = conversions.map { engine.run($0, operation: .convert, settings: settings, cancellation: MediaCancellation()) }
        precondition(converted[0].output == nil && converted[1].output == nil && converted[2].output != nil)
        let afterCollision = try String(contentsOf: collision, encoding: .utf8)
        precondition(afterCollision == "existing")
        let cancelled = MediaCancellation()
        cancelled.cancel()
        let cancelledResult = engine.run(conversions[2], operation: .convert, settings: settings, cancellation: cancelled)
        precondition(cancelledResult.output == nil && cancelledResult.note == "Cancelled")

        settings.imageQuality = 30
        settings.imageTargetMB = "0.05"
        let compression = try engine.plan([MediaInput(image)], operation: .compress, settings: settings)[0]
        let compressed = engine.run(compression, operation: .compress, settings: settings, cancellation: MediaCancellation())
        precondition(compressed.bytes.map { $0 <= 50_000 && $0 < sourceBytes.count } == true, compressed.note)

        settings.categories = [.exif, .credits]
        let strip = try engine.plan([MediaInput(image)], operation: .strip, settings: settings)[0]
        let stripped = engine.run(strip, operation: .strip, settings: settings, cancellation: MediaCancellation())
        guard let result = stripped.output,
              let strippedSource = CGImageSourceCreateWithURL(result as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(strippedSource, 0, nil) as? [CFString: Any] else {
            preconditionFailure(stripped.note)
        }
        let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        precondition(info[kCGImagePropertyOrientation] as? Int == 6)
        precondition(info[kCGImagePropertyGPSDictionary] == nil)
        precondition(tiff?[kCGImagePropertyTIFFArtist] == nil)
        precondition(tiff?[kCGImagePropertyTIFFSoftware] as? String == "Example software")
        let originalPixels = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(image as CFURL, nil)!, 0, nil)!
        let cleanPixels = CGImageSourceCreateImageAtIndex(strippedSource, 0, nil)!
        precondition(originalPixels.dataProvider?.data as Data? == cleanPixels.dataProvider?.data as Data?)
        precondition(originalPixels.colorSpace?.name == cleanPixels.colorSpace?.name)

        let audio = url("Silence.wav")
        let pcm = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        do {
            let writer = try AVAudioFile(forWriting: audio, settings: pcm.settings)
            let silence = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 44100)!
            silence.frameLength = 44100
            silence.floatChannelData![0].update(repeating: 0, count: 44100)
            try writer.write(from: silence)
        }
        let aac = try engine.plan([MediaInput(audio)], operation: .compress, settings: settings)[0]
        let encodedAudio = engine.run(aac, operation: .compress, settings: settings, cancellation: MediaCancellation())
        guard let audioOutput = encodedAudio.output else { preconditionFailure(encodedAudio.note) }
        let reopenedAudio = try AVAudioFile(forReading: audioOutput)
        precondition(reopenedAudio.length > 0)
        let originalAgain = try Data(contentsOf: image)
        precondition(originalAgain == sourceBytes)
        let children = try files.contentsOfDirectory(atPath: folder.path)
        precondition(!children.contains { $0.hasPrefix(".Utilipilled-") })
        print("Media batch planning, native image and audio compression, conversion, lossless strip, collision safety and cancellation checks passed")
        if CommandLine.arguments.contains("--optional-engines") { try optional(in: folder) }
    }

    private static func optional(in folder: URL) throws {
        let engines = MediaEngines()
        guard let ffmpeg = engines.ffmpeg, let ffprobe = engines.ffprobe, engines.rsvg != nil else {
            preconditionFailure("This test requires local FFmpeg, ffprobe, and librsvg")
        }
        func call(_ binary: URL, _ arguments: [String]) throws -> [String: Any] {
            let pipe = Pipe()
            let process = Process()
            process.executableURL = binary
            process.arguments = arguments
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
        let movie = folder.appendingPathComponent("Fixture.mov")
        _ = try call(ffmpeg, ["-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=640x480:rate=24",
                              "-f", "lavfi", "-i", "anullsrc=channel_layout=mono:sample_rate=44100",
                              "-t", "3", "-c:v", "libx264", "-crf", "13", "-c:a", "aac",
                              "-metadata", "title=Retain title", "-metadata", "artist=Remove artist",
                              "-metadata", "creation_time=2020-01-01T00:00:00Z", movie.path])
        let batch = MediaBatch(engines: engines)
        let native = MediaBatch(engines: MediaEngines(discoverTools: false))
        let input = MediaInput(movie)
        func run(_ engine: MediaBatch, source: MediaInput, operation: MediaOperation, settings: MediaSettings) throws -> URL {
            let job = try engine.plan([source], operation: operation, settings: settings)[0]
            let result = engine.run(job, operation: operation, settings: settings, cancellation: MediaCancellation())
            guard let output = result.output else { preconditionFailure(result.note) }
            return output
        }
        func probe(_ file: URL) throws -> [String: Any] {
            try call(ffprobe, ["-v", "error", "-show_streams", "-show_format", "-of", "json", file.path])
        }
        var settings = MediaSettings()
        settings.compatibility = true
        settings.resolution = 480
        settings.videoTargetMB = "0.25"
        let compressed = try run(batch, source: input, operation: .compress, settings: settings)
        let stats = try probe(compressed)
        let streams = stats["streams"] as? [[String: Any]] ?? []
        precondition(streams.contains { $0["codec_name"] as? String == "h264" && $0["pix_fmt"] as? String == "yuv420p" })
        precondition(streams.contains { $0["codec_name"] as? String == "aac" })
        _ = try run(native, source: input, operation: .convert, settings: settings)
        settings.targets[.video] = .webm
        _ = try run(batch, source: input, operation: .convert, settings: settings)
        settings.categories = [.credits, .dates]
        let stripped = try run(batch, source: input, operation: .strip, settings: settings)
        let strippedInfo = try probe(stripped)
        let metadata = (strippedInfo["format"] as? [String: Any])?["tags"] as? [String: Any]
        precondition(metadata?["title"] as? String == "Retain title")
        precondition(metadata?["artist"] == nil && metadata?["creation_time"] == nil)
        let originalStreams = try probe(movie)["streams"] as? [[String: Any]] ?? []
        let strippedStreams = strippedInfo["streams"] as? [[String: Any]] ?? []
        precondition(originalStreams.compactMap { $0["codec_name"] as? String } ==
                     strippedStreams.compactMap { $0["codec_name"] as? String })

        let svg = folder.appendingPathComponent("Vector.svg")
        let xml = #"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="16"><rect width="32" height="16" fill="red"/></svg>"#
        try Data(xml.utf8).write(to: svg)
        settings.vectorWidth = "70"
        settings.vectorHeight = "40"
        settings.scale = 2
        let png = try run(batch, source: MediaInput(svg), operation: .convert, settings: settings)
        let source = CGImageSourceCreateWithURL(png as CFURL, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        precondition(properties?[kCGImagePropertyPixelWidth] as? Int == 140)
        precondition(properties?[kCGImagePropertyPixelHeight] as? Int == 80)
        settings.targets[.vector] = .pdf
        _ = try run(batch, source: MediaInput(svg), operation: .convert, settings: settings)
        print("Native video conversion, FFmpeg target-size and compatibility export, selective stream-copy stripping, WebM, and librsvg PNG/PDF checks passed")
    }
}
