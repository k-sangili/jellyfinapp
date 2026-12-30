import XCTest

// Each test does something a person would do, then checks the screen and what the server was asked.

final class SignInTests: EvalCase {
    func testWrongAddressWrongPasswordThenSignInAndOut() {
        launch(signedIn: false)
        let field = see(app.textFields["Server address"])
        XCTAssertFalse(button("Connect").isEnabled, "Connect should wait for an address")
        fill(field, "http://127.0.0.1:9"); press(button("Connect"))
        see(text("connect"), "an error for an address with no server", within: 15)
        fill(field, server); press(button("Connect"))

        see(app.navigationBars["Eval Server"])
        press(button("sam"))
        XCTAssertEqual(app.textFields["Username"].value as? String, "sam", "Picking a person should fill in the name")
        let pw = see(app.secureTextFields["Password"]); pw.tap(); pw.typeText("wrong\n")
        see(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'password' OR label CONTAINS[c] 'sign'")).firstMatch, "an error for a wrong password")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "A wrong password must not sign in")
        pw.tap(); pw.typeText(XCUIKeyboardKey.delete.rawValue + "ok\n")
        see(app.tabBars.buttons["Home"], "the signed-in app")
        if app.buttons["Not Now"].waitForExistence(timeout: 8) { app.buttons["Not Now"].tap() }   // iOS offering to save the password

        tab("Settings"); press(button("Sign Out"))
        see(app.textFields["Username"], "the sign-in page after signing out")
        asked("POST Sessions/Logout")
        press(button("Change Server")); see(text("Welcome to Lumijelly"))
    }
}

final class HomeTests: EvalCase {
    func testBannerCardsAndMenu() {
        launch()
        press(starts("Night Train")); see(button("Resume"), "the movie opened from the banner"); back()
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS 'left'")).firstMatch)
        asked("PlaybackInfo.*\"StartTimeTicks\": 200000000"); closeVideo()
        see(text("Continue Watching"))
        reach(card("Plain Movie")).press(forDuration: 1.2)
        press(button("Mark as Watched")); asked("POST UserPlayedItems/mv-plain")
    }

    func testServerTroubleOffersRetry() {
        launch(flags: "failhome")
        see(text("Something went wrong"), within: 20)
        let before = log().count
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'try again' OR label CONTAINS[c] 'retry'")).firstMatch)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(log().count, before, "Try Again did nothing")
    }
}

final class LibraryTests: EvalCase {
    func testSortFilterAndMorePages() {
        launch(tab: "library"); press(button("Movies")); see(card("Night Train"))
        press(button("Sort and Filter")); press(button("Name")); asked("sortBy=SortName")
        press(button("Sort and Filter")); press(button("Unwatched Only")); asked("filters=IsUnplayed")
        gone(card("Seen Movie"), "a watched movie with Unwatched Only on")
        for _ in 0..<14 where !log().contains(where: { $0.contains("startIndex=60") }) { app.swipeUp(velocity: .fast) }
        asked("startIndex=60")
    }

    func testEmptyLibrarySaysSo() {
        launch(tab: "library"); press(button("Home Videos")); see(text("Nothing Here Yet"))
    }

    func testFavoritesFillUp() {
        launch(tab: "library"); press(button("Favorites")); see(text("No Favorites")); back()
        press(button("Movies")); press(card("Night Train")); press(button("Add to Favorites"))
        asked("POST UserFavoriteItems/mv-night"); see(button("Remove from Favorites")); back(); back()
        press(button("Favorites")); see(card("Night Train"))
    }

    func testLiveTVFromLibraryShowsChannels() {
        launch(tab: "library"); press(row("Live TV")); see(text("Four News")); see(app.navigationBars.buttons["BackButton"], "a way back to Library")
    }

