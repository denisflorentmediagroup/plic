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

// MARK: - MessageTextView (UIViewRepresentable)

/// The iOS counterpart of the Mac's `MessageTextView`: the same inputs, the
/// same parsed `NSAttributedString` and colour resolution, drawn by a
/// read-only `UITextView`.
///
/// The text view only takes touches on links. Everywhere else a touch falls
/// through to the message row, so a long press opens the row's context menu
/// — Reply, Copy, React — as in Messages, instead of starting a text
/// selection inside the bubble.
struct MessageTextView: UIViewRepresentable {
    let attributedString: NSAttributedString
    let isOutgoing: Bool

    /// Called when the user taps a `matrix.to` user mention link, with the Matrix user ID.
    var onUserTap: ((String) -> Void)?

    /// Called when the user taps a `matrix.to` room link, with the room ID or alias.
    var onRoomTap: ((String) -> Void)?

    var contextMessage: TimelineMessage?
    var onMessageContextAction: ((TimelineRowContextAction) -> Void)?
    var onPresentReactionPicker: (() -> Void)?
    var permissions: RoomPermissions?
    var inThread = false

    /// When set, the mention pill matching this user ID is drawn highlighted.
    var highlightedUserId: String?

    /// Keywords to highlight in the message body.
    var highlightKeywords: [String] = []

    private var foregroundColor: UIColor {
        isOutgoing ? .white : .label
    }

    private var linkColor: UIColor {
        isOutgoing ? UIColor.white.withAlphaComponent(0.9) : .tintColor
    }

    private var pillStyle: MentionPillStyle {
        isOutgoing ? .messageWhiteText : .messageDefault
    }

    // MARK: - Size cache generation

    /// Bumped when the timeline re-lays-out at a new width, as on the Mac.
    @MainActor static var sizeCacheGeneration: Int = 0

    /// Invalidates every row's measured size.
    @MainActor static func invalidateSizeCaches() { sizeCacheGeneration &+= 1 }

    // MARK: - Coordinator

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MessageTextView
        var lastAttributedString: NSAttributedString?
        var lastIsOutgoing: Bool?
        var lastHighlightedUserId: String?
        var lastHighlightKeywords: [String] = []
        var cachedResolved: NSAttributedString?

        var cachedSizeProposedWidth: CGFloat?
        var cachedSizeResult: CGSize?
        var cachedSizeTextHash: Int?
        var cachedSizeGeneration = -1

        /// An offscreen TextKit 2 stack used only for measuring, laid out
        /// exactly as the display view is so the measured width never
        /// differs from the drawn one by the fraction that wraps a word.
        let measureContentStorage = NSTextContentStorage()
        let measureLayoutManager = NSTextLayoutManager()
        let measureContainer: NSTextContainer = {
            let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            return container
        }()

        lazy var measureStackReady: Bool = {
            measureContentStorage.addTextLayoutManager(measureLayoutManager)
            measureLayoutManager.textContainer = measureContainer
            return true
        }()

        init(parent: MessageTextView) {
            self.parent = parent
        }

