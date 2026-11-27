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

/// The persisted representation of a Matrix session, stored in the keychain.
///
/// Both ``AuthenticationService`` and ``KeychainSessionDelegate`` use this type, as does the notification
/// service extension on iOS,
/// to encode/decode session data, ensuring a single source of truth.
///
/// Marked `nonisolated` so that `Codable` conformance can be used from any
/// isolation context (e.g. the nonisolated ``KeychainSessionDelegate``).
nonisolated struct StoredSession: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var userId: String
    var deviceId: String
    var homeserverUrl: String
    var oauthData: String?
}
