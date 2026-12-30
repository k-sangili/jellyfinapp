import XCTest

/// Visits every screen and audits it. The subclasses repeat the tour with other text sizes and sideways.
class LayoutNormal: EvalCase {
    override func setUp() { super.setUp(); continueAfterFailure = true }

    func testSignInScreens() {
        launch(signedIn: false)
        see(text("Welcome to Lumijelly"))
        audit("Connect")
        fill(app.textFields["Server address"], server + "\n")
        see(app.navigationBars["Eval Server"])
        audit("Sign In")
    }

    func testBrowsing() {
        launch()
        see(text("Continue Watching")); audit("Home", scroll: true)
        tab("Library"); see(button("Movies")); audit("Library")
        for name in ["Movies", "Shows", "Music", "Playlists", "Collections", "Home Videos", "Live TV", "Favorites"] {
            press(row(name)); see(app.navigationBars[name]); audit("Library - \(name)"); back()
        }
    }

    func testVideoPages() {
        launch(tab: "library")
        press(button("Movies")); press(card("The Extraordinarily")); see(button("Play")); audit("Movie, long title", scroll: true); back()
        press(card("Night Train")); see(button("Resume")); audit("Movie, part watched", scroll: true)
        press(card("Ada Example")); see(app.navigationBars["Ada Example"]); audit("Person"); back(); back()
        press(card("Plain Movie")); see(button("Play")); audit("Movie, no artwork"); back(); back()
        press(button("Shows")); press(card("Harbor Lights")); see(button("Season 1")); audit("Series", scroll: true); back(); back()
        press(button("Collections")); press(card("Night Collection")); see(button("Play")); audit("Collection"); reach(card("Night Train"))
    }

    func testMusicPages() {
        launch(tab: "library")
        press(button("Music")); press(card("Wide Cover")); see(text("1 song")); audit("Album, one song"); back()
        press(card("Tall Cover")); see(text("12 songs")); audit("Album, many songs", scroll: true); back(); back()
        press(button("Playlists")); press(card("Road Mix")); see(text("3 songs")); audit("Playlist")
    }

    func testMusicPlayer() {
        for (id, name) in [("al-wide", "wide cover"), ("al-tall", "tall cover"), ("al-none", "nothing playing")] where id != "al-none" {
            launch(env: ["JF_SHUFFLE": id, "JF_NOWPLAYING": "1"])
            see(app.sliders["Position"]); audit("Music player, \(name)")
        }
        reach(button("Show Queue")).tap(); see(button("Hide Queue")); audit("Music queue")
        app.swipeDown(velocity: .fast)
    }

    func testLiveTV() {
        launch(tab: "livetv"); see(card("4.1")); audit("Live TV")
        launch(tab: "livetv", flags: "noguide"); see(button("Set Up Guide")); audit("Live TV, no guide")
        launch(tab: "livetv", flags: "nochannels"); see(text("No Channels")); audit("Live TV, no channels")
    }

    func testSettings() {
        launch(tab: "settings"); see(button("Sign Out")); audit("Settings", scroll: true)
        press(button("Equalizer")); see(app.navigationBars["Equalizer"]); audit("Equalizer"); back()
        launch(tab: "settings", env: ["JF_GUIDE_SETUP": "1"]); see(app.textFields.firstMatch); audit("TV Guide Source")
        launch(tab: "settings", flags: "viewer", env: ["JF_GUIDE_SETUP": "1"]); see(text("Only a server administrator")); audit("TV Guide Source, not an administrator")
    }

    func testSearch() {
        launch(tab: "search")
        let f = see(app.searchFields.firstMatch); f.tap(); f.typeText("ad"); see(card("Ada Example")); audit("Search results")
        f.typeText("zzz"); see(text("No Results")); audit("Search, nothing found")
    }

    func testTrouble() {
        launch(flags: "failhome"); see(text("Something went wrong"), within: 20); audit("Home, server failing")
        launch(flags: "failplay", env: ["JF_AUTOPLAY": "mv-night"]); see(button("Retry")); audit("Video failed to play")
    }
}

/// The largest ordinary text size, like Settings > Display & Text Size at its top.
final class LayoutLargeText: LayoutNormal {
    override var config: String { "large text" }
    override var textSize: String { "UICTContentSizeCategoryXXXL" }
}

/// The largest accessibility text size.
final class LayoutHugeText: LayoutNormal {
    override var config: String { "huge text" }
    override var textSize: String { "UICTContentSizeCategoryAccessibilityXXXL" }
}

final class LayoutSideways: LayoutNormal {
    override var config: String { "sideways" }
    override var landscape: Bool { true }
}
