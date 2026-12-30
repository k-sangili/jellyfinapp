import XCTest

/// The app's own video buttons share the screen with Apple's player controls, so check them together.
class VideoPlayerTests: EvalCase {
    func testLiveTVControls() {
        launch(tab: "livetv", env: ["JF_LIVETV": "play"]); asked("Items/ch-0/PlaybackInfo"); asked("POST Sessions/Playing ")
        showControls(); see(button("Next channel")); auditNow("Live TV player")
        button("Close").tap(); asked("LiveStreams/Close"); see(card("4.1"), "the channel list after closing the player")
    }

    func testMovieControls() {
        launch(env: ["JF_AUTOPLAY": "mv-night"]); asked("POST Sessions/Playing ")
        showControls(); auditNow("Movie player")
        button("Close").tap(); asked("POST Sessions/Playing/Stopped"); see(text("Continue Watching"))
    }

    func testUpNext() {
        launch(env: ["JF_AUTOPLAY": "ep-11", "JF_START": "55"])
        see(button("Play Now"), within: 25); auditNow("Up Next")
        press(button("Play Now")); asked("Items/ep-12/PlaybackInfo")
    }

    func testUpNextCancelled() {
        launch(env: ["JF_AUTOPLAY": "ep-11", "JF_START": "55"])
        press(button("Cancel")); gone(button("Play Now"), "the Up Next card")
        showControls(); button("Close").tap(); see(text("Continue Watching"))
        XCTAssertFalse(log().contains { $0.contains("ep-12/PlaybackInfo") }, "Cancel still started the next episode")
    }
}

final class VideoPlayerSideways: VideoPlayerTests {
    override var config: String { "sideways" }
    override var landscape: Bool { true }
}
