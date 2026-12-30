import XCTest
import Vision

/// Base for every eval test: launches the app against the pretend server
/// (evals/ios/mock_server.py) and audits screens for problems a person would see.
class EvalCase: XCTestCase {
    static let host = "http://127.0.0.1:8899"
    let app = XCUIApplication()
    private(set) var session = ""
    private var flags = "-"

    /// Overridden by the layout classes to repeat the same screens in another setup.
    var config: String { "normal" }
    var textSize: String { "UICTContentSizeCategoryL" }
    var landscape: Bool { false }

    override func setUp() {
        continueAfterFailure = false
        session = UUID().uuidString.prefix(8).lowercased()
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
    }

    override func tearDown() {
        if testRun?.failureCount ?? 0 > 0, let jpg = picture().jpegData(compressionQuality: 0.5) {
            let body: [String: Any] = ["config": "failure", "screen": name, "problems": [String](), "png": jpg.base64EncodedString(), "tree": app.debugDescription, "log": log()]
            Self.http("\(Self.host)/_report", post: try? JSONSerialization.data(withJSONObject: body))
        }
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    var server: String { "\(Self.host)/\(session)/\(flags)" }

    /// `signedIn: false` starts at the welcome screen with nothing remembered.
    func launch(tab: String = "home", flags: String = "-", signedIn: Bool = true, env: [String: String] = [:]) {
        self.flags = flags
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", textSize, "-jf.session", "", "-jf.lastServer", ""]
        app.launchEnvironment = ["JF_MUTE": "1", "JF_TAB": tab].merging(signedIn ? ["JF_SERVER": server, "JF_USER": "sam"] : [:]) { a, _ in a }.merging(env) { $1 }
        app.launch()
        if signedIn {
            see(app.tabBars.buttons["Home"], "the signed-in app", within: 30)
            if env["JF_AUTOPLAY"] == nil, env["JF_LIVETV"] == nil { settle() }   // presses are lost while pages slide in
        }
    }

    // MARK: Finding and pressing

    @discardableResult
    func see(_ e: XCUIElement, _ what: String? = nil, within t: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(e.waitForExistence(timeout: t), "Never appeared: \(what ?? e.description)", file: file, line: line)
        return e
    }

    func gone(_ e: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForNonExistence(timeout: 8), "Should have gone away: \(what)", file: file, line: line)
    }

