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

import ImageIO
import RelayInterface
import SwiftUI
import UIKit

/// The iOS counterpart of the Mac's animated image view: plays a GIF's
/// frames, or shows the first one when `isAnimating` is off.
///
/// Frames are decoded at no more than the animated-image pixel budget the
/// Mac applies; a larger animation shows its first frame only.
struct AnimatedImageView: UIViewRepresentable {
    let data: Data?
    let isAnimating: Bool

    init(data: Data?, isAnimating: Bool = true) {
        self.data = data
        self.isAnimating = isAnimating
    }

    final class Coordinator {
        var lastData: Data?
        var lastAnimating: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        return imageView
    }

    func updateUIView(_ imageView: UIImageView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.lastData != data || coordinator.lastAnimating != isAnimating else { return }
        coordinator.lastData = data
        coordinator.lastAnimating = isAnimating
        guard let data else {
            imageView.image = nil
            return
        }
        imageView.image = isAnimating ? Self.animatedImage(from: data) : Self.firstFrame(from: data)
    }

    private static func firstFrame(from data: Data) -> UIImage? {
        ImageDecoding.thumbnail(from: data, maxPixelSize: 2_048)
    }

    private static func animatedImage(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return firstFrame(from: data) }
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           width * height > ImageDecoding.maximumAnimatedPixels {
            return firstFrame(from: data)
        }
        var frames: [UIImage] = []
        var duration: TimeInterval = 0
        for index in 0..<min(count, 500) {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: frame))
            duration += frameDuration(source: source, index: index)
        }
        return UIImage.animatedImage(with: frames, duration: max(duration, 0.1))
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return 0.1 }
        let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        // Browsers treat delays this short as 0.1 s; so does Plic.
        return delay < 0.02 ? 0.1 : delay
    }
}
