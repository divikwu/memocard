import SwiftUI
import UIKit

// A filtered collection can keep a hidden and a visible cell for the same note.
struct IOSLibraryTransitionSource: Hashable {
    let noteID: String
    let cellID: ObjectIdentifier?
}

@MainActor @Observable
final class IOSLibraryCardState {
    static let photoViewTag = 0x4D4350
    var photoView: IOSCardPhotoView? { displayedCell?.viewWithTag(Self.photoViewTag) as? IOSCardPhotoView }
    static let minimumCoverHeightRatio: CGFloat = 9.0 / 16
    var slide = 0
    private(set) weak var displayedCell: UICollectionViewCell?
    var displayedCellID: ObjectIdentifier? { displayedCell.map(ObjectIdentifier.init) }
    var visible: Bool { displayedCell != nil }
    private(set) var coverHeightRatio: CGFloat?
    @ObservationIgnored private var coverSizeRevision: Int?
    @ObservationIgnored private var coverSizeTask: Task<Void, Never>?
    @ObservationIgnored private(set) var images: [String] = []
    @ObservationIgnored private(set) var path: String?
    @ObservationIgnored private(set) var contentHash: String?

    func configure(note: IOSNote) {
        let next = note.indexedCardContent?.images ?? []
        if path != note.relativePath || contentHash != note.contentHash || next.first != images.first {
            coverSizeTask?.cancel()
            coverSizeRevision = nil
            coverHeightRatio = nil
            path = note.relativePath
            contentHash = note.contentHash
        }
        if images != next {
            images = next
            slide = 0
        }
    }

    var awaitsCoverSize: Bool { !images.isEmpty && coverHeightRatio == nil }

    func prepareCoverSize(in vault: IOSVault?, revision: Int, didResolve: @escaping () -> Void) {
        guard let path, let target = images.first, coverSizeRevision != revision else { return }
        coverSizeTask?.cancel()
        coverSizeRevision = revision
        guard let vault else { coverHeightRatio = Self.minimumCoverHeightRatio; return }
        if let size = vault.cachedCardImage(path: path, target: target, revision: revision)?.size, size.width > 0 {
            coverHeightRatio = max(Self.minimumCoverHeightRatio, size.height / size.width)
            return
        }
        let link = MarkdownTarget.link(target)
        coverSizeTask = Task { [weak self] in
            let aspect = try? await vault.core.noteImageAspectRatio(target: link.target, sourcePath: path,
                                                                   wiki: link.wiki, expectedBinding: vault.binding)
            guard let self, !Task.isCancelled else { return }
            coverSizeTask = nil
            let ratio = max(Self.minimumCoverHeightRatio, aspect.map { CGFloat(1 / $0) } ?? 0)
            guard coverHeightRatio != ratio else { return }
            coverHeightRatio = ratio
            didResolve()
        }
    }

    deinit { coverSizeTask?.cancel() }

    func display(in cell: UICollectionViewCell) {
        displayedCell = cell
    }

    func endDisplay(in cell: UICollectionViewCell) {
        if displayedCell === cell { displayedCell = nil }
    }
}

struct IOSLibraryScrollAnchor {
    let id: String
    let offset: CGFloat
}

@MainActor
final class IOSCollectionScrollPosition {
    private(set) var query: IOSCollectionQuery?
    private weak var view: IOSLibraryCollectionView?
    private(set) var distanceFromTop: CGFloat = 0
    private(set) var anchors: [IOSLibraryScrollAnchor] = []

    func select(_ query: IOSCollectionQuery) {
        guard self.query != query else { return }
        stopDeceleration()
        self.query = query
        view = nil
        distanceFromTop = 0
        anchors = []
    }

    func capture() {
        guard let view else { return }
        stopDeceleration()
        rememberViewport(in: view)
        self.view = nil
    }

    func rememberViewport(in view: IOSLibraryCollectionView) {
        distanceFromTop = max(0, view.contentOffset.y + view.adjustedContentInset.top)
        anchors = view.readingAnchors()
    }

    private func stopDeceleration() {
        guard let view, view.isDecelerating else { return }
        if #available(iOS 17.4, *) {
            view.stopScrollingAndZooming()
        } else {
            view.isScrollEnabled = false
            view.isScrollEnabled = true
        }
    }

    func bind(_ view: IOSLibraryCollectionView) {
        self.view = view
    }
}

