import SwiftUI
import UIKit

@MainActor @Observable
final class IOSWaterfallCardState {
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

struct IOSWaterfallAnchor {
    let id: String
    let offset: CGFloat
}

private struct WaterfallPose {
    var frame: CGRect
    var alpha: CGFloat = 1
}

private enum WaterfallTiming {
    static let movement: TimeInterval = 0.30
    static let exit: TimeInterval = 0.09
    static let entry: TimeInterval = 0.12
    static let entryDelay: TimeInterval = 0.03

    static func easeOut(_ elapsed: TimeInterval, over duration: TimeInterval) -> CGFloat {
        UnitCurve.easeOut.value(at: min(1, max(0, elapsed / duration)))
    }
}

private struct WaterfallOrigin {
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

final class IOSWaterfallCollectionView: UICollectionView {
    private var nextFrame: CADisplayLink?
    private var pendingCardUpdate: (() -> Void)?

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

    func readingAnchor() -> IOSWaterfallAnchor? {
        guard let layout = collectionViewLayout as? WaterfallLayout,
              contentOffset.y + adjustedContentInset.top > 0 else { return nil }
        let top = bounds.minY + adjustedContentInset.top
        let card = layout.cards(in: bounds).first { $0.frame.maxY > top }
        guard let card, layout.ids.indices.contains(card.indexPath.item) else { return nil }
        return IOSWaterfallAnchor(id: layout.ids[card.indexPath.item], offset: card.frame.minY - top)
    }
}

final class WaterfallLayout: UICollectionViewLayout {
    static let header = UICollectionView.elementKindSectionHeader
    static let footer = UICollectionView.elementKindSectionFooter
    private(set) var ids: [String] = []
    private var indices: [String: Int] = [:]
    private var heights: [String: CGFloat] = [:]
    private var frames: [CGRect] = []
    private var origins: [String: WaterfallOrigin] = [:]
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
    private var contentWidth: CGFloat { max(0, measuredWidth - 2 * IOSLibraryView.pageMargin) }
    var columnWidth: CGFloat { max(1, (contentWidth - IOSLibraryView.twoColumnSpacing) / 2) }
    private var sectionSpacing: CGFloat { home && measuredWidth < 768 ? 12 : 16 }
    private var headerFrame: CGRect {
        CGRect(x: IOSLibraryView.pageMargin, y: 8, width: contentWidth, height: headerHeight)
    }
    private var footerFrame: CGRect {
        let end = columns.compactMap { $0.last.map { frames[$0].maxY } }.max() ?? headerFrame.maxY
        return CGRect(x: IOSLibraryView.pageMargin, y: end + sectionSpacing, width: contentWidth, height: hasFooter ? footerHeight : 0)
    }

