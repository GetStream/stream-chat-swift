//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
import UIKit

open class ChatMessageGiphyView: _View, ComponentsProvider {
    public var content: ChatMessageGiphyAttachment? {
        didSet {
            let isDifferentImage = !Self.isSameImage(oldValue?.previewURL, content?.previewURL)
            guard hasFailed || isDifferentImage else { return }
            updateContentIfNeeded()
        }
    }

    private var imageTask: ImageLoadingTask? {
        didSet { oldValue?.cancel() }
    }

    public private(set) lazy var imageView = StreamAnimatedImageView()
        .withoutAutoresizingMaskConstraints
        .withAccessibilityIdentifier(identifier: "imageView")

    public private(set) lazy var badge = components
        .giphyBadgeView
        .init()
        .withoutAutoresizingMaskConstraints

    public private(set) lazy var loadingIndicator = components
        .loadingIndicator
        .init()
        .withoutAutoresizingMaskConstraints

    public private(set) var hasFailed = false

    private var displayedURL: URL?

    deinit {
        imageTask?.cancel()
    }

    override open func setUpLayout() {
        super.setUpLayout()

        widthAnchor.pin(equalTo: heightAnchor).isActive = true

        embed(imageView)

        addSubview(loadingIndicator)
        loadingIndicator.pin(anchors: [.centerX, .centerY], to: imageView)

        addSubview(badge)
        badge.pin(anchors: [.leading, .bottom], to: layoutMarginsGuide)
    }

    override open func setUpAppearance() {
        super.setUpAppearance()
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFill
    }

    override open func updateContent() {
        super.updateContent()

        guard let url = content?.previewURL else {
            imageTask = nil
            loadingIndicator.isHidden = true
            clearImage()
            return
        }
        guard !Self.isSameImage(url, displayedURL) else { return }

        clearImage()
        loadingIndicator.isHidden = false

        imageTask = components.mediaLoader.loadImageTask(url: url, options: ImageLoadOptions()) { [weak self] result in
            guard let self else { return }
            if case let .failure(error) = result, error is CancellationError { return }
            loadingIndicator.isHidden = true
            switch result {
            case let .success(loadedImage):
                if let animatedImageData = loadedImage.animatedImageData {
                    imageView.setAnimatedImage(data: animatedImageData, fallbackImage: loadedImage.image)
                } else {
                    imageView.clearAnimatedImage()
                    imageView.image = loadedImage.image
                }
                displayedURL = url
                hasFailed = false
            case .failure:
                hasFailed = true
            }
        }
    }

    private func clearImage() {
        displayedURL = nil
        imageView.clearAnimatedImage()
        imageView.image = nil
    }

    /// Ignores the query, so a re-signed CDN URL keeps the loaded GIF.
    private static func isSameImage(_ lhs: URL?, _ rhs: URL?) -> Bool {
        withoutQuery(lhs) == withoutQuery(rhs)
    }

    private static func withoutQuery(_ url: URL?) -> URL? {
        guard let url else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        return components?.url ?? url
    }
}
