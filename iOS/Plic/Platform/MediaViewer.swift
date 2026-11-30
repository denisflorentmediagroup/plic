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

import AVKit
import PDFKit
import RelayInterface
import SwiftUI
import UIKit

/// Shows an image, a PDF or a video full screen, from the bytes Plic
/// already holds: nothing is written to disk, as on the Mac.
@MainActor
enum MediaViewer {
    enum Content {
        case image(Data)
        case pdf(PDFDocument)
        case video(InMemoryAsset)
    }

    /// The longest side an image is decoded at for viewing.
    static let maximumImagePixels: CGFloat = 8_192

    /// Presents a viewer. Returns `false` when the content cannot be displayed.
    @discardableResult
    static func show(_ content: Content, title: String) -> Bool {
        guard let presenter = UIApplication.shared.topViewController else { return false }
        let page: ViewerPage
        switch content {
        case .image(let data):
            guard let image = ImageDecoding.thumbnail(from: data, maxPixelSize: maximumImagePixels) else { return false }
            page = .image(image)
        case .pdf(let document):
            page = .pdf(document)
        case .video(let source):
            page = .video(source)
        }
        let host = UIHostingController(rootView: ViewerChrome(title: title, page: page))
        host.modalPresentationStyle = .fullScreen
        presenter.present(host, animated: true)
        return true
    }
}

/// What a viewer shows, decoded and ready.
private enum ViewerPage {
    case image(UIImage)
    case pdf(PDFDocument)
    case video(InMemoryAsset)
}

/// A title bar with a Done button over the viewed content.
private struct ViewerChrome: View {
    let title: String
    let page: ViewerPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch page {
                case .image(let image): ZoomingImage(image: image)
                case .pdf(let document): PDFViewer(document: document)
                case .video(let source): VideoViewer(source: source)
                }
            }
                .ignoresSafeArea(edges: .bottom)
                .background(.black)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        ShareButton(title: title, page: page)
                    }
                }
        }
    }
}

/// Shares what is shown, or saves it: to Photos, to Files, to another app.
private struct ShareButton: View {
    let title: String
    let page: ViewerPage

    var body: some View {
        switch page {
        case .image(let image):
            let picture = Image(uiImage: image)
            ShareLink(item: picture, preview: SharePreview(title, image: picture))
        case .pdf(let document):
            if let data = document.dataRepresentation() {
                ShareLink(item: SharedPDF(data: data), preview: SharePreview(title))
            }
        case .video:
            EmptyView()
        }
    }
}

/// A received PDF, handed over as the document itself.
private struct SharedPDF: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
    }
}

/// An image that pinches to zoom and double-taps between fit and 2x.
private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.delegate = context.coordinator
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .black
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.accessibilityLabel = "Image"
        scrollView.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
        ])
        context.coordinator.imageView = imageView
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let size = CGSize(width: scrollView.bounds.width / 2, height: scrollView.bounds.height / 2)
                scrollView.zoom(to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size), animated: true)
            }
        }
    }
}

/// A received PDF. Links in it go through the link policy, as on the Mac.
private struct PDFViewer: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.delegate = PDFLinkGate.shared
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

/// Routes links clicked in a received PDF through the link policy.
final class PDFLinkGate: NSObject, PDFViewDelegate {
    static let shared = PDFLinkGate()

    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        guard LinkPolicy.opensOutside(url) else { return }
        UIApplication.shared.open(url)
    }
}

/// A video played from memory; it stops and lets go of its item on close.
private struct VideoViewer: View {
    let source: InMemoryAsset
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                let player = AVPlayer(playerItem: AVPlayerItem(asset: source.asset))
                self.player = player
                // A video's sound plays whatever the silent switch, as in Photos.
                AudioSession.beginPlayback(.moviePlayback)
                player.play()
            }
            .onDisappear {
                player?.pause()
                player?.replaceCurrentItem(with: nil)
                AudioSession.end()
            }
    }
}