enum IOSLibraryLayoutMode: Equatable {
    case list
    case singleColumn
    case twoColumns(adaptive: Bool)

    var columns: Int {
        if case .twoColumns = self { return 2 }
        return 1
    }

    var gap: CGFloat {
        self == .list ? 0 : (columns == 2 ? IOSLibraryView.twoColumnSpacing : 8)
    }

    var fixedSquares: Bool {
        self == .twoColumns(adaptive: false)
    }

    var usesCoverAspectRatio: Bool { self == .singleColumn || self == .twoColumns(adaptive: true) }

    func itemWidth(in contentWidth: CGFloat, listInset: CGFloat) -> CGFloat {
        max(1, (contentWidth - 2 * listInset - CGFloat(columns - 1) * gap) / CGFloat(columns))
    }
}

final class IOSLibraryCollectionView: UICollectionView {
    private var navigationInsets: UIEdgeInsets = .zero
    var didLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }

    func updateNavigationInsets(_ insets: UIEdgeInsets) {
        guard insets != navigationInsets else { return }
        let topDelta = insets.top - navigationInsets.top
        let y = contentOffset.y
        // Preserve the reading position and any inset contributed by pull-to-refresh.
        var adjusted = contentInset
        adjusted.top += topDelta
        adjusted.bottom += insets.bottom - navigationInsets.bottom
        navigationInsets = insets
        contentInset = adjusted
        verticalScrollIndicatorInsets = insets
        if topDelta != 0 { contentOffset.y = y - topDelta }
    }

    func readingAnchors() -> [IOSLibraryScrollAnchor] {
        guard let layout = collectionViewLayout as? IOSLibraryCollectionLayout,
              contentOffset.y + adjustedContentInset.top > 0 else { return [] }
        let top = bounds.minY + adjustedContentInset.top
        return layout.cards(in: bounds).compactMap { card in
            guard card.frame.maxY > top, layout.ids.indices.contains(card.indexPath.item) else { return nil }
            return IOSLibraryScrollAnchor(id: layout.ids[card.indexPath.item], offset: card.frame.minY - top)
        }
    }
}

// Reject measurements from a reused cell that no longer represents this item.
private final class LibraryItemAttributes: UICollectionViewLayoutAttributes {
    var measurement: (id: String, height: CGFloat)?

    override func copy(with zone: NSZone? = nil) -> Any {
        let copy = super.copy(with: zone) as! LibraryItemAttributes
        copy.measurement = measurement
        return copy
    }
}

final class IOSLibraryCollectionLayout: UICollectionViewLayout {
    static let header = UICollectionView.elementKindSectionHeader
    static let footer = UICollectionView.elementKindSectionFooter
    static let listBackground = "library-list-background"
    static let skeleton = "library-skeleton"
    private(set) var ids: [String] = []
    private var indices: [String: Int] = [:]
    private var heights: [String: CGFloat] = [:]
    private var displayedColumns: [String: Int] = [:]
    private var frames: [CGRect] = []
    // Each column is sorted both by item index and by vertical position.
    private var columns: [[Int]] = [[], []]
    private var dirtyFrom = 0
    private var measuredWidth: CGFloat = 0
    private var headerHeight: CGFloat = 0
    private var footerHeight: CGFloat = 44
    private(set) var page: LibraryPage = .home
    var hasFooter = false
    var showsSkeleton = false {
        didSet { if showsSkeleton != oldValue { invalidateLayout() } }
    }
    private(set) var mode = IOSLibraryLayoutMode.twoColumns(adaptive: true)
    private var listInset: CGFloat = 0
    private var contentWidth: CGFloat { max(0, measuredWidth - 2 * IOSLibraryView.pageMargin) }
    var columnWidth: CGFloat { mode.itemWidth(in: contentWidth, listInset: listInset) }
    private var sectionSpacing: CGFloat { (page == .home || mode == .list) && measuredWidth < 768 ? 12 : 16 }
    private var headerFrame: CGRect {
        CGRect(x: IOSLibraryView.pageMargin, y: 8, width: contentWidth, height: headerHeight)
    }
    private var bodyTop: CGFloat {
        guard headerHeight > 0 else { return headerFrame.maxY }
        return headerFrame.maxY + (page == .notes || page == .tags ? IOSLibraryView.tabContentSpacing : sectionSpacing)
    }
    private var itemsEnd: CGFloat? { columns.compactMap { $0.last.map { frames[$0].maxY + listInset } }.max() }
    private var footerFrame: CGRect {
        CGRect(x: IOSLibraryView.pageMargin, y: itemsEnd.map { $0 + sectionSpacing } ?? bodyTop,
               width: contentWidth, height: hasFooter ? footerHeight : 0)
    }

