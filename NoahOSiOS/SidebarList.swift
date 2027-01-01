import SwiftUI
import UIKit

/// The sidebar's folders and tags, as the system's own collapsible list (the one Apple Notes' sidebar is): the sections' headings
/// and folders with folders in them have a chevron that rolls their rows open and closed, and a tap anywhere else on a row opens it.
struct SidebarList: UIViewControllerRepresentable {
    let folders: [FolderNode]
    let tags: [TagCount]
    let open: (SidebarItem) -> Void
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
        controller.bottomInset = bottomInset
        controller.onExpansionChange = expansionChanged
        controller.folderActions = folderActions
        controller.typography = context.environment.typography
        controller.showsPaper = context.environment.typography.showsPaper(in: context.environment.colorScheme)
        controller.show(folders: folders, tags: tags)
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

/// One line of the list: a folder or a tag; and a heading, which is not a line but the header of its section (it sticks at the top while the section is under it), kept as an `Entry` for
/// its name and for the key its open and shut state is kept under.
private nonisolated struct Entry: Hashable, Sendable {
    enum Kind { case heading, folder, tag }
    let kind: Kind
    /// The folder's path or the tag's name; the heading's title.
    let value: String
    let title: String
    let count: Int
    let hasChildren: Bool

    /// What stays the same when the numbers change, so that a folder is as open as it was.
    var id: String { "\(kind):\(value)" }

    static func heading(_ title: String) -> Entry { Entry(kind: .heading, value: title, title: title, count: 0, hasChildren: true) }
}

final class SidebarController: UICollectionViewController {
    /// The sections: the top folders that hold notes, as rows with no heading, a section for each top folder that only holds folders (`FolderNode.isGroup`: Projects,
    /// Areas, Resources, Archives), under a heading of its own with its folders under it, and the tags.
    private nonisolated enum Section: Hashable, Sendable { case folders, group(String), tags }
    /// The top folders that are sections now (their paths), in order.
    private var groupSections: [String] = []
    /// What each section shows when it is open, kept to show again when its heading is rolled open or shut.
    private var lines: [Section: NSDiffableDataSourceSectionSnapshot<Entry>] = [:]

