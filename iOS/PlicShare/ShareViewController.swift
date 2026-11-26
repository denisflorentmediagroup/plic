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
import UniformTypeIdentifiers

/// The entry point for the Plic share extension on iPhone and iPad.
///
/// It shows the same room picker as the Mac extension. Picking a room hands
/// the items over to Plic through the app group container; an iOS extension
/// cannot open its app, so the picker ends on a note that the items wait in
/// that conversation until Plic is next opened.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        let inputItems = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var attachmentCount = 0
        var thumbnailProvider: NSItemProvider?
        for inputItem in inputItems {
            for provider in inputItem.attachments ?? [] {
                attachmentCount += 1
                if thumbnailProvider == nil, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    thumbnailProvider = provider
                }
            }
        }

        let shareView = ShareView(
            rooms: ShareExtensionRoomProvider.loadRooms(),
            attachmentCount: attachmentCount,
            onSend: { [weak self] roomId in
                await self?.handOver(to: roomId) ?? false
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: ShareError.cancelled)
            },
            onDone: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            },
            thumbnailProvider: thumbnailProvider
        )

        let host = UIHostingController(rootView: shareView)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func handOver(to roomId: String) async -> Bool {
        let inputItems = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        do {
            try await ShareHandoff.handOver(inputItems, to: roomId)
            return true
        } catch {
            extensionContext?.cancelRequest(withError: error)
            return false
        }
    }
}
