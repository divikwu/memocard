import SwiftUI
import UIKit

@MainActor @Observable
final class IOSLibraryCardState {
    var slide = 0
    private(set) var visible = false
    @ObservationIgnored private weak var displayedCell: UICollectionViewCell?
    @ObservationIgnored private var images: [String] = []

    func updateImages(_ next: [String]) {
        if images != next {
            images = next
            slide = 0
        }
    }

    func display(in cell: UICollectionViewCell) {
        displayedCell = cell
        visible = true
    }

    func endDisplay(in cell: UICollectionViewCell) {
        guard displayedCell === cell else { return }
        displayedCell = nil
        visible = false
    }
}

struct IOSLibraryScrollAnchor {
    let id: String
    let offset: CGFloat
}

@MainActor
final class IOSCollectionScrollPosition {
    private var query: IOSCollectionQuery?
    private weak var view: IOSLibraryCollectionView?
    private(set) var distanceFromTop: CGFloat = 0
    private(set) var anchor: IOSLibraryScrollAnchor?
    var requestsCardTransition = false

    func select(_ query: IOSCollectionQuery) {
        guard self.query != query else { return }
        stopDeceleration()
        self.query = query
        view = nil
        distanceFromTop = 0
        anchor = nil
        requestsCardTransition = false
    }

    func capture() {
        guard let view else { return }
        stopDeceleration()
        distanceFromTop = max(0, view.contentOffset.y + view.adjustedContentInset.top)
        anchor = view.readingAnchor()
        self.view = nil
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
    case grid(columns: Int, adaptive: Bool)

    var columns: Int {
        switch self {
        case .list: 1
        case .grid(let columns, _): columns
        }
    }

    var gap: CGFloat {
        self == .list ? 0 : (columns == 2 ? IOSLibraryView.twoColumnSpacing : 8)
    }

    var fixedSquares: Bool {
        if case .grid(_, false) = self { return true }
        return false
    }

    func itemWidth(in contentWidth: CGFloat, listInset: CGFloat) -> CGFloat {
        max(1, (contentWidth - 2 * listInset - CGFloat(columns - 1) * gap) / CGFloat(columns))
    }
}

private struct CollectionPose {
    var frame: CGRect
    var alpha: CGFloat = 1
}

private enum CollectionTiming {
    static let movement: TimeInterval = 0.30
    static let exit: TimeInterval = 0.09
    static let entry: TimeInterval = 0.12
    static let entryDelay: TimeInterval = 0.03

    static func easeOut(_ elapsed: TimeInterval, over duration: TimeInterval) -> CGFloat {
        UnitCurve.easeOut.value(at: min(1, max(0, elapsed / duration)))
    }
}

private struct CollectionOrigin {
    let frame: CGRect
    // A newly measured incoming card can have a geometry origin without a source card.
    let sourceAlpha: CGFloat?
    var since: CGFloat = 0

    func interpolated(to end: CGRect, at progress: CGFloat) -> CGRect {
        let t = (progress - since) / max(1 - since, .ulpOfOne)
        return CGRect(x: frame.minX + (end.minX - frame.minX) * t,
                      y: frame.minY + (end.minY - frame.minY) * t,
                      width: frame.width + (end.width - frame.width) * t,
                      height: frame.height + (end.height - frame.height) * t)
    }
}

final class IOSLibraryCollectionView: UICollectionView {
    private var nextFrame: CADisplayLink?
    private var pendingCardUpdate: (() -> Void)?
    private var navigationInsets: UIEdgeInsets = .zero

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

    func afterHeaderUpdate(_ action: @escaping () -> Void) {
        pendingCardUpdate = action
        guard nextFrame == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(finishHeaderUpdate))
        nextFrame = link
        link.add(to: .main, forMode: .common)
    }

    func cancelHeaderUpdate() {
        nextFrame?.invalidate()
        nextFrame = nil
        pendingCardUpdate = nil
    }

    @objc private func finishHeaderUpdate() {
        let action = pendingCardUpdate
        cancelHeaderUpdate()
        action?()
    }

    func readingAnchor() -> IOSLibraryScrollAnchor? {
        guard let layout = collectionViewLayout as? IOSLibraryCollectionLayout,
              contentOffset.y + adjustedContentInset.top > 0 else { return nil }
        let top = bounds.minY + adjustedContentInset.top
        let card = layout.cards(in: bounds).first { $0.frame.maxY > top }
        guard let card, layout.ids.indices.contains(card.indexPath.item) else { return nil }
        return IOSLibraryScrollAnchor(id: layout.ids[card.indexPath.item], offset: card.frame.minY - top)
    }
}

