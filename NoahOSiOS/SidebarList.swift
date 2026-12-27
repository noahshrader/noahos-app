import SwiftUI
import UIKit

/// The sidebar's folders and tags, as the system's own collapsible list (the one Apple Notes' sidebar is): the sections' headings
/// and folders with folders in them have a chevron that rolls their rows open and closed, and a tap anywhere else on a row opens it.
struct SidebarList: UIViewControllerRepresentable {
    /// What is above the folders, as a row of the list that scrolls with it: the planner's cards (`PlannerProgressCards`), when there are any.
    let cards: AnyView?
    /// The folders kept above the others (the planner's), rows that do not open out.
    let pinned: [PinnedFolder]
    let folders: [FolderNode]
    let tags: [TagCount]
    let open: (SidebarItem) -> Void
    let refresh: () -> Void
    /// The room at the bottom that the screen's own bar takes: the list runs under it, and its end stops clear of it.
    let bottomInset: CGFloat
    /// The lines that were open when the person last left them, if they have chosen any; otherwise the list opens as it starts.
    let expanded: Set<String>?
    /// Called with the lines that are open, whenever the person opens or closes one.
    let expansionChanged: (Set<String>) -> Void
    /// What a folder's menu (held down) does.
    let folderActions: FolderActions

    func makeUIViewController(context: Context) -> SidebarController {
        let controller = SidebarController()
        if let expanded { controller.expanded = expanded }
        return controller
    }

    func updateUIViewController(_ controller: SidebarController, context: Context) {
        controller.onOpen = open
        controller.onRefresh = refresh
        controller.bottomInset = bottomInset
        controller.onExpansionChange = expansionChanged
        controller.folderActions = folderActions
        controller.cards = cards
        controller.show(pinned: pinned, folders: folders, tags: tags)
    }
}

/// What the menu on a folder does, as the Mac's does: a new note or folder in it, its name changed, it moved into another folder, its folders
/// put in name order, and it deleted (asked first: `requestDelete`, which the swipe on its row does too). The inbox's folder is kept as it is
/// (`inbox`): nothing is added in it, and it is not renamed, moved or deleted.
struct FolderActions {
    let inbox: InboxSettings
    let newNote: (_ folder: String) -> Void
    let newFolder: (_ parent: String) -> Void
    let rename: (_ folder: String) -> Void
    let move: (_ folder: String, _ parent: String) -> Void
    let sortFolders: (_ parent: String, _ names: [String], _ ascending: Bool) -> Void
    let requestDelete: (_ folder: String) -> Void
}

/// One line of the list: a heading, a folder or a tag.
private nonisolated struct Entry: Hashable, Sendable {
    enum Kind { case heading, folder, tag, cards }
    let kind: Kind
    /// The folder's path or the tag's name; the heading's title.
    let value: String
    let title: String
    let count: Int
    let hasChildren: Bool
    /// A folder's symbol.
    var symbol = "folder"

    /// What stays the same when the numbers change, so that a folder is as open as it was.
    var id: String { "\(kind):\(value)" }

    static func heading(_ title: String) -> Entry { Entry(kind: .heading, value: title, title: title, count: 0, hasChildren: true) }
}

final class SidebarController: UICollectionViewController {
    private nonisolated enum Section: Hashable, Sendable { case cards, folders, tags }