    func testShuffleWholeMusicLibrary() {
        launch(tab: "library"); press(button("Music")); see(card("Wide Cover")); press(button("Shuffle")); asked("PlaybackInfo"); see(button("Pause"))
    }
}

final class DetailTests: EvalCase {
    func open(_ library: String, _ name: String) { launch(tab: "library"); press(button(library)); press(card(name)) }

    func testResumeCloseAndMarkWatched() {
        open("Movies", "Night Train")
        press(button("Resume")); asked("PlaybackInfo.*\"StartTimeTicks\": 200000000"); asked("POST Sessions/Playing "); closeVideo()
        asked("POST Sessions/Playing/Stopped")
        press(button("Mark as Watched")); asked("POST UserPlayedItems/mv-night")
        see(button("Mark as Unwatched")); see(button("Play"), "Play instead of Resume once watched")
        press(button("Mark as Unwatched")); asked("DELETE UserPlayedItems/mv-night")
    }

    func testSeasonsAndEpisodes() {
        open("Shows", "Harbor Lights")
        see(card("1. Low Tide")); press(button("Season 2")); press(card("2. Return Part 2")); asked("Items/ep-22/PlaybackInfo"); closeVideo()
    }

    func testCastLeadsToTheirMovies() {
        open("Movies", "Night Train")
        press(card("Ada Example")); see(app.navigationBars["Ada Example"]); press(card("Seen Movie")); see(button("Mark as Unwatched"))
    }

    func testLongDescriptionOpens() {
        open("Movies", "Night Train")
        let t = reach(text("A quiet harbour town")); let before = t.frame.height; t.tap(); Thread.sleep(forTimeInterval: 0.6)
        XCTAssertGreaterThan(t.frame.height, before, "Tapping the description should show all of it")
    }
}

final class MusicTests: EvalCase {
    func title(_ n: Int) -> XCUIElement { app.staticTexts["Tall Track \(n)"].firstMatch }

    /// Presses the song name in the mini player, left of its Next button.
    func openPlayer() {
        let next = see(button("Next Track"), "the mini player").frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: app.frame.width * 0.4, dy: next.midY)).tap()
    }

    func testAlbumMiniPlayerAndControls() {
        launch(tab: "library"); press(button("Music")); press(card("Tall Cover")); press(card("3, Tall Track 3"))
        asked("Items/tr-03/PlaybackInfo")
        see(button("Pause")).tap(); see(app.buttons.matching(NSPredicate(format: "label == 'Play'")).firstMatch)
        openPlayer()
        see(app.sliders["Position"], "the full player after tapping the mini player")
        press(button("Next Track")); asked("Items/tr-04/PlaybackInfo"); see(title(4))
        press(button("Previous Track")); see(title(3))
        let s = button("Shuffle"); s.tap(); XCTAssertEqual(s.value as? String, "On")
        let r = button("Repeat"); r.tap(); XCTAssertEqual(r.value as? String, "All"); r.tap(); XCTAssertEqual(r.value as? String, "One")
        app.sliders["Position"].adjust(toNormalizedSliderPosition: 0.5); Thread.sleep(forTimeInterval: 1)
        let at = app.sliders["Position"].value as? String ?? ""
        XCTAssertTrue(at.hasPrefix("0:2") || at.hasPrefix("0:3"), "Dragging to the middle of a minute-long song went to \(at)")
    }

    func testQueue() {
        launch(tab: "library"); press(button("Music")); press(card("Tall Cover")); press(card("9, Tall Track 9")); asked("Items/tr-09/PlaybackInfo")
        openPlayer()
        press(button("Show Queue"))
        let ten = see(starts("Tall Track 10"))
        ten.swipeLeft(); press(button("Remove")); gone(starts("Tall Track 10"), "a song removed from the queue")
        press(starts("Tall Track 11")); asked("Items/tr-11/PlaybackInfo")
    }

    func testAddToQueueFromMenu() {
        launch(tab: "library"); press(button("Music")); press(card("Tall Cover")); press(card("12, Tall Track 12")); asked("Items/tr-12/PlaybackInfo")
        let first = card("1, Tall Track 1"); for _ in 0..<4 where !first.isHittable { app.swipeDown() }
        first.press(forDuration: 1.2); press(button("Play Next")); settle(); see(button("Next Track")).tap(); asked("Items/tr-01/PlaybackInfo")
    }

    func testPlaybackFailureIsShown() {
        launch(tab: "library", flags: "failplay"); press(button("Music")); press(card("Wide Cover")); press(button("Play")); asked("PlaybackInfo")
        see(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] \"can't\" OR label CONTAINS[c] \"couldn't\" OR label CONTAINS[c] 'stream' OR label CONTAINS[c] 'failed' OR label CONTAINS[c] 'error'")).firstMatch,
            "any message when a song can't be played")
    }
}

