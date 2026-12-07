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

/// The unread messages the iOS icon badge counts, conversation by
/// conversation, kept in the app group.
///
/// The homeserver's own count takes in what it cannot read — reactions and
/// edits in encrypted rooms among them — so the badge would count messages
/// the app shows as read. The app writes the messages it counts; the
/// notification service extension adds each new one it shows.
public enum UnreadBadge: Sendable {
    nonisolated private static let key = "badge.unreadMessages"

    nonisolated private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroup.identifier) }

    /// Records the unread messages the app counts, by room ID.
    nonisolated public static func store(_ counts: [String: UInt]) {
        defaults?.set(counts.filter { $0.value > 0 }.mapValues { Int($0) }, forKey: key)
    }

    /// Adds a new message in a conversation, and returns the badge to show.
    ///
    /// `serverUnread` is the homeserver's count of unread conversations:
    /// at 1, this conversation is the only one unread, and the others were
    /// read on another device since the app last counted.
    nonisolated public static func adding(_ roomId: String, serverUnread: Int?) -> Int {
        var counts = (defaults?.dictionary(forKey: key) as? [String: Int]) ?? [:]
        if serverUnread == 1 { counts = counts.filter { $0.key == roomId } }
        counts[roomId, default: 0] += 1
        defaults?.set(counts, forKey: key)
        return counts.values.reduce(0, +)
    }
}
