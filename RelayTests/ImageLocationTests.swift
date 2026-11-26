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
@testable import RelayKit
import Testing
import UniformTypeIdentifiers

/// Pins that an image leaves for the server without the place it was taken.
struct ImageLocationTests {

    /// A small JPEG of 40 × 30 pixels, with a GPS block when `latitude` is given.
    private func jpeg(latitude: Double? = nil, orientation: Int = 6) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let image = try #require(context.makeImage())

        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if let latitude {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: latitude, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 26.1, kCGImagePropertyGPSLongitudeRef: "E",
            ]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func properties(of data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    @Test func locationIsRemoved() throws {
        let original = try jpeg(latitude: 44.4)
        #expect(try properties(of: original)[kCGImagePropertyGPSDictionary] != nil)

        let cleaned = try #require(imageDataRemovingLocation(original))
        let properties = try properties(of: cleaned)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 40)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 30)
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
    }

    @Test func imageWithoutLocationIsUntouched() throws {
        let original = try jpeg()
        #expect(imageDataRemovingLocation(original) == original)
    }

    @Test func portraitPhotoIsAnnouncedUpright() throws {
        // Orientation 6 turns the stored 40 × 30 pixels a quarter.
        let source = try #require(CGImageSourceCreateWithData(try jpeg(orientation: 6) as CFData, nil))
        let size = try #require(TimelineViewModel.displayedSize(of: source))
        #expect(size.width == 30 && size.height == 40)
    }

    @Test func unreadableDataIsRefused() {
        #expect(imageDataRemovingLocation(Data("not an image".utf8)) == nil)
    }
}
