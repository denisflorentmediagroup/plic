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

@main
struct PlicApp: App {
    @State private var matrixService = MatrixService()
    @State private var appActions = AppActions()
    @State private var composeDraftStore = ComposeDraftStore()
    /// Held here so voice-message playback outlives every timeline rebuild.
    @State private var audioPlayback = AudioPlaybackCoordinator()
    @State private var callManager = CallManager()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MessageBubbleStyle.migrateLegacySettingIfNeeded()
        // Staged attachments and decrypted copies a crash left behind.
        MediaFileHelper.removeDecryptedFiles()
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
                .onChange(of: matrixService.authState) { _, state in
                    if state == .loggedOut {
                        composeDraftStore.removeAll()
                        RoomBehaviorStore.shared.removeAll()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { takePendingShare() }
                }
        }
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