    /// Scrolls down until the element can be pressed.
    @discardableResult
    func reach(_ e: XCUIElement, swipes: Int = 12, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        _ = e.waitForExistence(timeout: 6)
        let bottom = { [app] in let bar = app.tabBars.firstMatch; return bar.exists ? bar.frame.minY : app.frame.maxY }
        for _ in 0..<swipes where !(e.exists && e.isHittable && e.frame.midY < bottom()) {
            let from = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.65)), to = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(e.exists && e.isHittable, "Can't be reached or pressed: \(e.description)", file: file, line: line)
        return e
    }

    func press(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        reach(e, file: file, line: line)
        var last = CGRect.null
        for _ in 0..<10 where e.exists && e.frame != last { last = e.frame; Thread.sleep(forTimeInterval: 0.15) }   // still sliding in
        e.tap()
    }

    func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }
    /// Cards combine badge, title and subtitle into one label ("5, Harbor Lights, 2015"), so match the start of a part.
    func card(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label CONTAINS %@", start, ", " + start)).firstMatch }
    /// Only buttons whose whole label starts this way.
    func starts(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", s)).firstMatch }
    /// A row in the Library list; "Live TV" is also the name of a tab.
    func row(_ name: String) -> XCUIElement { app.collectionViews.buttons[name].firstMatch }
    func text(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    func tab(_ name: String) {
        // Scrolling down shrinks the bar to the current tab; pressing that opens it again.
        let t = app.tabBars.buttons[name]
        for _ in 0..<4 where !(t.exists && t.isSelected) {
            if t.exists { t.tap() } else { app.tabBars.buttons.firstMatch.tap() }
            settle()
        }
        XCTAssertTrue(t.exists && t.isSelected, "Couldn't open the \(name) tab")
    }

    /// Replaces what's in a text field.
    func fill(_ f: XCUIElement, _ s: String) {
        reach(f)
        for _ in 0..<3 where !app.keyboards.firstMatch.exists { f.coordinate(withNormalizedOffset: .init(dx: 0.95, dy: 0.5)).tap(); _ = app.keyboards.firstMatch.waitForExistence(timeout: 2) }
        f.coordinate(withNormalizedOffset: .init(dx: 0.95, dy: 0.5)).tap()
        let old = f.value as? String ?? ""
        if old != f.placeholderValue { f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        f.typeText(s)
    }
    func back() { app.navigationBars.buttons["BackButton"].firstMatch.tap(); settle() }

    // MARK: Video

    /// Apple's controls fade after three seconds of playing but stay while paused,
    /// so reveal them and press the middle (Pause) in one go.
    func showControls() {
        let at = { (y: CGFloat) in self.app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: y)) }
        for _ in 0..<5 where !(app.buttons["Close"].firstMatch.exists && app.buttons["Play"].firstMatch.exists) {
            let edge = at(0.72), middle = at(0.5)
            edge.tap(); middle.tap()
            if app.buttons["Play"].firstMatch.waitForExistence(timeout: 2) { break }
            Thread.sleep(forTimeInterval: 3)   // let them fade before trying again
        }
        see(button("Close"), "the player's close button")
    }

    func closeVideo() { showControls(); button("Close").tap(); gone(button("Close"), "the video player"); settle() }

    // MARK: What the server was asked to do

    func log() -> [String] {
        guard let d = Self.http("\(server)/_log"), let l = try? JSONDecoder().decode([String].self, from: d) else { return [] }
        return l
    }

    func asked(_ pattern: String, within t: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(t)
        repeat {
            if log().contains(where: { $0.range(of: pattern, options: .regularExpression) != nil }) { return }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < end
        XCTFail("The app never asked the server for: \(pattern)", file: file, line: line)
    }

    @discardableResult
    static func http(_ url: String, post: Data? = nil) -> Data? {
        var r = URLRequest(url: URL(string: url)!, timeoutInterval: 10)
        if let post { r.httpMethod = "POST"; r.httpBody = post }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: Data?
        URLSession.shared.dataTask(with: r) { d, _, _ in out = d; done.signal() }.resume()
        done.wait()
        return out
    }

    // MARK: The audit

    /// Button words that must always be readable in full.
    static let controls: Set<String> = ["Play", "Resume", "Shuffle", "Connect", "Sign In", "Change Server", "Sign Out", "Add", "Add Source",
                                        "Set Up Guide", "Equalizer", "Privacy Policy", "Support", "Season 1", "Season 2", "Try Again"]

    /// Checks the screen as it looks now, saves a picture and its problems for the report, and fails on any problem.
    /// `scroll` also checks further down the page.
    func audit(_ screen: String, scroll: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        record(screen, scroll: scroll, file: file, line: line)
    }

    /// Without waiting for the picture to hold still: for playing video, whose controls soon hide.
    func auditNow(_ screen: String, file: StaticString = #filePath, line: UInt = #line) { record(screen, scroll: false, file: file, line: line) }

    private func record(_ screen: String, scroll: Bool, file: StaticString, line: UInt) {
        let shot = picture()
        var problems = look()
        if scroll {
            app.swipeUp(); settle()
            problems += look()
        }
        var seen = Set<String>()
        problems = problems.filter { seen.insert($0).inserted }
        let small = shot.jpegData(compressionQuality: 0.5) ?? Data()
        let body: [String: Any] = ["config": config, "screen": screen, "problems": problems, "png": small.base64EncodedString()]
        Self.http("\(Self.host)/_report", post: try? JSONSerialization.data(withJSONObject: body))
        let keep = continueAfterFailure
        continueAfterFailure = true   // report every problem and carry on to the next screen
        for p in problems { XCTFail("[\(config)] \(screen): \(p)", file: file, line: line) }
        continueAfterFailure = keep
    }

    /// The whole screen, turned the way it's being held.
    private func picture() -> UIImage {
        let i = XCUIScreen.main.screenshot().image
        guard landscape, let cg = i.cgImage, cg.height > cg.width else { return i }
        let turned = UIImage(cgImage: cg, scale: i.scale, orientation: .left)
        return UIGraphicsImageRenderer(size: turned.size).image { _ in turned.draw(at: .zero) }
    }

    /// Waits for spinners to go and for two pictures in a row to match.
    func settle() {
        _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 6)
        var last = Data()
        for _ in 0..<8 {
            let now = app.screenshot().pngRepresentation
            if now == last { return }
            last = now
            Thread.sleep(forTimeInterval: 0.35)
        }
    }

    private struct Found { let type: XCUIElement.ElementType; let label: String; let frame: CGRect; let scroller: Int; let chrome: Bool; let path: [Int] }

    private func look() -> [String] {
        guard let root = try? app.snapshot() else { return ["The app stopped responding"] }
        let win = root.frame
        let keys = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : .infinity   // Apple's, with its loose Emoji and Dictate buttons
        var found: [Found] = [], content = 0, count = 0

        // `shelf`: inside a sideways-scrolling row, where going past the edge is normal.
        func walk(_ n: any XCUIElementSnapshot, shelf: Bool, chrome: Bool, scroller: Int, path: [Int]) {
            count += 1
            let path = path + [count]
            let scroller = [.scrollView, .collectionView, .table, .tabBar, .navigationBar].contains(n.elementType) ? count : scroller
            let sideways = [.scrollView, .collectionView].contains(n.elementType) && n.frame.height < win.height * 0.6 && n.frame.width >= win.width * 0.7
            let shelf = shelf || sideways
            if [.keyboard, .statusBar].contains(n.elementType) || !n.frame.isEmpty && n.identifier == "UIKeyboardLayoutStar Preview" { return }   // Apple's
            let chrome = chrome || [.navigationBar, .tabBar].contains(n.elementType)
            let kinds: Set<XCUIElement.ElementType> = [.staticText, .button, .slider, .textField, .secureTextField, .searchField, .switch]
            if kinds.contains(n.elementType), !n.frame.isEmpty, n.frame.intersects(win), n.frame.midY < keys, !["Emoji", "Dictate"].contains(n.label), n.elementType != .staticText || !n.label.isEmpty {
                if !chrome { content += 1 }
                if !shelf { found.append(Found(type: n.elementType, label: n.label, frame: n.frame, scroller: scroller, chrome: chrome, path: path)) }
            }
            for c in n.children { walk(c, shelf: shelf, chrome: chrome, scroller: scroller, path: path) }
        }
        walk(root, shelf: false, chrome: false, scroller: 0, path: [])

        var out: [String] = []
        if content == 0 { out.append("Blank page: nothing but the navigation is showing") }
        for f in found where f.frame.minX < win.minX - 1 || f.frame.maxX > win.maxX + 1 {
            out.append("Runs off the side of the screen: \"\(f.label)\" (\(Int(f.frame.minX)) to \(Int(f.frame.maxX)) of \(Int(win.width)))")
        }
        for f in found where f.type == .button && f.label.isEmpty && !f.chrome { out.append("A button has no name for VoiceOver at \(f.frame.integral)") }

        // Two controls on top of each other. Content sliding under a bar is normal, so only compare within one layer.
        let press = found.filter { $0.type != .staticText && !$0.chrome }
        for (i, a) in press.enumerated() {
            for b in press[(i + 1)...] where a.scroller == b.scroller && !b.path.contains(a.path.last!) && !a.path.contains(b.path.last!) {
                let o = a.frame.intersection(b.frame)
                if !o.isNull, o.width > 3, o.height > 3 { out.append("Controls overlap: \"\(a.label)\" and \"\(b.label)\"") }
            }
        }

        // Read the picture like a person would: is each control's word there, whole, on one line?
        let bar = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame : .null
        let nav = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : win.minY
        let safe = CGRect(x: win.minX, y: max(nav, win.minY + 50), width: win.width, height: 0).union(.init(x: win.minX, y: bar.isNull ? win.maxY - 20 : bar.minY - 8, width: win.width, height: 0))
        let todo = found.filter { ($0.type == .button || $0.type == .staticText) && safe.contains($0.frame.insetBy(dx: 0, dy: 2)) && Self.controls.contains($0.label)
            && !(["Play", "Shuffle"].contains($0.label) && $0.frame.width < max(70, $0.frame.height * 1.3)) }   // those are icons
        guard let cg = picture().cgImage else { return out }
        let k = CGFloat(cg.width) / win.width
        // Any word split over two lines: a line of the picture ends in a hyphen that the text doesn't have.
        for (line, box) in Self.lines(cg) where line.count > 2 && line.hasSuffix("-") {
            let at = CGPoint(x: box.midX * win.width, y: (1 - box.midY) * win.height), start = Self.squash(String(line.split(separator: " ").last ?? ""))
            if let f = found.first(where: { $0.frame.contains(at) && !$0.label.contains("-") && Self.squash($0.label).contains(start) }) {
                out.append("A word is broken over two lines: \"\(f.label)\" shows \"\(line)\"")
            }
        }
        for f in todo {
            let r = f.frame.insetBy(dx: -4, dy: -4).applying(.init(scaleX: k, y: k))
            guard let crop = cg.cropping(to: r) else { continue }
            let lines = Self.read(crop)
            // Two words may sit on two lines; one word may not.
            let words = f.label.split(separator: " ").map { Self.squash(String($0)) }
            if !words.allSatisfy({ w in lines.contains { Self.squash($0).contains(w) } }) {
                out.append("Button word is cut off, broken or unreadable: \"\(f.label)\" looks like \"\(lines.joined(separator: " / "))\"")
            }
        }
        return out
    }

    private static func squash(_ s: String) -> String {
        s.lowercased().filter(\.isLetter).replacingOccurrences(of: "i", with: "l")   // I and l look alike
    }

    private static func read(_ image: CGImage) -> [String] { lines(image).map(\.0) }

    /// Lines of text with where they are (0 to 1, from the bottom left).
    private static func lines(_ image: CGImage) -> [(String, CGRect)] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([r])
        return (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
    }
}
