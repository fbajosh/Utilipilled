import AppKit

enum FinderContext {
    static let bundleIdentifier = "com.apple.finder"

    static func selection() throws -> [URL] {
        let source = """
        tell application id "com.apple.finder"
            set itemURLs to {}
            repeat with selectedItem in (get selection)
                set end of itemURLs to URL of selectedItem
            end repeat
            return itemURLs
        end tell
        """
        let result = try run(source, error: "Finder selection could not be read.")
        return try (0..<result.numberOfItems).map { index in
            guard let address = result.atIndex(index + 1)?.stringValue,
                  let url = URL(string: address), url.isFileURL else {
                throw FileOperationError("Finder returned an item that is not a local file or folder.")
            }
            return url
        }
    }

    static func visibleDirectory() throws -> URL {
        let source = """
        tell application id "com.apple.finder"
            if (count of Finder windows) is 0 then
                return URL of desktop
            else
                return URL of target of front Finder window
            end if
        end tell
        """
        let result = try run(source, error: "Open a folder in Finder, then try Quick save to Finder location again.")
        guard let address = result.stringValue, let url = URL(string: address), url.isFileURL,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            throw FileOperationError("Finder’s current view does not have a folder. Open a folder and try again.")
        }
        return url
    }

    private static func run(_ source: String, error message: String) throws -> NSAppleEventDescriptor {
        var scriptError: NSDictionary?
        let result: NSAppleEventDescriptor? = NSAppleScript(source: source)?.executeAndReturnError(&scriptError)
        guard scriptError == nil, let result else {
            if (scriptError?[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 {
                throw FileOperationError("Allow Utilipilled to control Finder in System Settings → Privacy & Security → Automation, then try again.")
            }
            let detail = scriptError?[NSAppleScript.errorMessage] as? String
            throw FileOperationError(detail.map { "\(message) \($0)" } ?? message)
        }
        return result
    }
}
