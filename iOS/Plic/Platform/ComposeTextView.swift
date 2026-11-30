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

import SwiftUI
import UIKit

// MARK: - ComposeTextView (UIViewRepresentable)

/// The iOS compose field, with the Mac field's bindings and behaviour:
/// mention pills inserted at an `@query`, pills deleted whole, the field
/// growing with its text up to a limit, and the text handed back to the
/// compose model with each pill replaced by its user ID.
///
/// The on-screen keyboard's Return inserts a line break and the send button
/// sends, as in Messages. A hardware keyboard sends on Return and breaks the
/// line on Shift-Return, as on the Mac.
struct ComposeTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var mentionQuery: String?
    @Binding var insertMentionHandler: ((_ userId: String, _ displayName: String) -> Void)?
    @Binding var insertTextHandler: ((String) -> Void)?
    @Binding var focusHandler: (() -> Void)?
    var onSubmit: () -> Void
    var onCancel: (() -> Void)?
    var onHeightChange: ((CGFloat) -> Void)?
    var onMentionNavigateUp: (() -> Void)?
    var onMentionNavigateDown: (() -> Void)?
    var onMentionConfirm: (() -> Bool)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ComposeInputTextView {
        let textView = ComposeInputTextView(usingTextLayoutManager: false)
        textView.backgroundColor = .clear
        textView.font = MessageTextScale.baseFont
        textView.textColor = .label
        textView.typingAttributes = [.font: MessageTextScale.baseFont, .foregroundColor: UIColor.label]
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        textView.textContainer.lineFragmentPadding = 4
        textView.isScrollEnabled = false
        textView.allowsEditingTextAttributes = false
        textView.delegate = context.coordinator
        textView.keyDelegate = context.coordinator
        textView.placeholder = "Message"
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        context.coordinator.textView = textView
        let coordinator = context.coordinator
        self.insertMentionHandler = { [weak coordinator] userId, displayName in
            coordinator?.insertMention(userId: userId, displayName: displayName)
        }
        self.insertTextHandler = { [weak coordinator] text in
            coordinator?.insertText(text)
        }
        self.focusHandler = { [weak coordinator] in
            coordinator?.textView?.becomeFirstResponder()
        }
        return textView
    }

    func updateUIView(_ textView: ComposeInputTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        self.insertMentionHandler = { [weak coordinator] userId, displayName in
            coordinator?.insertMention(userId: userId, displayName: displayName)
        }
        self.insertTextHandler = { [weak coordinator] text in
            coordinator?.insertText(text)
        }
        self.focusHandler = { [weak coordinator] in
            coordinator?.textView?.becomeFirstResponder()
        }

        guard !coordinator.didPushTextChange else {
            coordinator.didPushTextChange = false
            return
        }
        // Only replace the content when it truly differs (e.g. cleared after send).
        if coordinator.plainText(from: textView.textStorage) != text {
            let font = Coordinator.composeFontForText(text)
            textView.attributedText = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.label])
            textView.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
            textView.updatePlaceholder()
            coordinator.reportHeight()
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, UITextViewDelegate, ComposeInputKeyDelegate {
        var parent: ComposeTextView
        weak var textView: ComposeInputTextView?
        var didPushTextChange = false
        private var lastReportedHeight: CGFloat = 0

        init(parent: ComposeTextView) {
            self.parent = parent
        }

        /// The text as the compose model holds it: pills replaced by user IDs.
        func plainText(from storage: NSTextStorage) -> String {
            var result = ""
            storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
                if let pill = attributes[.attachment] as? PillTextAttachment {
                    result += pill.userId
                } else {
                    result += (storage.string as NSString).substring(with: range)
                }
            }
            return result
        }

        private static let emojiFontSize: CGFloat = 40

        static func composeFontForText(_ text: String) -> UIFont {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed.isEmojiOnly {
                return .systemFont(ofSize: emojiFontSize * MessageTextScale.scale)
            }
            return MessageTextScale.baseFont
        }

        func reportHeight() {
            guard let textView else { return }
            let height = textView.fittingHeight()
            guard height != lastReportedHeight else { return }
            lastReportedHeight = height
            let callback = parent.onHeightChange
            Task { @MainActor in callback?(height) }
        }

        // MARK: UITextViewDelegate

        func textViewDidChange(_ textView: UITextView) {
            guard let textView = textView as? ComposeInputTextView else { return }
            let storage = textView.textStorage
            didPushTextChange = true
            let newText = plainText(from: storage)
            parent.text = newText

            let font = Self.composeFontForText(newText)
            if textView.markedTextRange == nil {
                textView.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
                applyFont(font, to: storage)
            }
            detectMentionQuery(in: storage, cursorPosition: textView.selectedRange.location)
            textView.updatePlaceholder()
            reportHeight()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            detectMentionQuery(in: textView.textStorage, cursorPosition: textView.selectedRange.location)
        }

        private func applyFont(_ font: UIFont, to storage: NSTextStorage) {
            let fullRange = NSRange(location: 0, length: storage.length)
            guard fullRange.length > 0 else { return }
            storage.beginEditing()
            storage.enumerateAttributes(in: fullRange) { attributes, range, _ in
                if attributes[.attachment] is PillTextAttachment { return }
                storage.addAttribute(.font, value: font, range: range)
            }
            storage.endEditing()
        }

        /// A pill is deleted whole: an edit that touches part of one removes all of it.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if textView.markedTextRange != nil { return true }
            let storage = textView.textStorage
            var partialPill: NSRange?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, pillRange, stop in
                guard value is PillTextAttachment else { return }
                guard NSIntersectionRange(range, pillRange).length > 0 else { return }
                let containsPill = range.location <= pillRange.location && NSMaxRange(range) >= NSMaxRange(pillRange)
                if containsPill { return }
                partialPill = pillRange
                stop.pointee = true
            }
            guard let partialPill else { return true }
            storage.replaceCharacters(in: partialPill, with: "")
            textView.selectedRange = NSRange(location: partialPill.location, length: 0)
            textViewDidChange(textView)
            return false
        }

        // MARK: Hardware keys

        func composeTextViewDidPressReturn(_ textView: ComposeInputTextView) {
            if parent.mentionQuery != nil, parent.onMentionConfirm?() == true { return }
            parent.onSubmit()
        }

        func composeTextViewDidPressEscape(_ textView: ComposeInputTextView) {
            if parent.mentionQuery != nil {
                parent.mentionQuery = nil
            } else {
                parent.onCancel?()
            }
        }

        func composeTextView(_ textView: ComposeInputTextView, didPressArrow up: Bool) -> Bool {
            guard parent.mentionQuery != nil else { return false }
            if up { parent.onMentionNavigateUp?() } else { parent.onMentionNavigateDown?() }
            return true
        }

        var isShowingMentions: Bool { parent.mentionQuery != nil }

        // MARK: Mentions

        /// Walks back from the caret to an `@` that starts a word, and sets
        /// the query to what follows it.
        private func detectMentionQuery(in storage: NSTextStorage, cursorPosition: Int) {
            guard cursorPosition > 0, cursorPosition <= storage.length else {
                if parent.mentionQuery != nil { parent.mentionQuery = nil }
                return
            }
            let string = storage.string as NSString
            var index = cursorPosition - 1
            while index >= 0 {
                guard let scalar = Unicode.Scalar(string.character(at: index)) else { index -= 1; continue }
                if CharacterSet.whitespacesAndNewlines.contains(scalar) { break }
                if scalar == "@" {
                    let startsWord = index == 0 || {
                        guard let previous = Unicode.Scalar(string.character(at: index - 1)) else { return false }
                        return CharacterSet.whitespacesAndNewlines.contains(previous)
                    }()
                    let isPill = storage.attribute(.attachment, at: index, effectiveRange: nil) is PillTextAttachment
                    if startsWord && !isPill {
                        let query = string.substring(with: NSRange(location: index + 1, length: cursorPosition - index - 1))
                        if parent.mentionQuery != query { parent.mentionQuery = query }
                        return
                    }
                    break
                }
                index -= 1
            }
            if parent.mentionQuery != nil { parent.mentionQuery = nil }
        }

        func insertText(_ text: String) {
            guard !text.isEmpty, let textView else { return }
            let range = textView.selectedRange
            let font = textView.font ?? MessageTextScale.baseFont
            textView.textStorage.replaceCharacters(in: range, with: NSAttributedString(
                string: text, attributes: [.font: font, .foregroundColor: UIColor.label]
            ))
            textView.selectedRange = NSRange(location: range.location + (text as NSString).length, length: 0)
            textViewDidChange(textView)
        }

        func insertMention(userId: String, displayName: String) {
            guard let textView else { return }
            let storage = textView.textStorage
            let string = storage.string as NSString
            let cursor = textView.selectedRange.location
            var atIndex: Int?
            var index = cursor - 1
            while index >= 0 {
                guard let scalar = Unicode.Scalar(string.character(at: index)) else { index -= 1; continue }
                if scalar == "@" {
                    let startsWord = index == 0 || {
                        guard let previous = Unicode.Scalar(string.character(at: index - 1)) else { return false }
                        return CharacterSet.whitespacesAndNewlines.contains(previous)
                    }()
                    if startsWord { atIndex = index }
                    break
                }
                if CharacterSet.whitespacesAndNewlines.contains(scalar) { break }
                index -= 1
            }
            guard let atIndex else { return }

            let font = textView.font ?? MessageTextScale.baseFont
            let pill = NSMutableAttributedString(attachment: PillTextAttachment(userId: userId, displayName: displayName, font: font))
            pill.addAttributes([
                .mentionUserID: userId,
                .mentionDisplayName: displayName,
                .font: font,
                .foregroundColor: UIColor.label,
            ], range: NSRange(location: 0, length: pill.length))
            pill.append(NSAttributedString(string: " ", attributes: [.font: font, .foregroundColor: UIColor.label]))

            storage.replaceCharacters(in: NSRange(location: atIndex, length: cursor - atIndex), with: pill)
            textView.selectedRange = NSRange(location: atIndex + pill.length, length: 0)
            textViewDidChange(textView)
        }
    }
}

