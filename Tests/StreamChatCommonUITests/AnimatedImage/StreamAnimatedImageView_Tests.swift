//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

@MainActor
final class StreamAnimatedImageView_Tests: XCTestCase {
    private var engine: AnimatedImageEngine_Mock!
    private var view: StreamAnimatedImageView!
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        engine = AnimatedImageEngine_Mock()
        view = StreamAnimatedImageView()
        view.engine = engine
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.isHidden = false
    }

    override func tearDown() {
        engine = nil
        view = nil
        window = nil
        super.tearDown()
    }

    // MARK: - Loading

    func test_setAnimatedImage_showsNoImageUntilTheEngineDeliversAFrame() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1])
        view.image = GIFFixtures.solidColorImage(size: CGSize(width: 4, height: 4), color: .green)

        XCTAssertTrue(view.setAnimatedImage(data: data))
        XCTAssertEqual(engine.loadedData, [data])
        XCTAssertNil(view.image)

        let frame = GIFFixtures.solidColorImage(size: CGSize(width: 4, height: 4), color: .blue)
        engine.deliver(frame: frame)
        XCTAssertEqual(view.image, frame)
    }

    func test_setAnimatedImage_withFallback_showsIt() {
        let fallback = GIFFixtures.solidColorImage(size: CGSize(width: 4, height: 4), color: .green)

        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), fallbackImage: fallback)

        XCTAssertEqual(view.image, fallback)
    }

    func test_setAnimatedImage_whenEngineCannotLoad_showsTheDecodedStillImage() throws {
        engine.loadResult = false

        XCTAssertFalse(view.setAnimatedImage(data: GIFFixtures.pngData()))

        let image = try XCTUnwrap(view.image?.cgImage)
        XCTAssertEqual(image.width, 4)
        if #available(iOS 14, *) {
            XCTAssertNil(image.utType, "ImageIO tags the images it decodes lazily with their source type")
        }
    }

    func test_setAnimatedImage_whenDataIsUnchanged_doesNotReload() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1])
        window.addSubview(view)
        view.setAnimatedImage(data: data)

        view.setAnimatedImage(data: data)

        XCTAssertEqual(engine.loadCallCount, 1)
        XCTAssertEqual(engine.playCallCount, 1)
    }

    // MARK: - Target size

    func test_setAnimatedImage_withBounds_loadsAtThePixelSize() {
        window.addSubview(view)
        view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))
        view.layoutIfNeeded()

        XCTAssertEqual(engine.loadedTargetPixelSizes, [pixelSize(points: 100)])
        XCTAssertEqual(engine.updatedTargetPixelSizes, [])
    }

    func test_layoutSubviews_afterLoadingWithoutBounds_updatesTheTargetSizeOnce() {
        window.addSubview(view)
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))

        view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        view.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()

        XCTAssertEqual(engine.updatedTargetPixelSizes, [pixelSize(points: 100)])
    }

    // MARK: - Playback

    func test_window_playsWhileAttachedAndStopsWhenRemoved() {
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))
        XCTAssertEqual(engine.playCallCount, 0)

        window.addSubview(view)
        XCTAssertEqual(engine.playCallCount, 1)
        view.removeFromSuperview()
        XCTAssertEqual(engine.stopCallCount, 1)
        window.addSubview(view)

        XCTAssertEqual(engine.playCallCount, 2)
    }

    func test_stopAnimating_sticksUntilStartAnimating() {
        window.addSubview(view)
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))

        view.stopAnimating()
        view.removeFromSuperview()
        window.addSubview(view)
        XCTAssertEqual(engine.playCallCount, 1)
        view.startAnimating()

        XCTAssertEqual(engine.playCallCount, 2)
    }

    func test_isAnimating_isNotAffectedByEnginePlayback() {
        // UIImageView consults `isAnimating` when rendering `image`: reporting `true` while
        // the engine delivers frames makes UIKit ignore the updates and freeze on screen.
        window.addSubview(view)
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))
        XCTAssertTrue(engine.isPlaying)

        XCTAssertFalse(view.isAnimating)
    }

    func test_visibilityCheck_isTrueOnlyWhenOnScreen() {
        let container = UIView(frame: window.bounds)
        container.addSubview(view)
        view.frame = CGRect(x: 10, y: 10, width: 20, height: 20)
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))
        XCTAssertEqual(engine.visibilityCheck?(), false)

        window.addSubview(container)
        XCTAssertEqual(engine.visibilityCheck?(), true)
        view.frame.origin.y = 200
        XCTAssertEqual(engine.visibilityCheck?(), false)
        view.frame.origin.y = 10
        container.isHidden = true

        XCTAssertEqual(engine.visibilityCheck?(), false)
    }

    func test_whenApplicationEntersBackground_stopsAndResumesOnForeground() {
        window.addSubview(view)
        view.setAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(engine.stopCallCount, 1)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        XCTAssertEqual(engine.playCallCount, 2)
    }

    // MARK: - Helpers

    private func pixelSize(points: CGFloat) -> CGSize {
        CGSize(width: points * window.screen.scale, height: points * window.screen.scale)
    }
}

@MainActor
final class AnimatedImageEngine_Mock: AnimatedImageEngine {
    var onFrame: ((UIImage) -> Void)?
    var visibilityCheck: (() -> Bool)?
    var isPlaying = false

    var loadResult = true
    var loadedData: [Data] = []
    var loadedTargetPixelSizes: [CGSize?] = []
    var playCallCount = 0
    var stopCallCount = 0
    var unloadCallCount = 0
    var updatedTargetPixelSizes: [CGSize] = []

    var loadCallCount: Int { loadedData.count }

    func load(data: Data, targetPixelSize: CGSize?) -> Bool {
        loadedData.append(data)
        loadedTargetPixelSizes.append(targetPixelSize)
        isPlaying = false
        return loadResult
    }

    func updateTargetPixelSize(_ targetPixelSize: CGSize) {
        updatedTargetPixelSizes.append(targetPixelSize)
    }

    func play() {
        playCallCount += 1
        isPlaying = true
    }

    func stop() {
        stopCallCount += 1
        isPlaying = false
    }

    func unload() {
        unloadCallCount += 1
        isPlaying = false
    }

    func deliver(frame: UIImage) {
        onFrame?(frame)
    }
}
