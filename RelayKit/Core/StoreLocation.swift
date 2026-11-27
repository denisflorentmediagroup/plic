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

import Foundation

/// Where the Matrix SDK keeps its stores.
///
/// On iOS they sit in the app group's container, where the notification
/// service extension opens them to decrypt a message; the Mac keeps them in
/// the app's own folders.
nonisolated enum StoreLocation {
    #if DEBUG
    private static let dataSubdirectory = "Relay/matrix-data-debug"
    private static let cacheSubdirectory = "Relay/matrix-cache-debug"
    #else
    private static let dataSubdirectory = "Relay/matrix-data"
    private static let cacheSubdirectory = "Relay/matrix-cache"
    #endif

    /// The data store: the session's state and its encryption keys.
    static var data: URL {
        root(.applicationSupportDirectory).appending(path: dataSubdirectory, directoryHint: .isDirectory)
    }

    /// The cache store: events and media that can be fetched again.
    static var cache: URL {
        root(.cachesDirectory).appending(path: cacheSubdirectory, directoryHint: .isDirectory)
    }

    private static func root(_ directory: FileManager.SearchPathDirectory) -> URL {
        #if os(iOS)
        if let container = AppGroup.containerURL {
            let library = container.appending(path: "Library", directoryHint: .isDirectory)
            return directory == .cachesDirectory ? library.appending(path: "Caches") : library.appending(path: "Application Support")
        }
        #endif
        return FileManager.default.urls(for: directory, in: .userDomainMask).first!
    }
}
