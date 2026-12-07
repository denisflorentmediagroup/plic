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

@main
struct PlicApp: App {
    @UIApplicationDelegateAdaptor(PlicAppDelegate.self) private var appDelegate
    @State private var matrixService: MatrixService
    @State private var appActions: AppActions
    @State private var composeDraftStore = ComposeDraftStore()
    /// Held here so voice-message playback outlives every timeline rebuild.
    @State private var audioPlayback = AudioPlaybackCoordinator()
    @State private var callManager: CallManager
    @State private var notifications: NotificationCoordinator
    @State private var incomingCalls: IncomingCalls
    @State private var conversationFocus: ConversationFocus
    @State private var appLock = AppLock()
    @State private var appLockWindows = AppLockWindows()
    @AppStorage(AppLock.key) private var requireAuthentication = false
    private let push = PushRegistration.shared
    @AppStorage(NotificationPreview.key) private var notificationPreview = NotificationPreview.standard
    @AppStorage("appearance.mode") private var appearanceMode: AppAppearance = .system
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MessageBubbleStyle.migrateLegacySettingIfNeeded()
        // Staged attachments and decrypted copies a crash left behind.
        MediaFileHelper.removeDecryptedFiles()

        // Wired before any window exists, for a reply typed into a banner
        // while the app was closed.
        let matrixService = MatrixService()
        let appActions = AppActions()
        let callManager = CallManager()
        let conversationFocus = ConversationFocus()
        let notifications = NotificationCoordinator()
        notifications.start(
            matrixService: matrixService,
            appActions: appActions,
            focus: conversationFocus,
            callManager: callManager,
            push: PushRegistration.shared
        )
        _matrixService = State(initialValue: matrixService)
        _appActions = State(initialValue: appActions)
        _callManager = State(initialValue: callManager)
        _conversationFocus = State(initialValue: conversationFocus)
        _notifications = State(initialValue: notifications)
        let incomingCalls = IncomingCalls()
        incomingCalls.start(matrixService: matrixService, callManager: callManager)
        _incomingCalls = State(initialValue: incomingCalls)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.matrixService, matrixService)
                .environment(\.errorReporter, matrixService.errorReporter)
                .environment(\.activityLog, matrixService.activityLog)
                .environment(\.audioPlayback, audioPlayback)
                .environment(\.composeDraftStore, composeDraftStore)
                .environment(\.callManager, callManager)
                .environment(appActions)
                .environment(conversationFocus)
                .onChange(of: matrixService.authState, initial: true) { _, state in
                    if case .loggedIn = state {
                        Task { await notifications.requestAuthorization() }
                    }
                    if state == .loggedOut {
                        composeDraftStore.removeAll()
                        RoomBehaviorStore.shared.removeAll()
                        notifications.clearForSignOut()
                    }
                }
                // Over everything while locked, and in the app switcher's
                // snapshot whenever the lock is on.
                .onChange(of: appLock.isLocked || (requireAuthentication && scenePhase != .active), initial: true) { _, cover in
                    if cover { appLockWindows.show(appLock) } else { appLockWindows.hide() }
                }
                .task { await appLock.unlock() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        takePendingShare()
                        Task { await appLock.returnedToForeground() }
                    }
                    if phase == .background { appLock.lockIfEnabled() }
                    // A push may have set the badge meanwhile: the app's
                    // count is the one that holds.
                    showBadge(unreadCounts)
                }
                // Once both the account and Apple's device token are known,
                // the homeserver learns where to send notifications.
                .task(id: pusherRequest) {
                    guard let pusherRequest else { return }
                    try? await matrixService.registerPusher(
                        pushkey: pusherRequest.deviceToken,
                        appId: PushRegistration.appId,
                        gatewayURL: PushRegistration.gatewayURL,
                        deviceName: UIDevice.current.name
                    )
                }
                .onChange(of: unreadCounts, initial: true) { _, counts in
                    showBadge(counts)
                }
                // Joining a call, or opening its room, answers the ring.
                .onChange(of: callManager.hasActiveCall) { _, active in
                    if active { CallRinger.shared.stop() } else { incomingCalls.callEndedInApp() }
                }
                .onChange(of: conversationFocus.roomId) {
                    CallRinger.shared.stop()
                }
                .onChange(of: matrixService.pendingVerificationRequest?.id) { _, id in
                    if id != nil, let request = matrixService.pendingVerificationRequest {
                        notifications.announceVerification(fromDevice: request.deviceId, flowId: request.flowId)
                    }
                }
                // With previews turned off, the system's share suggestions
                // must not learn conversation names either.
                .onChange(of: notificationPreview, initial: true) {
                    matrixService.allowsShareSuggestions = notificationPreview != .nothing
                    // The notification service extension writes the banners
                    // of pushed messages, under the same setting.
                    UserDefaults(suiteName: AppGroup.identifier)?
                        .set(notificationPreview.rawValue, forKey: NotificationPreview.key)
                }
                // Set on the windows themselves, so sheets, alerts and the app
                // lock follow, and so Auto gives the choice back to the system
                // at once.
                .onChange(of: appearanceMode, initial: true) { _, mode in
                    let style: UIUserInterfaceStyle = switch mode.colorScheme {
                    case .light: .light
                    case .dark: .dark
                    default: .unspecified
                    }
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        for window in scene.windows { window.overrideUserInterfaceStyle = style }
                    }
                }
        }
        .commands { PlicCommands(appActions: appActions) }
    }

    /// The account and device token a pusher is registered for.
    private var pusherRequest: PusherRequest? {
        guard case .loggedIn(let userId) = matrixService.authState,
              let deviceToken = push.deviceToken else { return nil }
        return PusherRequest(userId: userId, deviceToken: deviceToken)
    }

    /// The messages the icon badge counts, by conversation: the unread
    /// messages the room list shows that their notification mode lets
    /// through. Reactions and edits are not messages, and are not counted.
    private var unreadCounts: [String: UInt] {
        var counts: [String: UInt] = [:]
        for room in matrixService.rooms where room.successorRoomId == nil {
            let mode: DefaultNotificationMode = switch room.notificationMode {
            case .mute: .mute
            case .mentionsAndKeywordsOnly: .mentionsAndKeywordsOnly
            case .allMessages: .allMessages
            case nil:
                room.isDirect
                    ? matrixService.defaultDirectNotificationMode
                    : matrixService.defaultGroupNotificationMode
            }
            let count: UInt = switch mode {
            case .mute: 0
            case .mentionsAndKeywordsOnly: room.highlightCount
            case .allMessages: room.notificationCount
            }
            if count > 0 { counts[room.id] = count }
        }
        return counts
    }

    /// Shows the number of unread messages on the icon, and leaves them
    /// where the notification service extension counts from.
    private func showBadge(_ counts: [String: UInt]) {
        UnreadBadge.store(counts)
        UNUserNotificationCenter.current().setBadgeCount(Int(counts.values.reduce(0, +)))
    }

    /// Stages what the share extension handed over in its conversation, and
    /// opens that conversation, for the user to review and send.
    private func takePendingShare() {
        guard let share = PendingShareStore.takeLatestShare() else { return }
        let fileURLs = share.filenames.compactMap { PendingShareStore.fileURL(for: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if !fileURLs.isEmpty {
            // Staging copies the files out of the container, so the record
            // and its files can go right after.
            composeDraftStore.draft(for: share.roomId)
                .stageAttachments(fileURLs, errorReporter: matrixService.errorReporter)
            appActions.pendingRoomId = share.roomId
        }
        PendingShareStore.remove(id: share.id)
    }
}

private struct PusherRequest: Equatable {
    let userId: String
    let deviceToken: String
}
