#if DEBUG
import Foundation

/// Debug builds only: the launch arguments the `-dev…` flags are read from, in one place. Compiled out of Release builds.
enum LaunchArguments {
    /// The argument after `flag` (`-devWorkspace <folder>`): nil if there is no such flag, or nothing after it.
    static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
}
#endif
