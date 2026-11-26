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

import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A photo or video from the photo library, copied to a temporary file so the
/// compose bar stages it like any other attachment.
nonisolated struct PickedMedia: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
    }

    /// The picker's file is deleted once the import returns, so it is copied
    /// out first, under its own name so the attachment keeps it.
    private static func copy(_ file: URL) throws -> PickedMedia {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path(percentEncoded: false))
        return PickedMedia(url: url)
    }
}
