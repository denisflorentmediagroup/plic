// Copyright 2026 Denis Florent Media Group SRL
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import RelayInterface
import SwiftUI
import UIKit

/// Lets the conversation drive the table: scroll it, set its insets, read
/// where the reader is.
final class TimelineTableProxy {
    weak var controller: TimelineTableViewController?

    func scrollToBottom(animated: Bool = true) {
        controller?.scrollToBottom(animated: animated)
    }

    func scrollToRow(id: String, animated: Bool = true) {
        controller?.scrollToRow(id: id, animated: animated)
    }

    /// The space the bars take over the conversation: `top` above it,
    /// `bottom` below it, the safe area aside.
    func setContentInsets(_ insets: UIEdgeInsets) {
        controller?.barInsets = insets
    }

    /// The event at the top of the screen, to come back to it.
    func topVisibleEventId() -> String? {
        controller?.topVisibleEventId()
    }
}

/// The conversation as a table turned upside down: the latest message is
/// its first row, at the start of its content, so the conversation opens on
/// it without scrolling or estimating a single row, and history loads at the
/// far end without moving what is on screen. Each cell turns its content
/// back the right way up.
final class TimelineTableViewController: UIViewController, UITableViewDelegate {
    struct Callbacks {
        var onNearBottomChanged: (Bool) -> Void = { _ in }
        var onPaginateBackward: () -> Void = {}
        var onPaginateForward: () -> Void = {}
        var onMessageAppeared: (MessageRow) -> Void = { _ in }
        var onSwipeReply: (MessageRow) -> Void = { _ in }
        /// The message's menu, given where its row is in the window.
        var makeMenu: ((MessageRow, CGRect) -> UIMenu?)?
        var makeRowView: ((MessageRow, Bool, CGFloat, Bool) -> TimelineRowView)?
    }

    var callbacks = Callbacks()
    var hasReachedEnd = true
    var isLive = true
    let swipeState = TimelineSwipeState()

    /// The bars' insets, from the conversation.
    var barInsets: UIEdgeInsets = .zero {
        didSet { if barInsets != oldValue { applyInsets() } }
    }
    private var typingIndicatorShown = false

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var dataSource: UITableViewDiffableDataSource<Int, String>?
    /// Newest first, as the table shows them.
    private var rows: [MessageRow] = []
    private var rowsByID: [String: MessageRow] = [:]
    private var isNearBottom = true

    private static let upsideDown = CGAffineTransform(scaleX: 1, y: -1)

    override func loadView() {
        tableView.transform = Self.upsideDown
        tableView.separatorStyle = .none
        tableView.backgroundColor = .clear
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .interactive
        tableView.contentInsetAdjustmentBehavior = .never
        // A row whose content changes size on its own (a poll's results, a
        // picture arriving) is measured again.
        tableView.selfSizingInvalidation = .enabledIncludingConstraints
        // The system blurs what scrolls under the bars from the table's own
        // edges, which upside down puts the blur over the conversation. The
        // table starts below the title bar instead, so nothing passes under.
        tableView.topEdgeEffect.isHidden = true
        tableView.bottomEdgeEffect.isHidden = true
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        dataSource = UITableViewDiffableDataSource(tableView: tableView) { [weak self] tableView, indexPath, id in
            let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
            guard let self, let row = rowsByID[id] else { return cell }
            configure(cell, with: row)
            return cell
        }
        dataSource?.defaultRowAnimation = .none
        let container = UIView()
        container.clipsToBounds = true
        container.addSubview(tableView)
        // Follows the keyboard, so the container lays out again whenever the
        // keyboard moves, and the latest messages rise with the compose bar.
        keyboardMarker.isUserInteractionEnabled = false
        keyboardMarker.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(keyboardMarker)
        NSLayoutConstraint.activate([
            keyboardMarker.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            keyboardMarker.widthAnchor.constraint(equalToConstant: 0),
            keyboardMarker.heightAnchor.constraint(equalToConstant: 0),
            keyboardMarker.bottomAnchor.constraint(equalTo: container.keyboardLayoutGuide.topAnchor),
        ])
        view = container
    }

