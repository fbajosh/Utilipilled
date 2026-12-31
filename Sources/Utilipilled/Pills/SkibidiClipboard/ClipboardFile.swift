import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ClipboardFormat: String, CaseIterable {
    case txt, md, py, sh, js, ts, sql, csv, tsv, json, yaml, xml, html, svg, png, rtf, pdf

    var type: UTType {
        switch self {
        case .txt: return .plainText
        case .png: return .png
        case .rtf: return .rtf
        case .pdf: return .pdf
        default: return UTType(filenameExtension: rawValue) ?? .text
        }
    }

    var isText: Bool { self != .png && self != .pdf && self != .rtf }

    static func from(_ extensionName: String) -> Self? {
        switch extensionName.lowercased() {
        case "markdown", "mdown": return .md
        case "python": return .py
        case "bash", "zsh", "shell": return .sh
        case "javascript", "mjs", "cjs", "jsx": return .js
        case "typescript", "tsx": return .ts
        case "yml": return .yaml
        case "htm": return .html
        case let ext: return Self(rawValue: ext)
        }
    }
}

struct ClipboardText {
    let string: String
    let body: String?
    let format: ClipboardFormat

    init(_ string: String, hint: ClipboardFormat? = nil) {
        self.string = string
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fence = trimmed.firstMatch(of: Fences.expression), fence.count == 3 {
            let language = String(trimmed[fence[1]]).lowercased()
            body = String(trimmed[fence[2]])
            format = ClipboardFormat.from(language).flatMap { $0.isText && $0 != .txt ? $0 : nil } ?? .md
        } else {
            body = nil
            format = hint ?? Self.classify(trimmed)
        }
    }

    private enum Fences {
        static let expression = try! NSRegularExpression(pattern: #"\A(`{3,}|~{3,})[ \t]*([\w+-]*)[ \t]*\R([\s\S]*?)\R?\1[ \t]*\z"#)
    }

    func contents(for format: ClipboardFormat) -> String {
        format == .md || format == .txt ? string : body ?? string
    }

