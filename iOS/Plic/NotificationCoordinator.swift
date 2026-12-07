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

import RelayInterface
import RelayKit
import SwiftUI
import UIKit
import UserNotifications

/// The conversation on screen, so a message arriving there plays its sound
/// without a banner, and a call there does not ring.
@Observable
final class ConversationFocus {
    var roomId: String?
}

/// Local notifications for Plic on iPhone and iPad, while the app runs.
///
/// The Mac app posts them from its app delegate; this is the same behaviour
/// for iOS: a banner for each message the room's notification mode lets
/// through, a ring for a direct call, a banner for a verification request,
/// a reply typed into the banner, and the conversation opened on a tap.
/// With the app closed, the homeserver's push notifications take over
/// (see ``PushRegistration``).
@Observable
final class NotificationCoordinator: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    nonisolated static let verificationCategory = "VERIFICATION_REQUEST"
    nonisolated static let acceptAction = "ACCEPT_VERIFICATION"
    nonisolated static let roomMessageCategory = "ROOM_MESSAGE"
    nonisolated static let replyAction = "REPLY_TO_ROOM"

    @ObservationIgnored private weak var matrixService: MatrixService?
    @ObservationIgnored private weak var appActions: AppActions?
    @ObservationIgnored private weak var focus: ConversationFocus?
    @ObservationIgnored private weak var callManager: CallManager?
    @ObservationIgnored private weak var push: PushRegistration?

    /// Registers the banner actions and listens to the engine's message and
    /// call events. Permission is asked once the user has signed in.
    ///
    /// Called as the app launches, before any window: iOS hands a reply
    /// typed into a banner to an app it started in the background, with no
    /// window, and only a delegate already in place receives it.
    func start(
        matrixService: MatrixService,
        appActions: AppActions,
        focus: ConversationFocus,
        callManager: CallManager,
        push: PushRegistration
    ) {
        self.matrixService = matrixService
        self.appActions = appActions
        self.focus = focus
        self.callManager = callManager
        self.push = push

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let accept = UNNotificationAction(identifier: Self.acceptAction, title: "Accept", options: [.foreground])
        let reply = UNTextInputNotificationAction(
            identifier: Self.replyAction, title: "Reply", options: [],
            textInputButtonTitle: "Send", textInputPlaceholder: "Message"
        )
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.verificationCategory, actions: [accept], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.roomMessageCategory, actions: [reply], intentIdentifiers: []),
        ])

        matrixService.onNotificationEvent = { [weak self] event in
            Task { @MainActor in self?.post(event) }
        }
        matrixService.onCallStarted = { [weak self] room in
            Task { @MainActor in self?.announceCall(in: room) }
        }
    }

    /// Asks for permission to notify, the first time only, and once it is
    /// given asks Apple for a device token so messages arrive with the app
    /// closed.
    func requestAuthorization() async {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    /// Whether the user has this room in front of them.
    private func isWatching(_ roomId: String) -> Bool {
        UIApplication.shared.applicationState == .active && focus?.roomId == roomId
    }

    // MARK: - Messages

    /// A banner for a new message, if the room's notification mode lets it
    /// through. A room with no rule of its own follows the account's default
    /// for its kind, as the icon badge does.
    private func post(_ event: RoomNotificationEvent) {
        let mode: DefaultNotificationMode = switch event.notificationMode {
        case .mute: .mute
        case .mentionsAndKeywordsOnly: .mentionsAndKeywordsOnly
        case .allMessages: .allMessages
        case nil:
            (event.isDirect
                ? matrixService?.defaultDirectNotificationMode
                : matrixService?.defaultGroupNotificationMode) ?? .mentionsAndKeywordsOnly
        }
        guard mode != .mute else { return }
        if mode == .mentionsAndKeywordsOnly, !event.isMention { return }
        // Out of sight, the push brings this message in; a banner from here
        // too would show it twice.
        if push?.deviceToken != nil, UIApplication.shared.applicationState != .active { return }

        let preview = UserDefaults.standard.string(forKey: NotificationPreview.key)
            .flatMap(NotificationPreview.init(rawValue:)) ?? .standard
        let banner = preview.banner(
            roomName: event.roomName, author: event.messageAuthor,
            message: event.messageBody, isDirect: event.isDirect
        )
        let content = UNMutableNotificationContent()
        content.title = banner.title
        content.body = banner.body
        content.sound = .default
        content.threadIdentifier = event.roomId
        content.userInfo = ["roomId": event.roomId]
        content.categoryIdentifier = Self.roomMessageCategory
        if isWatching(event.roomId) { content.interruptionLevel = .passive }

        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "room-\(event.roomId)-\(Date.now.timeIntervalSince1970)",
            content: content, trigger: nil
        ))
    }

    // MARK: - Calls

    /// A banner for a call that just started, and a ring for a direct one,
    /// unless the user is already on a call or has the room in front of them.
    private func announceCall(in room: RoomSummary) {
        guard callManager?.hasActiveCall != true, room.notificationMode != .mute else { return }
        // Out of sight, the push rings for it; ringing from here too would
        // announce the call twice.
        if push?.deviceToken != nil, UIApplication.shared.applicationState != .active { return }
        let watching = isWatching(room.id)
        if room.isDirect, !watching { CallRinger.shared.start() }

        let content = UNMutableNotificationContent()
        content.title = room.isDirect ? "\(room.name) is calling" : "Call in \(room.name)"
        content.body = "Open the room to join."
        content.sound = room.isDirect ? nil : .default
        content.threadIdentifier = room.id
        content.userInfo = ["roomId": room.id]
        content.categoryIdentifier = Self.roomMessageCategory
        content.interruptionLevel = watching ? .passive : .timeSensitive

        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "call-\(room.id)-\(Date.now.timeIntervalSince1970)",
            content: content, trigger: nil
        ))
    }

    // MARK: - Verification

    /// A banner for another device asking to verify this session.
    func announceVerification(fromDevice deviceId: String, flowId: String) {
        let content = UNMutableNotificationContent()
        content.title = "Verification Request"
        content.body = "Another device (\(deviceId)) wants to verify this session."
        content.sound = .default
        content.categoryIdentifier = Self.verificationCategory
        content.userInfo = ["flowId": flowId]
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "verification-\(flowId)", content: content, trigger: nil
        ))
    }

    // MARK: - Signing Out

    /// Delivered banners hold decrypted text from the account that left.
    func clearForSignOut() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0)
        UnreadBadge.store([:])
        CallRinger.shared.stop()
    }

    // MARK: - UNUserNotificationCenterDelegate

    // Both on the main actor: iOS requires its completion on the main
    // thread, and answering from another one ends the app.

    /// In the foreground too; a passive banner, for the room on screen,
    /// only plays its sound. A pushed message is left out: the app, running,
    /// has posted its own banner for it.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if notification.request.trigger is UNPushNotificationTrigger { return [] }
        return notification.request.content.interruptionLevel == .passive ? [.sound] : [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        let category = content.categoryIdentifier
        let roomId = content.userInfo["roomId"] as? String
        let replyText = (response as? UNTextInputNotificationResponse)
            .flatMap { response.actionIdentifier == Self.replyAction ? $0.userText : nil }?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        await respond(category: category, roomId: roomId, replyText: replyText)
    }

    private func respond(category: String, roomId: String?, replyText: String?) async {
        switch category {
        case Self.verificationCategory:
            matrixService?.shouldPresentVerificationSheet = true
        case Self.roomMessageCategory:
            guard let roomId else { return }
            if let replyText {
                // Typed into the banner: sent without opening the app.
                guard !replyText.isEmpty else { return }
                await sendReply(replyText, to: roomId)
            } else {
                appActions?.pendingRoomId = roomId
            }
        default:
            break
        }
    }

    /// Sends a reply typed into a banner, and returns only once it has
    /// reached the server: iOS keeps the app running until then and no
    /// longer. With the app closed, iOS starts it without a window, so the
    /// session is restored here. A reply that cannot go out says so.
    private func sendReply(_ text: String, to roomId: String) async {
        guard let matrixService else { return }
        if matrixService.authState == .unknown {
            await matrixService.restoreSession()
        }
        do {
            guard case .loggedIn = matrixService.authState else { throw RelayError.notLoggedIn }
            try await matrixService.sendTextNow(roomId: roomId, text: text)
        } catch {
            let content = UNMutableNotificationContent()
            content.title = "Reply Not Sent"
            content.body = "Open the conversation to send it again."
            content.sound = .default
            content.threadIdentifier = roomId
            content.userInfo = ["roomId": roomId]
            content.categoryIdentifier = Self.roomMessageCategory
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: "reply-failed-\(roomId)-\(Date.now.timeIntervalSince1970)",
                content: content, trigger: nil
            ))
        }
    }
}
