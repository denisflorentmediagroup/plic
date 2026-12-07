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
import MatrixRustSDK
import OSLog
import UserNotifications

/// A message fetched and decrypted for its banner.
struct NotificationMessage: Sendable {
    let roomName: String
    let senderId: String
    var author: String?
    let body: String?
    let isDirect: Bool
    let isNoisy: Bool
    /// Set when the event is a call's notification rather than a message.
    var call: Call?
    /// The user the notification is for.
    var ownUserId = ""
    /// The sender's and the room's pictures, for a banner shown as a message
    /// from a person.
    var senderImage: Data?
    var roomImage: Data?
    private var senderAvatarUrl: String?
    private var roomAvatarUrl: String?

    /// A call that rings, or that rang and has stopped ringing.
    struct Call: Sendable {
        let rings: Bool
        let isVideo: Bool
        let expiresAt: Date

        var hasExpired: Bool { expiresAt <= .now }
    }

    /// The ringtone the app bundles, under 30 seconds as iOS requires.
    static let ringtone = UNNotificationSoundName("Ringtone.caf")

    /// What the user lets banners show. The app keeps the setting in the
    /// app group, where this extension can read it.
    static var preview: NotificationPreview {
        UserDefaults(suiteName: AppGroup.identifier)?
            .string(forKey: NotificationPreview.key)
            .flatMap(NotificationPreview.init(rawValue:)) ?? .standard
    }

    /// Writes the banner the user's preview setting allows.
    func apply(to content: UNMutableNotificationContent) {
        if let call {
            applyCall(call, to: content)
            return
        }
        let banner = Self.preview.banner(roomName: roomName, author: author, message: body, isDirect: isDirect)
        content.title = banner.title
        content.body = banner.body
        if !isNoisy { content.sound = nil }
    }

    /// A ringing call as a banner that rings: time-sensitive, so it gets
    /// through a Focus, with the ringtone. A call that stopped ringing
    /// before the push arrived is a missed call, quietly.
    private func applyCall(_ call: Call, to content: UNMutableNotificationContent) {
        let caller = isDirect ? roomName : (author ?? "Someone")
        let kind = call.isVideo ? "video call" : "call"
        let reveals = Self.preview != .nothing
        if call.hasExpired || !call.rings {
            content.title = reveals ? (call.hasExpired ? "Missed \(kind)" : "Call in \(roomName)") : "Plic"
            content.body = reveals ? (isDirect ? caller : "\(caller) in \(roomName)") : (call.hasExpired ? "Missed call" : "A call started")
            content.interruptionLevel = .passive
            content.sound = nil
            return
        }
        // A room of two is named after the other person: the call is theirs.
        let isOneToOne = isDirect || roomName == caller
        content.title = reveals ? (isOneToOne ? "\(caller) is calling" : roomName) : "Plic"
        content.body = reveals
            ? (isOneToOne ? "Tap to answer the \(kind)." : "\(caller) started a \(kind). Tap to join.")
            : "Incoming call"
        content.sound = UNNotificationSound(named: Self.ringtone)
        content.interruptionLevel = .timeSensitive
    }

    /// What fetching the event found.
    enum Fetched: Sendable {
        case message(NotificationMessage)
        /// The user's push rules, applied to the decrypted event, keep it
        /// quiet: a reaction, an edit, what the homeserver could not read.
        /// Or the event was deleted before it arrived.
        case filteredOut
        /// Out of reach: the device locked, the network gone, the event
        /// not found.
        case unavailable
    }

    /// Opens the app's session and fetches the event.
    ///
    /// Nothing here may create or change what the app owns: the store key is
    /// only read, never minted, and a session the server refreshes is saved
    /// back where the app looks for it.
    static func fetch(roomId: String, eventId: String) async -> Fetched {
        // Both are out of reach while the device is locked.
        guard case .found(let sessionData) = KeychainService.lookUpSession(),
              let stored = try? JSONDecoder().decode(StoredSession.self, from: sessionData),
              case .found(let key) = KeychainService.lookUpStoreKey() else {
            Logger(subsystem: "im.plic", category: "NotificationService").info("Session or store key out of reach")
            return .unavailable
        }

        do {
            let client = try await ClientBuilder()
                .homeserverUrl(url: stored.homeserverUrl)
                .sqliteStore(config: SqliteStoreBuilder(
                    dataPath: StoreLocation.data.path,
                    cachePath: StoreLocation.cache.path
                ).key(key: key))
                .slidingSyncVersionBuilder(versionBuilder: .native)
                // The app may be running too: the lock keeps the two from
                // writing the stores, or refreshing the session, at once.
                .crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: "nse"))
                .setSessionDelegate(sessionDelegate: ExtensionSessionDelegate())
                .userAgent(userAgent: "Plic")
                .build()
            try await client.restoreSession(session: stored.session)

