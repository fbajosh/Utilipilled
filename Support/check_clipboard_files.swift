import AppKit
import ImageIO
import UniformTypeIdentifiers

@main enum ClipboardFileChecks {
    static func main() throws {
        let cases: [(String, ClipboardFormat)] = [
            ("ordinary words", .txt),
            ("# Heading\n\nA paragraph", .md),
            ("def hello():\n    print('hello')", .py),
            ("#!/bin/sh\nprintf ok", .sh),
            ("const value = 12;", .js),
            ("const value: number = 12;", .ts),
            ("SELECT col\nFROM table_name;", .sql),
            ("name,value\n\"foo, Inc\",12\nbar,9", .csv),
            ("name\tvalue\nfoo\t12", .tsv),
            (#"{"value":[12,true]}"#, .json),
            ("name: example\nkind: fixture", .yaml),
            ("<root><value>12</value></root>", .xml),
            ("<div>Hello</div>", .html),
            (#"<svg xmlns="http://www.w3.org/2000/svg"><rect width="10" height="10"/></svg>"#, .svg),
            ("{this isn't valid JSON}", .txt)
        ]
        for (contents, format) in cases {
            precondition(ClipboardText(contents).format == format, "Expected \(format) for \(contents)")
        }
        let wrapped = "```typescript\nconst n: number = 7;\n```"
        let fence = ClipboardText(wrapped)
        precondition(fence.format == .ts && fence.contents(for: .ts) == "const n: number = 7;")
        precondition(fence.contents(for: .md) == wrapped)
        precondition(ClipboardText("~~~bash\necho hello\n~~~").format == .sh)
        precondition(ClipboardText("```\nordinary code\n```").format == .md)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func put(_ string: String, type: NSPasteboard.PasteboardType) {
            board.clearContents()
            precondition(board.setString(string, forType: type))
        }
        put(wrapped, type: .string)
        let old = board.changeCount
        let file = try ClipboardFile.read(from: board)
        let contents = try file.data(for: .ts)
        precondition(file.detected == .ts && String(decoding: contents, as: UTF8.self) == "const n: number = 7;")
        precondition(board.changeCount == old && board.string(forType: .string) == wrapped)
        let textCount = SkibidiClipboard.title(for: board)
        precondition(textCount == "Skibidi Clipboard: \(wrapped.count) characters")
        put("<p>hello</p>", type: .html)
        let html = try ClipboardFile.read(from: board)
        precondition(html.detected == .html)
        put("{\\rtf1\\ansi rich text}", type: .rtf)
        let rich = try ClipboardFile.read(from: board)
        precondition(rich.detected == .rtf)
        let plain = try rich.data(for: .txt)
        precondition(String(decoding: plain, as: UTF8.self).contains("rich text"))

        let png = NSMutableData()
        let context = CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        let bitmap = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(bitmap, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(bitmap))
        board.clearContents()
        precondition(board.setData(png as Data, forType: .png))
        let image = try ClipboardFile.read(from: board)
        precondition(image.detected == .png)
        let pdf = try image.data(for: .pdf)
        board.clearContents()
        precondition(board.setData(pdf, forType: .pdf))
        let document = try ClipboardFile.read(from: board)
        precondition(document.detected == .pdf && document.formats.contains(.png))
        let pngAgain = try document.data(for: .png)
        precondition(CGImageSourceCreateWithData(pngAgain as CFData, nil) != nil)
        board.clearContents()
        do { _ = try ClipboardFile.read(from: board); preconditionFailure("Empty clipboard was accepted") }
        catch is FileOperationError {}

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let requested = folder.appendingPathComponent("Clipboard.txt")
        try Data("existing".utf8).write(to: requested, options: .withoutOverwriting)
        let saved = try OutputFiles.staging(in: folder) { stage in
            let staged = stage.appendingPathComponent("output")
            try Data("new".utf8).write(to: staged, options: .withoutOverwriting)
            return try OutputFiles.publish(staged, preferred: requested, automaticSuffix: true)
        }
        precondition(saved.lastPathComponent == "Clipboard (1).txt")
        let before = try String(contentsOf: requested, encoding: .utf8)
        precondition(before == "existing")
        let date = ISO8601DateFormatter().date(from: "2026-07-19T14:07:32Z")!
        precondition(ClipboardSaveMenu.filename(at: date, timeZone: TimeZone(secondsFromGMT: 0)!) == "clipboard_260719140732")
        let suite = "local.Utilipilled.ClipboardFileChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let menu = ClipboardSaveMenu(defaults: defaults)
        let finder = menu.menu.item(withTitle: "Quick save to Finder location")!
        menu.updateContext(frontmostBundleID: "com.apple.TextEdit")
        precondition(finder.isHidden)
        menu.updateContext(frontmostBundleID: FinderContext.bundleIdentifier)
        precondition(!finder.isHidden)
        let openLocation = menu.menu.item(withTitle: "Open default location")!
        menu.menuNeedsUpdate(menu.menu)
        precondition(!openLocation.isEnabled)
        defaults.set(folder.path, forKey: "skibidiClipboard.saveDirectory")
        menu.menuNeedsUpdate(menu.menu)
        precondition(openLocation.isEnabled)
        print("Clipboard types, code fences, count, no-overwrite, timestamp, and Finder-aware menu checks passed")
    }
}
