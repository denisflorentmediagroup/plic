// Copyright 2026 Link Dupont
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

#if os(macOS)
import AppKit
private typealias ShareImage = NSImage
#else
import UIKit
private typealias ShareImage = UIImage
#endif
import SwiftUI

private extension Image {
    init(shareImage: ShareImage) {
        #if os(macOS)
        self.init(nsImage: shareImage)
        #else
        self.init(uiImage: shareImage)
        #endif
    }
}

/// The main UI for the Relay share extension.
///
/// On the Mac, a typical share sheet layout (i.e. AirDrop): a header bar showing
/// the app identity and a thumbnail, a grid of room avatars in the center, and a
/// bottom action bar with Cancel. On iOS the same grid sits under a navigation
/// bar, and picking a room ends on a confirmation: an extension cannot open its
/// app there, so the items wait in Plic until it is next opened.
struct ShareView: View {
    let rooms: [ShareableRoom]
    let attachmentCount: Int
    /// Hands the items over for the room; `false` when that failed.
    let onSend: (String) async -> Bool
    let onCancel: () -> Void
    /// Closes the extension once the confirmation has been read (iOS).
    var onDone: () -> Void = {}

    var thumbnailProvider: NSItemProvider?

    @State private var searchText = ""
    @State private var isSending = false
    @State private var handedOverTo: ShareableRoom?
    @State private var thumbnail: ShareImage?

    private let columns = [GridItem](
        repeating: GridItem(.flexible(), spacing: 12),
        count: 4
    )

    var body: some View {
        #if os(macOS)
        picker
            .frame(width: 360, height: 460)
            .task { await loadThumbnail() }
        #else
        NavigationStack {
            Group {
                if let handedOverTo {
                    HandedOverView(roomName: handedOverTo.name, itemCount: attachmentCount)
                } else {
                    picker
                }
            }
            .navigationTitle("Plic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if handedOverTo == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onDone)
                    }
                }
            }
        }
        .task { await loadThumbnail() }
        #endif
    }

    private var picker: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal)
                .padding(.vertical, 12)

            Divider()

            ScrollView {
                if rooms.isEmpty {
                    ContentUnavailableView(
                        "No Conversations Available",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Join a room in Plic to share content.")
                    )
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(rooms) { room in
                            RoomGridItem(room: room, isSending: isSending) {
                                guard !isSending else { return }
                                isSending = true
                                Task {
                                    if await onSend(room.id) {
                                        handedOverTo = room
                                    } else {
                                        isSending = false
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }

            #if os(macOS)
            Divider()

            HStack {
                Spacer()
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal)
            .padding(.top, 10)
            #endif
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            #if os(macOS)
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .clipShape(.rect(cornerRadius: 8))
            #endif

            VStack(alignment: .leading, spacing: 2) {
                #if os(macOS)
                Text("Plic")
                    .font(.headline)
                #endif
                Text(attachmentCount == 1 ? "1 item" : "\(attachmentCount) items")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let thumbnail {
                Image(shareImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(.rect(cornerRadius: 6))
            }
        }
    }

    // MARK: - Thumbnail Loading

    private func loadThumbnail() async {
        guard let provider = thumbnailProvider else { return }

        // The completion-handler form: the async one traps when the provider
        // has no preview, which it reports as a nil item and no error.
        let preview: ShareImage? = await withCheckedContinuation { continuation in
            provider.loadPreviewImage(options: [:]) { item, _ in
                let image: ShareImage? = if let image = item as? ShareImage {
                    image
                } else if let data = item as? Data {
                    ShareImage(data: data)
                } else {
                    nil
                }
                continuation.resume(returning: image)
            }
        }
        if let preview {
            thumbnail = preview
            return
        }

        if provider.hasItemConformingToTypeIdentifier("public.image") {
            thumbnail = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: "public.image") { item, _ in
                    let image: ShareImage?
                    if let data = item as? Data {
                        image = ShareImage(data: data)
                    } else if let url = item as? URL, let data = try? Data(contentsOf: url) {
                        image = ShareImage(data: data)
                    } else {
                        image = nil
                    }
                    continuation.resume(returning: image)
                }
            }
        }
    }
}

// MARK: - Room Grid Item

private struct RoomGridItem: View {
    let room: ShareableRoom
    let isSending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                avatar
                    .frame(width: 48, height: 48)

                Text(room.name)
                    .font(.caption)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(isSending)
    }

    @ViewBuilder
    private var avatar: some View {
        if let data = room.avatarData, let image = ShareImage(data: data) {
            Image(shareImage: image)
                .resizable()
                .scaledToFill()
                .clipShape(Circle())
        } else {
            Circle()
                .fill(Color(stableColorFor: room.name))
                .overlay {
                    Text(initials(for: room.name))
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                }
        }
    }

    private func initials(for name: String) -> String {
        let components = name.split(separator: " ")
        if components.count >= 2 {
            return String(components[0].prefix(1) + components[1].prefix(1)).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}

#if os(iOS)
// MARK: - Handed Over

/// What the iOS extension shows once the items are with Plic.
private struct HandedOverView: View {
    let roomName: String
    let itemCount: Int

    var body: some View {
        ContentUnavailableView {
            Label("Waiting in Plic", systemImage: "checkmark.circle")
        } description: {
            Text(itemCount == 1
                ? "Open Plic to send it to \(roomName). It is waiting in the conversation."
                : "Open Plic to send them to \(roomName). They are waiting in the conversation.")
        }
    }
}
#endif

// MARK: - ShareableRoom (local copy)

/// Lightweight copy of the ``ShareableRoom`` model for the share extension.
struct ShareableRoom: Codable, Identifiable {
    let id: String
    let name: String
    let isDirect: Bool
    let avatarData: Data?
    let lastActivityTimestamp: Date?
}