    func update(ids next: [String], changed: Set<String>, page nextPage: LibraryPage, headerHeight nextHeight: CGFloat, footer: Bool,
                mode nextMode: IOSLibraryLayoutMode, listInset nextInset: CGFloat, reset: Bool) {
        let layoutChanged = mode != nextMode || listInset != nextInset
        if layoutChanged {
            mode = nextMode
            listInset = nextInset
            columns = Array(repeating: [], count: mode.columns)
            displayedColumns.removeAll()
        }
        if reset || layoutChanged {
            heights.removeAll()
        } else {
            for id in changed { heights[id] = nil }
        }
        var first = 0
        if !reset && !layoutChanged && page == nextPage && headerHeight == nextHeight {
            while first < min(ids.count, next.count), ids[first] == next[first], !changed.contains(next[first]) { first += 1 }
        }
        dirtyFrom = min(dirtyFrom, first)
        if ids != next {
            if !next.starts(with: ids) { displayedColumns.removeAll() }
            ids = next
            indices = Dictionary(uniqueKeysWithValues: next.enumerated().map { ($0.element, $0.offset) })
        }
        headerHeight = nextHeight
        page = nextPage
        hasFooter = footer
        // Diffable updates can query geometry before UIKit calls prepare().
        arrange()
        invalidateLayout()
    }

    override func prepare() {
        super.prepare()
        let width = collectionView?.bounds.width ?? 0
        if width != measuredWidth {
            measuredWidth = width
            heights.removeAll()
            displayedColumns.removeAll()
            dirtyFrom = 0
        }
        arrange()
    }

    private func arrange() {
        let start = min(dirtyFrom, frames.count)
        guard start < ids.count || frames.count != ids.count else { return }
        frames.removeLast(frames.count - start)
        for column in columns.indices {
            while let last = columns[column].last, last >= start { columns[column].removeLast() }
        }
        let gap = mode.gap
        let estimatedHeight: CGFloat = mode == .list ? (contentWidth >= 768 ? 36 : 44) : columnWidth
        var nextY = columns.map { $0.last.map { frames[$0].maxY + gap } ?? (bodyTop + listInset) }
        for index in start..<ids.count {
            let column = displayedColumns[ids[index]] ?? (mode.columns == 2 && nextY[1] < nextY[0] ? 1 : 0)
            let x = IOSLibraryView.pageMargin + listInset + CGFloat(column) * (columnWidth + gap)
            let height = mode.fixedSquares ? columnWidth : (heights[ids[index]] ?? estimatedHeight)
            let frame = CGRect(x: x, y: nextY[column], width: columnWidth, height: height)
            frames.append(frame)
            columns[column].append(index)
            nextY[column] = frame.maxY + gap
        }
        dirtyFrom = ids.count
    }

    override var collectionViewContentSize: CGSize {
        let bottom = hasFooter ? footerFrame.maxY : (itemsEnd ?? headerFrame.maxY)
        return CGSize(width: measuredWidth, height: bottom + 24)
    }

