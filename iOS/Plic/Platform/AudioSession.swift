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

import AVFAudio

/// What iOS is told about Plic's sound. Left alone, an app plays as
/// ambient sound, which the ring/silent switch mutes, and cannot record at
/// all. A voice message plays through the speaker whatever the switch, as
/// in any chat app, and recording takes the microphone. A call holds the
/// session itself: nothing here touches it then.
enum AudioSession {
    /// Before a voice message, an audio file or a video plays.
    static func beginPlayback(_ mode: AVAudioSession.Mode = .spokenAudio) {
        let session = AVAudioSession.sharedInstance()
        guard !isInCall(session) else { return }
        try? session.setCategory(.playback, mode: mode, options: [.duckOthers])
        try? session.setActive(true)
    }

    /// Before a voice message is recorded. iOS asks for the microphone the
    /// first time.
    static func beginRecording() {
        let session = AVAudioSession.sharedInstance()
        guard !isInCall(session) else { return }
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try? session.setActive(true)
    }

    /// Once the sound has stopped, so music another app paused comes back.
    static func end() {
        let session = AVAudioSession.sharedInstance()
        guard !isInCall(session) else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func isInCall(_ session: AVAudioSession) -> Bool {
        session.mode == .voiceChat || session.mode == .videoChat
    }
}