        /// Routes a tapped link: Matrix links stay in Plic, others go through
        /// the same policy as on the Mac before reaching the system.
        func textView(
            _ textView: UITextView,
            primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            if let uri = MatrixURI(url: url) {
                let onUserTap = parent.onUserTap
                let onRoomTap = parent.onRoomTap
                return UIAction { _ in
                    switch uri {
                    case .user(let id): onUserTap?(id)
                    case .room(let alias, _): onRoomTap?(alias)
                    case .roomId(let id, _): onRoomTap?(id)
                    case .event(let roomId, _, _): onRoomTap?(roomId)
                    }
                }
            }
            guard LinkPolicy.opensOutside(url) else { return nil }
            return defaultAction
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MessageTextContent {
        let view = MessageTextContent(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        apply(to: view, coordinator: context.coordinator, force: true)
        return view
    }

    func updateUIView(_ view: MessageTextContent, context: Context) {
        context.coordinator.parent = self
        apply(to: view, coordinator: context.coordinator, force: false)
    }

    private func apply(to view: MessageTextContent, coordinator: Coordinator, force: Bool) {
        let changed = force
            || coordinator.cachedResolved == nil
            || coordinator.lastIsOutgoing != isOutgoing
            || coordinator.lastHighlightedUserId != highlightedUserId
            || coordinator.lastHighlightKeywords != highlightKeywords
            || attributedString !== coordinator.lastAttributedString
        guard changed else { return }
        let resolved = Self.applyColorOverrides(
            attributedString, foreground: foregroundColor, linkColor: linkColor,
            pillStyle: pillStyle, highlightedUserId: highlightedUserId,
            highlightKeywords: highlightKeywords
        )
        coordinator.lastAttributedString = attributedString
        coordinator.lastIsOutgoing = isOutgoing
        coordinator.lastHighlightedUserId = highlightedUserId
        coordinator.lastHighlightKeywords = highlightKeywords
        coordinator.cachedResolved = resolved
        coordinator.cachedSizeResult = nil
        view.linkTextAttributes = [.foregroundColor: linkColor]
        view.attributedText = resolved
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MessageTextContent, context: Context) -> CGSize? {
        guard let text = uiView.attributedText, text.length > 0 else { return .zero }
        let coordinator = context.coordinator
        let proposedWidth = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let textHash = text.string.hashValue
        if let cached = coordinator.cachedSizeResult,
           coordinator.cachedSizeGeneration == Self.sizeCacheGeneration,
           coordinator.cachedSizeTextHash == textHash,
           coordinator.cachedSizeProposedWidth == proposedWidth {
            return cached
        }

        _ = coordinator.measureStackReady
        let storage = coordinator.measureContentStorage
        storage.textStorage?.setAttributedString(text)
        let layout = coordinator.measureLayoutManager
        let container = coordinator.measureContainer

        container.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: layout.documentRange)
        var naturalWidth: CGFloat = 0
        let documentStart = layout.documentRange.location
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            for line in fragment.textLineFragments {
                var lineWidth = fragment.layoutFragmentFrame.origin.x + line.typographicBounds.maxX
                if let fragmentStart = fragment.textElement?.elementRange?.location {
                    let fragmentOffset = storage.offset(from: documentStart, to: fragmentStart)
                    if let index = TextLayoutIndex.resolve(
                        fragmentOffset: fragmentOffset,
                        localIndex: line.characterRange.location,
                        textLength: text.length
                    ),
                       let paragraph = text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle,
                       paragraph.tailIndent < 0 {
                        lineWidth -= paragraph.tailIndent
                    }
                }
                naturalWidth = max(naturalWidth, lineWidth)
            }
            return true
        }
        let tightWidth = ceil(naturalWidth)
        let limit = proposedWidth ?? 476
        let result: CGSize
        if tightWidth > limit {
            let wrapWidth = max(1, limit.rounded(.down))
            container.size = CGSize(width: wrapWidth, height: CGFloat.greatestFiniteMagnitude)
            layout.ensureLayout(for: layout.documentRange)
            result = CGSize(width: wrapWidth, height: ceil(layout.usageBoundsForTextContainer.height))
        } else {
            result = CGSize(width: tightWidth, height: ceil(layout.usageBoundsForTextContainer.height))
        }

        coordinator.cachedSizeProposedWidth = proposedWidth
        coordinator.cachedSizeResult = result
        coordinator.cachedSizeTextHash = textHash
        coordinator.cachedSizeGeneration = Self.sizeCacheGeneration
        return result
    }
}

// MARK: - MessageTextContent

/// The read-only text view behind ``MessageTextView``.
///
/// It answers touches only over links and mention pills; anywhere else the
/// touch belongs to the row around it.
final class MessageTextContent: UITextView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        return hasLink(at: point)
    }

    private func hasLink(at point: CGPoint) -> Bool {
        guard let text = attributedText, text.length > 0,
              let position = closestPosition(to: point) else { return false }
        let offset = self.offset(from: beginningOfDocument, to: position)
        for index in [offset, offset - 1] where index >= 0 && index < text.length {
            guard text.attribute(.link, at: index, effectiveRange: nil) != nil,
                  let start = self.position(from: beginningOfDocument, offset: index),
                  let end = self.position(from: start, offset: 1),
                  let range = textRange(from: start, to: end) else { continue }
            if firstRect(for: range).insetBy(dx: -6, dy: -6).contains(point) {
                return true
            }
        }
        return false
    }
}
