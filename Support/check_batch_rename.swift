import Foundation

@main enum BatchRenameChecks {
    static func main() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("Utilipilled-Rename-\(UUID().uuidString)")
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let engine = RenameEngine()
        func url(_ name: String) -> URL { directory.appendingPathComponent(name) }
        func create(_ name: String, contents: String) throws {
            try Data(contents.utf8).write(to: url(name), options: .withoutOverwriting)
        }
        func read(_ name: String) throws -> String { try String(contentsOf: url(name), encoding: .utf8) }
        func expect(_ condition: Bool, _ message: String, line: UInt = #line) {
            precondition(condition, "\(line): \(message)")
        }
        func rejects(_ task: () throws -> Void, _ message: String, line: UInt = #line) {
            do { try task() } catch { return }
            preconditionFailure("\(line): \(message)")
        }
        try create("Report-A12.csv", contents: "original")
        let report = try engine.items(at: [url("Report-A12.csv")])
        func preview(_ op: RenameOperation, includeExtensions: Bool = false) throws -> String {
            try engine.preview(report, options: RenameOptions(operation: op, includeExtensions: includeExtensions))[0]
                .destination.lastPathComponent
        }
        expect(try preview(.replace(find: "report-", replacement: "$1", match: .literal, caseSensitive: false))
               == "$1A12.csv", "Literal matching must escape captures")
        expect(try preview(.replace(find: "report", replacement: "x", match: .literal, caseSensitive: true))
               == "Report-A12.csv", "Case-sensitive matching")
        expect(try preview(.replace(find: "Report-?*", replacement: "$2-$1", match: .wildcard, caseSensitive: true))
               == "12-A.csv", "Wildcard captures")
        expect(try preview(.replace(find: #"Report-(\w)(\d+)"#, replacement: "$2_$1", match: .regex, caseSensitive: true))
               == "12_A.csv", "Regex captures")
        expect(try preview(.replace(find: "csv", replacement: "txt", match: .literal, caseSensitive: false),
                           includeExtensions: true) == "Report-A12.txt", "Include extension")
        expect(try preview(.add("New ", before: true)) == "New Report-A12.csv", "Prefix")
        expect(try preview(.add(" v2", before: false)) == "Report-A12 v2.csv", "Suffix before extension")
        expect(try preview(.format("Copy", style: .index, before: false, start: 2)) == "Copy 2.csv", "Index")
        expect(try preview(.format("Copy", style: .counter, before: true, start: 7)) == "00007 Copy.csv", "Counter")
        expect(try preview(.format("Copy", style: .date, before: false, start: 0)).hasPrefix("Copy 20"), "Date")
        rejects({ _ = try preview(.replace(find: "[", replacement: "", match: .regex, caseSensitive: true)) }, "Invalid regex")
        rejects({ _ = try preview(.add("/invalid", before: true)) }, "Invalid filename")

        try create("a", contents: "one")
        try create("b", contents: "two")
        try create("c", contents: "three")
        let items = try engine.items(at: [url("c"), url("a"), url("b")])
        let names = items.map { $0.url.lastPathComponent }
        expect(names == ["a", "b", "c"], "Deterministic ordering")
        let cycle = zip(items, ["b", "c", "a"]).map { RenameEntry(source: $0.0, destination: url($0.1)) }
        let inverse = try engine.execute(cycle)
        expect(try read("a") == "three" && read("b") == "one" && read("c") == "two", "Circular rename")
        _ = try engine.execute(inverse)
        expect(try read("a") == "one" && read("b") == "two" && read("c") == "three", "Undo")
        rejects({ try engine.validate([RenameEntry(source: items[0], destination: url("b"))]) }, "Unselected existing file")
        rejects({
            try engine.validate(items.map { RenameEntry(source: $0, destination: url("duplicate")) })
        }, "Duplicate destinations")

        for name in ["draft-a.csv", "draft-b.csv", "numbered.csv", "numbered (1).csv", "reserve.csv"] {
            try create(name, contents: name)
        }
        try files.createDirectory(at: url("Other"), withIntermediateDirectories: false)
        try create("Other/draft-c.csv", contents: "other")
        let duplicates = try engine.items(at: [
            url("draft-a.csv"), url("draft-b.csv"), url("numbered.csv"), url("reserve.csv"), url("Other/draft-c.csv")
        ])
        let operation = RenameOperation.replace(find: #"^draft-.*$|^reserve$"#,
                                                  replacement: "numbered", match: .regex, caseSensitive: true)
        let plain = try engine.preview(duplicates, options: RenameOptions(operation: operation))
        rejects({ try engine.validate(plain) }, "Numbering is off by default")
        let numbered = try engine.preview(duplicates, options: RenameOptions(operation: operation, numberDuplicates: true))
        let destinations = Dictionary(uniqueKeysWithValues: numbered.map {
            ($0.source.url.lastPathComponent, $0.destination.lastPathComponent)
        })
        expect(destinations == ["draft-a.csv": "numbered (2).csv", "draft-b.csv": "numbered (3).csv",
                                "reserve.csv": "numbered (4).csv", "numbered.csv": "numbered.csv",
                                "draft-c.csv": "numbered.csv"],
               "Number only same-folder duplicates, preserving the unchanged file and skipping occupied suffixes")
        let numberedUndo = try engine.execute(numbered)
        expect(try read("numbered (2).csv") == "draft-a.csv" && read("numbered (1).csv") == "numbered (1).csv",
               "Apply the preview without overwriting an existing numbered file")
        _ = try engine.execute(numberedUndo)
        expect(try read("draft-a.csv") == "draft-a.csv" && read("Other/draft-c.csv") == "other", "Undo numbered renames")

        let twoDrafts = try engine.items(at: [url("draft-a.csv"), url("draft-b.csv")])
        let sameName = RenameOperation.replace(find: #"^draft-.*$"#, replacement: "final", match: .regex, caseSensitive: true)
        let simpleNumbered = try engine.preview(twoDrafts, options: RenameOptions(operation: sameName, numberDuplicates: true))
        expect(simpleNumbered.map { $0.destination.lastPathComponent } == ["final (1).csv", "final (2).csv"],
               "Start an unoccupied group at one")

        var moves = 0
        let fault = RenameEngine { from, to in
            moves += 1
            if moves == 5 { throw RenameIssue("Injected failure during commit") }
            try RenameEngine.moveExclusively(from, to)
        }
        rejects({ _ = try fault.execute(cycle) }, "Injected move must fail")
        expect(try read("a") == "one" && read("b") == "two" && read("c") == "three", "Rollback after partial commit")
        expect(try !files.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix(".Utilipilled-") },
               "Rollback must clean staging paths")

        let newName = url("new")
        let race = RenameEngine { from, to in
            if to == newName { try create("new", contents: "arrived after validation") }
            try RenameEngine.moveExclusively(from, to)
        }
        rejects({ _ = try race.execute([RenameEntry(source: items[0], destination: newName)]) }, "Late collision")
        expect(try read("a") == "one" && read("new") == "arrived after validation", "Never overwrite a late arrival")

        try files.createDirectory(at: url("Folder.name"), withIntermediateDirectories: false)
        try create("Folder.name/payload", contents: "folder file")
        let folder = try engine.items(at: [url("Folder.name")])
        let plan = try engine.preview(folder, options: RenameOptions(operation: .add("-new", before: false)))
        let folderUndo = try engine.execute(plan)
        expect(try read("Folder.name-new/payload") == "folder file", "Rename whole folder name and preserve contents")
        _ = try engine.execute(folderUndo)
        let casePlan = try engine.preview(report, options: RenameOptions(operation:
            .replace(find: "Report", replacement: "report", match: .literal, caseSensitive: true)))
        let caseUndo = try engine.execute(casePlan)
        expect(try files.contentsOfDirectory(atPath: directory.path).contains("report-A12.csv"), "Case-only rename")
        _ = try engine.execute(caseUndo)
        try files.createSymbolicLink(at: url("link.csv"), withDestinationURL: url("missing.csv"))
        let link = try engine.items(at: [url("link.csv")])
        let linkPlan = try engine.preview(link, options: RenameOptions(operation: .add("-new", before: false)))
        _ = try engine.execute(linkPlan)
        expect(try files.destinationOfSymbolicLink(atPath: url("link-new.csv").path).hasSuffix("missing.csv"),
               "Rename the symlink itself")
        print("Batch Rename matching, formats, extensions, folders, symlinks, conflicts, circular moves, undo and rollback checks passed")
    }
}
