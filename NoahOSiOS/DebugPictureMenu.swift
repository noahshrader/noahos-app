#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devPictureMenu` (with `-devWorkspace` on a disposable workspace holding `pic.png` and `Notes/E.md` with `![[pic.png]]` among its text, and `-devFolder Notes
/// -devNote Notes/E.md`) checks the menu of a picture, which a touch and hold brings up (the simulator cannot hold): that it is there on the picture and nowhere else, has Copy,
/// Save to Photos and Delete, that Copy puts the picture on the pasteboard, and that Delete asks first and then takes the picture out of the note and leaves its file.
enum PictureMenuScenario {
    @MainActor static func run(workspaceRoot: URL) async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { $0.contains("pic.png") }) else { s.check("the note opened", false); s.finish() }
        func wait() async { try? await Task.sleep(for: .milliseconds(700)) }
        await wait()
        var picture: CGRect?
        tv.textLayoutManager?.enumerateTextLayoutFragments(from: tv.textLayoutManager?.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? PreviewFragment, let box = fragment.embedRect {
                picture = box.offsetBy(dx: fragment.layoutFragmentFrame.minX + tv.textContainerInset.left, dy: fragment.layoutFragmentFrame.minY + tv.textContainerInset.top)
            }
            return picture == nil
        }
        guard let box = picture else { s.check("the picture is drawn", false); s.finish() }
        let middle = CGPoint(x: box.midX, y: box.midY)
        s.check("there is no menu away from the picture", tv.pictureMenu.menu(at: CGPoint(x: box.midX, y: box.maxY + 200)) == nil)
        guard let menu = tv.pictureMenu.menu(at: middle) else { s.check("there is a menu on the picture", false); s.finish() }
        let actions = menu.children.compactMap { $0 as? UIAction }
        s.check("the menu has Copy, Save to Photos and Delete (\(actions.map(\.title)))", actions.map(\.title) == ["Copy", "Save to Photos", "Delete"] && actions[2].attributes.contains(.destructive))
        if ProcessInfo.processInfo.arguments.contains("-devHold") {      // the question the note's screen asks, to look at
            actions[2].performWithSender(nil, target: nil)
            try? await Task.sleep(for: .seconds(12))
            s.finish()
        }
        UIPasteboard.general.items = []
        actions[0].performWithSender(nil, target: nil)
        s.check("Copy puts the picture on the pasteboard", UIPasteboard.general.hasImages)
        var asked: PictureDeletion?
        tv.pictureMenu.askToDelete = { asked = $0 }
        actions[2].performWithSender(nil, target: nil)
        s.check("Delete asks first, and names the picture, and takes nothing out yet", asked?.name == "pic.png" && tv.text.contains("![[pic.png]]"))
        asked?.remove()
        await wait()
        s.check("…and once it is answered yes the picture is out of the note, with its line and one line break", tv.text.hasSuffix("before the picture\n\n\nafter the picture\n"))
        s.check("…and its file is still in the workspace", FileManager.default.fileExists(atPath: workspaceRoot.appendingPathComponent("pic.png").path))
        tv.undoManager?.undo()
        await wait()
        s.check("…and undo brings it back", tv.text.contains("![[pic.png]]"))
        s.finish()
    }
}
#endif
