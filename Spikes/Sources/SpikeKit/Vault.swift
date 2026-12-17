import Foundation

public enum Vault {
    /// All Markdown files under `root`, skipping dot-directories (.obsidian, .trash, ...).
    public static func markdownFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                    options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let url as URL in e where url.pathExtension.lowercased() == "md" {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { out.append(url) }   // not a folder named "x.md"
        }
        return out.sorted { $0.path < $1.path }
    }
}

/// Byte-level diff: longest common prefix/suffix. A "small edit" must leave a small middle.
public struct ByteDiff {
    public let prefix: Int, suffix: Int, oldMiddle: Int, newMiddle: Int
    public var identical: Bool { oldMiddle == 0 && newMiddle == 0 }
    public init(_ a: Data, _ b: Data) {
        let a = [UInt8](a), b = [UInt8](b)
        let m = min(a.count, b.count)
        var p = 0; while p < m && a[p] == b[p] { p += 1 }
        var s = 0; while s < m - p && a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        prefix = p; suffix = s; oldMiddle = a.count - p - s; newMiddle = b.count - p - s
    }
}
