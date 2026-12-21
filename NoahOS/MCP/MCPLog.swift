import Foundation

/// A plain-text log of what AI tools did and what was refused, one line each, in this app's own Logs folder
/// (`~/Library/Containers/com.noahshrader.NoahOSNotes/Data/Library/Logs/NoahOS/mcp.log`). It holds a tool's name and a short summary
/// ("read Planner/Goals.md", "search “sleep”: 3"), never a note's text. When it passes a megabyte the old one becomes `mcp.log.1`.
enum MCPLog {
    static var url: URL {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/NoahOS", isDirectory: true)
        return logs.appendingPathComponent("mcp.log")
    }

    static func append(_ event: MCPEvent) {
        let line = "\(stamp(event.date)) \(event.isError ? "ERR" : "ok ") \(event.connection) \(event.tool): \(event.summary.replacingOccurrences(of: "\n", with: " "))\n"
        let file = url, folder = file.deletingLastPathComponent(), fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 1_000_000 {
            let old = folder.appendingPathComponent("mcp.log.1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: file, to: old)
        }
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file), let data = line.data(using: .utf8) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}