final class LiveTVTests: EvalCase {
    func testPlayAndChangeChannel() {
        launch(tab: "livetv"); see(text("Evening News")); press(card("4.1"))
        asked("Items/ch-1/PlaybackInfo"); showControls(); press(button("Next channel")); asked("Items/ch-2/PlaybackInfo"); showControls(); press(button("Previous channel"))
        closeVideo(); asked("LiveStreams/Close"); see(card("4.1"))
    }

    func testSearchAndFavorites() {
        launch(tab: "livetv")
        reach(card("4.1")).swipeLeft(); press(button("Favorite")); asked("POST UserFavoriteItems/ch-1")
        press(button("Show favorites only")); gone(card("2.1"), "a channel that isn't a favorite"); see(card("4.1")); press(button("Show all channels"))
        let f = see(app.searchFields.firstMatch); f.tap(); f.typeText("late film"); see(card("20.1")); gone(card("2.1"), "a channel that doesn't match")
    }

    func testGuideSetup() {
        launch(tab: "livetv", flags: "noguide"); press(button("Set Up Guide"))
        let f = see(app.textFields.firstMatch)
        fill(f, "nonsense\n"); see(text("Enter a link that starts with"))
        fill(f, "http://bad.example/guide.xml\n"); see(text("couldn't read TV listings")); asked("DELETE LiveTv/ListingProviders")
        fill(f, "http://good.example/guide.xml\n"); see(text("1 of 4 channels have listings"))
        see(text("Guide updated"), within: 20)
        press(card("Four News")); press(card("Feed Channel 3")); asked("ChannelMappings"); see(text("2 of 4 channels have listings"))
        press(button("Remove Source")); press(app.buttons.matching(identifier: "Remove").firstMatch); gone(button("Remove Source"), "the removed source")
    }
}

final class SettingsTests: EvalCase {
    func testEqualizerQualityAndAddresses() {
        launch(tab: "settings")
        fill(app.textFields.firstMatch, "127.0.0.1:9"); press(button("Add")); see(text("Couldn't reach"), within: 20)
        app.swipeUp()
        press(button("Equalizer"))
        let sw = see(app.switches.firstMatch); let was = sw.value as? String
        sw.switches.firstMatch.exists ? sw.switches.firstMatch.tap() : sw.tap()
        XCTAssertNotEqual(sw.value as? String, was, "The equalizer switch did nothing")
        sw.switches.firstMatch.exists ? sw.switches.firstMatch.tap() : sw.tap(); back()
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Max quality'")).firstMatch); press(button("8 Mbps"))
        see(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Max quality' AND (label CONTAINS '8 Mbps' OR value CONTAINS '8 Mbps')")).firstMatch, "the chosen quality")
    }
}

final class SearchTests: EvalCase {
    func testFindsMoviesSongsAndPeople() {
        launch(tab: "search")
        let f = see(app.searchFields.firstMatch); fill(f, "night"); see(card("Night Train"))
        fill(f, "broken"); press(card("Broken")); asked("Items/tr-broken/PlaybackInfo")
        fill(f, "ada ex"); press(card("Ada Example")); see(app.navigationBars["Ada Example"])
    }
}
