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

import Foundation
import RelayInterface
import Testing

/// Pins that a file reaches the room under its own name, not the name of its
/// staged copy.
struct AttachmentFilenameTests {

    private func staged(_ name: String) -> URL {
        URL.temporaryDirectory.appending(path: "5257485E-ADAB-4F13-B35D-AE2B09D8202A-" + name)
    }

    @Test func stagingPrefixIsDropped() {
        #expect(staged("IMG_0111.jpeg").stagedFileOriginalName == "IMG_0111.jpeg")
        #expect(staged("Pasted Image.png").stagedFileOriginalName == "Pasted Image.png")
    }

    @Test func ordinaryNamesAreKept() {
        #expect(URL(filePath: "/tmp/report.pdf").stagedFileOriginalName == "report.pdf")
        #expect(URL(filePath: "/tmp/not-a-uuid-at-all-but-long-enough-name.txt").stagedFileOriginalName
            == "not-a-uuid-at-all-but-long-enough-name.txt")
    }
}
