import XCTest

/// Taps through every screen of Rizzio against a local test server (backend with RIZZIO_FAKE_AI=1).
/// CI starts the server on port 4000 before running these. Each test uses a fresh user.
final class RizzioUITests: XCTestCase {
    static let server = ProcessInfo.processInfo.environment["RIZZIO_UITEST_SERVER"] ?? "http://127.0.0.1:4000"
    static let token = "uitest-token"

    var app: XCUIApplication!
    var userId = ""

    override func setUp() {
        continueAfterFailure = false
        userId = "uitest-\(UUID().uuidString)"
        app = XCUIApplication()
        app.launchEnvironment = [
            "RIZZIO_UITEST_SERVER": Self.server,
            "RIZZIO_UITEST_TOKEN": Self.token,
            "RIZZIO_UITEST_USER": userId,
        ]
        app.launch()
    }

    // MARK: Helpers

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func text(containing s: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    func anyText(containing s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    /// Short, slow drags so the list can't fly past the element.
    func nudge(up: Bool) {
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        (up ? bottom : top).press(forDuration: 0.05, thenDragTo: up ? top : bottom)
    }

    /// Scrolls the current list until the element can be tapped:
    /// jump to the top first, then move down in small steps so nothing gets skipped.
    @discardableResult
    func reveal(_ el: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        dismissKeyboard()
        var tries = 0
        if !(el.exists && el.isHittable) {
            for _ in 0..<6 { app.swipeDown(velocity: .fast) }
        }
        // Long lists (Persona) need more steps; after the first stretch, take bigger swipes.
        while !(el.exists && el.isHittable) && tries < 80 {
            if tries < 30 { nudge(up: true) } else { app.swipeUp(velocity: .slow) }
            tries += 1
        }
        // Barely on screen (right above the tab bar or under the nav bar) can't be tapped reliably: center it.
        if el.exists {
            let height = app.frame.height
            if el.frame.midY > height * 0.72 { nudge(up: true) }
            else if el.frame.midY < height * 0.2 { nudge(up: false) }
        }
        XCTAssertTrue(el.exists && el.isHittable, "Couldn't find \(el)", file: file, line: line)
        return el
    }

    func dismissKeyboard() {
        let done = app.buttons["keyboardDone"]
        if app.keyboards.count > 0, done.exists { done.tap() }
    }

    /// Flips a switch by tapping the switch itself (tapping its label does nothing on iOS).
    func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    func lowercaseSwitch() -> XCUIElement { element("toggle.lowercase") }

    /// Saves a screenshot for the QA report (and attaches it to the test result).
    func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["RIZZIO_SNAP_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func tab(_ name: String) {
        app.tabBars.buttons[name].tap()
    }

    func waitFor(_ el: XCUIElement, _ seconds: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el.waitForExistence(timeout: seconds), "Never appeared: \(el)", file: file, line: line)
    }

    func assertNoConnectionErrors() {
        XCTAssertFalse(text(containing: "Network problem").exists, "Connection error shown")
        XCTAssertFalse(text(containing: "Unauthorized").exists, "Token rejected")
        XCTAssertFalse(text(containing: "add your server URL").exists, "App thinks it isn't configured")
    }

    /// Opens a row on the You tab (Persona, Teach Rizzio, AI, Back Tap & server...).
    func openYou(_ id: String) {
        tab("You")
        let row = element(id)
        waitFor(row)
        reveal(row).tap()
    }

    func goBack() {
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Creates a saved suggestion for this user, like the Action Button would. Returns the server's answer.
    @discardableResult
    func seedGeneration() throws -> [String: Any] {
        var req = URLRequest(url: URL(string: Self.server + "/v1/replies")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        req.setValue(userId, forHTTPHeaderField: "X-Rizzio-User")
        req.httpBody = #"{"mode":"auto","text":"Prompt: Typical Sunday"}"#.data(using: .utf8)
        let done = expectation(description: "seed")
        var status = 0
        var body: [String: Any] = [:]
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            body = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 15)
        XCTAssertEqual(status, 200, "Couldn't seed a suggestion on the test server")
        return body
    }

    /// The seeded suggestion as the app's latest set (as if from a Back Tap two minutes ago), with two sides
    /// on their take and replies already written for one of them.
    func batchJSON(_ generation: [String: Any]) -> String {
        let id = generation["generationId"] as? String ?? ""
        let replies = (generation["replies"] as? [[String: Any]] ?? []).map {
            ["text": $0["text"] as? String ?? "", "angle": $0["angle"] as? String ?? ""]
        }
        let sideReplies = ["Naps are a lifestyle", "Sundays are for naps, obviously", "Pro nap, and proud"].map { ["text": $0, "angle": "agree"] }
        let batch: [String: Any] = [
            "generationId": id,
            "context": generation["context"] as? String ?? "Prompt: Typical Sunday",
            "replies": replies,
            "mode": "auto",
            "createdAt": Date().addingTimeInterval(-120).timeIntervalSinceReferenceDate,
            "hasScreenshot": false,
            "sourceText": "Prompt: Typical Sunday",
            "sideTopic": "naps",
            "sideOptions": [["label": "Defend naps", "how": "agree"], ["label": "Tease the naps", "how": "tease"]],
            "bySide": ["Defend naps": ["generationId": id, "replies": sideReplies]],
        ]
        let data = try! JSONSerialization.data(withJSONObject: batch)
        return String(data: data, encoding: .utf8)!
    }

    /// Relaunches the app with the seeded suggestion as its latest set of replies.
    func launchWithBatch(_ generation: [String: Any], appearance: String = "light") {
        app.terminate()
        app.launchEnvironment["RIZZIO_UITEST_BATCH"] = batchJSON(generation)
        app.launchEnvironment["RIZZIO_UITEST_APPEARANCE"] = appearance
        app.launch()
    }

    /// Rates a (fake) profile on the test server, so the Profile tab has a review to show.
    func seedProfileReview() throws {
        var req = URLRequest(url: URL(string: Self.server + "/v1/profile/review")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        req.setValue(userId, forHTTPHeaderField: "X-Rizzio-User")
        req.httpBody = #"{"images":[{"data":"ZmFrZQ==","mediaType":"image/jpeg"}],"goal":"matches"}"#.data(using: .utf8)
        let done = expectation(description: "seed review")
        var status = 0
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 15)
        XCTAssertEqual(status, 200, "Couldn't seed a profile review on the test server")
    }

    // MARK: Tests

    func test1_SetupSavesServer() {
        openYou("you.setup")
        waitFor(element("setup.headline"))
        waitFor(text(containing: "Everything's working"))
        assertNoConnectionErrors()
        snap("01-setup")

        // Picking who writes the replies.
        let plus = reveal(element("engine.premiumPlus"))
        plus.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: plus)
        waitForExpectations(timeout: 5)
        reveal(element("engine.premium")).tap()

        reveal(element("setup.server")).tap()
        waitFor(element("serverURL"))
        XCTAssertEqual(element("serverURL").value as? String, Self.server)
        reveal(app.buttons["Save"]).tap()
        waitFor(app.buttons["Saved ✓"], 5)
        goBack()

        // Setup guide sections are all there.
        reveal(element("setup.guide")).tap()
        reveal(text(containing: "Turn on the keyboard"))
        reveal(text(containing: "Make the Shortcut"))
        reveal(text(containing: "Put it on a button"))
        snap("01-setup-guide")
    }

    func test2_PersonaPresetsTogglesAndSave() {
        executionTimeAllowance = 900 // the longest test: it scrolls the whole Persona form several times
        openYou("you.persona")
        waitFor(text(containing: "YOUR STYLE"))
        assertNoConnectionErrors()
        snap("02-persona")
        let save = app.navigationBars.buttons["Save"]
        XCTAssertFalse(save.isEnabled, "Save should be off before any change")

        // Every preset applies.
        for preset in ["Smooth", "Golden retriever", "Dry wit", "Hopeless romantic", "Chaos", "Chill"] {
            let button = app.buttons[preset]
            if !button.isHittable { app.scrollViews.firstMatch.swipeLeft() }
            waitFor(button, 5)
            button.tap()
        }
        XCTAssertTrue(save.isEnabled, "A preset should make Save available")

        // Sliders move.
        let flirty = app.sliders.firstMatch
        reveal(flirty).adjust(toNormalizedSliderPosition: 0.9)

        // Toggles flip.
        let lowercase = lowercaseSwitch()
        reveal(lowercase)
        let before = lowercase.value as? String
        flip(lowercase)
        XCTAssertNotEqual(lowercase.value as? String, before)

        // Emoji on/off switch flips and greys out the Emoji slider.
        let emoji = reveal(element("toggle.emoji"))
        let emojiBefore = emoji.value as? String
        flip(emoji)
        XCTAssertNotEqual(emoji.value as? String, emojiBefore)
        waitFor(text(containing: "Off: replies are words only"), 5)

        // Never-mention text.
        let avoid = reveal(element("avoid"))
        avoid.tap()
        avoid.typeText("politics")

        save.tap()
        let saved = NSPredicate(format: "isEnabled == false")
        expectation(for: saved, evaluatedWith: save)
        waitForExpectations(timeout: 15)
        assertNoConnectionErrors()

        // Reset to defaults makes it editable again.
        reveal(app.buttons["Reset to defaults"]).tap()
        XCTAssertTrue(save.isEnabled)
    }

    /// Saves a persona with "all lowercase" on, straight to the server (the switch itself is tested in test2).
    func saveLowercasePersona() {
        var req = URLRequest(url: URL(string: Self.server + "/v1/me/persona")!)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        req.setValue(userId, forHTTPHeaderField: "X-Rizzio-User")
        req.httpBody = #"{"persona":{"toggles":{"lowercase":true}}}"#.data(using: .utf8)
        let done = expectation(description: "persona")
        URLSession.shared.dataTask(with: req) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 15)
    }

