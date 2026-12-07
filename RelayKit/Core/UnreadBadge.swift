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

/// The conversations the iOS icon badge counts, kept in the app group.
///
/// The homeserver's own count takes in what it cannot read — reactions and
/// edits in encrypted rooms among them — so the badge would show a
/// conversation the app shows as read. The app writes the conversations it
/// counts; the notification service extension adds the one a new message
/// arrives in.
public enum UnreadBadge: Sendable {
    nonisolated private static let key = "badge.unreadRooms"

    nonisolated private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroup.identifier) }

    /// Records the conversations the app counts as unread.
    nonisolated public static func store(_ roomIds: Set<String>) {
        defaults?.set(roomIds.sorted(), forKey: key)
    }

    /// Adds the conversation a new message arrived in, and returns the
    /// badge to show.
    ///
    /// `serverUnread`, the homeserver's count of unread conversations, caps
    /// the badge: when it is lower, some were read on another device since
    /// the app last counted.
    nonisolated public static func adding(_ roomId: String, serverUnread: Int?) -> Int {
        var rooms = Set(defaults?.stringArray(forKey: key) ?? [])
        rooms.insert(roomId)
        // This conversation is the only one unread: the others were read
        // elsewhere.
        if serverUnread == 1 { rooms = [roomId] }
        store(rooms)
        return min(rooms.count, max(serverUnread ?? rooms.count, 1))
    }
}
