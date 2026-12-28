import Foundation
import Darwin

enum RenameMatch: String, CaseIterable { case literal = "Literal", wildcard = "Wildcard", regex = "Regex" }
enum RenameFormat: String, CaseIterable {
    case index = "Name and index", counter = "Name and counter", date = "Name and date"
}

enum RenameOperation {
    case replace(find: String, replacement: String, match: RenameMatch, caseSensitive: Bool)
    case add(String, before: Bool)
    case format(String, style: RenameFormat, before: Bool, start: Int)
}

struct RenameOptions {
    var operation: RenameOperation
    var includeExtensions = false
    var numberDuplicates = false
}

struct RenameIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct RenameIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let createdSeconds: Int
    let createdNanoseconds: Int
}

struct RenameItem {
    let url: URL
    let isDirectory: Bool
    let identity: RenameIdentity
}

struct RenameEntry: Identifiable {
    let source: RenameItem
    let destination: URL
    var id: URL { source.url }
    var changed: Bool { !source.url.lastPathComponent.utf8.elementsEqual(destination.lastPathComponent.utf8) }
}

struct RenameEngine {
    private struct DestinationKeys {
        private var caseSensitivity: [URL: Bool] = [:]

        mutating func key(for url: URL) throws -> String {
            let parent = url.deletingLastPathComponent()
            let sensitive: Bool
            if let known = caseSensitivity[parent] {
                sensitive = known
            } else {
                sensitive = try parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                    .volumeSupportsCaseSensitiveNames ?? false
                caseSensitivity[parent] = sensitive
            }
            let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
            return parent.path + "/" + (sensitive ? name : name.folding(options: [.caseInsensitive], locale: nil))
        }
    }

    private let files: FileManager
    private let move: (URL, URL) throws -> Void

    init(files: FileManager = .default, move: ((URL, URL) throws -> Void)? = nil) {
        self.files = files
        self.move = move ?? Self.moveExclusively
    }