    private static func classify(_ text: String) -> ClipboardFormat {
        if (text.hasPrefix("{") || text.hasPrefix("[")),
           (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil { return .json }
        if text.hasPrefix("<") {
            if text.matches(#"(?is)^(?:<!doctype\s+html\b|<html\b)|<(body|head|div|p|table|section|article|ul|span|h[1-6])\b[^>]*>.*</\1\s*>"#) {
                return .html
            }
            let root = XMLRoot()
            let parser = XMLParser(data: Data(text.utf8))
            parser.delegate = root
            parser.shouldResolveExternalEntities = false
            if !text.matches(#"(?i)<!ENTITY\s"#), parser.parse(), let name = root.name {
                return name.split(separator: ":").last == "svg" ? .svg : .xml
            }
        }
        if text.matches(#"\A#![^\n]*(?:python|pypy)\b|(?m)^\s*(?:async )?def\s+\w+\s*\([^\n]*\)\s*:|(?m)^from\s+[\w.]+\s+import\s+"#) { return .py }
        if text.matches(#"\A#![^\n]*\b(?:bash|zsh|dash|sh|fish)\b|(?m)^\s*set -[a-z]*e[a-z]*\s*$"#) { return .sh }
        if text.matches(#"(?im)^\s*(?:SELECT\s+.+\s+FROM\s+|INSERT\s+INTO\s+|CREATE\s+TABLE\s+|UPDATE\s+\w+\s+SET\s+|DELETE\s+FROM\s+)"#) { return .sql }
        if text.matches(#"(?m)^\s*(?:export\s+)?(?:interface\s+\w+\s*\{|type\s+\w+\s*=|(?:const|let)\s+\w+\s*:\s*\w+)"#) { return .ts }
        if text.matches(#"(?m)^\s*(?:import\s+.+\s+from\s+['"]|(?:export\s+)?(?:const|let|var)\s+\w+\s*=|(?:async\s+)?function\s+\w+\s*\(|console\.(?:log|error)\()"#) { return .js }
        if isTable(text, separator: "\t") { return .tsv }
        if isTable(text, separator: ",") { return .csv }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let substantive = lines.filter { !$0.matches(#"^\s*(?:#|---\s*$|\.\.\.\s*$|%YAML\b)"#) }
        let mappings = substantive.filter { $0.matches(#"^\s*(?:-\s+)?[\w.-]+\s*:(?:\s|$)"#) }
        let lists = substantive.filter { $0.matches(#"^\s*-\s+\S"#) }
        let structuredLines = Set(mappings).union(lists)
        let yamlMarker = lines.first?.matches(#"^(?:%YAML\b|---\s*$)"#) == true
        if mappings.count >= 2 && substantive.allSatisfy(structuredLines.contains) { return .yaml }
        if yamlMarker && lists.count >= 2 && lists.count == substantive.count { return .yaml }
        if text.matches(#"(?m)^ {0,3}(?:#{1,6}\s+\S|>\s+\S|```)|\[[^\]\n]+\]\([^\)\n]+\)|\*\*[^\*\n]+\*\*"#) || text.matches(#"(?m)^[-*+]\s+.+\n[-*+]\s+"#) { return .md }
        return .txt
    }

    // Read delimiters outside quoted fields and require at least two equally
    // wide rows. Embedded line breaks and escaped quotes remain part of a field.
    private static func isTable(_ text: String, separator: Character) -> Bool {
        var fields = 1, rows = 0, expected = 0
        var quoted = false, closedQuote = false, fieldStart = true, hasContent = false
        for character in text {
            if character == "\"" {
                guard quoted || closedQuote || fieldStart else { return false }
                quoted.toggle()
                closedQuote = !quoted
                fieldStart = false
                hasContent = true
            } else if !quoted && character == separator {
                fields += 1; fieldStart = true; closedQuote = false; hasContent = true
            } else if !quoted && character.isNewline {
                if hasContent {
                    if expected == 0 { expected = fields }
                    guard fields == expected else { return false }
                    rows += 1
                }
                fields = 1; fieldStart = true; closedQuote = false; hasContent = false
            } else {
                guard !closedQuote else { return false }
                fieldStart = false; hasContent = true
            }
        }
        return !quoted && expected > 1 && rows > 0 && (!hasContent || fields == expected)
    }

    private final class XMLRoot: NSObject, XMLParserDelegate {
        var name: String?
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if name == nil { name = elementName }
        }
    }
}

private extension String {
    func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    func firstMatch(of pattern: NSRegularExpression) -> [Range<String.Index>]? {
        guard let match = pattern.firstMatch(in: self, range: NSRange(startIndex..<endIndex, in: self)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: self) }
    }
}

struct ClipboardFile {
    enum Content { case text(ClipboardText), image(Data), richText(Data, String?), pdf(Data) }
    let content: Content

    var detected: ClipboardFormat {
        switch content {
        case .text(let text): return text.format
        case .image: return .png
        case .richText: return .rtf
        case .pdf: return .pdf
        }
    }

    var formats: [ClipboardFormat] {
        switch content {
        case .text: return ClipboardFormat.allCases.filter { $0.isText || $0 == .rtf }
        case .image: return [.png, .pdf]
        case .richText(_, let plain): return plain == nil ? [.rtf] : [.rtf, .txt]
        case .pdf(let data): return Self.pdf(data)?.numberOfPages == 1 ? [.pdf, .png] : [.pdf]
        }
    }

    func data(for format: ClipboardFormat) throws -> Data {
        guard formats.contains(format) else { throw FileOperationError("This clipboard item cannot be saved as .\(format.rawValue).") }
        switch content {
        case .text(let text):
            if format == .rtf {
                let attributed = NSAttributedString(string: text.string)
                return try attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [
                    .documentType: NSAttributedString.DocumentType.rtf
                ])
            }
            return Data(text.contents(for: format).utf8)
        case .image(let data):
            return format == .png ? data : try Self.imagePDF(data)
        case .richText(let data, let plain): return format == .rtf ? data : Data((plain ?? "").utf8)
        case .pdf(let data): return format == .pdf ? data : try Self.pdfPNG(data)
        }
    }

    static func read(from pasteboard: NSPasteboard) throws -> Self {
        let change = pasteboard.changeCount
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else {
            throw FileOperationError("The clipboard is empty or unavailable.")
        }
        let loaded = try items.map(read)
        guard pasteboard.changeCount == change else { throw FileOperationError("The clipboard changed. Try again.") }
        if loaded.count == 1 { return loaded[0] }
        let strings = loaded.compactMap { file -> String? in
            if case let .text(text) = file.content { return text.string }
            return nil
        }
        guard strings.count == loaded.count else {
            throw FileOperationError("Copy one image or document at a time, or copy multiple text items.")
        }
        return Self(content: .text(ClipboardText(strings.joined(separator: "\n"))))
    }

    private static func read(_ item: NSPasteboardItem) throws -> Self {
        let offered = item.types
        guard !offered.contains(.fileURL) else {
            throw FileOperationError("Copy a file’s contents to save them here.")
        }
        if let data = item.data(forType: NSPasteboard.PasteboardType(UTType.svg.identifier)),
           let svg = decodeText(data), ClipboardText(svg).format == .svg {
            return Self(content: .text(ClipboardText(svg, hint: .svg)))
        }
        if let pdfData = item.data(forType: .pdf), let document = pdf(pdfData), document.numberOfPages > 0 {
            return Self(content: .pdf(pdfData))
        }
        for type in ([.png, .tiff] as [NSPasteboard.PasteboardType]) + offered.filter({
            UTType($0.rawValue)?.conforms(to: .image) == true && $0 != .png && $0 != .tiff
        }) {
            if let bytes = item.data(forType: type), let image = png(bytes) { return Self(content: .image(image)) }
        }
        // Explicit markup or source types take precedence over generic text.
        for type in offered where type != .string && type != .rtf {
            guard let uti = UTType(type.rawValue), let ext = uti.preferredFilenameExtension,
                  let format = ClipboardFormat.from(ext), format.isText,
                  let data = item.data(forType: type), let text = decodeText(data), !text.isEmpty else { continue }
            // Browsers commonly provide HTML and RTF alongside plain copied text.
            // Keep the native HTML representation in this case.
            return Self(content: .text(ClipboardText(text, hint: format == .txt ? nil : format)))
        }
        let plain = item.string(forType: .string)
        if let rich = item.data(forType: .rtf), rich.starts(with: Data("{\\rtf".utf8)) {
            let decoded = plain ?? NSAttributedString(rtf: rich, documentAttributes: nil)?.string
            return Self(content: .richText(rich, decoded))
        }
        if let plain, !plain.isEmpty {
            return Self(content: .text(ClipboardText(plain)))
        }
        throw FileOperationError("The clipboard doesn’t contain supported text, an image, RTF, or PDF. Copy the contents of a file to save them here.")
    }

    private static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8)
    }

    private static func png(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if CGImageSourceGetType(source) as String? == UTType.png.identifier { return data }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        return png(image, properties: properties)
    }

    private static func png(_ image: CGImage, properties: CFDictionary? = nil) -> Data? {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, properties)
        return CGImageDestinationFinalize(destination) ? bytes as Data : nil
    }

    private static func pdf(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)
    }

    private static func imagePDF(_ data: Data) throws -> Data {
        let bytes = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let consumer = CGDataConsumer(data: bytes as CFMutableData) else {
            throw FileOperationError("The image could not be converted to PDF.")
        }
        var page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw FileOperationError("The PDF could not be created.")
        }
        context.beginPDFPage(nil)
        context.draw(image, in: page)
        context.endPDFPage()
        context.closePDF()
        return bytes as Data
    }

    private static func pdfPNG(_ data: Data) throws -> Data {
        guard let page = pdf(data)?.page(at: 1) else { throw FileOperationError("The PDF page could not be opened.") }
        let box = page.getBoxRect(.cropBox)
        let rotated = page.rotationAngle % 180 != 0
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw FileOperationError("The PDF page has invalid dimensions.")
        }
        let scale = min(2, 4096 / max(width, height))
        let pixels = CGRect(x: 0, y: 0, width: ceil(width * scale), height: ceil(height * scale))
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw FileOperationError("The PDF page could not be rasterized.")
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(pixels)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: pixels, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage(), let bytes = png(image) else {
            throw FileOperationError("The PNG could not be encoded.")
        }
        return bytes
    }
}