    func frame(for id: String) -> CGRect? {
        guard let index = indices[id], frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    func retainColumn(for id: String) {
        guard mode == .twoColumns(adaptive: true), measuredWidth > 0, let frame = frame(for: id) else { return }
        displayedColumns[id] = frame.midX < measuredWidth / 2 ? 0 : 1
    }

    func cards(in rect: CGRect) -> [UICollectionViewLayoutAttributes] {
        var result: [UICollectionViewLayoutAttributes] = []
        for column in columns {
            var low = 0, high = column.count
            while low < high {
                let mid = (low + high) / 2
                if frames[column[mid]].maxY <= rect.minY { low = mid + 1 } else { high = mid }
            }
            for index in column[low...] {
                guard frames[index].minY < rect.maxY else { break }
                let attributes = LibraryItemAttributes(forCellWith: IndexPath(item: index, section: 0))
                attributes.frame = frames[index]
                result.append(attributes)
            }
        }
        return result.sorted { $0.indexPath.item < $1.indexPath.item }
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result = cards(in: rect)
        let path = IndexPath(item: 0, section: 0)
        for kind in [Self.header, Self.footer, Self.listBackground, Self.skeleton] {
            if let attributes = layoutAttributesForSupplementaryView(ofKind: kind, at: path), attributes.frame.intersects(rect) {
                result.append(attributes)
            }
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        let i = indexPath.item
        guard frames.indices.contains(i), ids.indices.contains(i) else { return nil }
        let attributes = LibraryItemAttributes(forCellWith: indexPath)
        attributes.frame = frames[i]
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: indexPath)
        switch kind {
        case Self.header where headerHeight > 0:
            attributes.frame = headerFrame
            attributes.zIndex = 2
        case Self.skeleton where showsSkeleton:
            guard let view = collectionView else { return nil }
            let y = max(bodyTop, view.bounds.minY + view.adjustedContentInset.top)
            attributes.frame = CGRect(x: IOSLibraryView.pageMargin, y: y, width: contentWidth, height: max(1, view.bounds.maxY - y))
            attributes.zIndex = 3
        case Self.footer where hasFooter && !showsSkeleton:
            attributes.frame = footerFrame
        case Self.listBackground where mode == .list:
            guard let end = itemsEnd else { return nil }
            attributes.frame = CGRect(x: IOSLibraryView.pageMargin, y: bodyTop, width: contentWidth, height: end - bodyTop)
            attributes.zIndex = -2
        default: return nil
        }
        return attributes
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != measuredWidth
    }

    override func shouldInvalidateLayout(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                         withOriginalAttributes original: UICollectionViewLayoutAttributes) -> Bool {
        guard let height = measuredHeight(preferred) else { return false }
        return abs(height - original.size.height) >= 0.5
    }

    private func measuredHeight(_ attributes: UICollectionViewLayoutAttributes) -> CGFloat? {
        if attributes.representedElementKind == Self.footer { return attributes.size.height }
        let index = attributes.indexPath.item
        guard !mode.fixedSquares, let fit = (attributes as? LibraryItemAttributes)?.measurement,
              ids.indices.contains(index), ids[index] == fit.id else { return nil }
        return fit.height
    }

    func viewportIsMeasured(_ rect: CGRect) -> Bool {
        guard measuredWidth > 0, measuredWidth == rect.width, rect.height > 0 else { return false }
        return mode.fixedSquares || cards(in: rect).allSatisfy { heights[ids[$0.indexPath.item]] != nil }
    }

    var visibleSkeletonItemFrames: [CGRect] {
        guard !ids.isEmpty, let rect = layoutAttributesForSupplementaryView(ofKind: Self.skeleton, at: IndexPath(item: 0, section: 0))?.frame else { return [] }
        let items = cards(in: rect)
        guard mode.fixedSquares || items.contains(where: { heights[ids[$0.indexPath.item]] != nil }) else { return [] }
        return items.map { $0.frame.offsetBy(dx: -rect.minX, dy: -rect.minY) }
    }

    // UIKit can skip invalidation when a fitted cell equals its estimate. Measure those cells before revealing them too.
    func measureViewport(in view: IOSLibraryCollectionView) -> Bool {
        if viewportIsMeasured(view.bounds) { return true }
        guard measuredWidth == view.bounds.width, measuredWidth > 0, view.bounds.height > 0 else { return false }
        for attributes in cards(in: view.bounds) {
            let path = attributes.indexPath
            let id = ids[path.item]
            guard heights[id] == nil, let cell = view.cellForItem(at: path) as? LibraryCollectionCell,
                  cell.noteID == id, let height = measuredHeight(cell.preferredLayoutAttributesFitting(attributes)) else { continue }
            heights[id] = height
            if abs(height - attributes.size.height) >= 0.5 { dirtyFrom = min(dirtyFrom, path.item) }
        }
        if dirtyFrom < ids.count {
            arrange()
            invalidateLayout()
            return false
        }
        return viewportIsMeasured(view.bounds)
    }

    override func invalidationContext(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes original: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        guard let height = measuredHeight(preferred) else { return context }
        let anchor = (collectionView as? IOSLibraryCollectionView)?.readingAnchors().first
        let before = anchor.flatMap { frame(for: $0.id)?.minY }
        if preferred.representedElementKind == Self.footer {
            footerHeight = height
        } else {
            let index = preferred.indexPath.item
            heights[ids[index]] = height
            dirtyFrom = min(dirtyFrom, index)
        }
        let rect = collectionView?.bounds ?? .zero
        let waterfall = mode == .twoColumns(adaptive: true) && preferred.representedElementKind == nil
        let oldVisible = waterfall ? cards(in: rect) : []
        let oldFooter = footerFrame
        arrange()
        if waterfall {
            // Include cells entering or leaving the viewport as well as neighbors moving within it.
            var changed: Set<IndexPath> = [preferred.indexPath]
            for item in oldVisible + cards(in: rect) where item.indexPath.item > preferred.indexPath.item {
                changed.insert(item.indexPath)
            }
            context.invalidateItems(at: Array(changed))
            if hasFooter && oldFooter != footerFrame {
                context.invalidateSupplementaryElements(ofKind: Self.footer, at: [IndexPath(item: 0, section: 0)])
            }
        }
        if let anchor, let before, let after = frame(for: anchor.id)?.minY {
            context.contentOffsetAdjustment.y = after - before
        }
        return context
    }
}

private final class LibraryCollectionCell: UICollectionViewCell {
    var cardState: IOSLibraryCardState?
    var noteID: String?
    var mode = IOSLibraryLayoutMode.list
    var awaitsCoverSize = false

