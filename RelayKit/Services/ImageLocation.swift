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
import ImageIO

/// The image's bytes with its location metadata removed, for upload.
///
/// A phone camera writes where each photo was taken into its EXIF and XMP
/// metadata, and an image sent as a file carries it to every reader of the
/// room. An image without a GPS block comes back unchanged. One with a GPS
/// block is copied without it: the compressed pixels are carried over as
/// they are, so nothing is re-encoded and the orientation and colour profile
/// stay.
///
/// - Returns: `nil` when the image holds a location that ImageIO cannot write
///   the format back without; the caller must then not send it.
nonisolated func imageDataRemovingLocation(_ data: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let type = CGImageSourceGetType(source)
    else { return nil }

    let count = CGImageSourceGetCount(source)
    let hasLocation = (0 ..< count).contains { index in
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        return properties?[kCGImagePropertyGPSDictionary] != nil
    }
    guard hasLocation else { return data }

    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, type, count, nil) else { return nil }
    // Without metadata of its own the copy drops all of it, orientation
    // included, and a portrait photo would arrive on its side; so the
    // source's metadata goes back in, less the location.
    var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
    if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
        options[kCGImageDestinationMetadata] = metadata
    }
    guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else { return nil }
    return output as Data
}
