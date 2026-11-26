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
                .environment(appActions)
                .onChange(of: matrixService.authState) { _, state in
                    if state == .loggedOut {
                        composeDraftStore.removeAll()
                        RoomBehaviorStore.shared.removeAll()
                    }
                }
        }
    }
}