    override func prepareForReuse() {
        super.prepareForReuse()
        cardState?.endDisplay(in: self)
        cardState = nil
        noteID = nil
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // On a tab change the reused host may still measure the previous page's header.
        if let kind = attributes.representedElementKind, kind != IOSLibraryCollectionLayout.footer { return attributes }
        if attributes.representedElementKind == nil,
           mode.fixedSquares || awaitsCoverSize { return attributes }
        let fitted = attributes.copy() as! UICollectionViewLayoutAttributes
        let width = attributes.size.width
        guard width > 0 else { return fitted }
        let size = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = contentView.systemLayoutSizeFitting(size, withHorizontalFittingPriority: .required,
                                                        verticalFittingPriority: .fittingSizeLevel).height
        fitted.size = CGSize(width: width, height: max(1, ceil(height * 2) / 2))
        if let noteID { (fitted as? LibraryItemAttributes)?.measurement = (noteID, fitted.size.height) }
        return fitted
    }
}

private struct CollectionInputs: Equatable {
    let selection: IOSCollectionQuery?
    let result: IOSCollectionQuery?
    let version: Int
    let revision: Int
    let appearance: IOSAppearance
    let category: UIContentSizeCategory
    let width: CGFloat
    let listInset: CGFloat
    let mode: IOSLibraryLayoutMode
    let headerHeight: CGFloat
    let cards: Bool
    let footer: Bool
    let opening: Bool
    let load: IOSCollectionLoad?
    let failure: IOSCollectionFailure?
    let skeleton: Bool
}

struct IOSLibraryCollection<Header: View, Footer: View>: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var host: NativeHost
    let noteTransition: Namespace.ID
    let width: CGFloat
    let mode: IOSLibraryLayoutMode
    let barInsets: UIEdgeInsets
    let headerHeight: CGFloat
    let hasCards: Bool
    let hasFooter: Bool
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer
    private var listInset: CGFloat { mode == .list ? host.appearance.listModuleInset(in: colorScheme) : 0 }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> IOSLibraryCollectionView {
        context.coordinator.makeCollection()
    }

    func updateUIView(_ view: IOSLibraryCollectionView, context: Context) {
        view.updateNavigationInsets(barInsets)
        context.coordinator.update(self, in: view)
    }

    @MainActor final class Coordinator: NSObject, UICollectionViewDelegate {
        private let layout = IOSLibraryCollectionLayout()
        private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
        private var parent: IOSLibraryCollection?
        private var inputs: CollectionInputs?
        private var notes: [String: IOSNote] = [:]
        private var states: [String: IOSLibraryCardState] = [:]
        private var resolvedCovers: Set<String> = []
        private var pendingRestore = false
        private var preparingViewport = false
        private var updating = false