    func items(at urls: [URL]) throws -> [RenameItem] {
        var seen = Set<String>()
        return try urls.compactMap { input in
            guard input.isFileURL, !input.lastPathComponent.isEmpty, input.path != "/" else {
                throw RenameIssue("The selection contains an item that cannot be renamed.")
            }
            let parent = input.deletingLastPathComponent().resolvingSymlinksInPath()
            let url = parent.appendingPathComponent(input.lastPathComponent)
            guard seen.insert(url.path).inserted else { return nil }
            guard let item = try inspect(url) else {
                throw RenameIssue("“\(input.lastPathComponent)” is no longer available.")
            }
            return item
        }.sorted {
            let order = $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
    }

    func preview(_ items: [RenameItem], options: RenameOptions, date: Date = Date()) throws -> [RenameEntry] {
        let transform = try nameTransform(options.operation, date: date)
        let entries = try items.enumerated().map { offset, item in
            let original = item.url.lastPathComponent
            let ext = options.includeExtensions || item.isDirectory ? "" : (original as NSString).pathExtension
            let stem = ext.isEmpty ? original : (original as NSString).deletingPathExtension
            let changedStem = try transform(stem, offset)
            let name = ext.isEmpty ? changedStem : changedStem + "." + ext
            guard !changedStem.isEmpty else { throw RenameIssue("“\(original)” would have an empty name.") }
            return try entry(item, named: name)
        }
        return options.numberDuplicates ? try numberDuplicates(in: entries) : entries
    }

    private func numberDuplicates(in entries: [RenameEntry]) throws -> [RenameEntry] {
        var keys = DestinationKeys()
        let destinations = try entries.map { try keys.key(for: $0.destination) }
        var counts: [String: Int] = [:]
        for destination in destinations { counts[destination, default: 0] += 1 }
        // Keep all original proposals reserved so numbering cannot displace a
        // different preview row that already targets a numbered name.
        var reserved = Set(destinations)
        var nextNumber: [String: Int] = [:]
        return try zip(entries, destinations).map { proposal, destination in
            guard proposal.changed, counts[destination, default: 0] > 1 else { return proposal }
            let name = proposal.destination.lastPathComponent as NSString
            let ext = proposal.source.isDirectory ? "" : name.pathExtension
            let stem = ext.isEmpty ? name as String : name.deletingPathExtension
            var number = nextNumber[destination, default: 1]
            while true {
                let suffix = " (\(number))"
                let candidate = try entry(proposal.source, named: stem + suffix + (ext.isEmpty ? "" : "." + ext))
                number += 1
                let key = try keys.key(for: candidate.destination)
                if !reserved.contains(key), try inspect(candidate.destination) == nil {
                    reserved.insert(key)
                    nextNumber[destination] = number
                    return candidate
                }
            }
        }
    }

    private func nameTransform(_ operation: RenameOperation, date: Date) throws -> (String, Int) throws -> String {
        switch operation {
        case let .replace(find, replacement, mode, caseSensitive):
            guard !find.isEmpty else { return { name, _ in name } }
            let pattern: String
            switch mode {
            case .literal: pattern = NSRegularExpression.escapedPattern(for: find)
            case .wildcard:
                pattern = find.unicodeScalars.map {
                    switch $0 {
                    case "*": return "(.*)"
                    case "?": return "(.)"
                    default: return NSRegularExpression.escapedPattern(for: String($0))
                    }
                }.joined()
            case .regex: pattern = find
            }
            let expression: NSRegularExpression
            var flags: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
            if mode == .wildcard { flags.insert(.dotMatchesLineSeparators) }
            do { expression = try NSRegularExpression(pattern: pattern, options: flags) }
            catch { throw RenameIssue("The regular expression is invalid.") }
            let template = mode == .literal ? NSRegularExpression.escapedTemplate(for: replacement) : replacement
            return { name, _ in
                let range = NSRange(name.startIndex..<name.endIndex, in: name)
                if mode != .wildcard {
                    return expression.stringByReplacingMatches(in: name, range: range, withTemplate: template)
                }
                let output = NSMutableString(string: name)
                for match in expression.matches(in: name, range: range).reversed() where match.range.length > 0 {
                    let value = expression.replacementString(for: match, in: name, offset: 0, template: template)
                    output.replaceCharacters(in: match.range, with: value)
                }
                return output as String
            }
        case let .add(text, before):
            return { name, _ in before ? text + name : name + text }
        case let .format(name, style, before, start):
            guard !name.isEmpty else { return { original, _ in original } }
            guard style == .date || start >= 0 else { throw RenameIssue("Enter a valid starting number.") }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let dateSuffix = style == .date ? formatter.string(from: date) : ""
            return { _, offset in
                let suffix: String
                if style == .date {
                    suffix = dateSuffix
                } else {
                    let (number, overflow) = start.addingReportingOverflow(offset)
                    guard !overflow else { throw RenameIssue("The starting number is too large.") }
                    suffix = style == .counter ? String(format: "%05ld", number) : String(number)
                }
                return before ? suffix + " " + name : name + " " + suffix
            }
        }
    }

    private func entry(_ source: RenameItem, named name: String) throws -> RenameEntry {
        guard !name.isEmpty, name != ".", name != "..",
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\0")) == nil else {
            throw RenameIssue("“\(name)” is not a valid filename.")
        }
        let destination = source.url.deletingLastPathComponent().appendingPathComponent(name)
        return RenameEntry(source: source, destination: destination)
    }

    func validate(_ entries: [RenameEntry]) throws {
        let changed = entries.filter(\.changed)
        guard !changed.isEmpty else { return }
        var keys = DestinationKeys()
        let sourceKeys = Set(try changed.map { try keys.key(for: $0.source.url) })
        var destinationKeys = Set<String>()
        let changedFolders = Set(changed.filter { $0.source.isDirectory }.map { $0.source.url.path })
        for entry in entries {
            let name = entry.destination.lastPathComponent
            if !destinationKeys.insert(try keys.key(for: entry.destination)).inserted {
                throw RenameIssue("More than one item would be named “\(name)” in the same folder.")
            }
            var parent = entry.source.url.deletingLastPathComponent()
            while parent.path != "/" && !parent.path.isEmpty {
                if changedFolders.contains(parent.path) {
                    throw RenameIssue("Rename a folder and the items inside it in separate batches.")
                }
                parent.deleteLastPathComponent()
            }
        }
        for entry in changed {
            guard try inspect(entry.source.url)?.identity == entry.source.identity else {
                throw RenameIssue("“\(entry.source.url.lastPathComponent)” has moved or been replaced.")
            }
            if let existing = try inspect(entry.destination) {
                // On a case-sensitive volume with normalization aliases, the
                // directory entry can also resolve to the source itself.
                let destinationKey = try keys.key(for: entry.destination)
                let sourceKey = try keys.key(for: entry.source.url)
                let isSelectedEntry = destinationKey == sourceKey
                    ? existing.identity == entry.source.identity
                    : sourceKeys.contains(destinationKey)
                guard isSelectedEntry else {
                    throw RenameIssue("“\(entry.destination.lastPathComponent)” already exists in its folder.")
                }
            }
        }
    }

