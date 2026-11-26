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

extension URL {
    /// The name of a staged attachment as its sender knows it.
    ///
    /// Staged copies are named `<UUID>-<original name>` so they cannot collide
    /// in the temporary folder. The prefix is bookkeeping: the compose bar
    /// shows, and the room receives, the name that follows it.
    public var stagedFileOriginalName: String {
        let name = lastPathComponent
        let prefixLength = 36
        guard name.count > prefixLength + 1,
              UUID(uuidString: String(name.prefix(prefixLength))) != nil,
              name.dropFirst(prefixLength).first == "-"
        else { return name }
        return String(name.dropFirst(prefixLength + 1))
    }
}