    private let keyboardMarker = UIView()
    private var keyboardOverlap: CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Turned upside down, the table is placed by bounds and centre: its
        // frame is undefined under a transform. It stays clear of both safe
        // areas: UIKit measures a row's overlap with them as if the table
        // were the right way up, and would pad the row at the top of the
        // screen with the home indicator's area.
        let top = view.safeAreaInsets.top
        let bottom = view.safeAreaInsets.bottom
        let size = CGSize(width: view.bounds.width, height: max(0, view.bounds.height - top - bottom))
        let center = CGPoint(x: size.width / 2, y: top + size.height / 2)
        let overlap = max(0, view.bounds.maxY - keyboardMarker.frame.maxY)
        if tableView.bounds.size != size || tableView.center != center || overlap != keyboardOverlap {
            tableView.bounds.size = size
            tableView.center = center
            keyboardOverlap = overlap
            applyInsets()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
        applyInsets()
    }

    // MARK: - Rows

    func updateRows(_ newRows: [MessageRow], typingIndicatorShown: Bool) {
        // The first rows arrive before the table is shown: the data source is
        // made with the view.
        loadViewIfNeeded()
        if typingIndicatorShown != self.typingIndicatorShown {
            self.typingIndicatorShown = typingIndicatorShown
            applyInsets()
        }
        let reversed = Array(newRows.reversed())
        guard reversed != rows else { return }

        let oldByID = rowsByID
        rows = reversed
        rowsByID = Dictionary(reversed.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(reversed.map(\.id).uniqued())
        let changed = reversed.filter { row in oldByID[row.id].map { $0 != row } ?? false }.map(\.id)
        snapshot.reconfigureItems(changed.filter { snapshot.indexOfItem($0) != nil })
        dataSource?.apply(snapshot, animatingDifferences: false)
    }

    /// Lays a row out again after its content changed size on its own, as a
    /// link preview does once its image arrives.
    func remeasureRow(forMessageID id: String) {
        guard let dataSource, dataSource.snapshot().indexOfItem(id) != nil else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems([id])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: UITableViewCell, with row: MessageRow) {
        let swipeState = swipeState
        let callbacks = callbacks
        cell.backgroundColor = .clear
        cell.contentConfiguration = UIHostingConfiguration {
            SwipeableTimelineRow(row: row, swipeState: swipeState, callbacks: callbacks)
                .environment(\.timelineMenuIsTheTables, true)
                // Each row takes its ideal height, as in a stack: measured by
                // the table, a flexible part would grow. A row that draws
                // nothing, as a hidden event does, keeps a point, or the
                // table would give it its default height.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 1)
        }
        .margins(.all, 0)
        .minSize(height: 0)
        // While its menu is open, the content view stands upright in the
        // menu's preview, and goes back to the cell, turned as it was, once
        // the menu has closed. A reaction picked there reconfigures the row
        // before that: turned then, it would show upside down meanwhile.
        if cell.contentView.superview === cell {
            cell.contentView.transform = Self.upsideDown
        }
    }

    // MARK: - Scrolling

    func scrollToBottom(animated: Bool) {
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.contentInset.top), animated: animated)
    }

    func scrollToRow(id: String, animated: Bool) {
        guard let indexPath = dataSource?.indexPath(for: id) else { return }
        tableView.scrollToRow(at: indexPath, at: .middle, animated: animated)
    }

    func topVisibleEventId() -> String? {
        // Upside down, the top of the screen is the highest row on it.
        guard let last = tableView.indexPathsForVisibleRows?.max(),
              let id = dataSource?.itemIdentifier(for: last) else { return nil }
        return rowsByID[id]?.message.eventID
    }

    /// The table is upside down, so the space below the conversation on
    /// screen is the content's top inset, and the space above it the bottom.
    private func applyInsets() {
        // The table ends above the bottom safe area, which the keyboard,
        // when up, covers too.
        // The last message stands as far above the compose bar as it
        // stands below the message before it.
        let below = max(0, keyboardOverlap - view.safeAreaInsets.bottom) + barInsets.bottom
            + (typingIndicatorShown ? 44 : 0) + 7
        // The table starts below the title bar: only the banner is above.
        let above = barInsets.top
        let wasAtBottom = isNearBottom
        tableView.contentInset = UIEdgeInsets(top: below, left: 0, bottom: above, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: below, left: 0, bottom: above, right: 0)
        if wasAtBottom { scrollToBottom(animated: false) }
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard let id = dataSource?.itemIdentifier(for: indexPath), let row = rowsByID[id] else { return }
        callbacks.onMessageAppeared(row)
    }

    // The menu is the table's: a SwiftUI menu inside an upside-down table
    // lifts its preview off screen and never shows its items.
    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let id = dataSource?.itemIdentifier(for: indexPath),
              let row = rowsByID[id], !row.message.isSystemEvent,
              let cell = tableView.cellForRow(at: indexPath) else { return nil }
        let frame = cell.contentView.convert(cell.contentView.bounds, to: nil)
        guard let menu = callbacks.makeMenu?(row, frame) else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { _ in menu }
    }

    func tableView(
        _ tableView: UITableView,
        previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        preview(for: configuration)
    }

    func tableView(
        _ tableView: UITableView,
        previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        preview(for: configuration)
    }

    /// The row lifted the right way up, where it stands on screen.
    private func preview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let id = configuration.identifier as? String,
              let indexPath = dataSource?.indexPath(for: id),
              let cell = tableView.cellForRow(at: indexPath),
              let window = tableView.window else { return nil }
        let content = cell.contentView
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let center = content.convert(CGPoint(x: content.bounds.midX, y: content.bounds.midY), to: window)
        let target = UIPreviewTarget(container: window, center: center)
        return UITargetedPreview(view: content, parameters: parameters, target: target)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Upside down, the latest message is at the content's start.
        let fromLatest = scrollView.contentOffset.y + scrollView.contentInset.top
        let nearBottom = fromLatest < 100
        if nearBottom != isNearBottom {
            isNearBottom = nearBottom
            callbacks.onNearBottomChanged(nearBottom)
        }
        if !hasReachedEnd, fromLatest < 50 {
            callbacks.onPaginateForward()
        }
        let toHistoryEnd = scrollView.contentSize.height + scrollView.contentInset.bottom
            - (scrollView.contentOffset.y + scrollView.bounds.height)
        if !rows.isEmpty, toHistoryEnd < 600 {
            callbacks.onPaginateBackward()
        }
    }
}

