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

import Observation
import OSLog
import UIKit
import UniformTypeIdentifiers

private let logger = Logger(subsystem: "Plic", category: "PasteHandler")

/// The iOS counterpart of the Mac paste monitor: an image or video pasted
/// into the compose field, with no text alongside it, is written to the
/// temporary folder and handed to the compose bar to stage.
///
/// The compose field calls ``stagePastedMedia()`` from its paste action;
/// the bar's handler, started while the bar is on screen, receives the files.
@Observable
final class PasteHandler {
    var pastedURLs: [URL]?

    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    private static let didPasteMedia = Notification.Name("PlicDidPasteMedia")

    func startMonitoring() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: Self.didPasteMedia, object: nil, queue: .main) { [weak self] note in
            let urls = note.userInfo?["urls"] as? [URL]
            MainActor.assumeIsolated { self?.pastedURLs = urls }
        }
    }

    func stopMonitoring() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Writes pasted media to temporary files and announces them. Returns
    /// `false` when the pasteboard holds text, or nothing Plic can send.
    static func stagePastedMedia() -> Bool {
        let pasteboard = UIPasteboard.general
        guard !pasteboard.hasStrings else { return false }
        var urls: [URL] = []
        for item in pasteboard.itemProviders {
            for (type, name, ext) in [
                (UTType.png, "Pasted Image", "png"), (.jpeg, "Pasted Image", "jpg"), (.gif, "Pasted Image", "gif"),
                (.heic, "Pasted Image", "heic"), (.webP, "Pasted Image", "webp"),
                (.mpeg4Movie, "Pasted Video", "mp4"), (.quickTimeMovie, "Pasted Video", "mov"),
            ] where item.hasItemConformingToTypeIdentifier(type.identifier) {
                if let data = pasteboard.data(forPasteboardType: type.identifier) {
                    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + "-\(name).\(ext)")
                    do {
                        try data.write(to: url, options: .completeFileProtection)
                        urls.append(url)
                    } catch {
                        logger.error("Could not write pasted media: \(error)")
                    }
                }
                break
            }
        }
        if urls.isEmpty, let image = pasteboard.image, let data = image.pngData() {
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString + "-Pasted Image.png")
            if (try? data.write(to: url, options: .completeFileProtection)) != nil { urls.append(url) }
        }
        guard !urls.isEmpty else { return false }
        NotificationCenter.default.post(name: didPasteMedia, object: nil, userInfo: ["urls": urls])
        return true
    }

    deinit {
        MainActor.assumeIsolated { stopMonitoring() }
    }
}
