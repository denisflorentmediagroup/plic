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

import CallKit
import Synchronization
import UserNotifications

/// Turns the generic banner Apple delivers into the message it stands for.
///
/// The push carries only a room and an event ID. This opens the app's
/// stores, fetches the event and decrypts it, then shows who wrote what, as
/// far as the user's preview setting allows. An event the user's push rules
/// keep quiet, once decrypted, shows nothing. When anything stands in the
/// way — the device locked, the network gone, time running out — the
/// generic banner goes out as it came: a message is never lost to an error.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    /// The banner being prepared, and where to hand it once it is ready.
    private struct Pending: @unchecked Sendable {
        let content: UNMutableNotificationContent
        let deliver: (UNNotificationContent) -> Void
        let roomId: String
        /// The homeserver's count of unread conversations.
        let serverUnread: Int?
    }

    private let pending = Mutex<Pending?>(nil)
    private let work = Mutex<Task<Void, Never>?>(nil)

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        let userInfo = request.content.userInfo
        guard let roomId = userInfo["room_id"] as? String,
              let eventId = userInfo["event_id"] as? String else {
            contentHandler(content)
            return
        }

        // What the app needs to open the room, or send a reply, from the banner.
        content.threadIdentifier = roomId
        content.categoryIdentifier = "ROOM_MESSAGE"
        content.userInfo["roomId"] = roomId

        pending.withLock {
            $0 = Pending(
                content: content,
                deliver: contentHandler,
                roomId: roomId,
                serverUnread: userInfo["unread_count"] as? Int
            )
        }

        let task = Task {
            switch await NotificationMessage.fetch(roomId: roomId, eventId: eventId) {
            case .filteredOut:
                // Nothing to tell: no banner, no sound, the badge as it was.
                finish(with: UNNotificationContent())
                return
            case .unavailable:
                break
            case .message(let message):
                // With previews off, the banner shows nothing of the message.
                guard NotificationMessage.preview != .nothing else { break }
                if let call = message.call, call.rings, !call.hasExpired,
                   await handOverToCallKit(message, call: call, roomId: roomId, eventId: eventId) {
                    // The phone's call screen rings instead of a banner.
                    finish(with: UNNotificationContent())
                    return
                }
                countInBadge()
                let content = pending.withLock { pending -> UNMutableNotificationContent? in
                    guard let content = pending?.content else { return nil }
                    message.apply(to: content)
                    return content
                }
                if let content, let styled = await message.communicating(content, roomId: roomId) {
                    finish(with: styled)
                    return
                }
            }
            countInBadge()
            finish()
        }
        work.withLock { $0 = task }
    }

    override func serviceExtensionTimeWillExpire() {
        work.withLock { $0?.cancel() }
        countInBadge()
        finish()
    }

    /// Counts the banner's conversation in the icon badge, once.
    private func countInBadge() {
        pending.withLock { pending in
            guard let pending, pending.content.badge == nil else { return }
            pending.content.badge = NSNumber(
                value: UnreadBadge.adding(pending.roomId, serverUnread: pending.serverUnread)
            )
        }
    }

    /// Hands the banner over, once: either when the message is ready or when
    /// the system's time runs out, whichever comes first.
    private func finish(with replacement: UNNotificationContent? = nil) {
        let ready = pending.withLock { pending in
            defer { pending = nil }
            return pending
        }
        guard let ready else { return }
        ready.deliver(replacement ?? ready.content)
    }

    /// Gives a ringing call to the phone's call screen, which wakes the app
    /// to report it. Takes Apple's notification filtering entitlement:
    /// without it the system refuses, and the banner that rings stands in.
    private func handOverToCallKit(
        _ message: NotificationMessage,
        call: NotificationMessage.Call,
        roomId: String,
        eventId: String
    ) async -> Bool {
        let reveals = NotificationMessage.preview != .nothing
        let payload: [AnyHashable: Any] = [
            "roomId": roomId,
            "eventId": eventId,
            "callerName": reveals ? (message.isDirect ? message.roomName : (message.author ?? message.roomName)) : "Plic",
            "isVideo": call.isVideo,
            "expiresAt": call.expiresAt.timeIntervalSince1970,
        ]
        do {
            try await CXProvider.reportNewIncomingVoIPPushPayload(payload)
            return true
        } catch {
            return false
        }
    }
}