/// Bridges the upside-down table into the conversation, with the same
/// interface as the Mac's table.
struct TimelineTableViewRepresentable: UIViewControllerRepresentable {
    let rows: [MessageRow]
    let hasReachedEnd: Bool
    let isLive: Bool
    let showUnreadMarker: Bool
    let firstUnreadMessageId: String?
    let highlightedMessageId: String?
    let showURLPreviews: Bool
    let actions: TimelineActions
    let typingIndicatorShown: Bool
    var onAppear: (MessageRow) -> Void
    var onNearBottomChanged: (Bool) -> Void
    var onPaginateBackward: () -> Void
    var onPaginateForward: () -> Void
    var scrollProxy: TimelineTableProxy

    func makeUIViewController(context: Context) -> TimelineTableViewController {
        let vc = TimelineTableViewController()
        update(vc)
        return vc
    }

    func updateUIViewController(_ vc: TimelineTableViewController, context: Context) {
        update(vc)
    }

    private func update(_ vc: TimelineTableViewController) {
        vc.hasReachedEnd = hasReachedEnd
        vc.isLive = isLive
        let actions = actions
        actions.expandedGroups.onToggle = { [weak vc] groupID in
            vc?.remeasureRow(forMessageID: groupID)
        }
        actions.remeasureRow = { [weak vc] messageID in
            vc?.remeasureRow(forMessageID: messageID)
        }
        vc.callbacks = .init(
            onNearBottomChanged: onNearBottomChanged,
            onPaginateBackward: onPaginateBackward,
            onPaginateForward: onPaginateForward,
            onMessageAppeared: onAppear,
            onSwipeReply: { row in actions.reply(row.message) },
            makeMenu: { row, frame in TimelineMessageMenu.make(for: row.message, frame: frame, actions: actions) },
            makeRowView: { [showUnreadMarker, firstUnreadMessageId, highlightedMessageId, showURLPreviews, onAppear] row, isNew, offset, locked in
                TimelineRowView(
                    row: row,
                    isNewlyAppended: isNew,
                    isHighlighted: highlightedMessageId == row.message.eventID,
                    isUnreadDivider: showUnreadMarker && row.message.id == firstUnreadMessageId,
                    showURLPreviews: showURLPreviews,
                    onAppear: onAppear,
                    swipeOffset: offset,
                    swipeIsLocked: locked,
                    injectedActions: actions
                )
            }
        )
        vc.updateRows(rows, typingIndicatorShown: typingIndicatorShown)
        scrollProxy.controller = vc
    }
}

/// A row with the drag to the right that replies to it, as in Messages.
private struct SwipeableTimelineRow: View {
    let row: MessageRow
    let swipeState: TimelineSwipeState
    let callbacks: TimelineTableViewController.Callbacks