    /// Test drive writes replies from a sample and from your own text.
    /// (That unsaved slider changes reach Test drive is covered by the live server QA.)
    func test3_TestDriveSampleAndCustom() {
        openYou("you.persona")
        waitFor(text(containing: "YOUR STYLE"))
        reveal(app.buttons["Test drive these settings"]).tap()
        app.buttons.matching(identifier: "Write replies").firstMatch.tap()
        waitFor(text(containing: "Fake reply 1"))
        snap("03-test-drive")
        reveal(text(containing: "Fake reply 5")) // all 5 replies are there (5th is below the fold)

        // Tap a reply to copy it.
        reveal(text(containing: "Fake reply 2")).tap()
        waitFor(anyText(containing: "Copied"), 3)

        // Custom prompt.
        let custom = reveal(element("customPrompt"))
        custom.tap()
        custom.typeText("Prompt: I'm weirdly good at\nAnswer: parallel parking")
        reveal(app.buttons.matching(identifier: "Write replies").element(boundBy: 1)).tap()
        waitFor(text(containing: "Fake reply 1"))
        assertNoConnectionErrors()
    }

    func test4_AutoTuneLearnsFromPastedTextsAndApplies() {
        openYou("you.persona")
        waitFor(text(containing: "YOUR STYLE"))
        reveal(app.buttons["Match how I actually text"]).tap()

        // Nothing learned yet: explains instead of failing silently.
        waitFor(text(containing: "Upload some of your chats"))

        let paste = element("autotunePaste")
        waitFor(paste)
        paste.tap()
        paste.typeText("lmao no\nok but tacos tho")
        app.buttons["Add these messages"].tap()
        waitFor(text(containing: "Added 2 messages"))
        waitFor(text(containing: "never uses emoji"))
        snap("04-auto-tune")

        app.buttons["Apply these"].tap()
        let save = app.navigationBars.buttons["Save"]
        waitFor(save)
        XCTAssertTrue(save.isEnabled, "Applying auto-tune should change the sliders")
        save.tap()
        expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: save)
        waitForExpectations(timeout: 15)
    }

    func test5_TrainSaveRelearnAndForget() {
        openYou("you.train")
        waitFor(text(containing: "Style match"))
        assertNoConnectionErrors()

        let examples = reveal(element("examples"))
        examples.tap()
        examples.typeText("bet\nnah ur wild for that")
        reveal(app.buttons["Save messages"]).tap()
        waitFor(anyText(containing: "Saved 2 messages"))
        snap("05-train-saved")

        let about = reveal(element("aboutMe"))
        about.tap()
        about.typeText("27, NYC, climbing")
        reveal(app.buttons["Save"]).tap()
        waitFor(anyText(containing: "Rizzio updated your texting style"))

        reveal(app.buttons["Re-learn now"]).tap()
        waitFor(anyText(containing: "Updated how Rizzio thinks you text"))
        reveal(text(containing: "test profile built from"))
        snap("06-train-profile")

        reveal(app.buttons["Forget everything learned"]).tap()
        app.buttons["Forget"].firstMatch.tap()
        waitFor(anyText(containing: "Rizzio forgot what it learned"))

        // Back on You, the checklist knows About you is done.
        goBack()
        waitFor(element("you.about"))
        expectation(for: NSPredicate(format: "value == 'Done'"), evaluatedWith: element("you.about"))
        waitForExpectations(timeout: 15)
    }

    func test6_ChatsMarkWhatYouSent() throws {
        try seedGeneration()
        tab("Chats")
        let row = text(containing: "Typical Sunday")
        waitFor(row)
        waitFor(element("status.notsent"))
        element("filter.sent").tap()
        waitFor(text(containing: "Nothing sent yet"), 5)
        element("filter.all").tap()
        waitFor(row, 5)
        row.tap()

        reveal(text(containing: "Fake reply 2")).tap()
        reveal(element("sentText"))
        XCTAssertFalse(element("outcome.match").exists, "No match or reply marking: just which one you sent")
        reveal(app.buttons["Save"]).tap()
        waitFor(app.buttons["Saved ✓"], 10)
        snap("07-chat-detail")

        // Back in the list, it shows as sent, and the filters find it.
        goBack()
        waitFor(element("status.sent"))
        snap("08-chats")
        element("filter.sent").tap()
        waitFor(text(containing: "Typical Sunday"), 5)
        element("filter.notSent").tap()
        waitFor(text(containing: "Every set is marked as sent"), 5)
        element("filter.all").tap()
    }

    func test7_AllTabsLoadWithoutErrors() {
        for name in ["Home", "Chats", "Profile", "You"] {
            tab(name)
            sleep(2)
            assertNoConnectionErrors()
        }
        openYou("you.setup")
        sleep(2)
        assertNoConnectionErrors()
    }

    func test9_ProfileReviewShowsAndCopies() throws {
        tab("Profile")
        waitFor(element("rateProfile"))
        XCTAssertFalse(element("rateProfile").isEnabled, "Needs screenshots first")
        assertNoConnectionErrors()

        try seedProfileReview()
        app.terminate()
        app.launch()
        tab("Profile")
        waitFor(anyText(containing: "lead photo hides your eyes"))
        snap("09-profile-score")
        reveal(anyText(containing: "Move the rooftop photo"))
        reveal(anyText(containing: "Fake option one")).tap()
        waitFor(anyText(containing: "Copied"), 5)
        reveal(anyText(containing: "only if true"))
        snap("09-profile-prompts")
        reveal(element("profileAnswers"))
    }

    /// Home shows the last Back Tap; the Replies screen switches sides, copies a pick, and Home shows it as sent.
    func test10_HomeRepliesAndSent() throws {
        let generation = try seedGeneration()
        launchWithBatch(generation)
        tab("Home")
        waitFor(element("home.lastCard"))
        waitFor(anyText(containing: "Typical Sunday"))
        assertNoConnectionErrors()
        snap("10-home")

        waitFor(element("home.pick"))
        element("home.pick").tap()
        waitFor(text(containing: "Fake reply 1"))
        snap("10-replies")

        // Replies for each side were written with the first set, so switching is instant.
        app.buttons["Defend naps"].tap()
        waitFor(text(containing: "Naps are a lifestyle"), 5)
        app.buttons["Rizzio decides"].tap()
        waitFor(text(containing: "Fake reply 2"), 5)

        // Different angle writes a new set for the same message.
        element("replies.redo").tap()
        sleep(2)
        waitFor(text(containing: "Fake reply 2"), 15)

        text(containing: "Fake reply 2").tap()
        // The toast can come and go before a slow simulator looks. The mark on the reply itself stays.
        waitFor(anyText(containing: "Copied"), 10)
        snap("10-replies-copied")
        element("replies.close").tap()

        // Home now shows what you sent, marked as sent (no match or reply buttons).
        waitFor(element("home.sent"), 15)
        waitFor(anyText(containing: "You sent this"), 5)
        XCTAssertFalse(element("home.outcome.match").exists)
        snap("10-home-marked")
    }

    /// First run: connect, who you're texting as, Back Tap.
    func test11_Onboarding() {
        app.terminate()
        app.launchEnvironment["RIZZIO_UITEST_ONBOARDING"] = "1"
        app.launch()
        waitFor(text(containing: "Replies that sound like you"))
        snap("11-onboarding-1")
        element("onboarding.next").tap()

        waitFor(text(containing: "Who are you texting as?"))
        element("onboarding.man").tap()
        element("onboarding.women").tap()
        snap("11-onboarding-2")
        element("onboarding.next").tap()

        waitFor(text(containing: "Put Rizzio on Back Tap"))
        snap("11-onboarding-3")
        element("onboarding.next").tap()

        waitFor(app.tabBars.buttons["Home"])
        tab("You")
        waitFor(anyText(containing: "Man · messaging women"))
    }

    /// Screenshots of every main screen in light and dark mode, for design review.
    func test8_LightAndDarkScreens() throws {
        let generation = try seedGeneration()
        for mode in ["light", "dark"] {
            launchWithBatch(generation, appearance: mode)

            tab("Home")
            waitFor(element("home.lastCard"))
            snap("\(mode)-1-home")
            element("home.allReplies").tap()
            waitFor(text(containing: "Fake reply 1"))
            snap("\(mode)-2-replies")
            element("replies.close").tap()

            tab("Chats")
            waitFor(text(containing: "Typical Sunday"))
            snap("\(mode)-3-chats")

            tab("You")
            waitFor(element("you.setup"))
            sleep(1)
            snap("\(mode)-4-you")

            reveal(element("you.setup")).tap()
            waitFor(element("setup.headline"))
            sleep(1)
            snap("\(mode)-5-setup")
            goBack()

            reveal(element("you.persona")).tap()
            waitFor(text(containing: "YOUR STYLE"))
            snap("\(mode)-6-persona")
            goBack()

            reveal(element("you.train")).tap()
            waitFor(text(containing: "Style match"))
            snap("\(mode)-7-train")
            goBack()
            assertNoConnectionErrors()
        }
    }
}
