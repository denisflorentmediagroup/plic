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
import SwiftUI
import UIKit

/// The call menu of a conversation: a voice or a video call, or joining the
/// one already running in the room.
///
/// The Mac shows two toolbar buttons and asks for confirmation; here one
/// button opens a menu, and picking from it is the confirmation.
struct CallMenu: View {
    let roomId: String
    let hasOngoingCall: Bool

    @Environment(\.matrixService) private var matrixService
    @Environment(\.errorReporter) private var errorReporter
    @Environment(\.callManager) private var callManager
    @Environment(\.openURL) private var openURL
    @State private var showPermissionDenied = false

    var body: some View {
        Menu {
            Button(hasOngoingCall ? "Join Call" : "Voice Call", systemImage: "phone") {
                startCall(video: false)
            }
            Button(hasOngoingCall ? "Join with Video" : "Video Call", systemImage: "video") {
                startCall(video: true)
            }
        } label: {
            Label(hasOngoingCall ? "Join Call" : "Call", systemImage: hasOngoingCall ? "phone.fill" : "phone")
        }
        .tint(hasOngoingCall ? .green : nil)
        .disabled(callManager.hasActiveCall)
        .alert("Microphone or Camera Access Denied", isPresented: $showPermissionDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Plic needs microphone access for calls, and camera access for video calls. Allow it in Settings.")
        }
    }

    private func startCall(video: Bool) {
        guard !callManager.hasActiveCall else { return }
        Task {
            // A refusal given earlier would make the call fail at once; send
            // the user to Settings instead. A voice call never opens the camera.
            if MediaPermissions.isDenied(video: video) {
                showPermissionDenied = true
                return
            }

            await CallJoining.join(
                roomId: roomId, video: video, rings: !hasOngoingCall,
                matrixService: matrixService, callManager: callManager, errorReporter: errorReporter
            )
        }
    }
}

/// Joins the call in a room, or starts one: from the call menu, and from a
/// call answered on the phone's own call screen.
enum CallJoining {
    /// Returns whether the call connected. `rings` when the user starts the
    /// call rather than joins one: the other person is rung once it connects.
    @discardableResult
    static func join(
        roomId: String,
        video: Bool,
        rings: Bool = false,
        matrixService: any MatrixServiceProtocol,
        callManager: CallManager,
        errorReporter: ErrorReporter
    ) async -> Bool {
        guard !callManager.hasActiveCall else { return false }
        callManager.isPreparingCredentials = true
        callManager.callRoomId = roomId

        guard let viewModel = await matrixService.makeCallViewModel(roomId: roomId) else {
            callManager.isPreparingCredentials = false
            callManager.callRoomId = nil
            errorReporter.report(.callFailed(
                "Plic could not tell whether this room is encrypted, so it did not start the call. Try again in a moment."
            ))
            return false
        }
        callManager.activeCallViewModel = viewModel

        do {
            let creds = try await matrixService.callCredentials(for: roomId)
            try await viewModel.connect(
                url: creds.livekitURL,
                token: creds.token,
                sfuServiceURL: creds.sfuServiceURL,
                video: video
            )
            callManager.isPreparingCredentials = false
            if rings {
                await matrixService.ringForCall(roomId: roomId, isVideo: video)
            }
            return true
        } catch {
            errorReporter.report(.callFailed(error.localizedDescription))
            await callManager.endCall()
            return false
        }
    }
}

extension View {
    /// Shows the active call over everything, as the Mac shows it in a
    /// window of its own.
    func callPresentation(_ callManager: CallManager) -> some View {
        fullScreenCover(isPresented: Binding(
            get: { callManager.hasActiveCall },
            set: { presented in
                if !presented { Task { await callManager.endCall() } }
            }
        )) {
            if let viewModel = callManager.activeCallViewModel {
                CallView(
                    viewModel: viewModel,
                    isPreparingCredentials: callManager.isPreparingCredentials
                ) {
                    Task { await callManager.endCall() }
                }
                .ignoresSafeArea()
            }
        }
    }
}
