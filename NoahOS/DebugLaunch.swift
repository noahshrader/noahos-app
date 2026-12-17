#if DEBUG
import Foundation

extension VaultStore {
    /// Debug builds only. `-devVault <path>` opens a folder without the picker (for UI checks and screenshots);
    /// `-devNote <relative path>` also selects a note. Compiled out of Release builds.
    func openDebugLaunchVault() -> Bool {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let path = value("-devVault") else { return false }
        open(URL(fileURLWithPath: path))
        noteSelection = value("-devNote")
        return true
    }
}
#endif
