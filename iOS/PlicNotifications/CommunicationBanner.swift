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

import Intents
import UserNotifications

extension NotificationMessage {
    /// The banner as a message from a person, the way Messages shows one:
    /// their photo beside it, the room's for a group, and let through a
    /// Focus for the people the user allows.
    ///
    /// Nil when the banner must not name the sender, or when the system
    /// will not take it, and the plain banner goes out instead.
    func communicating(_ content: UNNotificationContent, roomId: String) async -> UNNotificationContent? {
        guard call == nil, Self.preview != .nothing else { return nil }

        let sender = INPerson(
            personHandle: INPersonHandle(value: senderId, type: .unknown),
            nameComponents: nil,
            displayName: author ?? senderId,
            image: senderImage.map { INImage(imageData: $0) },
            contactIdentifier: nil,
            customIdentifier: senderId
        )
        // The system takes a conversation for a group when it has a name and
        // more than one recipient besides the sender.
        let isGroup = !isDirect && roomName != author
        let intent = INSendMessageIntent(
            recipients: isGroup ? [me, sender] : nil,
            outgoingMessageType: .outgoingMessageText,
            content: content.body,
            speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: roomName) : nil,
            conversationIdentifier: roomId,
            serviceName: nil,
            sender: sender,
            attachments: nil
        )
        if isGroup, let roomImage {
            intent.setImage(INImage(imageData: roomImage), forParameterNamed: \.speakableGroupName)
        }

        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        try? await interaction.donate()
        return try? content.updating(from: intent)
    }

    /// The user receiving the message, who only needs to be told apart from
    /// the sender.
    private var me: INPerson {
        INPerson(
            personHandle: INPersonHandle(value: ownUserId, type: .unknown),
            nameComponents: nil,
            displayName: nil,
            image: nil,
            contactIdentifier: nil,
            customIdentifier: ownUserId,
            isMe: true
        )
    }
}