        func makeCollection() -> IOSLibraryCollectionView {
            let view = IOSLibraryCollectionView(frame: .zero, collectionViewLayout: layout)
            view.hideScrollIndicators()
            view.backgroundColor = .clear
            view.contentInsetAdjustmentBehavior = .never
            if #available(iOS 26.0, *) {
                view.topEdgeEffect.style = .soft
                if UIDevice.current.userInterfaceIdiom == .phone { view.bottomEdgeEffect.isHidden = true }
            }
            view.alwaysBounceVertical = true
            view.accessibilityIdentifier = "library-collection"
            view.delegate = self
            view.didLayout = { [weak self, weak view] in
                guard let self, let view, !updating, preparingViewport, let host = parent?.host,
                      host.collectionMatchesSelection, host.collectionQuery == inputs?.selection,
                      layout.measureViewport(in: view) else { return }
                if pendingRestore {
                    updating = true
                    restore(host.collectionScroll, in: view)
                    updating = false
                    guard layout.measureViewport(in: view) else { view.setNeedsLayout(); return }
                    pendingRestore = false
                }
                preparingViewport = false
                layout.showsSkeleton = false
                setCardsEnabled(true, in: view)
                view.isScrollEnabled = true
                host.collectionScroll.bind(view)
            }
            view.register(LibraryCollectionCell.self, forCellWithReuseIdentifier: "note")
            for kind in [IOSLibraryCollectionLayout.header, IOSLibraryCollectionLayout.footer, IOSLibraryCollectionLayout.listBackground, IOSLibraryCollectionLayout.skeleton] {
                view.register(LibraryCollectionCell.self, forSupplementaryViewOfKind: kind, withReuseIdentifier: kind)
            }
            // IOSLibraryView scopes this collection and its data source to the vault's binding.
            dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: view) { [weak self] collection, path, id in
                let cell = collection.dequeueReusableCell(withReuseIdentifier: "note", for: path) as! LibraryCollectionCell
                self?.configure(cell, id: id)
                return cell
            }
            dataSource.supplementaryViewProvider = { [weak self] collection, kind, path in
                let view = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: path) as! LibraryCollectionCell
                self?.configureSupplement(view, kind: kind)
                return view
            }
            let refresh = UIRefreshControl()
            refresh.addAction(UIAction { [weak self, weak refresh] _ in
                Task { @MainActor in
                    await self?.parent?.host.refreshData()
                    refresh?.endRefreshing()
                }
            }, for: .valueChanged)
            view.refreshControl = refresh
            return view
        }

        private func coverSizeResolved(for id: String) {
            let needsUpdate = resolvedCovers.isEmpty
            resolvedCovers.insert(id)
            guard needsUpdate else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var snapshot = dataSource.snapshot()
                let ids = resolvedCovers.filter { snapshot.indexOfItem($0) != nil }
                resolvedCovers.removeAll()
                guard layout.mode.usesCoverAspectRatio, !ids.isEmpty else { return }
                // Reconfigure before fitting so the host measures the same cover it will display.
                snapshot.reconfigureItems(Array(ids))
                dataSource.apply(snapshot, animatingDifferences: false)
            }
        }

        private func configure(_ cell: LibraryCollectionCell, id: String) {
            guard let parent, let note = notes[id] else { return }
            let state = states[id] ?? IOSLibraryCardState()
            states[id] = state
            state.configure(note: note)
            cell.noteID = id
            cell.cardState = state
            cell.mode = parent.mode
            if parent.mode.usesCoverAspectRatio {
                state.prepareCoverSize(in: parent.host.vault, revision: parent.host.revision) { [weak self] in
                    self?.coverSizeResolved(for: id)
                }
            }
            let coverRatio = state.coverHeightRatio
            cell.awaitsCoverSize = parent.mode.usesCoverAspectRatio && state.awaitsCoverSize
            cell.clipsToBounds = parent.mode.usesCoverAspectRatio
            let contentWidth = parent.width - 2 * IOSLibraryView.pageMargin
            let width = parent.mode.itemWidth(in: contentWidth, listInset: parent.listInset)
            let source = IOSLibraryTransitionSource(noteID: id, cellID: ObjectIdentifier(cell))
            cell.contentConfiguration = UIHostingConfiguration {
                let item = Group {
                    if parent.mode == .list {
                        IOSNoteRow(host: parent.host, note: note, cardState: state, wide: contentWidth >= 768, width: width)
                    } else {
                        IOSNoteCard(host: parent.host, note: note, imageRevision: parent.host.revision,
                                    adaptiveWidth: parent.mode.fixedSquares ? nil : width, coverRatio: coverRatio, cardState: state)
                    }
                }.id(id)
                if #available(iOS 18, *) {
                    item.matchedTransitionSource(id: source, in: parent.noteTransition)
                } else {
                    item
                }
            }.margins(.all, 0).minSize(width: 0, height: 0)
            cell.isUserInteractionEnabled = parent.host.collectionMatchesSelection && !layout.showsSkeleton
            cell.contentView.alpha = cell.isUserInteractionEnabled ? 1 : 0
            cell.accessibilityElementsHidden = !cell.isUserInteractionEnabled
        }

        private func configureSupplement(_ cell: LibraryCollectionCell, kind: String) {
            guard let parent else { return }
            if kind == IOSLibraryCollectionLayout.listBackground {
                cell.backgroundColor = UIColor(parent.host.appearance.collection)
                cell.layer.cornerRadius = parent.host.appearance.corners.card
                cell.layer.cornerCurve = .continuous
                cell.isUserInteractionEnabled = false
                cell.accessibilityElementsHidden = true
                return
            }
            let itemFrames = kind == IOSLibraryCollectionLayout.skeleton ? layout.visibleSkeletonItemFrames : []
            cell.contentConfiguration = UIHostingConfiguration {
                Group {
                    if kind == IOSLibraryCollectionLayout.skeleton {
                        IOSLibrarySkeleton(mode: parent.mode, appearance: parent.host.appearance, listInset: parent.listInset,
                                           itemFrames: itemFrames)
                            .clipped()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(parent.host.isOpeningVault ? "正在打开笔记库…" : "正在加载笔记…")
                    } else {
                        Group {
                            if kind == IOSLibraryCollectionLayout.header { parent.header } else { parent.footer }
                        }.frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    }
                }.tint(parent.host.appearance.tint)
                    .environment(\.iosAppearance, parent.host.appearance)
            }.margins(.all, 0).minSize(width: 0, height: 0)
        }

        private func updateSupplement(_ kind: String, in view: UICollectionView) {
            for case let cell as LibraryCollectionCell in view.visibleSupplementaryViews(ofKind: kind) {
                configureSupplement(cell, kind: kind)
            }
        }

        private func setCardsEnabled(_ enabled: Bool, in view: UICollectionView) {
            for cell in view.visibleCells {
                if enabled, let id = (cell as? LibraryCollectionCell)?.noteID { layout.retainColumn(for: id) }
                cell.contentView.alpha = enabled ? 1 : 0
                cell.isUserInteractionEnabled = enabled
                cell.accessibilityElementsHidden = !enabled
            }
        }

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            guard let cell = cell as? LibraryCollectionCell else { return }
            if !layout.showsSkeleton, let id = cell.noteID { layout.retainColumn(for: id) }
            cell.cardState?.display(in: cell)
        }

        func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            (cell as? LibraryCollectionCell)?.cardState?.endDisplay(in: cell)
        }

        func update(_ parent: IOSLibraryCollection, in view: IOSLibraryCollectionView) {
            self.parent = parent
            let host = parent.host
            let next = CollectionInputs(selection: host.collectionQuery, result: host.resultQuery, version: host.collectionResultVersion,
                                       revision: host.revision, appearance: host.appearance, category: view.traitCollection.preferredContentSizeCategory,
                                       width: parent.width, listInset: parent.listInset, mode: parent.mode, headerHeight: parent.headerHeight, cards: parent.hasCards, footer: parent.hasFooter,
                                       opening: host.isOpeningVault, load: host.collectionLoad, failure: host.collectionFailure, skeleton: host.isAwaitingCollectionData)
            guard next != inputs else { return }
            updating = true
            defer {
                updating = false
                if preparingViewport { view.setNeedsLayout() }
            }
            let old = inputs
            inputs = next
            let changing = old?.selection != next.selection
            let rows = next.cards ? host.result.notes : []
            let ids = rows.map(\.id)
            let reflow = old?.mode != next.mode || old?.width != next.width || old?.category != next.category || old?.listInset != next.listInset
            let resetMeasurements = reflow || next.appearance != old?.appearance
            let refreshContent = resetMeasurements || next.revision != old?.revision
            let changed = Set(rows.compactMap { note -> String? in
                if let previous = notes[note.id] {
                    return previous.contentHash != note.contentHash || previous.relativePath != note.relativePath ? note.id : nil
                }
                guard let state = states[note.id] else { return nil }
                return state.contentHash != note.contentHash || state.path != note.relativePath ? note.id : nil
            })
            let previousIDs = layout.ids
            // Use the viewport at commit, including any scrolling while the read was pending.
            if !pendingRestore, !changing, old?.result == next.result, old?.cards == true, next.cards,
               resetMeasurements || !changed.isEmpty || !ids.starts(with: previousIDs) {
                host.collectionScroll.rememberViewport(in: view)
                pendingRestore = true
            }
            if changing || next.opening { pendingRestore = true }
            notes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            layout.update(ids: ids, changed: changed, page: host.page, headerHeight: parent.headerHeight, footer: next.footer,
                          mode: next.mode, listInset: parent.listInset, reset: resetMeasurements)
            var viewport = view.bounds
            if pendingRestore && host.collectionMatchesSelection {
                viewport.origin.y = targetOffset(host.collectionScroll, in: view)
            }
            preparingViewport = next.cards && (pendingRestore || preparingViewport || old?.cards != true)
                && !layout.viewportIsMeasured(viewport)
            layout.showsSkeleton = next.skeleton || preparingViewport
            let reconfigureRetained = refreshContent || (next.mode == .list && changing)
            if old == nil || ids != previousIDs || !changed.isEmpty || reconfigureRetained {
                var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
                snapshot.appendSections([0])
                snapshot.appendItems(ids)
                let retained = Set(previousIDs).intersection(ids)
                snapshot.reconfigureItems(Array(reconfigureRetained ? retained : retained.intersection(changed)))
                dataSource.apply(snapshot, animatingDifferences: false)
            }
            if changing || resetMeasurements || old?.headerHeight != next.headerHeight {
                updateSupplement(IOSLibraryCollectionLayout.header, in: view)
            }
            updateSupplement(IOSLibraryCollectionLayout.footer, in: view)
            if layout.showsSkeleton { updateSupplement(IOSLibraryCollectionLayout.skeleton, in: view) }
            if next.mode == .list { updateSupplement(IOSLibraryCollectionLayout.listBackground, in: view) }
            view.isScrollEnabled = !layout.showsSkeleton
            setCardsEnabled(host.collectionMatchesSelection && !layout.showsSkeleton, in: view)
            if next.skeleton && (changing || old?.skeleton != true) {
                view.contentOffset.y = -view.adjustedContentInset.top
            } else if host.collectionMatchesSelection {
                view.layoutIfNeeded()
                if pendingRestore {
                    restore(host.collectionScroll, in: view)
                    if !preparingViewport { pendingRestore = false }
                }
                if !preparingViewport { host.collectionScroll.bind(view) }
            }
        }

        private func targetOffset(_ position: IOSCollectionScrollPosition, in view: IOSLibraryCollectionView) -> CGFloat {
            let top = -view.adjustedContentInset.top
            let bottom = max(top, layout.collectionViewContentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
            var y = top + position.distanceFromTop
            for anchor in position.anchors {
                if let frame = layout.frame(for: anchor.id) {
                    y = top + frame.minY - anchor.offset
                    break
                }
            }
            return min(bottom, max(top, y))
        }

        private func restore(_ position: IOSCollectionScrollPosition, in view: IOSLibraryCollectionView) {
            let first = targetOffset(position, in: view)
            if view.contentOffset.y != first { view.contentOffset.y = first }
            view.layoutIfNeeded()
            // Newly visible self-sizing cells can refine the anchor after a deep restore.
            let measured = targetOffset(position, in: view)
            if abs(view.contentOffset.y - measured) >= 0.5 {
                view.contentOffset.y = measured
                view.layoutIfNeeded()
            }
        }
    }
}