    func execute(_ entries: [RenameEntry]) throws -> [RenameEntry] {
        try validate(entries)
        let changed = entries.filter(\.changed)
        struct Step {
            let entry: RenameEntry
            let temporary: URL
            var location: URL
        }
        var steps = changed.map { entry in
            Step(entry: entry,
                 temporary: entry.source.url.deletingLastPathComponent().appendingPathComponent(".Utilipilled-\(UUID().uuidString)"),
                 location: entry.source.url)
        }
        func relocate(_ index: Int, to url: URL) throws {
            let from = steps[index].location
            guard try inspect(from)?.identity == steps[index].entry.source.identity else {
                throw RenameIssue("“\(from.lastPathComponent)” has moved or been replaced.")
            }
            try move(from, url)
            steps[index].location = url
        }
        do {
            for index in steps.indices { try relocate(index, to: steps[index].temporary) }
            for index in steps.indices { try relocate(index, to: steps[index].entry.destination) }
        } catch {
            let failure = error
            // Free destination names before restoring any originals, including across cycles.
            for index in steps.indices.reversed() where steps[index].location == steps[index].entry.destination {
                if steps[index].location.path.utf8.elementsEqual(steps[index].entry.source.url.path.utf8) { continue }
                try? relocate(index, to: steps[index].temporary)
            }
            for index in steps.indices.reversed() where steps[index].location == steps[index].temporary {
                try? relocate(index, to: steps[index].entry.source.url)
            }
            let stranded = steps.filter { !$0.location.path.utf8.elementsEqual($0.entry.source.url.path.utf8) }
            let recovery = stranded.isEmpty ? "Any completed moves were restored." :
                "Could not restore these items:\n" + stranded.map {
                    "\($0.entry.source.url.lastPathComponent) → \($0.location.path)"
                }.joined(separator: "\n")
            throw RenameIssue("The batch stopped. \(failure.localizedDescription)\n\n\(recovery)")
        }
        return changed.map { entry in
            RenameEntry(source: RenameItem(url: entry.destination, isDirectory: entry.source.isDirectory,
                                          identity: entry.source.identity),
                        destination: entry.source.url)
        }
    }

    private func inspect(_ url: URL) throws -> RenameItem? {
        var info = stat()
        let result = lstat(files.fileSystemRepresentation(withPath: url.path), &info)
        if result != 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw Self.fileError(code, url: url)
        }
        let identity = RenameIdentity(device: info.st_dev, inode: info.st_ino,
                                      createdSeconds: info.st_birthtimespec.tv_sec,
                                      createdNanoseconds: info.st_birthtimespec.tv_nsec)
        return RenameItem(url: url, isDirectory: (info.st_mode & S_IFMT) == S_IFDIR, identity: identity)
    }

    static func moveExclusively(_ source: URL, _ destination: URL) throws {
        // Use the filesystem's atomic no-replace operation so a file created
        // after validation cannot be overwritten by a rename.
        let files = FileManager.default
        let from = files.fileSystemRepresentation(withPath: source.path)
        let to = files.fileSystemRepresentation(withPath: destination.path)
        let result = renamex_np(from, to, UInt32(RENAME_EXCL))
        if result != 0 { throw fileError(errno, url: destination) }
    }

    private static func fileError(_ code: Int32, url: URL) -> RenameIssue {
        RenameIssue("“\(url.lastPathComponent)” — \(String(cString: strerror(code)))")
    }
}
