import Foundation
import Darwin

struct FileOperationError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum OutputFiles {
    struct Reservations {
        private var names: [URL: Set<String>] = [:]
        private var caseSensitivity: [URL: Bool] = [:]

        mutating func available(_ preferred: URL) -> URL {
            let folder = preferred.deletingLastPathComponent().resolvingSymlinksInPath()
            let sensitive = caseSensitivity[folder] ?? ((try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
                .volumeSupportsCaseSensitiveNames == true)
            caseSensitivity[folder] = sensitive
            var index = 0
            while true {
                let url = OutputFiles.candidate(preferred, number: index)
                let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
                let key = sensitive ? name : name.folding(options: [.caseInsensitive], locale: nil)
                if !names[folder, default: []].contains(key), !OutputFiles.exists(url) {
                    names[folder, default: []].insert(key)
                    return url
                }
                index += 1
            }
        }
    }

    static func staging(in directory: URL, _ work: (URL) throws -> URL) throws -> URL {
        let stage = directory.appendingPathComponent(".Utilipilled-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: stage) }
        return try work(stage)
    }

    static func candidate(_ preferred: URL, number: Int) -> URL {
        guard number > 0 else { return preferred }
        let stem = preferred.deletingPathExtension().lastPathComponent
        let suffix = preferred.pathExtension.isEmpty ? "" : "." + preferred.pathExtension
        return preferred.deletingLastPathComponent().appendingPathComponent("\(stem) (\(number))\(suffix)")
    }

    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) == 0
        }
    }

    static func publish(_ staged: URL, preferred: URL, automaticSuffix: Bool) throws -> URL {
        var number = 0
        while true {
            let target = candidate(preferred, number: number)
            do {
                try moveExclusively(staged, to: target)
                return target
            } catch let error as POSIXError where error.code == .EEXIST && automaticSuffix {
                number += 1
            } catch let error as POSIXError where error.code == .EEXIST {
                throw FileOperationError("“\(target.lastPathComponent)” already exists. Choose a different name.")
            }
        }
    }

    static func moveExclusively(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        let from = files.fileSystemRepresentation(withPath: source.path)
        let to = files.fileSystemRepresentation(withPath: destination.path)
        if renamex_np(from, to, UInt32(RENAME_EXCL)) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