// UIKit can rewrite the preferred size using the cell's presentation transform.
// Carry the untransformed measurement and its note ID through the invalidation callback.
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
    private(set) var ids: [String] = []
    private var indices: [String: Int] = [:]
    private var heights: [String: CGFloat] = [:]
    private var frames: [CGRect] = []
    private var origins: [String: CollectionOrigin] = [:]
    private var progress: CGFloat?
    private var filterTransition = false
    private var mountedIDs: Set<String> = []
    private var mountBounds = CGRect.null
    private var entryDelay: TimeInterval = 0
    private var entryProgress: CGFloat = 0
    private var recoveryProgress: CGFloat = 0
    private var candidateRect = CGRect.null
    private var candidates: [Int] = []
    // Each column is sorted both by item index and by vertical position.
    private var columns: [[Int]] = [[], []]
    private var dirtyFrom = 0
    private var measuredWidth: CGFloat = 0
    private var headerHeight: CGFloat = 0
    private var footerHeight: CGFloat = 44
    var home = true
    var hasFooter = false
    private(set) var mode = IOSLibraryLayoutMode.grid(columns: 2, adaptive: true)
    private var listInset: CGFloat = 0
    private var contentWidth: CGFloat { max(0, measuredWidth - 2 * IOSLibraryView.pageMargin) }
    var columnWidth: CGFloat { mode.itemWidth(in: contentWidth, listInset: listInset) }
    private var sectionSpacing: CGFloat { (home || mode == .list) && measuredWidth < 768 ? 12 : 16 }
    private var headerFrame: CGRect {
        CGRect(x: IOSLibraryView.pageMargin, y: 8, width: contentWidth, height: headerHeight)
    }
    private var bodyTop: CGFloat { headerFrame.maxY + (headerHeight > 0 ? sectionSpacing : 0) }
    private var itemsEnd: CGFloat? { columns.compactMap { $0.last.map { frames[$0].maxY + listInset } }.max() }
    private var footerFrame: CGRect {
        CGRect(x: IOSLibraryView.pageMargin, y: itemsEnd.map { $0 + sectionSpacing } ?? bodyTop,
               width: contentWidth, height: hasFooter ? footerHeight : 0)
    }

    func update(ids next: [String], changed: Set<String>, home nextHome: Bool, headerHeight nextHeight: CGFloat, footer: Bool,
                mode nextMode: IOSLibraryLayoutMode, listInset nextInset: CGFloat, reset: Bool) {
        let layoutChanged = mode != nextMode || listInset != nextInset
        if layoutChanged {
            mode = nextMode
            listInset = nextInset
            columns = Array(repeating: [], count: mode.columns)
        }
        if reset || layoutChanged {
            heights.removeAll()
        } else {
            for id in changed { heights[id] = nil }
        }
        var first = 0
        if !reset && !layoutChanged && home == nextHome && headerHeight == nextHeight {
            while first < min(ids.count, next.count), ids[first] == next[first], !changed.contains(next[first]) { first += 1 }
        }
        dirtyFrom = min(dirtyFrom, first)
        if ids != next {
            ids = next
            indices = Dictionary(uniqueKeysWithValues: next.enumerated().map { ($0.element, $0.offset) })
        }
        headerHeight = nextHeight
        home = nextHome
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
            dirtyFrom = 0
        }
        arrange()
    }

    private func arrange() {
        let start = min(dirtyFrom, frames.count)
        guard start < ids.count || frames.count != ids.count else { return }
        let previous = progress == nil ? [] : Array(frames[start...])
        candidateRect = .null
        mountBounds = .null
        frames.removeLast(frames.count - start)
        for column in columns.indices {
            while let last = columns[column].last, last >= start { columns[column].removeLast() }
        }
        let gap = mode.gap
        let estimatedHeight: CGFloat = mode == .list ? (contentWidth >= 768 ? 36 : 44) : columnWidth
        var nextY = columns.map { $0.last.map { frames[$0].maxY + gap } ?? (bodyTop + listInset) }
        for index in start..<ids.count {
            let column = mode.columns == 2 && nextY[1] < nextY[0] ? 1 : 0
            let x = IOSLibraryView.pageMargin + listInset + CGFloat(column) * (columnWidth + gap)
            let height = mode.fixedSquares ? columnWidth : (heights[ids[index]] ?? estimatedHeight)
            let frame = CGRect(x: x, y: nextY[column], width: columnWidth, height: height)
            // A newly measured card can move the rest of its column mid-flight.
            if let progress, previous.indices.contains(index - start), previous[index - start] != frame,
               !filterTransition || origins[ids[index]] != nil {
                let id = ids[index]
                let current = pose(for: id, target: previous[index - start], at: progress)
                origins[id] = CollectionOrigin(frame: current.frame, sourceAlpha: origins[id]?.sourceAlpha, since: progress)
            }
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

    private func pose(for id: String, target: CGRect, at progress: CGFloat) -> CollectionPose {
        let origin = origins[id]
        let frame = origin?.interpolated(to: target, at: progress) ?? target
        let alpha = (origin?.sourceAlpha).map { $0 + (1 - $0) * recoveryProgress } ?? entryProgress
        return CollectionPose(frame: frame, alpha: alpha)
    }

    func resetMountedCards() {
        mountedIDs.removeAll(keepingCapacity: true)
        mountBounds = .null
    }

    private func mountCards(in bounds: CGRect) {
        guard !home, !bounds.isEmpty, bounds != mountBounds else { return }
        mountBounds = bounds
        // diw_craft's FeedGridClient mounts the first 12 motion cards eagerly.
        // Later cards acquire their layout identity within 200 points of the viewport.
        mountedIDs.formUnion(ids.prefix(12))
        for card in cards(in: bounds.insetBy(dx: 0, dy: -200)) {
            mountedIDs.insert(ids[card.indexPath.item])
        }
    }

    fileprivate func screenPoses(in view: UICollectionView, filterChange: Bool) -> [String: CollectionPose] {
        if filterChange { mountCards(in: view.bounds) }
        let offset = view.convert(CGPoint.zero, to: view.window)
        var result: [String: CollectionPose] = [:]
        result.reserveCapacity(ids.count)
        for (id, target) in zip(ids, frames) {
            var current = progress.map { pose(for: id, target: target, at: $0) } ?? CollectionPose(frame: target)
            if filterChange && !mountedIDs.contains(id) && !(progress != nil && current.frame.intersects(view.bounds)) { continue }
            current.frame = current.frame.offsetBy(dx: offset.x, dy: offset.y)
            result[id] = current
        }
        return result
    }

    fileprivate func beginMotion(from screen: [String: CollectionPose], in view: UICollectionView, filterChange: Bool) -> Bool {
        let offset = view.convert(CGPoint.zero, to: view.window)
        filterTransition = filterChange
        if filterChange { mountCards(in: view.bounds) }
        let sources = filterChange ? screen.filter { mountedIDs.contains($0.key) } : screen
        guard !filterChange || !sources.isEmpty else { return false }
        origins = sources.mapValues { CollectionOrigin(frame: $0.frame.offsetBy(dx: -offset.x, dy: -offset.y), sourceAlpha: $0.alpha) }
        entryDelay = ids.contains { screen[$0] != nil } ? CollectionTiming.entryDelay : 0
        candidateRect = .null
        setMotionTime(0)
        return true
    }

    func setMotionTime(_ elapsed: TimeInterval?) {
        if let elapsed {
            progress = CollectionTiming.easeOut(elapsed, over: CollectionTiming.movement)
            recoveryProgress = CollectionTiming.easeOut(elapsed, over: CollectionTiming.entry)
            entryProgress = filterTransition ? 1 : CollectionTiming.easeOut(elapsed - entryDelay, over: CollectionTiming.entry)
        } else {
            guard progress != nil else { return }
            progress = nil
            origins.removeAll()
            candidates.removeAll()
            candidateRect = .null
        }
        invalidateLayout()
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
        if let view = collectionView { mountCards(in: view.bounds) }
        var result: [UICollectionViewLayoutAttributes]
        if let progress {
            // Include cards crossing the viewport even when both endpoints are offscreen.
            // UIKit only receives cells needed at this instant, including while scrolling.
            if !candidateRect.contains(rect) {
                candidateRect = rect.insetBy(dx: 0, dy: -rect.height / 2)
                candidates = frames.indices.filter { i in
                    let target = frames[i]
                    return target.union(origins[ids[i]]?.frame ?? target).intersects(candidateRect)
                }
            }
            result = candidates.compactMap { i in
                let current = pose(for: ids[i], target: frames[i], at: progress)
                guard current.frame.intersects(rect) else { return nil }
                return attributes(at: IndexPath(item: i, section: 0), pose: current)
            }
        } else {
            result = cards(in: rect)
        }
        let path = IndexPath(item: 0, section: 0)
        for kind in [Self.header, Self.footer, Self.listBackground] {
            if let attributes = layoutAttributesForSupplementaryView(ofKind: kind, at: path), attributes.frame.intersects(rect) {
                result.append(attributes)
            }
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        let i = indexPath.item
        guard frames.indices.contains(i), ids.indices.contains(i) else { return nil }
        return attributes(at: indexPath, pose: progress.map { pose(for: ids[i], target: frames[i], at: $0) })
    }

    private func attributes(at indexPath: IndexPath, pose: CollectionPose?) -> UICollectionViewLayoutAttributes {
        let attributes = LibraryItemAttributes(forCellWith: indexPath)
        let target = frames[indexPath.item]
        attributes.frame = target
        if let pose {
            // Measure hosted content at its destination size throughout the animation.
            attributes.center = CGPoint(x: pose.frame.midX, y: pose.frame.midY)
            attributes.transform = CGAffineTransform(scaleX: pose.frame.width / target.width, y: pose.frame.height / target.height)
            attributes.alpha = pose.alpha
            if origins[ids[indexPath.item]]?.sourceAlpha != nil { attributes.zIndex = 1 }
        }
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: indexPath)
        switch kind {
        case Self.header where headerHeight > 0:
            attributes.frame = headerFrame
            attributes.zIndex = 2
        case Self.footer where hasFooter:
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

    override func invalidationContext(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes original: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        guard let height = measuredHeight(preferred) else { return context }
        let anchor = (collectionView as? IOSLibraryCollectionView)?.readingAnchor()
        let before = anchor.flatMap { frame(for: $0.id)?.minY }
        if preferred.representedElementKind == Self.footer {
            footerHeight = height
        } else {
            let index = preferred.indexPath.item
            heights[ids[index]] = height
            dirtyFrom = min(dirtyFrom, index)
        }
        arrange()
        if let anchor, let before, let after = frame(for: anchor.id)?.minY {
            context.contentOffsetAdjustment.y = after - before
        }
        return context
    }
}

private final class LibraryCollectionCell: UICollectionViewCell {
    var cardState: IOSLibraryCardState?
    var noteID: String?
    var fixedSize = false

    override func prepareForReuse() {
        super.prepareForReuse()
        cardState?.endDisplay(in: self)
        cardState = nil
        noteID = nil
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // On a tab change the reused host may still measure the previous page's header.
        if let kind = attributes.representedElementKind, kind != IOSLibraryCollectionLayout.footer { return attributes }
        if attributes.representedElementKind == nil && fixedSize { return attributes }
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
    let mode: IOSLibraryLayoutMode
    let headerHeight: CGFloat
    let cards: Bool
    let footer: Bool
    let opening: Bool
    let loading: Bool
    let skeleton: Bool
}

struct IOSLibraryCollection<Header: View, Footer: View>: UIViewRepresentable {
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
    private var listInset: CGFloat { mode == .list && host.appearance.minimal ? 8 : 0 }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> IOSLibraryCollectionView {
        context.coordinator.makeCollection()
    }

    static func dismantleUIView(_ view: IOSLibraryCollectionView, coordinator: Coordinator) {
        view.cancelHeaderUpdate()
        coordinator.stopMotion()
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
        private var pendingRestore = false
        private var pendingHeader: IOSCollectionQuery?
        private struct Departure {
            var poses: [String: CollectionPose]
            let filterChange: Bool
            var snapshots: [String: UIView] = [:]
        }
        private var departure: Departure?
        private var fadingCards: [String: (view: UIView, alpha: CGFloat)] = [:]
        private var motionClock: CADisplayLink?
        private var startedAt: CFTimeInterval = 0
        private weak var outgoingHeader: UIView?

        func makeCollection() -> IOSLibraryCollectionView {
            let view = IOSLibraryCollectionView(frame: .zero, collectionViewLayout: layout)
            view.backgroundColor = .clear
            view.contentInsetAdjustmentBehavior = .never
            if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
                view.topEdgeEffect.style = .soft
                view.bottomEdgeEffect.isHidden = true
            }
            view.alwaysBounceVertical = true
            view.accessibilityIdentifier = "library-collection"
            view.delegate = self
            view.register(LibraryCollectionCell.self, forCellWithReuseIdentifier: "note")
            for kind in [IOSLibraryCollectionLayout.header, IOSLibraryCollectionLayout.footer, IOSLibraryCollectionLayout.listBackground] {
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

        private func configure(_ cell: LibraryCollectionCell, id: String) {
            guard let parent, let note = notes[id] else { return }
            let state = states[id] ?? IOSLibraryCardState()
            states[id] = state
            state.updateImages(note.indexedCardContent?.images ?? [])
            cell.noteID = id
            cell.cardState = state
            cell.fixedSize = parent.mode.fixedSquares
            let contentWidth = parent.width - 2 * IOSLibraryView.pageMargin
            let width = parent.mode.itemWidth(in: contentWidth, listInset: parent.listInset)
            cell.contentConfiguration = UIHostingConfiguration {
                let item = Group {
                    if parent.mode == .list {
                        IOSNoteRow(host: parent.host, note: note, wide: contentWidth >= 768, width: width)
                    } else {
                        IOSNoteCard(host: parent.host, note: note, imageRevision: parent.host.revision,
                                    adaptiveWidth: parent.mode.fixedSquares ? nil : width, cardState: state)
                    }
                }.id(id)
                if #available(iOS 18, *) {
                    item.matchedTransitionSource(id: id, in: parent.noteTransition)
                } else {
                    item
                }
            }.margins(.all, 0).minSize(width: 0, height: 0)
            cell.isUserInteractionEnabled = parent.host.collectionMatchesSelection
            cell.accessibilityElementsHidden = !cell.isUserInteractionEnabled
        }

        private func configureSupplement(_ cell: LibraryCollectionCell, kind: String) {
            guard let parent else { return }
            if kind == IOSLibraryCollectionLayout.listBackground {
                cell.backgroundColor = UIColor(parent.host.appearance.collection)
                cell.layer.cornerRadius = parent.host.appearance.corners.card
                cell.isUserInteractionEnabled = false
                cell.accessibilityElementsHidden = true
                return
            }
            cell.contentConfiguration = UIHostingConfiguration {
                Group {
                    if kind == IOSLibraryCollectionLayout.header { parent.header } else { parent.footer }
                }
                .tint(parent.host.appearance.tint)
                .environment(\.iosAppearance, parent.host.appearance)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
            }.margins(.all, 0).minSize(width: 0, height: 0)
        }

        private func updateSupplement(_ kind: String, in view: UICollectionView) {
            for case let cell as LibraryCollectionCell in view.visibleSupplementaryViews(ofKind: kind) {
                configureSupplement(cell, kind: kind)
            }
        }

        private func setCardsEnabled(_ enabled: Bool, in view: UICollectionView) {
            for cell in view.visibleCells {
                cell.isUserInteractionEnabled = enabled
                cell.accessibilityElementsHidden = !enabled
            }
        }

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            (cell as? LibraryCollectionCell)?.cardState?.display(in: cell)
        }

        func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            (cell as? LibraryCollectionCell)?.cardState?.endDisplay(in: cell)
        }

        func update(_ parent: IOSLibraryCollection, in view: IOSLibraryCollectionView) {
            self.parent = parent
            let host = parent.host
            // Keep projecting the live source while a filter loads. Capture it when the result arrives.
            let keepingRows = host.loading && parent.hasCards && inputs?.result == host.resultQuery
            if let selected = host.collectionQuery, case .notes = selected, case .notes = inputs?.selection,
               selected != inputs?.selection, host.collectionMatchesSelection || keepingRows, view.window != nil {
                if pendingHeader != selected {
                    pendingHeader = selected
                    updateSupplement(IOSLibraryCollectionLayout.header, in: view)
                    setCardsEnabled(false, in: view)
                }
                guard host.collectionMatchesSelection else {
                    view.cancelHeaderUpdate()
                    return
                }
                view.afterHeaderUpdate { [weak self, weak view] in
                    guard let self, let view, let latest = self.parent, latest.host.collectionMatchesSelection,
                          self.pendingHeader == latest.host.collectionQuery else { return }
                    self.pendingHeader = nil
                    self.apply(latest, in: view, headerIsCurrent: true)
                }
                return
            }
            if pendingHeader != nil {
                pendingHeader = nil
                view.cancelHeaderUpdate()
                updateSupplement(IOSLibraryCollectionLayout.header, in: view)
                setCardsEnabled(host.collectionMatchesSelection, in: view)
            }
            apply(parent, in: view, headerIsCurrent: false)
        }

        private func apply(_ parent: IOSLibraryCollection, in view: IOSLibraryCollectionView, headerIsCurrent: Bool) {
            let host = parent.host
            let next = CollectionInputs(selection: host.collectionQuery, result: host.resultQuery, version: host.collectionResultVersion,
                                       revision: host.revision, appearance: host.appearance, category: view.traitCollection.preferredContentSizeCategory,
                                       width: parent.width, mode: parent.mode, headerHeight: parent.headerHeight, cards: parent.hasCards, footer: parent.hasFooter,
                                       opening: host.isOpeningVault, loading: host.loading, skeleton: host.showCollectionSkeleton)
            guard next != inputs else { return }
            let old = inputs
            inputs = next
            let changing = old?.selection != next.selection
            let home = host.page == .home
            let animate = changing && old != nil && (host.collectionScroll.requestsCardTransition || departure != nil)
                && !UIAccessibility.isReduceMotionEnabled
            let transitionHeader = changing && home != layout.home && animate && host.collectionMatchesSelection
            let oldHeader = transitionHeader ? headerSnapshot(in: view) : nil
            let rows = next.cards ? host.result.notes : []
            let ids = rows.map(\.id)
            let reflow = old?.mode != next.mode || old?.width != next.width || old?.category != next.category
            let resetMeasurements = reflow || next.appearance != old?.appearance
            let refreshContent = resetMeasurements || next.revision != old?.revision
            if old != nil, !changing, resetMeasurements {
                host.collectionScroll.capture()
                pendingRestore = true
            }
            if changing {
                if animate {
                    let current = captureDeparture(retaining: host.collectionMatchesSelection ? Set(ids) : nil,
                                                   filterChange: !home && !layout.home, in: view)
                    if !current.poses.isEmpty || departure == nil { departure = current }
                } else {
                    departure = nil
                }
                stopMotion()
                outgoingHeader?.removeFromSuperview()
                pendingRestore = true
            } else if motionClock != nil && (resetMeasurements || ids != layout.ids) {
                stopMotion()
            }
            if next.skeleton, departure != nil {
                // The placeholder has replaced the source cards. Fade the results in at their own positions.
                departure = Departure(poses: [:], filterChange: false)
            }

            let changed = Set(rows.compactMap { note -> String? in
                guard let previous = notes[note.id] else { return nil }
                return previous.contentHash != note.contentHash || previous.relativePath != note.relativePath ? note.id : nil
            })
            let previousIDs = layout.ids
            notes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            layout.update(ids: ids, changed: changed, home: home, headerHeight: parent.headerHeight, footer: next.footer,
                          mode: next.mode, listInset: parent.listInset, reset: resetMeasurements)
            let reconfigureRetained = refreshContent || (next.mode == .list && changing)
            if old == nil || ids != previousIDs || !changed.isEmpty || reconfigureRetained {
                var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
                snapshot.appendSections([0])
                snapshot.appendItems(ids)
                let retained = Set(previousIDs).intersection(ids)
                snapshot.reconfigureItems(Array(reconfigureRetained ? retained : retained.intersection(changed)))
                dataSource.apply(snapshot, animatingDifferences: false)
            }
            if !headerIsCurrent { updateSupplement(IOSLibraryCollectionLayout.header, in: view) }
            updateSupplement(IOSLibraryCollectionLayout.footer, in: view)
            if next.mode == .list { updateSupplement(IOSLibraryCollectionLayout.listBackground, in: view) }
            view.isScrollEnabled = !next.opening
            setCardsEnabled(host.collectionMatchesSelection, in: view)
            if host.collectionMatchesSelection && !next.opening {
                view.layoutIfNeeded()
                if pendingRestore {
                    pendingRestore = false
                    restore(host.collectionScroll, in: view)
                    layout.resetMountedCards()
                    if let departure {
                        startMotion(from: departure, in: view)
                        self.departure = nil
                    }
                }
                host.collectionScroll.bind(view)
            }
            if transitionHeader { animateHeader(oldHeader, in: view) }
        }

        private func restore(_ position: IOSCollectionScrollPosition, in view: IOSLibraryCollectionView) {
            func offset() -> CGFloat {
                let top = -view.adjustedContentInset.top
                let bottom = max(top, layout.collectionViewContentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
                var y = top + position.distanceFromTop
                if let anchor = position.anchor, let frame = layout.frame(for: anchor.id) {
                    y = top + frame.minY - anchor.offset
                }
                return min(bottom, max(top, y))
            }
            let first = offset()
            if view.contentOffset.y != first { view.contentOffset.y = first }
            view.layoutIfNeeded()
            // Newly visible self-sizing cells can refine the anchor after a deep restore.
            let measured = offset()
            if abs(view.contentOffset.y - measured) >= 0.5 {
                view.contentOffset.y = measured
                view.layoutIfNeeded()
            }
        }

        private func captureDeparture(retaining ids: Set<String>?, filterChange: Bool, in view: UICollectionView) -> Departure {
            var result = Departure(poses: layout.screenPoses(in: view, filterChange: filterChange), filterChange: filterChange)
            if !filterChange, let ids {
                for cell in view.visibleCells {
                    guard let path = view.indexPath(for: cell), let id = dataSource.itemIdentifier(for: path),
                          !ids.contains(id) else { continue }
                    result.snapshots[id] = cell.contentView.snapshotView(afterScreenUpdates: false)
                }
            }
            // A removed card can become a retained card again during its fade.
            for (id, image) in fadingCards {
                result.poses[id] = CollectionPose(frame: view.convert(image.view.frame, to: view.window), alpha: image.view.alpha)
                if !filterChange, let ids, !ids.contains(id) { result.snapshots[id] = image.view }
            }
            return result
        }

        fileprivate func stopMotion() {
            motionClock?.invalidate()
            motionClock = nil
            layout.setMotionTime(nil)
            removeFadingCards()
        }

        private func removeFadingCards() {
            for image in fadingCards.values { image.view.removeFromSuperview() }
            fadingCards.removeAll()
        }

        private func startMotion(from departure: Departure, in view: UICollectionView) {
            guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
            for (id, image) in departure.snapshots {
                guard layout.frame(for: id) == nil, let pose = departure.poses[id] else { continue }
                image.frame = view.convert(pose.frame, from: view.window)
                image.alpha = pose.alpha
                image.isUserInteractionEnabled = false
                image.accessibilityElementsHidden = true
                image.layer.zPosition = -1
                view.addSubview(image)
                fadingCards[id] = (image, pose.alpha)
            }
            guard layout.beginMotion(from: departure.poses, in: view, filterChange: departure.filterChange) else { return }
            view.layoutIfNeeded()
            startedAt = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(advanceMotion(_:)))
            motionClock = link
            link.add(to: .main, forMode: .common)
        }

        @objc private func advanceMotion(_ link: CADisplayLink) {
            let elapsed = link.targetTimestamp - startedAt
            guard elapsed < CollectionTiming.movement, let view = layout.collectionView, view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
                stopMotion()
                return
            }
            if !fadingCards.isEmpty {
                if elapsed >= CollectionTiming.exit {
                    removeFadingCards()
                } else {
                    let opacity = 1 - CollectionTiming.easeOut(elapsed, over: CollectionTiming.exit)
                    for image in fadingCards.values { image.view.alpha = image.alpha * opacity }
                }
            }
            layout.setMotionTime(elapsed)
            view.layoutIfNeeded()
        }

        private func headerSnapshot(in view: UICollectionView) -> (UIView, CGRect)? {
            guard let header = view.visibleSupplementaryViews(ofKind: IOSLibraryCollectionLayout.header).first,
                  let image = header.snapshotView(afterScreenUpdates: false) else { return nil }
            image.alpha = CGFloat(header.layer.presentation()?.opacity ?? header.layer.opacity)
            return (image, header.convert(header.bounds, to: view.window))
        }

        private func animateHeader(_ captured: (UIView, CGRect)?, in view: UICollectionView) {
            let image = captured?.0
            if let (image, screenFrame) = captured {
                image.frame = view.convert(screenFrame, from: view.window)
                image.isUserInteractionEnabled = false
                image.accessibilityElementsHidden = true
                image.layer.zPosition = 2
                view.addSubview(image)
                outgoingHeader = image
            }
            let header = view.visibleSupplementaryViews(ofKind: IOSLibraryCollectionLayout.header).first
            header?.alpha = 0
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                image?.alpha = 0
                header?.alpha = 1
            } completion: { _ in image?.removeFromSuperview() }
        }
    }
}
