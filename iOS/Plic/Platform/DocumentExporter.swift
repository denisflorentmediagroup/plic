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
import UniformTypeIdentifiers

/// Saves an attachment the user asked to keep, through the system's export
/// sheet: the iOS counterpart of the Mac's save panel.
///
/// The sheet needs a file, so the bytes are written to a fresh temporary
/// folder under complete file protection, and the folder is removed as soon
/// as the sheet closes, whichever way it closes.
@MainActor
enum DocumentExporter {
    static func export(_ data: Data, filename: String) async throws {
        let folder = URL.temporaryDirectory.appending(path: "export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let safeName = filename.replacing("/", with: "-")
        let file = folder.appending(path: safeName.isEmpty ? "Attachment" : safeName)
        try data.write(to: file, options: [.atomic, .completeFileProtection])

        guard let presenter = UIApplication.shared.topViewController else { return }
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        let session = ExportSession()
        picker.delegate = session
        await withCheckedContinuation { continuation in
            session.finish = { continuation.resume() }
            presenter.present(picker, animated: true)
        }
        _ = session
    }
}

private final class ExportSession: NSObject, UIDocumentPickerDelegate {
    var finish: (() -> Void)?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish?()
        finish = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish?()
        finish = nil
    }
}

extension UIApplication {
    /// The view controller at the top of the key window, to present from.
    var topViewController: UIViewController? {
        let window = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
