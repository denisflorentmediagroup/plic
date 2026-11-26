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

import Foundation
import UniformTypeIdentifiers

/// Hands shared items over to the main app through the app group container.
///
/// The extension copies each item into the container, records which room it
/// is for, and names that record in a signal file. The main app picks the
/// record up when it next becomes active and stages the files in that room's
/// compose bar.
enum ShareHandoff {

    /// Copies the shared items into the container and records them for
    /// `roomId`. Throws when nothing could be handed over.
    static func handOver(_ inputItems: [NSExtensionItem], to roomId: String) async throws {
        guard let pendingDir = pendingSharesDirectoryURL() else {
            throw ShareError.containerUnavailable
        }

        var savedFilenames: [String] = []
        for inputItem in inputItems {
            for provider in inputItem.attachments ?? [] {
                if let filename = await copyAttachment(provider: provider, to: pendingDir) {
                    savedFilenames.append(filename)
                }
            }
        }
        guard !savedFilenames.isEmpty else { throw ShareError.noAttachments }

        let share = PendingShare(roomId: roomId, filenames: savedFilenames)
        savePendingShare(share)
        writeLatestShareId(share.id)
    }

    // MARK: - File Handling

    private static func copyAttachment(provider: NSItemProvider, to directory: URL) async -> String? {
        let supportedTypes: [UTType] = [.image, .movie, .audio, .pdf, .data]
        guard let matchingType = supportedTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: matchingType.identifier) { url, error in
                guard let url, error == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                let filename = "\(UUID().uuidString)-\(url.lastPathComponent)"
                let destination = directory.appending(path: filename)
                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                    continuation.resume(returning: filename)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - App Group Container

    private static let pendingSharesDir = {
        #if DEBUG
        "pending-shares-debug"
        #else
        "pending-shares"
        #endif
    }()

    private static let manifestFilename = {
        #if DEBUG
        "pending-shares-debug.json"
        #else
        "pending-shares.json"
        #endif
    }()

    private static func pendingSharesDirectoryURL() -> URL? {
        guard let container = AppGroup.containerURL else { return nil }
        let url = container.appending(
            path: pendingSharesDir,
            directoryHint: .isDirectory
        )
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func savePendingShare(_ share: PendingShare) {
        guard let container = AppGroup.containerURL else { return }
        let manifestURL = container.appending(path: manifestFilename)

        var existing: [PendingShare] = []
        if let data = try? Data(contentsOf: manifestURL) {
            existing = (try? JSONDecoder().decode([PendingShare].self, from: data)) ?? []
        }
        existing.append(share)

        if let data = try? JSONEncoder().encode(existing) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }

    /// Writes the latest share ID to the app group container so the main app
    /// knows which pending share to pick up on activation.
    private static func writeLatestShareId(_ id: UUID) {
        guard let container = AppGroup.containerURL else { return }
        let url = container.appending(path: "latest-share-id.txt")
        try? id.uuidString.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - PendingShare (local copy)

/// Lightweight copy of the ``PendingShare`` model for the share extension.
///
/// The extension does not link RelayInterface, so it uses its own identical
/// Codable struct.
private struct PendingShare: Codable {
    let id: UUID
    let roomId: String
    let filenames: [String]
    let timestamp: Date

    init(roomId: String, filenames: [String]) {
        self.id = UUID()
        self.roomId = roomId
        self.filenames = filenames
        self.timestamp = .now
    }
}

// MARK: - Errors

enum ShareError: Error, LocalizedError {
    case containerUnavailable
    case noAttachments
    case cancelled

    var errorDescription: String? {
        switch self {
        case .containerUnavailable:
            "Could not access shared container."
        case .noAttachments:
            "No attachments found to share."
        case .cancelled:
            "Share cancelled."
        }
    }
}