// MARK: - Key delegate

protocol ComposeInputKeyDelegate: AnyObject {
    func composeTextViewDidPressReturn(_ textView: ComposeInputTextView)
    func composeTextViewDidPressEscape(_ textView: ComposeInputTextView)
    func composeTextView(_ textView: ComposeInputTextView, didPressArrow up: Bool) -> Bool
    var isShowingMentions: Bool { get }
}

// MARK: - ComposeInputTextView

/// The text view behind the iOS compose field: placeholder, hardware-key
/// commands, image paste, and a height that grows to six lines.
final class ComposeInputTextView: UITextView {
    weak var keyDelegate: ComposeInputKeyDelegate?

    /// How many lines the field grows to before it scrolls: Signal's phone
    /// composer stops at about the same.
    static let maximumVisibleLines: CGFloat = 6

    var placeholder: String? {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func updatePlaceholder() {
        setNeedsDisplay()
    }

    /// The size the placeholder was last drawn at.
    private var drawnSize = CGSize.zero

    /// Draws the placeholder again whenever the field changes size: a
    /// drawing made at one height is otherwise stretched to the next, as
    /// when the field shrinks after a long message is sent.
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != drawnSize {
            drawnSize = bounds.size
            setNeedsDisplay()
        }
    }

    /// Draws the placeholder where the first line of text starts, so the
    /// caret sits on it.
    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard text.isEmpty, let placeholder else { return }
        let leading = textContainerInset.left + textContainer.lineFragmentPadding
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? MessageTextScale.baseFont,
            .foregroundColor: UIColor.secondaryLabel,
        ]
        (placeholder as NSString).draw(
            at: CGPoint(x: leading, y: textContainerInset.top),
            withAttributes: attributes
        )
    }

    /// The height that shows the text, clamped between one line and the maximum.
    func fittingHeight() -> CGFloat {
        let lineHeight = (font ?? MessageTextScale.baseFont).lineHeight
        let insets = textContainerInset.top + textContainerInset.bottom
        let minimum = ceil(lineHeight + insets)
        let maximum = ceil(lineHeight * Self.maximumVisibleLines + insets)
        let width = bounds.width > 0 ? bounds.width : 280
        let needed = ceil(sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let height = min(max(needed, minimum), maximum)
        let scrolls = needed > maximum
        if isScrollEnabled != scrolls { isScrollEnabled = scrolls }
        return height
    }

    // MARK: Hardware keys

    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(returnPressed)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapePressed)),
        ]
        if keyDelegate?.isShowingMentions == true {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(upPressed)))
            commands.append(UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(downPressed)))
            commands.append(UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(returnPressed)))
        }
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func returnPressed() {
        // Text still being composed by an input method is confirmed by
        // Return, never sent.
        guard markedTextRange == nil else { return }
        keyDelegate?.composeTextViewDidPressReturn(self)
    }

    @objc private func escapePressed() { keyDelegate?.composeTextViewDidPressEscape(self) }
    @objc private func upPressed() { _ = keyDelegate?.composeTextView(self, didPressArrow: true) }
    @objc private func downPressed() { _ = keyDelegate?.composeTextView(self, didPressArrow: false) }

    // MARK: Paste

    /// An image or video on the pasteboard, with no text, becomes an
    /// attachment rather than nothing.
    override func paste(_ sender: Any?) {
        if PasteHandler.stagePastedMedia() { return }
        super.paste(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }
}
