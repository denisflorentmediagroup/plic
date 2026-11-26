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


#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

/// The few things views ask of the system that AppKit and UIKit spell
/// differently: copying text, and handing a URL to whichever app opens it.
enum PlatformActions {
    /// Puts plain text on the general pasteboard.
    ///
    /// A secret — a recovery key — is marked so it stays on this device: on
    /// iOS it skips Universal Clipboard and expires after two minutes; on
    /// the Mac it carries the concealed type that clipboard managers skip.
    static func copy(_ string: String, isSecret: Bool = false) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if isSecret {
            pasteboard.declareTypes([.string, Self.concealedType], owner: nil)
        }
        pasteboard.setString(string, forType: .string)
        #else
        if isSecret {
            UIPasteboard.general.setItems(
                [["public.utf8-plain-text": string]],
                options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)]
            )
        } else {
            UIPasteboard.general.string = string
        }
        #endif
    }

    /// Hands a URL to the system, which opens it in the app registered for it.
    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// What to call the device in sentences: "Mac", "iPhone" or "iPad".
    @MainActor static var deviceName: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// Whether the app is frontmost and receiving events.
    @MainActor static var isAppActive: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    #if os(macOS)
    /// The type password managers and clipboard histories agree to leave alone.
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    #endif
}

/// System colours whose names differ between AppKit and UIKit.
enum PlatformColor {
    static var label: NSColor {
        #if os(macOS)
        .labelColor
        #else
        .label
        #endif
    }

    static var separator: NSColor {
        #if os(macOS)
        .separatorColor
        #else
        .separator
        #endif
    }

    /// The fill of an unfocused selection: the Mac's neutral bubble. On iOS
    /// the grey Messages gives an incoming bubble.
    static var unemphasizedSelection: NSColor {
        #if os(macOS)
        .unemphasizedSelectedContentBackgroundColor
        #else
        .systemGray5
        #endif
    }

    static var quaternaryLabel: NSColor {
        #if os(macOS)
        .quaternaryLabelColor
        #else
        .quaternaryLabel
        #endif
    }

    static var windowBackground: NSColor {
        #if os(macOS)
        .windowBackgroundColor
        #else
        .systemBackground
        #endif
    }

    static var underPageBackground: NSColor {
        #if os(macOS)
        .underPageBackgroundColor
        #else
        .secondarySystemBackground
        #endif
    }

}

#if os(macOS)
/// Posted when the app comes to the front.
let applicationDidBecomeActiveNotification = NSApplication.didBecomeActiveNotification
#else
let applicationDidBecomeActiveNotification = UIApplication.didBecomeActiveNotification
#endif

#if os(macOS)
typealias InlineLinkButtonStyle = LinkButtonStyle
#else
/// iOS has no link button style; a borderless button in the tint is its equivalent.
typealias InlineLinkButtonStyle = BorderlessButtonStyle
#endif

extension PrimitiveButtonStyle where Self == InlineLinkButtonStyle {
    /// A button drawn as a link: AppKit's link style on the Mac, borderless on iOS.
    static var inlineLink: InlineLinkButtonStyle { InlineLinkButtonStyle() }
}

extension View {
    /// A choice among a few options: radio buttons on the Mac; on iOS, which
    /// has none, the options listed inline with a checkmark on the chosen one.
    @ViewBuilder
    func radioGroupPickerStyle() -> some View {
        #if os(macOS)
        pickerStyle(.radioGroup)
        #else
        pickerStyle(.inline)
        #endif
    }

    /// Keyboard focus section on the Mac; iOS moves focus without them.
    @ViewBuilder
    func focusSectionOnMac() -> some View {
        #if os(macOS)
        focusSection()
        #else
        self
        #endif
    }

    /// A long press that acts on the Mac only. On iOS a long press belongs to
    /// the context menu, which a gesture of its own would swallow.
    @ViewBuilder
    func onLongPressOnMac(perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onLongPressGesture(perform: action)
        #else
        self
        #endif
    }
}

extension NSFont {
    /// This font with `traits` added, at `size` or its own size; itself when
    /// the system has no such face.
    func adding(_ traits: NSFontDescriptor.SymbolicTraits, size: CGFloat? = nil) -> NSFont {
        let pointSize = size ?? pointSize
        #if os(macOS)
        let descriptor = fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
        #else
        guard let descriptor = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(traits)) else {
            return self
        }
        return NSFont(descriptor: descriptor, size: pointSize)
        #endif
    }
}