    var onOpen: (SidebarItem) -> Void = { _ in }
    var onExpansionChange: (Set<String>) -> Void = { _ in }
    var folderActions = FolderActions(inbox: InboxSettings(), newNote: { _ in }, newFolder: { _ in }, rename: { _ in }, move: { _, _ in }, sortFolders: { _, _, _ in }, requestDelete: { _ in })
    /// The type of the rows and headings, in the theme's typefaces; set again (the rows redrawn) when the theme or the text size changes.
    /// Whether the paper page (`PaperBackground`) shows behind the list: the list paints nothing of its own over it.
    var showsPaper = false { didSet { if isViewLoaded, showsPaper != oldValue { collectionView.backgroundColor = showsPaper ? .clear : .systemBackground; collectionView.collectionViewLayout.invalidateLayout(); collectionView.reloadData() } } }
    var typography = Typography.phone() { didSet { if isViewLoaded, typography != oldValue { rule = Palette.Line.border; collectionView.reloadData() } } }
    /// The colour of the rules between rows, held: `Palette.Line.border` makes a new colour at each reading, and the list's layout asks for the rule's colour on every pass, where a colour that is
    /// never the same one reads as a rule that changed, which has the list lay out again, and again, until it stops the app (a "recursive layout loop"). Read again when the theme changes (`typography`).
    private var rule = Palette.Line.border
    var bottomInset: CGFloat = 0 { didSet { if isViewLoaded { view.setNeedsLayout() } } }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Entry>!
    private var shown: (folders: [FolderNode], tags: [TagCount])?
    /// The lines that are open: the folders' heading to begin with, as on the Mac; tags are folded.
    var expanded: Set<String> = []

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
        if showsPaper { collectionView.backgroundColor = .clear }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] section, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
            if self?.showsPaper == true { configuration.backgroundColor = .clear }      // the list's own page is the system's white
            configuration.trailingSwipeActionsConfigurationProvider = { self?.swipeActions(forItemAt: $0) }
            let identifier = self?.dataSource.sectionIdentifier(for: section)
            let headings = self?.headings ?? [:]
            // no line under the last row of a section (`ruledRow`, as in every list of the phone), and none over the first of the folders, under the title
            configuration.itemSeparatorHandler = { [weak self] indexPath, separator in
                var separator = separator
                separator.color = self?.rule ?? Palette.Line.border      // a rule is a card's outline, in both appearances
                if let self, indexPath.item == self.dataSource.collectionView(self.collectionView, numberOfItemsInSection: indexPath.section) - 1 { separator.bottomSeparatorVisibility = .hidden }
                if identifier == .folders, indexPath.item == 0 { separator.topSeparatorVisibility = .hidden }
                return separator
            }
            if identifier != .folders {
                configuration.headerMode = identifier.flatMap { headings[$0] } == nil ? .none : .supplementary      // a heading sticks at the top while its section is under it; no tags, no heading
                // with the heading's own margin above its text, the room above a heading that every list of the phone leaves (`PhoneLayout.sectionGap`) after a section before it; the first
                // heading of the list, straight under the title, has the heading's own margin only, as the Inbox's first heading has
                let snapshot = self?.dataSource.snapshot()
                let hasSectionBefore = snapshot.map { snapshot in snapshot.sectionIdentifiers.prefix(section).contains { snapshot.numberOfItems(inSection: $0) > 0 || headings[$0] != nil } } ?? false      // one rolled shut still has its heading
                configuration.headerTopPadding = hasSectionBefore ? HeadingRowRoom.afterSection : 0
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Entry> { [unowned self] cell, _, entry in
            var content: UIListContentConfiguration
            switch entry.kind {
            case .heading:
                return      // a heading is its section's header (`headerRegistration`), not a line
            case .folder, .tag:
                content = .cell()
                content.text = entry.title
                content.textProperties.font = self.typography.themedPlatformFont(.body)
                content.textProperties.color = Palette.label
                content.image = UIImage(systemName: entry.kind == .folder ? "folder" : "number")
                content.imageProperties.tintColor = Palette.label      // as the name is, not the accent
                var accessories: [UICellAccessory] = []
                if entry.count > 0 { accessories.append(.label(text: entry.count.formatted(), options: .init(font: self.typography.themedPlatformFont(.body)))) }
                accessories.append(entry.hasChildren ? .outlineDisclosure() : .disclosureIndicator())
                cell.accessories = accessories
                // A folder in a folder is indented by its level: the list puts a row at its indentation or its margin, whichever is the
                // larger, so the margin is moved into the row's content, for the indentation to come on top of it.
                content.directionalLayoutMargins.leading = cell.directionalLayoutMargins.leading
                cell.directionalLayoutMargins.leading = 0
                cell.indentationWidth = 12
            }
            cell.contentConfiguration = content
            if self.showsPaper { cell.backgroundConfiguration = .clear() }      // nothing of the cell's own over the paper
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, entry in
            view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: entry)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] header, _, indexPath in
            guard let section = self.dataSource.sectionIdentifier(for: indexPath.section), let heading = self.headings[section] else { return }
            self.configure(header, as: heading)
        }
        dataSource.supplementaryViewProvider = { view, kind, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
        var sections = NSDiffableDataSourceSnapshot<Section, Entry>()
        sections.appendSections([.folders, .tags])      // in this order, whichever is filled first
        dataSource.apply(sections, animatingDifferences: false)
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] in self?.setExpanded($0, true) }
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] in self?.setExpanded($0, false) }
    }

    func show(folders: [FolderNode], tags: [TagCount]) {
        loadViewIfNeeded()
        guard shown?.folders != folders || shown?.tags != tags else { return }      // the app's state changed, not the sidebar's
        shown = (folders, tags)
        func add(_ nodes: [FolderNode], to parent: Entry?, in lines: inout NSDiffableDataSourceSectionSnapshot<Entry>) {
            let entries = nodes.map { Entry(kind: .folder, value: $0.id, title: $0.name, count: $0.ownCount, hasChildren: $0.children?.isEmpty == false) }
            lines.append(entries, to: parent)
            for (node, entry) in zip(nodes, entries) where entry.hasChildren { add(node.children ?? [], to: entry, in: &lines) }
        }
        let groups = folders.filter(\.isGroup), plain = folders.filter { !$0.isGroup }
        var folderLines = NSDiffableDataSourceSectionSnapshot<Entry>()
        add(plain, to: nil, in: &folderLines)
        let headingsBefore = headings
        headings = Dictionary(uniqueKeysWithValues: groups.map { (Section.group($0.id), Entry(kind: .heading, value: $0.id, title: $0.name, count: 0, hasChildren: true)) })
        headings[.tags] = tags.isEmpty ? nil : Entry.heading("Tags")      // before the sections are made, whose headers are asked for then
        for group in groups { openFirstTime(headings[.group(group.id)]!) }
        setGroupSections(groups.map(\.id))
        var groupLines: [(Section, NSDiffableDataSourceSectionSnapshot<Entry>)] = []
        for group in groups {
            var lines = NSDiffableDataSourceSectionSnapshot<Entry>()
            add(group.children ?? [], to: nil, in: &lines)
            groupLines.append((.group(group.id), lines))
        }
        var tagLines = NSDiffableDataSourceSectionSnapshot<Entry>()
        tagLines.append(tags.map { Entry(kind: .tag, value: $0.name, title: $0.name, count: $0.count, hasChildren: false) })
        apply(folderLines, to: .folders)
        for (section, lines) in groupLines { apply(lines, to: section) }
        apply(tagLines, to: .tags)
        if headings != headingsBefore { refreshHeaders() }
    }

    /// A section for each of `paths` between the folders' and the tags', as they come: made, or taken away, only when the set of them changes.
    private func setGroupSections(_ paths: [String]) {
        guard paths != groupSections else { return }
        var snapshot = dataSource.snapshot()
        snapshot.deleteSections(groupSections.map(Section.group))
        snapshot.insertSections(paths.map(Section.group), beforeSection: .tags)
        dataSource.apply(snapshot, animatingDifferences: false)
        groupSections = paths
    }

    /// A heading seen for the first time is open, and stays as the person leaves it: the list keeps which lines are open, so a marker (`seen:`) kept with them says it was
    /// seen. (The Tags heading is shut from the start, as it was.)
    private func openFirstTime(_ heading: Entry) {
        let seen = "seen:" + heading.id
        guard !expanded.contains(seen) else { return }
        expanded.insert(seen); expanded.insert(heading.id)
        onExpansionChange(expanded)
    }

    private func setExpanded(_ entry: Entry, _ isOpen: Bool) {
        if isOpen { expanded.insert(entry.id) } else { expanded.remove(entry.id) }
        onExpansionChange(expanded)
    }

    /// Opens the lines that were open, and shows the list: rolling, if it is on screen. A section under a heading that is shut shows none.
    private func apply(_ lines: NSDiffableDataSourceSectionSnapshot<Entry>, to section: Section) {
        self.lines[section] = lines
        show(section)
    }

    private func show(_ section: Section) {
        var shown = lines[section] ?? NSDiffableDataSourceSectionSnapshot<Entry>()
        if let heading = headings[section], !expanded.contains(heading.id) { shown = NSDiffableDataSourceSectionSnapshot<Entry>() }
        shown.expand(shown.items.filter { expanded.contains($0.id) })
        dataSource.apply(shown, to: section, animatingDifferences: view.window != nil)
    }

    // MARK: Headings

    /// The heading of each section that has one: the groups' folders, and the tags.
    private var headings: [Section: Entry] = [:]
    /// The chevron of each heading's header on screen, which turns as the heading is rolled open or shut.
    private var chevrons: [Entry: UIImageView] = [:]

    /// A section's header: its heading in the sidebar's heading type, with the chevron that rolls its rows open and shut at the right, as the system's own outline header has; a tap
    /// anywhere on it does the same.
    private func configure(_ header: UICollectionViewListCell, as heading: Entry) {
        var content = UIListContentConfiguration.prominentInsetGroupedHeader()
        content.text = heading.title
        content.textProperties.font = typography.sidebarHeadingUIFont
        content.textProperties.color = Palette.label
        header.contentConfiguration = content
        header.alpha = 1      // a header reused was faded going under the bar (`scrollViewDidScroll`)
        header.backgroundConfiguration = .clear()      // no band of its own, as a heading of the SwiftUI lists has none
        let chevron = UIImageView(image: UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
        chevron.tintColor = Palette.secondaryLabel
        chevron.contentMode = .center
        chevron.frame.size = CGSize(width: 44, height: 44)
        chevron.transform = chevronTurn(for: heading)
        chevrons[heading] = chevron
        header.accessories = [.customView(configuration: .init(customView: chevron, placement: .trailing(), reservedLayoutWidth: .custom(44)))]
        header.gestureRecognizers?.filter { $0 is ClosureTap }.forEach(header.removeGestureRecognizer)      // the tap of the heading it showed before it was reused
        header.addGestureRecognizer(ClosureTap { [weak self] in self?.toggle(heading) })
        header.accessibilityTraits = [.header, .button]
        header.accessibilityValue = expanded.contains(heading.id) ? String(localized: "Expanded") : String(localized: "Collapsed")
    }

    /// The headers on screen drawn again, and the layout asked again which sections have one: a heading renamed, or the Tags heading come or gone.
    private func refreshHeaders() {
        collectionView.collectionViewLayout.invalidateLayout()
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? UICollectionViewListCell,
                  let section = dataSource.sectionIdentifier(for: indexPath.section), let heading = headings[section] else { continue }
            configure(header, as: heading)
        }
    }

    /// Down when the heading is open, right when it is shut, as the system's outline chevron.
    private func chevronTurn(for heading: Entry) -> CGAffineTransform {
        expanded.contains(heading.id) ? .identity : CGAffineTransform(rotationAngle: -.pi / 2)
    }

    /// A header the next one is pushing up out of the top fades as it goes, until it is gone when it is wholly above where headers stick: the list draws a header over its bars and their
    /// blur, so it would cross them whole and crisp; faded, it goes under them (as a heading of the SwiftUI lists does: `fadesHeadingsUnderBar`).
    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let pinTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        for header in collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            let height = header.frame.height
            header.alpha = height > 0 ? 1 - min(max((pinTop - header.frame.minY) / height, 0), 1) : 1
        }
    }

    /// Rolls the section under `heading` open or shut, as the person left it next time (`expanded`).
    private func toggle(_ heading: Entry) {
        setExpanded(heading, !expanded.contains(heading.id))
        guard let section = headings.first(where: { $0.value == heading })?.key else { return }
        show(section)
        if let chevron = chevrons[heading] { UIView.animate(withDuration: 0.25) { chevron.transform = self.chevronTurn(for: heading) } }
        if let index = dataSource.snapshot().indexOfSection(section),
           let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: index)) {
            header.accessibilityValue = expanded.contains(heading.id) ? String(localized: "Expanded") : String(localized: "Collapsed")
        }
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
            items.append(UIMenu(WorkspaceMenuAction.sortFolders, children: [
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
        let image = UIImage(systemName: WorkspaceMenuAction.moveTo.symbol ?? "folder")
        func action(_ title: String, into parent: String) -> UIAction { UIAction(title: title, image: image) { [weak self] _ in self?.folderActions.move(path, parent) } }
        func elements(_ places: [MoveDestination]) -> [UIMenuElement] {
            places.map { place in
                guard !place.children.isEmpty else { return action(place.name, into: place.path) }
                let here = place.isAllowed ? [UIMenu(options: .displayInline, children: [UIAction(.moveHere) { [weak self] _ in self?.folderActions.move(path, place.path) }])] : []
                return UIMenu(title: place.name, image: image, children: here + elements(place.children))
            }
        }
        return UIMenu(WorkspaceMenuAction.moveTo, children: (places.topLevel ? [action(WorkspaceMenuAction.topLevel.title, into: "")] : []) + elements(places.folders))
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let kind = dataSource.itemIdentifier(for: indexPath)?.kind else { return false }
        return kind != .heading
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let entry = dataSource.itemIdentifier(for: indexPath) else { return }
        switch entry.kind {
        case .heading: break
        case .folder: onOpen(.folder(entry.value))
        case .tag: onOpen(.tag(entry.value))
        }
    }
}

/// A tap that runs a closure.
private final class ClosureTap: UITapGestureRecognizer {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(fire))
    }

    @objc private func fire() { handler() }
}

extension UIAction {
    /// A menu item of the shared words and symbols (`WorkspaceMenuAction`).
    convenience init(_ action: WorkspaceMenuAction, handler: @escaping UIActionHandler) {
        self.init(title: action.title, image: action.symbol.flatMap { UIImage(systemName: $0) }, attributes: action.isDestructive ? .destructive : [], handler: handler)
    }
}

extension UIMenu {
    convenience init(_ action: WorkspaceMenuAction, children: [UIMenuElement]) {
        self.init(title: action.title, image: action.symbol.flatMap { UIImage(systemName: $0) }, children: children)
    }
}
