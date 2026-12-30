import UIKit
import Photos

/// What the person is asked to confirm when they choose Delete on a picture in a note: its name for the question, and taking it out of the note, which is done only
/// once it is answered yes (`confirmingDeletion`).
struct PictureDeletion {
    let name: String
    let remove: @MainActor () -> Void
}

/// The menu that a touch and hold on a picture in a note brings up: Copy, Save to Photos and Delete, in the words and symbols the workspace's other menus use
/// (`WorkspaceMenuAction`). A hold anywhere else is the text's own. The picture is lifted out of the note while the menu is up, as a picture in a list is.
@MainActor final class PictureMenu: NSObject, UIContextMenuInteractionDelegate {
    private weak var view: NoteUITextView?
    var askToDelete: ((PictureDeletion) -> Void)?      // (not private: `-devPictureMenu` takes the question)
    /// A picture is to be taken out of the note: the offset of the line it is on.
    private var remove: ((Int) -> Void)?
    /// Something went wrong that the person should be told.
    private var notice: ((String) -> Void)?
    /// What the menu does that is not its own: the question before a delete is asked by the note's screen, and what is deleted is taken out of the note by its text.
    func connect(to coordinator: NoteTextView.Coordinator, askToDelete: @escaping (PictureDeletion) -> Void, notice: @escaping (String) -> Void) {
        self.askToDelete = askToDelete
        self.notice = notice
        remove = { [weak coordinator] in coordinator?.removePicture(atOffset: $0) }
    }

    /// The picture standing in for the one in the note while the menu is up.
    private var lifted: UIImageView?

    init(in view: NoteUITextView) {
        self.view = view
        super.init()
        view.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    /// The picture at the point (in the text view's coordinates): its file, where it is drawn, and the offset of its line.
    private func picture(at point: CGPoint) -> (url: URL, name: String, frame: CGRect, offset: Int)? {
        guard let view, let fragment = view.previewFragment(at: point), let look = fragment.embedLook, case .picture = look.content, let url = look.url,
              let box = fragment.embedRect, let offset = fragment.documentOffset else { return nil }
        let frame = box.offsetBy(dx: fragment.layoutFragmentFrame.minX + view.textContainerInset.left, dy: fragment.layoutFragmentFrame.minY + view.textContainerInset.top)
        return frame.contains(point) ? (url, look.name, frame, offset) : nil
    }

    /// The menu of the picture at the point, if there is one.
    func menu(at point: CGPoint) -> UIMenu? {
        guard let view, let picture = picture(at: point) else { return nil }
        var items = [
            UIAction(.copy) { [weak self] _ in if !Pasteboard.copy(pictureAt: picture.url) { self?.notice?("The picture could not be copied.") } },
            UIAction(.saveToPhotos) { [weak self] _ in self?.save(picture.url) },
        ]
        if view.isEditable {
            items.append(UIAction(.delete) { [weak self] _ in
                self?.askToDelete?(PictureDeletion(name: picture.name) { [weak self] in self?.remove?(picture.offset) })
            })
        }
        return UIMenu(children: items)
    }

    /// Adds the picture to the Photos library, asking to for the first time; the person is told if that is not allowed or fails.
    private func save(_ url: URL) {
        Task { @MainActor in
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) != .denied else {
                notice?("NoahOS does not have permission to add to Photos. Allow it in Settings.")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }
            } catch {
                notice?("The picture could not be saved to Photos.")
            }
        }
    }

    // MARK: UIContextMenuInteractionDelegate

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let view, let picture = picture(at: location), let menu = menu(at: location) else { return nil }
        let image = UIImageView(image: UIImage(contentsOfFile: picture.url.path))
        image.contentMode = .scaleAspectFit
        image.frame = picture.frame
        image.layer.cornerRadius = Radius.small
        image.clipsToBounds = true
        view.addSubview(image)
        lifted = image
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        lifted.map { UITargetedPreview(view: $0) }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        lifted.map { UITargetedPreview(view: $0) }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        animator?.addCompletion { [weak self] in
            self?.lifted?.removeFromSuperview()
            self?.lifted = nil
        }
        if animator == nil { lifted?.removeFromSuperview(); lifted = nil }
    }
}

extension NoteTextView.Coordinator {
    /// Takes the picture whose line has `offset` in it out of the note (it is deleted whole, with one line break), as one step of undo.
    func removePicture(atOffset offset: Int) {
        guard let view, !modelIsStale, view.isEditable, !view.isComposing else { return }
        let index = styler.model.lineIndex(at: offset)
        guard styler.model.objectLines.contains(index), styler.model.lines[index].soleEmbed != nil else { return }      // the note may have changed while the question was up
        view.apply(styler.model.removal(ofObject: index), selection: nil)
    }
}