    var onOpen: (SidebarItem) -> Void = { _ in }
    var onRefresh: () -> Void = {}
    var onExpansionChange: (Set<String>) -> Void = { _ in }
    var folderActions = FolderActions(inbox: InboxSettings(), newNote: { _ in }, newFolder: { _ in }, rename: { _ in }, move: { _, _ in }, sortFolders: { _, _, _ in }, requestDelete: { _ in })
    /// The row above the folders, if there is one: its view is made again whenever the list is told of a change (`cardsChanged`).
    var cards: AnyView? { didSet { if isViewLoaded { cardsChanged() } } }
    private static let cardsEntry = Entry(kind: .cards, value: "cards", title: "", count: 0, hasChildren: false)
    var bottomInset: CGFloat = 0 { didSet { if isViewLoaded { view.setNeedsLayout() } } }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Entry>!
    private var shown: (pinned: [PinnedFolder], folders: [FolderNode], tags: [TagCount])?
    /// The lines that are open: the folders' heading to begin with, as on the Mac; tags are folded.
    var expanded: Set<String> = [Entry.heading("Folders").id]

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())      // the list's layout is set in `viewDidLoad`, which its swipes need `self` for
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let extra = max(0, bottomInset - view.safeAreaInsets.bottom)   // what the system's own insets leave out
        if collectionView.contentInset.bottom != extra {
            collectionView.contentInset.bottom = extra
            collectionView.verticalScrollIndicatorInsets.bottom = extra
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] section, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
            if self?.dataSource.sectionIdentifier(for: section) == .cards {
                configuration.showsSeparators = false      // the cards are not a row of a list
            } else {
                configuration.headerMode = .firstItemInSection
                configuration.headerTopPadding = HeadingRowRoom.afterSection      // with the heading's own margin above its text, the room above a heading that every list of the phone leaves (`PhoneLayout.sectionGap`)
                configuration.trailingSwipeActionsConfigurationProvider = { self?.swipeActions(forItemAt: $0) }
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        let cardsRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Entry> { [weak self] cell, _, _ in
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration { self?.cards ?? AnyView(EmptyView()) }
                .margins(.horizontal, SectionCard.inset).margins(.top, 8).margins(.bottom, 0)      // nothing under the cards: the next heading's room is measured from their edge
        }
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Entry> { cell, _, entry in
            var content: UIListContentConfiguration
            switch entry.kind {
            case .heading:
                content = .prominentInsetGroupedHeader()
                content.text = entry.title
                cell.accessories = [.outlineDisclosure(options: .init(style: .header))]
            case .cards: return      // made by `cardsRegistration`
            case .folder, .tag:
                content = .cell()
                content.text = entry.title
                content.image = UIImage(systemName: entry.kind == .folder ? entry.symbol : "number")
                content.imageProperties.tintColor = .label      // as the name is, not the accent
                var accessories: [UICellAccessory] = []
                if entry.count > 0 { accessories.append(.label(text: entry.count.formatted())) }
                accessories.append(entry.hasChildren ? .outlineDisclosure() : .disclosureIndicator())
                cell.accessories = accessories
                // A folder in a folder is indented by its level: the list puts a row at its indentation or its margin, whichever is the
                // larger, so the margin is moved into the row's content, for the indentation to come on top of it.
                content.directionalLayoutMargins.leading = cell.directionalLayoutMargins.leading
                cell.directionalLayoutMargins.leading = 0
                cell.indentationWidth = 12
            }
            cell.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, entry in
            entry.kind == .cards ? view.dequeueConfiguredReusableCell(using: cardsRegistration, for: indexPath, item: entry)
                                 : view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: entry)
        }
        var sections = NSDiffableDataSourceSnapshot<Section, Entry>()
        sections.appendSections([.cards, .folders, .tags])      // in this order, whichever is filled first
        dataSource.apply(sections, animatingDifferences: false)
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] in self?.setExpanded($0, true) }
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] in self?.setExpanded($0, false) }

        collectionView.alwaysBounceVertical = true      // so that a short list can still be pulled down to reload
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in
            self?.onRefresh()
            self?.collectionView.refreshControl?.endRefreshing()
        })
    }

    func show(pinned: [PinnedFolder], folders: [FolderNode], tags: [TagCount]) {
        loadViewIfNeeded()
        guard shown?.pinned != pinned || shown?.folders != folders || shown?.tags != tags else { return }      // the app's state changed, not the sidebar's
        shown = (pinned, folders, tags)
        var folderLines = NSDiffableDataSourceSectionSnapshot<Entry>()
        if !pinned.isEmpty || !folders.isEmpty {
            let heading = Entry.heading("Folders")
            folderLines.append([heading])
            folderLines.append(pinned.map { Entry(kind: .folder, value: $0.folder.id, title: $0.folder.name, count: $0.folder.ownCount, hasChildren: false, symbol: $0.symbol) }, to: heading)
            func add(_ nodes: [FolderNode], to parent: Entry) {
                let entries = nodes.map { Entry(kind: .folder, value: $0.id, title: $0.name, count: $0.ownCount, hasChildren: $0.children?.isEmpty == false) }
                folderLines.append(entries, to: parent)
                for (node, entry) in zip(nodes, entries) where entry.hasChildren { add(node.children ?? [], to: entry) }
            }
            add(folders, to: heading)
        }
        var tagLines = NSDiffableDataSourceSectionSnapshot<Entry>()
        if !tags.isEmpty {
            let heading = Entry.heading("Tags")
            tagLines.append([heading])
            tagLines.append(tags.map { Entry(kind: .tag, value: $0.name, title: $0.name, count: $0.count, hasChildren: false) }, to: heading)
        }
        apply(folderLines, to: .folders)
        apply(tagLines, to: .tags)
        cardsChanged()
    }

    /// The row of cards is shown, drawn again or taken away (the first time, and whenever what it holds may have changed).
    private func cardsChanged() {
        guard dataSource != nil else { return }
        var lines = NSDiffableDataSourceSectionSnapshot<Entry>()
        if cards != nil { lines.append([Self.cardsEntry]) }
        let shown = dataSource.snapshot(for: .cards).items.contains(Self.cardsEntry)
        dataSource.apply(lines, to: .cards, animatingDifferences: view.window != nil && shown != (cards != nil))
        if cards != nil, shown {
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems([Self.cardsEntry])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func setExpanded(_ entry: Entry, _ isOpen: Bool) {
        if isOpen { expanded.insert(entry.id) } else { expanded.remove(entry.id) }
        onExpansionChange(expanded)
    }

    /// Opens the lines that were open, and shows the list: rolling, if it is on screen.
    private func apply(_ lines: NSDiffableDataSourceSectionSnapshot<Entry>, to section: Section) {
        var lines = lines
        lines.expand(lines.items.filter { expanded.contains($0.id) })
        dataSource.apply(lines, to: section, animatingDifferences: view.window != nil)
    }

    /// A folder, held down, has the Mac's menu on a folder.
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let entry = dataSource.itemIdentifier(for: indexPath), entry.kind == .folder else { return nil }
        return UIContextMenuConfiguration { [weak self] _ in self?.menu(forFolder: entry.value) }
    }

    /// A folder's row, swiped from the right, has a Delete button and nothing more: a long swipe does not delete, and the button only asks.
    private func swipeActions(forItemAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let entry = dataSource.itemIdentifier(for: indexPath), entry.kind == .folder, !folderActions.inbox.protects(entry.value) else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            self?.folderActions.requestDelete(entry.value)
            done(false)      // the row stays until the question is answered
        }
        delete.image = UIImage(systemName: "trash")
        let actions = UISwipeActionsConfiguration(actions: [delete])
        actions.performsFirstActionWithFullSwipe = false
        return actions
    }

    private func menu(forFolder path: String) -> UIMenu? {
        let inbox = folderActions.inbox
        var items: [UIMenuElement] = []
        if inbox.allowsAdding(to: path) {
            items.append(UIAction(.newNote) { [weak self] _ in self?.folderActions.newNote(path) })
            items.append(UIAction(.newFolder) { [weak self] _ in self?.folderActions.newFolder(path) })
        }
        if !inbox.protects(path) {
            items.append(UIAction(.rename) { [weak self] _ in self?.folderActions.rename(path) })
            if let move = moveMenu(forFolder: path) { items.append(move) }
        }
        if let names = shown?.folders.folders(in: path).map(\.name), !names.isEmpty {   // only a folder that has folders in it has an order to change
            items.append(UIMenu(VaultMenuAction.sortFolders, children: [
                UIAction(.nameAscending) { [weak self] _ in self?.folderActions.sortFolders(path, names, true) },
                UIAction(.nameDescending) { [weak self] _ in self?.folderActions.sortFolders(path, names, false) },
            ]))
        }
        if !inbox.protects(path) {
            items.append(UIMenu(options: .displayInline, children: [
                UIAction(.delete) { [weak self] _ in self?.folderActions.requestDelete(path) },
            ]))
        }
        return items.isEmpty ? nil : UIMenu(children: items)
    }

    /// "Move To": the places the folder can go, the top level and then the folders as they are nested, each one that has folders in it a submenu with
    /// "Move Here" and the folders in it. Nil when there is nowhere else for it to go.
    private func moveMenu(forFolder path: String) -> UIMenu? {
        guard let places = shown?.folders.destinations(forMoving: path, inbox: folderActions.inbox), places.topLevel || !places.folders.isEmpty else { return nil }
        let image = UIImage(systemName: VaultMenuAction.moveTo.symbol ?? "folder")
        func action(_ title: String, into parent: String) -> UIAction { UIAction(title: title, image: image) { [weak self] _ in self?.folderActions.move(path, parent) } }
        func elements(_ places: [MoveDestination]) -> [UIMenuElement] {
            places.map { place in
                guard !place.children.isEmpty else { return action(place.name, into: place.path) }
                let here = place.isAllowed ? [UIMenu(options: .displayInline, children: [UIAction(.moveHere) { [weak self] _ in self?.folderActions.move(path, place.path) }])] : []
                return UIMenu(title: place.name, image: image, children: here + elements(place.children))
            }
        }
        return UIMenu(VaultMenuAction.moveTo, children: (places.topLevel ? [action(VaultMenuAction.topLevel.title, into: "")] : []) + elements(places.folders))
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let kind = dataSource.itemIdentifier(for: indexPath)?.kind else { return false }
        return kind != .heading && kind != .cards
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let entry = dataSource.itemIdentifier(for: indexPath) else { return }
        switch entry.kind {
        case .heading, .cards: break
        case .folder: onOpen(.folder(entry.value))
        case .tag: onOpen(.tag(entry.value))
        }
    }
}

extension UIAction {
    /// A menu item of the shared words and symbols (`VaultMenuAction`).
    convenience init(_ action: VaultMenuAction, handler: @escaping UIActionHandler) {
        self.init(title: action.title, image: action.symbol.flatMap { UIImage(systemName: $0) }, attributes: action.isDestructive ? .destructive : [], handler: handler)
    }
}

extension UIMenu {
    convenience init(_ action: VaultMenuAction, children: [UIMenuElement]) {
        self.init(title: action.title, image: action.symbol.flatMap { UIImage(systemName: $0) }, children: children)
    }
}
