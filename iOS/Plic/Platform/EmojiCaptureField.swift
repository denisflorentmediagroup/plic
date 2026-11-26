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

import SwiftUI
import UIKit

/// The iOS way to the full emoji catalogue from the reaction picker: an
/// invisible field that opens the emoji keyboard, and hands back the first
/// emoji typed into it.
struct EmojiCaptureField: UIViewRepresentable {
    @Binding var activate: Bool
    var onInput: (String) -> Void

    func makeUIView(context: Context) -> EmojiTextField {
        let field = EmojiTextField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: EmojiTextField, context: Context) {
        context.coordinator.onInput = onInput
        if activate {
            Task { @MainActor in
                field.becomeFirstResponder()
                activate = false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onInput: onInput) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var onInput: (String) -> Void

        init(onInput: @escaping (String) -> Void) {
            self.onInput = onInput
        }

        @objc func changed(_ field: UITextField) {
            let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = text.first else { return }
            field.text = ""
            field.resignFirstResponder()
            onInput(String(first))
        }
    }
}

/// A text field that asks for the emoji keyboard.
final class EmojiTextField: UITextField {
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}
