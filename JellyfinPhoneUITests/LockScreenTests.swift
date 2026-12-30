import XCTest

/// Which buttons the lock screen gets, and that locking the phone doesn't stop playback.
/// JF_LOCKLOG makes the app report the buttons to the pretend server.
final class LockScreenTests: EvalCase {
    private func latest() -> String { log().filter { $0.hasPrefix("GET LockScreen?") }.max()?.removingPercentEncoding ?? "" }

    private func lockScreen(_ on: String, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let want = "on=\(on)&playing=true&title=\(title)", end = Date().addingTimeInterval(12)
        while Date() < end { if latest().hasSuffix(want) { return }; Thread.sleep(forTimeInterval: 0.3) }
        XCTFail("The lock screen should have \(want), has: \(latest())", file: file, line: line)
    }

    /// Locks the phone and waits for the progress report that the app only sends every 10 seconds while playing.
    private func lockKeepsPlaying(file: StaticString = #filePath, line: UInt = #line) {
        func reports() -> Int { log().filter { $0.contains("Sessions/Playing/Progress") }.count }
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        Thread.sleep(forTimeInterval: 3)
        let before = reports(), end = Date().addingTimeInterval(16)
        while reports() == before, Date() < end { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertGreaterThan(reports(), before, "Playback stopped when the phone was locked", file: file, line: line)
        XCTAssertTrue(latest().contains("playing=true"), "Paused when locked: \(latest())", file: file, line: line)
        XCUIDevice.shared.press(.home); app.activate()
    }

    private let music = "play,next,scrub", movie = "play,skip,scrub", live = "play,next"

    func testMusicAfterLiveTV() {
        launch(tab: "livetv", env: ["JF_LOCKLOG": "1"]); press(card("4.1")); asked("LockScreen.*playing=true&title=Four")
        closeVideo()
        tab("Library"); press(row("Music")); press(card("Tall Cover")); press(card("3, Tall Track 3"))
        lockScreen(music, "Tall Track 3")
        lockKeepsPlaying()
    }

    func testMovieKeepsPlaying() {
        launch(env: ["JF_LOCKLOG": "1", "JF_AUTOPLAY": "mv-night"]); lockScreen(movie, "Night Train")
        lockKeepsPlaying()
    }

    func testLiveTVKeepsPlayingAndChangesChannel() {
        launch(tab: "livetv", env: ["JF_LOCKLOG": "1", "JF_LIVETV": "play"]); lockScreen(live, "Channel Two")
        lockKeepsPlaying()
    }
}
