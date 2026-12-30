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

    /// Apple's player draws a crossed-out play button while it has nothing to play yet.
    private func loads(_ what: String, tab: String = "home", env: [String: String], file: StaticString = #filePath, line: UInt = #line) {
        launch(tab: tab, flags: "slow", env: env)
        see(app.activityIndicators.firstMatch, "the loading spinner", file: file, line: line)
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.72)).tap()   // brings up Apple's controls, if they're on
        Thread.sleep(forTimeInterval: 0.7)
        see(button("Close"), "a way to close the player while it loads", within: 4, file: file, line: line)
        auditNow("\(what) loading", file: file, line: line)
        // Through both waits: for the server's answer and for the stream.
        let spinner = app.activityIndicators.firstMatch, play = app.buttons.matching(identifier: "Play/Pause").firstMatch
        var crossedOut = false
        let end = Date().addingTimeInterval(40)
        while spinner.exists, !crossedOut, Date() < end { crossedOut = play.exists && spinner.exists }
        XCTAssertFalse(crossedOut, "A play button shows while \(what) is still loading", file: file, line: line)
        XCTAssertTrue(log().contains { $0.contains("master.m3u8") || $0.contains("/stream") }, "The spinner went away before the stream was asked for", file: file, line: line)
    }

    func testLiveTVLoading() {
        loads("Live TV", tab: "livetv", env: ["JF_LIVETV": "play"])
        showControls()
    }

    func testMovieLoading() { loads("Movie", env: ["JF_AUTOPLAY": "mv-night", "JF_START": "20"]); showControls() }

    func testCloseWhileLoading() {
        launch(tab: "livetv", flags: "slow", env: ["JF_LIVETV": "play"])
        see(button("Close")).tap(); see(card("4.1"), "the channel list after closing the player")
        asked("LiveStreams/Close", within: 15)
        XCTAssertFalse(log().contains { $0.hasPrefix("POST Sessions/Playing ") }, "Started playing after being closed")
    }

    func testError() {
        launch(tab: "livetv", flags: "failplay", env: ["JF_LIVETV": "play"]); see(button("Retry"))
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.8)).tap(); Thread.sleep(forTimeInterval: 0.7)
        XCTAssertFalse(app.buttons.matching(identifier: "Play/Pause").firstMatch.exists, "Apple's controls cover the error message")
        auditNow("Video error")
        button("Close").tap(); see(card("4.1"), "the channel list after closing the player")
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
