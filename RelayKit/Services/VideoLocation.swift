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

@preconcurrency import AVFoundation
import Foundation

/// The location identifiers a camera writes into a movie.
private nonisolated let locationIdentifiers: Set<AVMetadataIdentifier> = [
    .quickTimeMetadataLocationISO6709,
    .quickTimeUserDataLocationISO6709,
    .commonIdentifierLocation,
]

/// Whether the movie at `url` says where it was filmed.
nonisolated func videoHasLocation(_ url: URL) async -> Bool {
    let asset = AVURLAsset(url: url)
    guard let items = try? await asset.load(.metadata) else { return false }
    return items.contains { item in
        item.identifier.map(locationIdentifiers.contains) ?? false
    }
}

/// Writes the movie at `source` to `destination` without its location and
/// other personal metadata.
///
/// The export passes the audio and video samples through untouched; only
/// the metadata is filtered, with the filter AVFoundation provides for
/// sharing.
nonisolated func exportVideoRemovingLocation(from source: URL, to destination: URL) async throws {
    let asset = AVURLAsset(url: source)
    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
        throw CocoaError(.fileWriteUnknown)
    }
    session.metadataItemFilter = .forSharing()
    let type: AVFileType = switch destination.pathExtension.lowercased() {
    case "mp4": .mp4
    case "m4v": .m4v
    default: .mov
    }
    try await session.export(to: destination, as: type)
}