            let notifications = try await client.notificationClient(processSetup: .multipleProcesses)
            let item: NotificationItem
            switch try await notifications.getNotification(roomId: roomId, eventId: eventId) {
            case .event(let found): item = found
            case .eventFilteredOut, .eventRedacted: return .filteredOut
            case .eventNotFound: return .unavailable
            }
            var message = NotificationMessage(item)
            message.ownUserId = stored.userId
            // Some servers send no name with the notification: the room's
            // member list has it, as the room list finds it, or failing that
            // the sender's profile.
            if message.author == message.senderId {
                if let name = try? await client.getRoom(roomId: roomId)?.memberDisplayName(userId: message.senderId) {
                    message.author = name
                } else if let name = try? await client.getProfile(userId: message.senderId).displayName {
                    message.author = name
                }
            }
            if preview != .nothing {
                // As with the name, the room's member list or the sender's
                // profile has the picture when the notification lacks it.
                if message.senderAvatarUrl == nil {
                    if let url = try? await client.getRoom(roomId: roomId)?.memberAvatarUrl(userId: message.senderId) {
                        message.senderAvatarUrl = url
                    } else {
                        message.senderAvatarUrl = try? await client.getProfile(userId: message.senderId).avatarUrl
                    }
                }
                message.senderImage = await thumbnail(message.senderAvatarUrl, client: client)
                message.roomImage = await thumbnail(message.roomAvatarUrl, client: client)
            }
            return .message(message)
        } catch {
            Logger(subsystem: "im.plic", category: "NotificationService")
                .error("Could not fetch the event: \(error.localizedDescription, privacy: .public)")
            return .unavailable
        }
    }

    /// A picture small enough for a banner, or nil when there is none or it
    /// cannot be had.
    private static func thumbnail(_ mxcURL: String?, client: Client) async -> Data? {
        guard let mxcURL, let source = try? MediaSource.fromUrl(url: mxcURL) else { return nil }
        return try? await client.getMediaThumbnail(mediaSource: source, width: 160, height: 160)
    }

    private init(_ item: NotificationItem) {
        roomName = item.roomInfo.displayName
        roomAvatarUrl = item.roomInfo.avatarUrl
        senderAvatarUrl = item.senderInfo.avatarUrl
        isDirect = item.roomInfo.isDirect
        isNoisy = item.isNoisy ?? true
        switch item.event {
        case .invite(let sender):
            senderId = sender
            author = item.senderInfo.displayName ?? sender
            body = "Invited you"
        case .timeline(let event):
            senderId = event.senderId()
            author = item.senderInfo.displayName ?? senderId
            let content = try? event.content()
            body = content.flatMap(Self.body(of:))
            if case .messageLike(.rtcNotification(let type, let expirationTs, let intent)) = content {
                call = Call(
                    rings: type == .ring,
                    isVideo: intent == .video,
                    expiresAt: Date(timeIntervalSince1970: TimeInterval(expirationTs) / 1000)
                )
            }
        }
    }

    /// The text a banner shows for an event, worded as the room list words it.
    private static func body(of content: TimelineEventContent) -> String? {
        guard case .messageLike(let content) = content else { return nil }
        switch content {
        case .roomMessage(let messageType, _):
            return switch messageType {
            case .text(let text): text.body
            case .image: "Sent an image"
            case .video: "Sent a video"
            case .audio: "Sent audio"
            case .file: "Sent a file"
            case .emote(let emote): "* \(emote.body)"
            case .notice(let notice): notice.body
            case .location: "Shared a location"
            case .gallery: "Sent a gallery"
            case .other(_, let body): body
            }
        case .sticker: return "Sent a sticker"
        case .poll: return "Started a poll"
        case .rtcNotification: return "Started a call"
        default: return nil
        }
    }
}

private extension StoredSession {
    var session: Session {
        Session(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            deviceId: deviceId,
            homeserverUrl: homeserverUrl,
            oauthData: oauthData,
            slidingSyncVersion: .native
        )
    }
}

/// Reads the session from, and saves a refreshed one to, the keychain the
/// app shares, so a refresh made here is the one the app goes on with.
private final class ExtensionSessionDelegate: ClientSessionDelegate {
    struct NoSession: Error {}

    func retrieveSessionFromKeychain(userId: String) throws -> Session {
        guard let data = KeychainService.load(),
              let stored = try? JSONDecoder().decode(StoredSession.self, from: data),
              stored.userId == userId else { throw NoSession() }
        return stored.session
    }

    func saveSessionInKeychain(session: Session) {
        let stored = StoredSession(
            accessToken: session.accessToken,
            refreshToken: session.refreshToken,
            userId: session.userId,
            deviceId: session.deviceId,
            homeserverUrl: session.homeserverUrl,
            oauthData: session.oauthData
        )
        if let data = try? JSONEncoder().encode(stored) {
            _ = KeychainService.save(data)
        }
    }
}
