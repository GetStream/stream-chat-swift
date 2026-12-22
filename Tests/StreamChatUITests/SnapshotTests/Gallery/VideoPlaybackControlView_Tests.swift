//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import AVFoundation
import StreamChatCommonUI
@testable import StreamChatUI
import XCTest

@MainActor final class VideoPlaybackControlView_Tests: XCTestCase {
    private let container = UIView()

    func test_failedItem_stopsLoadingAndShowsError() {
        let view = VideoPlaybackControlView()
        container.addSubview(view)
        let player = Player()
        view.player = player
        view.content = .initial
        XCTAssertFalse(view.loadingIndicator.isHidden)

        player.item.setStatus(.failed)

        XCTAssertTrue(view.loadingIndicator.isHidden)
        XCTAssertTrue(view.rootContainer.isHidden)
        XCTAssertEqual(view.subviews.compactMap { $0 as? UILabel }.first { !$0.isHidden }?.text, L10n.Gallery.Playback.error)
    }

    func test_afterFailure_playableItemRestoresControls() {
        let view = VideoPlaybackControlView()
        container.addSubview(view)
        let player = Player()
        player.item.setStatus(.failed)
        view.player = player
        XCTAssertTrue(view.rootContainer.isHidden)

        let playable = Player()
        playable.item.setStatus(.readyToPlay)
        view.player = playable

        XCTAssertFalse(view.rootContainer.isHidden)
        XCTAssertFalse(view.playPauseButton.isHidden)
        XCTAssertTrue(view.loadingIndicator.isHidden)
        XCTAssertTrue(view.subviews.compactMap { $0 as? UILabel }.allSatisfy(\.isHidden))
    }
}

private final class Player: AVPlayer {
    let item = Item(asset: AVMutableComposition())
    override var currentItem: AVPlayerItem? { item }
    override func play() {}
}

private final class Item: AVPlayerItem, @unchecked Sendable {
    private var stubStatus: Status = .unknown
    override var status: Status { stubStatus }

    func setStatus(_ status: Status) {
        willChangeValue(forKey: "status")
        stubStatus = status
        didChangeValue(forKey: "status")
    }
}
