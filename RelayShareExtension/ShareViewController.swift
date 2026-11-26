// Copyright 2026 Link Dupont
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

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The entry point for the Relay macOS share extension.
///
/// When another app shares content (images, videos, files, URLs) and the user
/// selects Relay from the share sheet, the system instantiates this view
/// controller. It presents a SwiftUI ``ShareView`` with a room picker and
/// handles copying shared items to the app group container for deferred
/// sending by the main app.
class ShareViewController: NSViewController {
    override func loadView() {
        let rooms = ShareExtensionRoomProvider.loadRooms()

        // Extract attachment count and load a thumbnail for the header preview.
        var attachmentCount = 0
        var thumbnailProvider: NSItemProvider?
        for inputItem in extensionContext?.inputItems as? [NSExtensionItem] ?? [] {
            for provider in inputItem.attachments ?? [] {
                attachmentCount += 1
                if thumbnailProvider == nil, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    thumbnailProvider = provider
                }
            }
        }

        let shareView = ShareView(
            rooms: rooms,
            attachmentCount: attachmentCount,
            onSend: { [weak self] roomId in
                // The extension closes either way: the request completes or
                // is cancelled inside.
                await self?.handleSend(roomId: roomId)
                return true
            },
            onCancel: { [weak self] in
                self?.cancel()
            },
            thumbnailProvider: thumbnailProvider
        )

        let hostingView = NSHostingView(rootView: shareView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 360, height: 480)
        self.view = hostingView
    }

    // MARK: - Send Handling

    private func handleSend(roomId: String) async {
        guard let extensionContext else { return }
        do {
            try await ShareHandoff.handOver(
                extensionContext.inputItems as? [NSExtensionItem] ?? [], to: roomId
            )
        } catch {
            extensionContext.cancelRequest(withError: error)
            return
        }

        // Activate the main app by bundle ID, so it picks the share up, rather
        // than through a URL, which would open a new window.
        let bundleId = "im.plic"
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }

        extensionContext.completeRequest(returningItems: nil)
    }

    // MARK: - Cancel

    private func cancel() {
        extensionContext?.cancelRequest(withError: ShareError.cancelled)
    }
}