    @State private var isArmed = false

    var body: some View {
        let isSwiped = swipeState.swipingMessageId == row.id
        callbacks.makeRowView?(row, false, isSwiped ? swipeState.offset : 0, isSwiped && swipeState.isLocked)
            .gesture(RightSwipeGesture { width in
                guard !row.message.isSystemEvent else { return }
                swipeState.swipingMessageId = row.id
                swipeState.offset = TimelineSwipeController.clampedOffset(width)
                isArmed = swipeState.offset >= TimelineSwipeController.lockThreshold
            } onEnded: {
                guard swipeState.swipingMessageId == row.id else { return }
                let replies = isArmed
                isArmed = false
                TimelineSwipeController.dismissActionBar(swipeState)
                if replies { callbacks.onSwipeReply(row) }
            })
            .sensoryFeedback(.impact(weight: .light), trigger: isArmed) { _, armed in armed }
    }
}

private extension Array where Element == String {
    /// The IDs once each, as a diffable snapshot requires.
    func uniqued() -> [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}

/// The same entries as the Mac's message menu, as a UIKit menu, with the
/// most used reactions on top as Messages offers its tapbacks.
private enum TimelineMessageMenu {
    static func make(for message: TimelineMessage, frame: CGRect, actions: TimelineActions) -> UIMenu {
        let entries = TimelineMessageContextMenu.entries(
            for: message, permissions: actions.permissions, inThread: actions.inThread
        )
        var sections: [UIMenuElement] = []
        if entries.contains(.addReaction) {
            var reactions: [UIMenuElement] = RecentEmojiStore.shared.recentEmoji.prefix(5).map { emoji in
                UIAction(title: emoji) { _ in
                    RecentEmojiStore.shared.recordUsage(emoji)
                    actions.toggleReaction(message.eventID, emoji)
                }
            }
            reactions.append(UIAction(title: "More Reactions", image: UIImage(systemName: "face.smiling")) { _ in
                actions.presentReactionPicker(message.eventID, frame, message.isOutgoing)
            })
            sections.append(UIMenu(options: [.displayInline, .displayAsPalette], children: reactions))
        }
        var current: [UIMenuElement] = []
        for entry in entries where entry != .addReaction {
            switch entry {
            case .separatorBeforeReport, .separatorBeforeDelete:
                if !current.isEmpty { sections.append(UIMenu(options: .displayInline, children: current)) }
                current = []
            default:
                if let action = action(for: entry, message: message, frame: frame, actions: actions) {
                    current.append(action)
                }
            }
        }
        if !current.isEmpty { sections.append(UIMenu(options: .displayInline, children: current)) }
        return UIMenu(children: sections)
    }

    private static func action(
        for entry: TimelineMessageContextMenuEntry,
        message: TimelineMessage,
        frame: CGRect,
        actions: TimelineActions
    ) -> UIAction? {
        func item(_ title: String, _ symbol: String, destructive: Bool = false, _ run: @escaping () -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: destructive ? .destructive : []) { _ in run() }
        }
        switch entry {
        case .reply: return item("Reply", "arrowshape.turn.up.left") { actions.contextAction(.reply(message)) }
        case .replyInThread:
            return item("Reply in Thread", "bubble.left.and.text.bubble.right") { actions.contextAction(.replyInThread(message)) }
        case .forward: return item("Forward\u{2026}", "arrowshape.turn.up.right") { actions.contextAction(.forward(message)) }
        case .copyMessage: return item("Copy Message", "doc.on.doc") { actions.contextAction(.copy(message.body)) }
        case .saveMedia: return item("Save as\u{2026}", "square.and.arrow.down") { actions.contextAction(.saveMedia(message)) }
        case .addReaction:
            return item("Add Reaction\u{2026}", "face.smiling") {
                actions.presentReactionPicker(message.eventID, frame, message.isOutgoing)
            }
        case .togglePin: return item("Pin/Unpin", "pin") { actions.contextAction(.togglePin(message.eventID)) }
        case .edit: return item("Edit Message", "pencil") { actions.contextAction(.edit(message)) }
        case .report:
            return item("Report Content\u{2026}", "exclamationmark.bubble", destructive: true) { actions.contextAction(.report(message)) }
        case .delete:
            return item("Delete Message", "trash", destructive: true) { actions.contextAction(.delete(message)) }
        case .separatorBeforeReport, .separatorBeforeDelete:
            return nil
        }
    }
}
