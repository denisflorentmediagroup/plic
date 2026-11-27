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

// CallKit calls back on its own queue with closures it does not mark Sendable.
@preconcurrency import CallKit
import PushKit
import RelayInterface
import RelayKit
import UIKit

/// Incoming calls on the phone's own call screen, the lock screen included.
///
/// The notification service extension decrypts a pushed call and hands it
/// to the system, which wakes Plic through PushKit with what the extension
/// found; Plic must then report the call to CallKit at once. Answering
/// joins the call as the call menu does, declining tells the caller, and a
/// call nobody answers stops ringing when its notification expires.
///
/// Handing a call over from the extension takes Apple's notification
/// filtering entitlement; until Plic has it, the extension shows a banner
/// that rings instead, and nothing reaches this class.
final class IncomingCalls: NSObject, @preconcurrency CXProviderDelegate, @preconcurrency PKPushRegistryDelegate {
    /// What the extension hands over, keyed as both sides read it.
    enum PayloadKey {
        static let roomId = "roomId"
        static let eventId = "eventId"
        static let callerName = "callerName"
        static let isVideo = "isVideo"
        static let expiresAt = "expiresAt"
    }

    private struct Call {
        let roomId: String
        let eventId: String
        let isVideo: Bool
        var isAnswered = false
    }

    private let provider: CXProvider
    private let callController = CXCallController()
    private let pushRegistry = PKPushRegistry(queue: .main)
    private var calls: [UUID: Call] = [:]

    private weak var matrixService: MatrixService?
    private weak var callManager: CallManager?

    override init() {
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = true
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]
        // The phone's Recents sync through iCloud; who called whom stays in Plic.
        configuration.includesCallsInRecents = false
        provider = CXProvider(configuration: configuration)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    /// Starts listening, as the app launches: a call can be what launched it.
    func start(matrixService: MatrixService, callManager: CallManager) {
        self.matrixService = matrixService
        self.callManager = callManager
        pushRegistry.delegate = self
        pushRegistry.desiredPushTypes = [.voIP]
    }

    /// The in-app call ended: the system's call ends with it.
    func callEndedInApp() {
        for (uuid, call) in calls where call.isAnswered {
            callController.request(CXTransaction(action: CXEndCallAction(call: uuid))) { _ in }
        }
    }

    // MARK: - PKPushRegistryDelegate

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        // The homeserver never sends VoIP pushes: calls arrive through the
        // notification service extension, so this token goes nowhere.
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        report(payload.dictionaryPayload, completion: completion)
    }

    private func report(_ info: [AnyHashable: Any], completion: @escaping () -> Void) {
        let uuid = UUID()
        let update = CXCallUpdate()
        update.localizedCallerName = info[PayloadKey.callerName] as? String ?? "Plic"
        update.hasVideo = info[PayloadKey.isVideo] as? Bool ?? false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        guard let roomId = info[PayloadKey.roomId] as? String,
              let eventId = info[PayloadKey.eventId] as? String else {
            // iOS ends an app that receives a call push without reporting a
            // call: report it, and end it at once.
            update.remoteHandle = CXHandle(type: .generic, value: "Plic")
            provider.reportNewIncomingCall(with: uuid, update: update) { [provider] _ in
                provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
                completion()
            }
            return
        }
        update.remoteHandle = CXHandle(type: .generic, value: roomId)
        calls[uuid] = Call(roomId: roomId, eventId: eventId, isVideo: update.hasVideo)

        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            // CallKit answers on its own queue; the calls belong to the main actor.
            if error != nil {
                Task { @MainActor [weak self] in self?.calls[uuid] = nil }
            }
            completion()
        }

        // Stop ringing when the call's notification expires unanswered.
        let expiresAt = (info[PayloadKey.expiresAt] as? TimeInterval).map(Date.init(timeIntervalSince1970:))
            ?? .now.addingTimeInterval(30)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, expiresAt.timeIntervalSinceNow)))
            guard let self, let call = calls[uuid], !call.isAnswered else { return }
            calls[uuid] = nil
            provider.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
        }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        calls = [:]
        if let callManager, callManager.hasActiveCall {
            Task { await callManager.endCall() }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard var call = calls[action.callUUID], let matrixService, let callManager else {
            action.fail()
            return
        }
        call.isAnswered = true
        calls[action.callUUID] = call
        action.fulfill()
        Task {
            // Answered from the lock screen, Plic may have started with no
            // window, and no session yet.
            if matrixService.authState == .unknown {
                await matrixService.restoreSession()
            }
            let joined = await CallJoining.join(
                roomId: call.roomId, video: call.isVideo,
                matrixService: matrixService, callManager: callManager,
                errorReporter: matrixService.errorReporter
            )
            if !joined {
                calls[action.callUUID] = nil
                provider.reportCall(with: action.callUUID, endedAt: nil, reason: .failed)
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        guard let call = calls.removeValue(forKey: action.callUUID) else {
            action.fulfill()
            return
        }
        action.fulfill()
        Task {
            if call.isAnswered {
                await callManager?.endCall()
            } else {
                if matrixService?.authState == .unknown {
                    await matrixService?.restoreSession()
                }
                try? await matrixService?.declineCall(roomId: call.roomId, rtcNotificationEventId: call.eventId)
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        action.fulfill()
        guard let viewModel = callManager?.activeCallViewModel,
              viewModel.isLocalMicrophoneEnabled == action.isMuted else { return }
        Task { try? await viewModel.toggleMicrophone() }
    }
}
