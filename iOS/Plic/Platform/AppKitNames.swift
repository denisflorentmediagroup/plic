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

import UIKit

// The views, parser and utilities under Relay/ were written for the Mac and
// name AppKit's types. iOS compiles the same files; these aliases give the
// UIKit equivalents the Mac names, so the shared code stays as it is and the
// two apps cannot drift apart in what they render.
//
// Only what the shared code uses is here. Where AppKit and UIKit behave
// differently rather than merely being named differently, the shared code
// branches on `os(macOS)` instead.

typealias NSFont = UIFont
typealias NSColor = UIColor
typealias NSImage = UIImage
typealias NSFontDescriptor = UIFontDescriptor

extension UIFontDescriptor.SymbolicTraits {
    /// AppKit's spelling of `traitBold`.
    static let bold: Self = .traitBold
    /// AppKit's spelling of `traitItalic`.
    static let italic: Self = .traitItalic
}

extension UIColor {
    /// AppKit's sRGB initializer; UIKit's plain initializer is already sRGB.
    convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

import SwiftUI

extension Image {
    /// AppKit's initializer name for a platform image.
    init(nsImage: UIImage) {
        self.init(uiImage: nsImage)
    }
}

extension Color {
    /// AppKit's initializer name for a platform color.
    init(nsColor: UIColor) {
        self.init(uiColor: nsColor)
    }
}

typealias NSEdgeInsets = UIEdgeInsets

/// The Mac timeline's table renderer is not used on iOS, which always draws
/// the lazy stack; this proxy only lets the shared timeline view compile.
final class TimelineTableProxy {
    func setContentInsets(_ insets: UIEdgeInsets) {}
    func scrollToBottom(animated: Bool) {}
    func scrollToRow(id: String, animated: Bool) {}
    func topVisibleEventId() -> String? { nil }
}