    func update(ids next: [String], changed: Set<String>, home nextHome: Bool, headerHeight nextHeight: CGFloat, footer: Bool, reset: Bool) {
        if reset {
            heights.removeAll()
        } else {
            for id in changed { heights[id] = nil }
        }
        var first = 0
        if !reset && home == nextHome && headerHeight == nextHeight {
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
        let gap = IOSLibraryView.twoColumnSpacing
        var nextY = columns.map { $0.last.map { frames[$0].maxY + gap } ?? (headerFrame.maxY + sectionSpacing) }
        for index in start..<ids.count {
            let column = nextY[0] <= nextY[1] ? 0 : 1
            let x = IOSLibraryView.pageMargin + CGFloat(column) * (columnWidth + gap)
            let frame = CGRect(x: x, y: nextY[column], width: columnWidth, height: heights[ids[index]] ?? columnWidth)
            // A newly measured card can move the rest of its column mid-flight.
            if let progress, previous.indices.contains(index - start), previous[index - start] != frame,
               !filterTransition || origins[ids[index]] != nil {
                let id = ids[index]
                let current = pose(for: id, target: previous[index - start], at: progress)
                origins[id] = WaterfallOrigin(frame: current.frame, sourceAlpha: origins[id]?.sourceAlpha, since: progress)
            }
            frames.append(frame)
            columns[column].append(index)
            nextY[column] = frame.maxY + gap
        }
        dirtyFrom = ids.count
    }

    override var collectionViewContentSize: CGSize {
        let bottom = hasFooter ? footerFrame.maxY : footerFrame.minY - sectionSpacing
        return CGSize(width: measuredWidth, height: bottom + 24)
    }

    func frame(for id: String) -> CGRect? {
        guard let index = indices[id], frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    private func pose(for id: String, target: CGRect, at progress: CGFloat) -> WaterfallPose {
        let origin = origins[id]
        let frame = origin?.interpolated(to: target, at: progress) ?? target
        let alpha = (origin?.sourceAlpha).map { $0 + (1 - $0) * recoveryProgress } ?? entryProgress
        return WaterfallPose(frame: frame, alpha: alpha)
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

    fileprivate func screenPoses(in view: UICollectionView, filterChange: Bool) -> [String: WaterfallPose] {
        if filterChange { mountCards(in: view.bounds) }
        let offset = view.convert(CGPoint.zero, to: view.window)
        var result: [String: WaterfallPose] = [:]
        result.reserveCapacity(ids.count)
        for (id, target) in zip(ids, frames) {
            var current = progress.map { pose(for: id, target: target, at: $0) } ?? WaterfallPose(frame: target)
            if filterChange && !mountedIDs.contains(id) && !(progress != nil && current.frame.intersects(view.bounds)) { continue }
            current.frame = current.frame.offsetBy(dx: offset.x, dy: offset.y)
            result[id] = current
        }
        return result
    }

    fileprivate func beginMotion(from screen: [String: WaterfallPose], in view: UICollectionView, filterChange: Bool) -> Bool {
        let offset = view.convert(CGPoint.zero, to: view.window)
        filterTransition = filterChange
        if filterChange { mountCards(in: view.bounds) }
        let sources = filterChange ? screen.filter { mountedIDs.contains($0.key) } : screen
        guard !filterChange || !sources.isEmpty else { return false }
        origins = sources.mapValues { WaterfallOrigin(frame: $0.frame.offsetBy(dx: -offset.x, dy: -offset.y), sourceAlpha: $0.alpha) }
        entryDelay = ids.contains { screen[$0] != nil } ? WaterfallTiming.entryDelay : 0
        candidateRect = .null
        setMotionTime(0)
        return true
    }

    func setMotionTime(_ elapsed: TimeInterval?) {
        if let elapsed {
            progress = WaterfallTiming.easeOut(elapsed, over: WaterfallTiming.movement)
            recoveryProgress = WaterfallTiming.easeOut(elapsed, over: WaterfallTiming.entry)
            entryProgress = filterTransition ? 1 : WaterfallTiming.easeOut(elapsed - entryDelay, over: WaterfallTiming.entry)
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
                let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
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
        for kind in [Self.header, Self.footer] {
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

    private func attributes(at indexPath: IndexPath, pose: WaterfallPose?) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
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
        guard kind == Self.header || (kind == Self.footer && hasFooter) else { return nil }
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: indexPath)
        attributes.frame = kind == Self.header ? headerFrame : footerFrame
        if kind == Self.header { attributes.zIndex = 2 }
        return attributes
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != measuredWidth
    }

    override func shouldInvalidateLayout(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                         withOriginalAttributes original: UICollectionViewLayoutAttributes) -> Bool {
        // UIKit can feed a cell's rounded, transformed frame back as a fitting result.
        // Storing that height would make the shortest column alternate on successive frames.
        if !original.transform.isIdentity, abs(preferred.size.height - original.frame.height) < 0.5 {
            return false
        }
        return abs(preferred.size.height - original.size.height) >= 0.5
    }

    override func invalidationContext(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes original: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        let anchor = (collectionView as? IOSWaterfallCollectionView)?.readingAnchor()
        let before = anchor.flatMap { frame(for: $0.id)?.minY }
        let height = preferred.size.height
        switch preferred.representedElementKind {
        case Self.footer:
            footerHeight = height
        default:
            let i = preferred.indexPath.item
            if ids.indices.contains(i) {
                heights[ids[i]] = height
                dirtyFrom = min(dirtyFrom, i)
            }
        }
        arrange()
        if let anchor, let before, let after = frame(for: anchor.id)?.minY {
            context.contentOffsetAdjustment.y = after - before
        }
        return context
    }
}

private final class WaterfallCell: UICollectionViewCell {
    var cardState: IOSWaterfallCardState?

    override func prepareForReuse() {
        super.prepareForReuse()
        cardState?.endDisplay(in: self)
        cardState = nil
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // On a tab change the reused host may still measure the previous page's header.
        if attributes.representedElementKind == WaterfallLayout.header { return attributes }
        let fitted = attributes.copy() as! UICollectionViewLayoutAttributes
        let width = attributes.size.width
        guard width > 0 else { return fitted }
        let size = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = contentView.systemLayoutSizeFitting(size, withHorizontalFittingPriority: .required,
                                                        verticalFittingPriority: .fittingSizeLevel).height
        fitted.size = CGSize(width: width, height: max(1, ceil(height * 2) / 2))
        return fitted
    }
}

private struct WaterfallInputs: Equatable {
    let selection: IOSCollectionQuery?
    let result: IOSCollectionQuery?
    let version: Int
    let revision: Int
    let appearance: IOSAppearance
    let category: UIContentSizeCategory
    let width: CGFloat
    let cards: Bool
    let footer: Bool
    let opening: Bool
    let loading: Bool
}

struct IOSWaterfallCollection<Header: View, Footer: View>: UIViewRepresentable {
    @ObservedObject var host: NativeHost
    let noteTransition: Namespace.ID
    let width: CGFloat
    let headerHeight: CGFloat
    let hasCards: Bool
    let hasFooter: Bool
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> IOSWaterfallCollectionView {
        context.coordinator.makeCollection()
    }

    static func dismantleUIView(_ view: IOSWaterfallCollectionView, coordinator: Coordinator) {
        view.cancelHeaderUpdate()
        coordinator.stopMotion()
    }

    func updateUIView(_ view: IOSWaterfallCollectionView, context: Context) {
        context.coordinator.update(self, in: view)
    }

    @MainActor final class Coordinator: NSObject, UICollectionViewDelegate {
        private let layout = WaterfallLayout()
        private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
        private var parent: IOSWaterfallCollection?
        private var inputs: WaterfallInputs?
        private var notes: [String: IOSNote] = [:]
        private var states: [String: IOSWaterfallCardState] = [:]
        private var pendingRestore = false
        private var pendingHeader: IOSCollectionQuery?
        private struct Departure {
            var poses: [String: WaterfallPose]
            let filterChange: Bool
            var snapshots: [String: UIView] = [:]
        }
        private var departure: Departure?
        private var fadingCards: [String: (view: UIView, alpha: CGFloat)] = [:]
        private var motionClock: CADisplayLink?
        private var startedAt: CFTimeInterval = 0
        private weak var outgoingHeader: UIView?

        func makeCollection() -> IOSWaterfallCollectionView {
            let view = IOSWaterfallCollectionView(frame: .zero, collectionViewLayout: layout)
            view.backgroundColor = .clear
            view.contentInsetAdjustmentBehavior = .never
            view.alwaysBounceVertical = true
            view.accessibilityIdentifier = "library-waterfall"
            view.delegate = self
            view.register(WaterfallCell.self, forCellWithReuseIdentifier: "note")
            for kind in [WaterfallLayout.header, WaterfallLayout.footer] {
                view.register(WaterfallCell.self, forSupplementaryViewOfKind: kind, withReuseIdentifier: kind)
            }
            // IOSLibraryView scopes this collection and its data source to the vault's binding.
            dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: view) { [weak self] collection, path, id in
                let cell = collection.dequeueReusableCell(withReuseIdentifier: "note", for: path) as! WaterfallCell
                self?.configure(cell, id: id)
                return cell
            }
            dataSource.supplementaryViewProvider = { [weak self] collection, kind, path in
                let view = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: path) as! WaterfallCell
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

        private func configure(_ cell: WaterfallCell, id: String) {
            guard let parent, let note = notes[id] else { return }
            let state = states[id] ?? IOSWaterfallCardState()
            states[id] = state
            state.updateImages(note.indexedCardContent?.images ?? [])
            cell.cardState = state
            cell.contentConfiguration = UIHostingConfiguration {
                let width = (parent.width - 2 * IOSLibraryView.pageMargin - IOSLibraryView.twoColumnSpacing) / 2
                let card = IOSNoteCard(host: parent.host, note: note, imageRevision: parent.host.revision,
                                       adaptiveWidth: max(1, width), waterfallState: state)
                if #available(iOS 18, *) {
                    card.id(id).matchedTransitionSource(id: id, in: parent.noteTransition)
                } else {
                    card.id(id)
                }
            }.margins(.all, 0).minSize(width: 0, height: 0)
            cell.isUserInteractionEnabled = parent.host.collectionMatchesSelection
            cell.accessibilityElementsHidden = !cell.isUserInteractionEnabled
        }

        private func configureSupplement(_ cell: WaterfallCell, kind: String) {
            guard let parent else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                Group {
                    if kind == WaterfallLayout.header { parent.header } else { parent.footer }
                }
                .tint(parent.host.appearance.tint)
                .environment(\.iosAppearance, parent.host.appearance)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
            }.margins(.all, 0).minSize(width: 0, height: 0)
        }

        private func updateSupplement(_ kind: String, in view: UICollectionView) {
            for case let cell as WaterfallCell in view.visibleSupplementaryViews(ofKind: kind) {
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
            (cell as? WaterfallCell)?.cardState?.display(in: cell)
        }

        func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            (cell as? WaterfallCell)?.cardState?.endDisplay(in: cell)
        }

        func update(_ parent: IOSWaterfallCollection, in view: IOSWaterfallCollectionView) {
            self.parent = parent
            let host = parent.host
            // Keep projecting the live source while a filter loads. Capture it when the result arrives.
            let keepingRows = host.loading && parent.hasCards && inputs?.result == host.resultQuery
            if let selected = host.collectionQuery, case .notes = selected, case .notes = inputs?.selection,
               selected != inputs?.selection, host.collectionMatchesSelection || keepingRows, view.window != nil {
                if pendingHeader != selected {
                    pendingHeader = selected
                    updateSupplement(WaterfallLayout.header, in: view)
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
                updateSupplement(WaterfallLayout.header, in: view)
                setCardsEnabled(host.collectionMatchesSelection, in: view)
            }
            apply(parent, in: view, headerIsCurrent: false)
        }

        private func apply(_ parent: IOSWaterfallCollection, in view: IOSWaterfallCollectionView, headerIsCurrent: Bool) {
            let host = parent.host
            let next = WaterfallInputs(selection: host.collectionQuery, result: host.resultQuery, version: host.collectionResultVersion,
                                       revision: host.revision, appearance: host.appearance, category: view.traitCollection.preferredContentSizeCategory,
                                       width: parent.width, cards: parent.hasCards, footer: parent.hasFooter,
                                       opening: host.isOpeningVault, loading: host.loading)
            guard next != inputs else { return }
            let old = inputs
            inputs = next
            let changing = old?.selection != next.selection
            let home = host.page == .home
            let animate = changing && old != nil && (host.collectionScroll.requestsCardTransition || departure != nil)
                && !UIAccessibility.isReduceMotionEnabled
            let headerChanged = changing && home != layout.home
            let oldHeader = headerChanged && animate ? headerSnapshot(in: view) : nil
            let rows = next.cards ? host.result.notes : []
            let ids = rows.map(\.id)
            let reset = next.appearance != old?.appearance || next.revision != old?.revision || next.category != old?.category || next.width != old?.width
            if changing {
                if animate {
                    let current = captureDeparture(retaining: host.collectionMatchesSelection ? Set(ids) : [],
                                                   filterChange: !home && !layout.home, in: view)
                    if !current.poses.isEmpty || departure == nil { departure = current }
                } else {
                    departure = nil
                }
                stopMotion()
                outgoingHeader?.removeFromSuperview()
                pendingRestore = true
            } else if motionClock != nil && (reset || ids != layout.ids) {
                stopMotion()
            }

            let changed = Set(rows.compactMap { note -> String? in
                guard let previous = notes[note.id] else { return nil }
                return previous.contentHash != note.contentHash || previous.relativePath != note.relativePath ? note.id : nil
            })
            let previousIDs = layout.ids
            notes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            layout.update(ids: ids, changed: changed, home: home, headerHeight: parent.headerHeight, footer: next.footer, reset: reset)
            if old == nil || ids != previousIDs || !changed.isEmpty || reset {
                var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
                snapshot.appendSections([0])
                snapshot.appendItems(ids)
                let retained = Set(previousIDs).intersection(ids)
                snapshot.reconfigureItems(Array(reset ? retained : retained.intersection(changed)))
                dataSource.apply(snapshot, animatingDifferences: false)
            }
            if !headerIsCurrent { updateSupplement(WaterfallLayout.header, in: view) }
            updateSupplement(WaterfallLayout.footer, in: view)
            view.isScrollEnabled = !next.opening
            setCardsEnabled(host.collectionMatchesSelection, in: view)
            view.layoutIfNeeded()
            if host.collectionMatchesSelection && !next.opening {
                if pendingRestore {
                    pendingRestore = false
                    restore(host.collectionScroll, in: view)
                    layout.resetMountedCards()
                    if let departure {
                        startMotion(from: departure, in: view)
                        self.departure = nil
                    }
                }
                host.collectionScroll.bindWaterfall(view)
            }
            if headerChanged && animate { animateHeader(oldHeader, in: view) }
        }

        private func restore(_ position: IOSCollectionScrollPosition, in view: IOSWaterfallCollectionView) {
            func offset() -> CGFloat {
                let top = -view.adjustedContentInset.top
                let bottom = max(top, layout.collectionViewContentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
                var y = top + position.distanceFromTop
                if let anchor = position.waterfallAnchor, let frame = layout.frame(for: anchor.id) {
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

        private func captureDeparture(retaining ids: Set<String>, filterChange: Bool, in view: UICollectionView) -> Departure {
            var result = Departure(poses: layout.screenPoses(in: view, filterChange: filterChange), filterChange: filterChange)
            if !filterChange {
                for cell in view.visibleCells {
                    guard let path = view.indexPath(for: cell), let id = dataSource.itemIdentifier(for: path),
                          !ids.contains(id) else { continue }
                    result.snapshots[id] = cell.contentView.snapshotView(afterScreenUpdates: false)
                }
            }
            // A removed card can become a retained card again during its fade.
            for (id, image) in fadingCards {
                result.poses[id] = WaterfallPose(frame: view.convert(image.view.frame, to: view.window), alpha: image.view.alpha)
                if !filterChange && !ids.contains(id) { result.snapshots[id] = image.view }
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
            guard elapsed < WaterfallTiming.movement, let view = layout.collectionView, view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
                stopMotion()
                return
            }
            if !fadingCards.isEmpty {
                if elapsed >= WaterfallTiming.exit {
                    removeFadingCards()
                } else {
                    let opacity = 1 - WaterfallTiming.easeOut(elapsed, over: WaterfallTiming.exit)
                    for image in fadingCards.values { image.view.alpha = image.alpha * opacity }
                }
            }
            layout.setMotionTime(elapsed)
            view.layoutIfNeeded()
        }

        private func headerSnapshot(in view: UICollectionView) -> (UIView, CGRect)? {
            guard let header = view.visibleSupplementaryViews(ofKind: WaterfallLayout.header).first,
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
            let header = view.visibleSupplementaryViews(ofKind: WaterfallLayout.header).first
            header?.alpha = 0
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                image?.alpha = 0
                header?.alpha = 1
            } completion: { _ in image?.removeFromSuperview() }
        }
    }
}
