import Foundation

/// How the workspace folder is picked and remembered, the same on the Mac and the phone (what each does when a workspace is opened is its own: `WorkspaceCore.open`).
extension WorkspaceCore {
    /// A folder was picked: access to it is started, it is opened, and remembered for the next launch (what else changes when a workspace is opened is each app's: `open`). Whatever goes wrong is said.
    final func choose(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error): errorMessage = error.localizedDescription
        case .success(let picked):
            let started = picked.startAccessingSecurityScopedResource()
            if !started, let message = accessNotGrantedMessage { errorMessage = message; return }
            let problem = remember(picked)
            open(picked, scopeStarted: started, remembering: true)
            if let problem { errorMessage = problem }      // after `open`, which clears what was said before: the workspace is open, and will not be next launch
        }
    }

    /// Remembers the folder the person chose, so that the next launch opens it. Nil if it was, else what went wrong.
    func remember(_ folder: URL) -> String? {
        do { UserDefaults.standard.set(try WorkspaceBookmark.make(for: folder), forKey: bookmarkKey); return nil }
        catch { return "Could not remember the folder: \(error.localizedDescription)" }
    }

    /// The folder remembered, and whether access to it was started (to be let go of when another is opened). Nil if none is, or it can no longer be opened (said).
    func remembered() -> (url: URL, scopeStarted: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        guard let (saved, stale) = try? WorkspaceBookmark.resolve(data) else {
            errorMessage = "The saved workspace folder can no longer be opened. Choose it again."
            return nil
        }
        let started = saved.startAccessingSecurityScopedResource()
        if stale, let fresh = try? WorkspaceBookmark.make(for: saved) { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        return (saved, started)
    }
}
