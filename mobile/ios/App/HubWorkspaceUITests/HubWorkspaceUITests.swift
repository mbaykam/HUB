import CoreGraphics
import XCTest

final class HubWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// A failed test leaves a picture of where it stopped.
    @MainActor
    override func tearDown() async throws {
        if (testRun?.failureCount ?? 0) > 0 { capture("Failed here") }
        // A test that stopped sideways must not turn the next one.
        XCUIDevice.shared.orientation = .portrait
    }

    /// Home is tiles; a tile opens its panel, a long press its options.
    @MainActor
    func testHomeTilesPanelsAndMenus() throws {
        let app = readFixtureApp()
        let stocks = app.buttons["hub.tile.stocks"]
        XCTAssertTrue(stocks.waitForExistence(timeout: 20))
        XCTAssertEqual(app.webViews.count, 0)
        for tile in ["coming", "usage", "work"] { XCTAssertTrue(app.buttons["hub.tile.\(tile)"].waitForExistence(timeout: 5), tile) }
        for tile in ["pc", "steps", "notes"] { XCTAssertFalse(app.buttons["hub.tile.\(tile)"].exists, "\(tile) waits in the menu") }
        for tab in ["home", "pc", "assistant", "data", "brain"] { XCTAssertTrue(app.buttons["hub.tab.\(tab)"].exists, tab) }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "hub.tile.usage", "86 percent")).firstMatch
            .waitForExistence(timeout: 8), "The usage tile shows Claude's fullest limit")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "BIST 100")).firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        capture("Home")
        app.swipeUp()
        sleep(1)
        capture("Home lower tiles")
        app.swipeDown()

        app.buttons["Workspace tools"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        capture("Workspace tools")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75)).tap()
        XCTAssertTrue(waitUntilHittable(stocks, timeout: 8))

        stocks.tap()
        XCTAssertTrue(app.textFields["hub.markets.search"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Stocks panel")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tile.work"], timeout: 5))
        app.buttons["hub.tile.work"].tap()
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Work panel")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tile.usage"], timeout: 5))
        app.buttons["hub.tile.usage"].tap()
        XCTAssertTrue(app.navigationBars["Usage limits"].waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(waitUntilHittable(stocks, timeout: 5))
        // A hold that starts while the page before it still slides away counts as a tap.
        sleep(1)
        stocks.press(forDuration: 2)
        XCTAssertTrue(app.buttons["Hide from Home"].waitForExistence(timeout: 15), "A long press shows the tile's options")
        capture("Tile options")
        app.buttons["Hide from Home"].tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: stocks)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed, "A hidden tile leaves Home")
        sleep(1)
        capture("Home without Stocks")
    }

    /// Holds something until its options show. The first hold can be lost while
    /// a slow Mac still moves the page before it.
    @MainActor
    private func hold(_ element: XCUIElement, for option: XCUIElement) -> Bool {
        element.press(forDuration: 2)
        if option.waitForExistence(timeout: 15) { return true }
        guard element.exists, element.isHittable else { return false }
        element.press(forDuration: 2)
        return option.waitForExistence(timeout: 15)
    }

    // On these Macs every tap in an open menu takes a minute, so sizes and
    // limits each have a test of their own.
    /// A larger tile shows more.
    @MainActor
    func testTilesGrow() {
        let app = readFixtureApp()
        let stocks = app.buttons["hub.tile.stocks"]
        XCTAssertTrue(stocks.waitForExistence(timeout: 20))
        let before = stocks.frame.width
        sleep(1)
        XCTAssertTrue(hold(stocks, for: app.buttons["Size"]))
        app.buttons["Size"].tap()
        XCTAssertTrue(app.buttons["Large"].waitForExistence(timeout: 8))
        capture("Tile sizes")
        app.buttons["Large"].tap()
        sleep(2)
        XCTAssertGreaterThan(stocks.frame.width, before * 1.5, "A large tile takes the whole row")
        capture("Home with a large tile")
    }

    /// The Usage tile shows the limits you choose.
    @MainActor
    func testLimitsAreChosen() {
        let app = readFixtureApp()
        let usage = app.buttons["hub.tile.usage"]
        XCTAssertTrue(usage.waitForExistence(timeout: 20))
        if !waitUntilHittable(usage, timeout: 3) { app.swipeUp() }
        sleep(1)
        XCTAssertTrue(hold(usage, for: app.buttons["Choose limits"]))
        app.buttons["Choose limits"].tap()
        let fiveHours = app.switches["hub.usage.choose.claude:five_hour"]
        XCTAssertTrue(fiveHours.waitForExistence(timeout: 10))
        // The switch itself is at the end of the row.
        let knob = fiveHours.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        knob.tap()
        sleep(1)
        // An overloaded Mac can lose one tap; a switch that does not work fails this too.
        if fiveHours.value as? String != "1" { print("SECOND TAP on the limit switch"); knob.tap(); sleep(2) }
        XCTAssertEqual(fiveHours.value as? String, "1", "The switch turns on")
        capture("Choosing limits")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "hub.tile.usage", "34 percent")).firstMatch
            .waitForExistence(timeout: 8), "The tile shows the chosen limit")
        capture("Usage with a chosen limit")
        usage.press(forDuration: 2)
        XCTAssertTrue(app.buttons["Choose limits"].waitForExistence(timeout: 15))
        app.buttons["Choose limits"].tap()
        XCTAssertTrue(app.buttons["Let the tile choose"].waitForExistence(timeout: 10))
        app.buttons["Let the tile choose"].tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "hub.tile.usage", "86 percent")).firstMatch
            .waitForExistence(timeout: 8))
    }

    /// Tiles the assistant made, and one it swaps while Home is open.
    @MainActor
    func testAssistantChangesHomeLive() {
        let app = readFixtureApp(extraArguments: ["--hub-native-tiles-fixture"])
        let shelf = app.buttons["hub.tile.c-0000000a"], parcel = app.buttons["hub.tile.c-0000000e"]
        XCTAssertTrue(shelf.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["hub.tile.c-0000000b"].exists)
        capture("Home with made tiles")
        XCTAssertTrue(parcel.waitForExistence(timeout: 20), "The new tile appears without touching anything")
        XCTAssertFalse(app.buttons["hub.tile.stocks"].exists)
        sleep(1)
        capture("Home after the assistant changed it")
        XCTAssertTrue(hold(shelf, for: app.buttons["Remove"]), "A hold shows the options and opens nothing")
        capture("Made tile options")
    }

    /// The small window over the app, and the PC on the whole phone.
    @MainActor
    func testLiveScreenFloatsAndOpens() {
        for (kind, name) in [("pc", "Floating PC screen"), ("control", "Controlling the PC")] {
            let app = readFixtureApp(extraArguments: ["--hub-native-live-fixture", kind])
            let float = app.descendants(matching: .any)["hub.live.float"].firstMatch
            XCTAssertTrue(float.waitForExistence(timeout: 30), kind)
            sleep(2)
            if kind != "control" { capture(name) }
            if kind == "pc" {
                XCTAssertTrue(app.buttons["hub.live.float.close"].exists, "Closing needs no gesture")
            }
            float.tap()
            XCTAssertTrue(app.buttons["hub.live.close"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.buttons["hub.live.done"].exists, kind == "control")
            capture(kind == "control" ? name : "PC on the whole phone")
            if kind == "control" {
                // An administrator window ignores every tap; one button gets past it.
                app.buttons["hub.live.desktop"].tap()
                let past = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["hub.live.desktop"])
                XCTAssertEqual(XCTWaiter.wait(for: [past], timeout: 10), .completed)
                XCTAssertTrue(app.descendants(matching: .any)["hub.live.scroll"].firstMatch.exists)
                // As a trackpad there are two mouse buttons; they stay when the others go.
                let left = app.buttons["hub.live.click.left"].firstMatch, right = app.buttons["hub.live.click.right"].firstMatch
                if !left.exists { app.buttons["Use the phone as a trackpad"].tap() }
                XCTAssertTrue(left.waitForExistence(timeout: 5) && right.exists)
                left.tap()
                right.tap()
                let keyboard = app.buttons["Show keyboard"].firstMatch, kindOfClick = app.buttons["Tap directly on the screen"].firstMatch
                XCTAssertLessThan(keyboard.frame.maxY, kindOfClick.frame.minY, "The keyboard is above the click type")
                XCTAssertGreaterThan(keyboard.frame.minX, right.frame.maxX)
                sleep(1)
                capture("PC as a trackpad")
                XCUIDevice.shared.orientation = .landscapeLeft
                sleep(2)
                capture("PC as a trackpad sideways")
                app.buttons["hub.live.clean"].tap()
                sleep(1)
                XCTAssertTrue(left.exists && right.exists, "The mouse buttons stay")
                XCTAssertFalse(app.buttons["hub.live.done"].exists)
                XCTAssertTrue(app.buttons["hub.live.keyboard"].isHittable, "The keyboard stays too")
                capture("PC sideways without buttons")
                XCTAssertEqual(app.buttons["hub.live.clean"].label, "Show the buttons")
                app.buttons["hub.live.clean"].tap()
                XCTAssertTrue(app.buttons["hub.live.done"].waitForExistence(timeout: 5))
                // Typing zooms to the text; closing the keyboard shows everything again.
                app.buttons["Show keyboard"].tap()
                XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout: 10))
                sleep(2)
                capture("Typing on the PC sideways")
                XCTAssertGreaterThan(app.buttons["Hide keyboard"].frame.minX, 50, "Clear of the camera")
                app.buttons["Hide keyboard"].tap()
                XCTAssertTrue(app.buttons["Show keyboard"].waitForExistence(timeout: 10))
                sleep(1)
                capture("PC after typing sideways")
                XCUIDevice.shared.orientation = .portrait
                sleep(2)
                app.buttons["Show keyboard"].tap()
                XCTAssertTrue(app.buttons["Esc"].waitForExistence(timeout: 15))
                sleep(1)
                capture("Controlling the PC with the keyboard")
            }
            app.buttons["hub.live.close"].tap()
            app.terminate()
        }
    }

    /// Watching the assistant work: a call can start there, and a running one
    /// shows its words, mute and end over the picture.
    @MainActor
    func testCallOverThePC() {
        for (extra, name) in [([String](), "PC before a call"), (["--hub-native-voice-bar-fixture"], "PC during a call")] {
            let app = readFixtureApp(extraArguments: ["--hub-native-live-fixture", "pc"] + extra)
            let float = app.descendants(matching: .any)["hub.live.float"].firstMatch
            XCTAssertTrue(float.waitForExistence(timeout: 30))
            sleep(2)
            float.tap()
            XCTAssertTrue(app.buttons["hub.live.close"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.descendants(matching: .any)["hub.live.step"].firstMatch.waitForExistence(timeout: 5), "What it does is shown")
            let calling = !extra.isEmpty
            XCTAssertEqual(app.buttons["hub.live.call.start"].exists, !calling)
            XCTAssertEqual(app.descendants(matching: .any)["hub.live.call.words"].firstMatch.exists, calling)
            XCTAssertTrue(app.buttons["hub.live.control"].isHittable)
            sleep(1)
            capture(name)
            if calling {
                XCTAssertTrue(app.buttons["hub.live.call.mute"].isHittable)
                XCUIDevice.shared.orientation = .landscapeLeft
                sleep(2)
                capture("PC during a call sideways")
                XCUIDevice.shared.orientation = .portrait
                sleep(2)
                app.buttons["hub.live.call.end"].tap()
                XCTAssertTrue(app.buttons["Keep talking"].waitForExistence(timeout: 5), "A call never ends by one wrong tap")
                app.buttons["Keep talking"].tap()
            }
            app.buttons["hub.live.close"].tap()
            app.terminate()
        }
    }

    /// The small window over a chat keeps out of the message box, with and
    /// without the keyboard.
    @MainActor
    func testLiveScreenFloatsOverAChat() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-live-fixture", "pc"])
        let float = app.descendants(matching: .any)["hub.live.float"].firstMatch
        XCTAssertTrue(float.waitForExistence(timeout: 30))
        openMain(app)
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        XCTAssertTrue(waitUntilHittable(draft, timeout: 15))
        sleep(2)
        capture("Floating PC screen over a chat")
        XCTAssertFalse(float.frame.intersects(draft.frame), "The message box stays free")
        let words = app.staticTexts["Collecting fixture references…"].firstMatch
        XCTAssertTrue(words.exists)
        XCTAssertFalse(float.frame.intersects(words.frame), "The newest message stays free")
        draft.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        draft.typeText("Şimdi kaydet")
        sleep(2)
        capture("Floating PC screen while writing")
        XCTAssertFalse(float.frame.intersects(draft.frame), "Also above the keyboard")
        XCTAssertFalse(float.frame.intersects(app.keyboards.firstMatch.frame))
        app.buttons["hub.live.float.close"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["hub.live.float.close"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "The cross sends it away")
        let back = app.buttons["hub.live.float.back"].firstMatch
        XCTAssertTrue(waitUntilHittable(back, timeout: 8), "A small button stays at the edge")
        sleep(1)
        XCTAssertFalse(back.frame.intersects(draft.frame))
        XCTAssertLessThan(back.frame.width, 60)
        capture("PC window made a button")
        back.tap()
        XCTAssertTrue(app.buttons["hub.live.float.close"].waitForExistence(timeout: 8), "And brings it back")
    }

    /// A tapped search opens the page being read; a touch on it stays there,
    /// and Follow goes along again.
    @MainActor
    func testWatchingResearchLive() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-pc-steps-fixture"])
        openMain(app)
        let line = app.buttons["hub.chat.liveSteps"].firstMatch
        XCTAssertTrue(waitUntilHittable(line, timeout: 15))
        line.tap()
        let watch = app.buttons.matching(identifier: "hub.chat.step.watch")
        XCTAssertTrue(watch.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["hub.live.float"].exists, "Nothing comes up by itself")
        watch.element(boundBy: watch.count - 1).tap()
        let follow = app.buttons["hub.research.watch.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15))
        let page = app.webViews.firstMatch
        // The words on that page are not ours and change. A page that does not
        // open says so and can be asked for again.
        let again = app.buttons["hub.research.watch.again"]
        for _ in 0..<3 where !page.staticTexts.firstMatch.waitForExistence(timeout: 20) {
            if again.exists { capture("A page that did not open"); again.tap() }
        }
        XCTAssertTrue(page.staticTexts.firstMatch.waitForExistence(timeout: 10), "The real page")
        capture("Watching research")
        page.swipeUp()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "hub.research.watch.follow", "Follow")).firstMatch
            .waitForExistence(timeout: 5), "A touch stays on the page")
        follow.tap()
        app.buttons["hub.research.watch.done"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.chat.home"], timeout: 8))
    }

    /// What the assistant did on the PC: plain words in the chat, and under
    /// Steps the picture it got back.
    @MainActor
    func testStepsOnThePCShowTheirPicture() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-pc-steps-fixture"])
        openMain(app)
        let line = app.buttons["hub.chat.liveSteps"].firstMatch
        XCTAssertTrue(waitUntilHittable(line, timeout: 15))
        XCTAssertEqual(line.label, "Working: Clicking Save", "One line says what goes on")
        XCTAssertFalse(app.staticTexts["Looked at the PC screen"].exists, "The rest waits for a tap")
        sleep(1)
        capture("One grey line while it works")
        XCTAssertTrue(app.buttons["hub.chat.steps"].firstMatch.exists, "What was done for the answer before")
        line.tap()
        XCTAssertTrue(app.staticTexts["Looked at the PC screen"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Clicked File"].exists)
        XCTAssertTrue(app.staticTexts["Clicking Save"].exists, "A step that goes on says what it does")
        XCTAssertTrue(app.staticTexts["Failed: The page did not open"].exists)
        sleep(1)
        capture("PC steps in a chat")
        app.buttons["Chat options"].firstMatch.tap()
        let steps = app.buttons["hub.chat.trajectory"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        steps.tap()
        XCTAssertTrue(app.images["Looked at the PC screen"].waitForExistence(timeout: 15), "The step shows what the PC looked like")
        XCTAssertTrue(app.staticTexts["The page did not open"].exists, "Why a step failed is in sight")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "hub_desktop")).firstMatch.exists)
        sleep(1)
        capture("PC steps with their pictures")
    }

    /// Ready-made visuals stand under their reply and open over the whole screen.
    @MainActor
    func testVisualsStandUnderTheirReply() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-visuals-fixture"])
        openMain(app)
        func open(_ title: String) -> XCUIElement { app.buttons.matching(identifier: "hub.visual.open").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch }
        XCTAssertTrue(waitUntilHittable(open("The next dates"), timeout: 15), "The newest visual is in sight")
        sleep(1)
        capture("Dates and steps in a chat")
        for title in ["Spent per month", "Prices since January", "Weather in Ankara", "From the tower to the palace", "Cartridges side by side"] {
            for _ in 0..<8 where !open(title).isHittable { app.swipeDown(velocity: .slow) }
            XCTAssertTrue(waitUntilHittable(open(title), timeout: 5), title)
            // The way on the map is asked from Apple.
            sleep(title.hasPrefix("From") ? 6 : 1)
            capture("Visual: " + title)
        }
        open("Cartridges side by side").tap()
        XCTAssertTrue(app.buttons["hub.visual.done"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Sizes over the whole screen")
        app.buttons["hub.visual.done"].tap()
        let map = open("From the tower to the palace")
        for _ in 0..<8 where !map.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitUntilHittable(map, timeout: 5))
        map.tap()
        let directions = app.buttons.matching(identifier: "hub.visual.directions").firstMatch
        XCTAssertTrue(directions.waitForExistence(timeout: 10))
        sleep(4)
        capture("Map over the whole screen")
        directions.tap()
        XCTAssertTrue(app.buttons["Google Maps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Apple Maps"].exists)
        capture("Choosing a map app")
    }

    /// Several files at once: one there, one on its way, one that failed and
    /// goes through on a second try.
    @MainActor
    func testFilesShowProgressAndTryAgain() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-files-fixture"])
        openMain(app)
        func file(_ name: String, _ words: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", name, words)).firstMatch
        }
        let failed = file("Kesim listesi.pdf", "Try again")
        XCTAssertTrue(failed.waitForExistence(timeout: 20), "A file that did not arrive says so")
        sleep(1)
        capture("Files with one failure")
        // The third one can be past the edge of the screen.
        failed.swipeLeft()
        XCTAssertTrue(file("Workshop tour.mov", "Sending").waitForExistence(timeout: 5), "A long one shows how far it is")
        capture("File on its way")
        // On the row (from 16) but still where a swipe can go back (up to 30): it moves the files, not the chat.
        // The failed one is out of sight now, so the finger goes where the row is.
        let row = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 23, dy: file("Workshop tour.mov", "Sending").frame.midY))
        row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: app.frame.width * 0.85, dy: 0)))
        XCTAssertTrue(app.descendants(matching: .any)["hub.chat.draft"].firstMatch.exists, "The chat stays open")
        XCTAssertTrue(waitUntilOnScreen(failed, timeout: 8))
        touch(failed, app)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: failed)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed, "The second try works")
        sleep(1)
        capture("Files after trying again")
        let remove = app.buttons["Remove Kesim listesi.pdf"]
        remove.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: remove)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 8), .completed)
    }

    /// 3D builds: the list, one build with its parts and sizes, a try with a
    /// slider, saving a file, and a build that is still being made.
    @MainActor
    func testBuildsOpenTurnChangeAndExport() {
        let app = readFixtureApp()
        openData("models", app)
        func build(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }
        XCTAssertTrue(build("Radio box").waitForExistence(timeout: 10))
        sleep(1)
        capture("3D builds")

        build("Headphone holder").tap()
        XCTAssertTrue(app.staticTexts["This often takes a few minutes. You can leave this page."].waitForExistence(timeout: 10))
        sleep(1)
        capture("3D build in work")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(waitUntilHittable(build("Radio box"), timeout: 8))
        build("Radio box").tap()
        let model = app.descendants(matching: .any)["hub.build.model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 20))
        sleep(2)
        capture("3D build")
        app.buttons["hub.build.sizes"].tap()
        sleep(1)
        capture("3D build with its sizes")
        app.buttons["hub.build.sizes"].tap()
        model.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: model.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.42)))
        sleep(2)
        capture("3D build turned")
        app.buttons["Show the whole build"].tap()
        sleep(1)
        model.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let picked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "The change is about")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout: 5), "A tap on the model picks a part")
        sleep(1)
        capture("3D build with a part picked")
        picked.tap()

        // The panels scroll below the model.
        func scrollPanels() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.6)))
            sleep(1)
        }
        let apart = app.sliders["Take apart"]
        for _ in 0..<4 where !apart.isHittable { scrollPanels() }
        apart.adjust(toNormalizedSliderPosition: 1)
        sleep(1)
        capture("3D build taken apart")
        apart.adjust(toNormalizedSliderPosition: 0)

        app.buttons["hub.build.options"].tap()
        let print3MF = app.buttons["3MF for printing, all parts"]
        XCTAssertTrue(print3MF.waitForExistence(timeout: 5))
        sleep(1)
        capture("3D build options")
        print3MF.tap()
        XCTAssertTrue(waitForShareSheet(app), "The file is ready to share or save")
        sleep(3)
        capture("3D build export")
        XCTAssertTrue(closeShareSheet(app, until: app.buttons["hub.build.options"]), "The share sheet closes")

        let length = app.sliders["Inside length"]
        for _ in 0..<5 where !length.isHittable { scrollPanels() }
        length.adjust(toNormalizedSliderPosition: 0.6)
        let keep = app.buttons["Keep these sizes"]
        for _ in 0..<4 where !keep.isHittable { scrollPanels() }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: keep)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, "The new size was tried")
        sleep(1)
        capture("3D build with a new size")
        for _ in 0..<4 { scrollPanels() }
        capture("3D build checks and steps")

        let change = app.textFields["hub.build.change"]
        change.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        change.typeText("Köşeleri yuvarlat")
        sleep(1)
        capture("3D build asking for a change")
    }

    /// The page where a new build is described.
    @MainActor
    func testNewBuildPage() {
        let app = readFixtureApp()
        openData("models", app)
        let new = app.buttons["hub.builds.new"]
        XCTAssertTrue(waitUntilHittable(new, timeout: 10))
        // Off until HUB has said that it can build.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: new)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        new.tap()
        let words = app.textViews["hub.builds.words"]
        XCTAssertTrue(words.waitForExistence(timeout: 8))
        sleep(2)
        capture("New 3D build")
        XCTAssertFalse(app.buttons["hub.builds.send"].isEnabled)
        words.tap()
        words.typeText("Duvara asılan bir anahtarlık")
        XCTAssertTrue(app.buttons["hub.builds.send"].isEnabled)
        capture("New 3D build written")
    }

    /// The calendar, to-dos and what the assistant does by itself.
    @MainActor
    func testCalendarAndTodosOpenFromHome() {
        let app = readFixtureApp()
        let coming = app.buttons["hub.tile.coming"]
        XCTAssertTrue(waitUntilHittable(coming, timeout: 20))
        coming.tap()
        XCTAssertTrue(app.navigationBars["Calendar and to-dos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["hub.home.week"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture("Plan")
        let todo = app.buttons["hub.planner.todo.11111111-1111-4111-8111-111111111111"]
        if !todo.isHittable { app.swipeUp() }
        XCTAssertTrue(todo.waitForExistence(timeout: 5))
        capture("Plan to-dos")
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(app.descendants(matching: .any)["hub.plan.switch.job-task"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture("Plan by itself")
        let schedule = app.buttons["hub.plan.schedule"]
        if !schedule.isHittable { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(schedule, timeout: 5))
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Calendar and to-dos"].waitForExistence(timeout: 5), "Back leads to the calendar")
        app.buttons["hub.plan.new"].tap()
        XCTAssertTrue(app.buttons["New to-do"].waitForExistence(timeout: 5))
        app.buttons["New to-do"].tap()
        sleep(1)
        capture("New to-do")
    }

    /// The Schedule page: what comes up, what repeats, what is watched, and
    /// the birthdays in one row; each thing has its own settings.
    @MainActor
    func testScheduleAndItsSettings() {
        let app = readFixtureApp(extraArguments: ["--hub-native-schedule-tile"])
        let tile = app.buttons["hub.tile.schedule"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        if !waitUntilHittable(tile, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(tile, timeout: 5))
        XCTAssertTrue(tile.label.contains("1 failed"), tile.label)
        sleep(1)
        capture("Home with the schedule")
        tile.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Coming up"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Bora's birthday"].exists, "Birthdays stay folded away")
        sleep(1)
        capture("Schedule")
        app.swipeUp()
        let birthdays = app.descendants(matching: .any)["hub.schedule.birthdays"].firstMatch
        for _ in 0..<3 where !waitUntilHittable(birthdays, timeout: 1) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(birthdays, timeout: 5))
        sleep(1)
        capture("Schedule further down")
        birthdays.tap()
        XCTAssertTrue(app.staticTexts["Bora's birthday"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture("Schedule birthdays")
        app.staticTexts["Bora's birthday"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Bora's birthday"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["5 days before"].firstMatch.exists)
        sleep(1)
        capture("One birthday")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))

        let watch = app.descendants(matching: .any)["hub.schedule.job.job-watch"].firstMatch
        for _ in 0..<5 where !waitUntilHittable(watch, timeout: 1) { app.swipeDown() }
        XCTAssertTrue(waitUntilHittable(watch, timeout: 5))
        watch.tap()
        let runner = app.descendants(matching: .any)["hub.schedule.runner"].firstMatch
        XCTAssertTrue(runner.waitForExistence(timeout: 5))
        sleep(1)
        capture("Settings of a watch")
        runner.tap()
        let smart = app.buttons["hub.schedule.runner.Smart"].firstMatch
        XCTAssertTrue(waitUntilHittable(smart, timeout: 8))
        sleep(1)
        capture("What a task runs on")
        smart.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND selected == true", "hub.schedule.runner.Smart")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Smart"].firstMatch.waitForExistence(timeout: 5), "The new choice shows at once")
        app.descendants(matching: .any)["hub.schedule.tellWhen"].firstMatch.tap()
        XCTAssertTrue(app.textViews["hub.schedule.editor"].waitForExistence(timeout: 5))
        sleep(1)
        capture("When to tell me")
        app.navigationBars.buttons.firstMatch.tap()
        let stop = app.descendants(matching: .any)["hub.schedule.stop"].firstMatch
        XCTAssertTrue(waitUntilHittable(stop, timeout: 5))
        stop.tap()
        XCTAssertTrue(app.switches["hub.schedule.stop.told"].waitForExistence(timeout: 5))
        sleep(1)
        capture("When a watch stops")
    }

    /// A task that ran on another model, one that failed, a reminder and an email.
    @MainActor
    func testScheduleResults() {
        let app = readFixtureApp()
        let tile = app.buttons["hub.tile.schedule"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        if !waitUntilHittable(tile, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(tile, timeout: 5))
        tile.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 8))
        for (id, picture) in [("job.job-reminder", "Settings of a reminder"), ("job.job-task", "Settings of a task"), ("job.job-backup", "A task that failed"), ("mail.mail-1", "An awaited email"), ("mail.mail-2", "An email watch that goes on"), ("job.job-page", "A watched page")] {
            let row = app.descendants(matching: .any)["hub.schedule." + id].firstMatch
            for _ in 0..<3 where !waitUntilHittable(row, timeout: 1) { app.swipeUp() }
            XCTAssertTrue(waitUntilHittable(row, timeout: 5), id)
            row.tap()
            XCTAssertTrue(app.navigationBars["Schedule"].waitForNonExistence(timeout: 5))
            sleep(1)
            capture(picture)
            if id == "job.job-backup" {
                let allow = app.buttons["Allow"].firstMatch
                XCTAssertTrue(waitUntilHittable(allow, timeout: 5))
                allow.tap()
                XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "The answer is taken at once")
                app.descendants(matching: .any)["hub.schedule.history"].firstMatch.tap()
                XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
                sleep(1)
                capture("What a task did")
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(app.navigationBars["Backup report"].waitForExistence(timeout: 5))
            }
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        }
    }

    /// The tile at half a row: the next thing alone.
    @MainActor
    func testSmallScheduleTile() {
        let app = readFixtureApp(extraArguments: ["--hub-native-small-schedule-tile"])
        let tile = app.buttons["hub.tile.schedule"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        if !waitUntilHittable(tile, timeout: 2) { app.swipeUp() }
        sleep(1)
        capture("Small schedule tile")
    }

    /// The same page with the large type of the accessibility settings.
    @MainActor
    func testScheduleWithLargeText() {
        let app = readFixtureApp(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.buttons["Workspace tools"].waitForExistence(timeout: 20))
        app.buttons["Workspace tools"].tap()
        let entry = app.buttons["Schedule"].firstMatch
        XCTAssertTrue(waitUntilHittable(entry, timeout: 5))
        entry.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 8))
        sleep(1)
        capture("Schedule with large text")
        let watch = app.descendants(matching: .any)["hub.schedule.job.job-watch"].firstMatch
        for _ in 0..<6 where !waitUntilHittable(watch, timeout: 1) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(watch, timeout: 5))
        watch.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForNonExistence(timeout: 5))
        sleep(1)
        capture("Settings of a watch with large text")
    }

    /// With HUB before 1.10.81 on the PC the page still works, without the
    /// settings that HUB cannot keep yet.
    @MainActor
    func testScheduleWithAnOlderHUB() {
        let app = readFixtureApp(extraArguments: ["--hub-native-older-hub"])
        XCTAssertTrue(app.buttons["hub.tile.stocks"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["hub.tile.schedule"].exists)
        app.buttons["Workspace tools"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["Schedule"].firstMatch, timeout: 5))
        app.buttons["Schedule"].firstMatch.tap()
        let task = app.descendants(matching: .any)["hub.schedule.job.job-task"].firstMatch
        XCTAssertTrue(waitUntilHittable(task, timeout: 8))
        task.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["hub.schedule.runner"].firstMatch.exists)
        sleep(1)
        capture("A task with an older HUB")
    }

    /// A reply of the mode's second model says so, and why.
    @MainActor
    func testAnotherModelAnswersInAChat() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-second-model"])
        openMain(app)
        XCTAssertTrue(app.descendants(matching: .any)["hub.chat.modelSwitch"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Another Model took over"].exists, "The mark says it once")
        sleep(1)
        capture("Another model answered")
    }

    /// A mode's settings have the model that takes over.
    @MainActor
    func testAModeHasAFallbackModel() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openMain(app)
        let button = app.buttons["hub.chat.mode"].firstMatch
        XCTAssertTrue(waitUntilHittable(button, timeout: 15))
        button.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["Edit modes"].firstMatch, timeout: 5))
        app.buttons["Edit modes"].firstMatch.tap()
        let row = app.descendants(matching: .any)["hub.modes.row.Study"].firstMatch
        XCTAssertTrue(waitUntilHittable(row, timeout: 8))
        sleep(1)
        capture("Modes with a fallback model")
        row.tap()
        let fallback = app.descendants(matching: .any)["hub.mode.fallback"].firstMatch
        XCTAssertTrue(fallback.waitForExistence(timeout: 8))
        for _ in 0..<4 where !waitUntilHittable(fallback, timeout: 1) { app.swipeUp() }
        sleep(1)
        capture("The fallback model of a mode")
        fallback.tap()
        let same = app.buttons["hub.model.fixture/fixture-small"].firstMatch
        XCTAssertTrue(app.navigationBars["Fallback model"].waitForExistence(timeout: 5))
        for _ in 0..<3 where !waitUntilHittable(same, timeout: 1) {
            let provider = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Provider")).firstMatch
            if provider.exists { provider.tap() } else { app.swipeUp() }
        }
        same.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Both models are from")).firstMatch.waitForExistence(timeout: 5),
                      "One used-up plan would stop both")
        sleep(1)
        capture("Two models from one provider")
    }

    /// What did not load after a few quiet tries is said on its own page only.
    @MainActor
    func testAPageSaysWhatItIsMissing() {
        let app = readFixtureApp(extraArguments: ["--hub-native-missing-data"])
        XCTAssertTrue(app.descendants(matching: .any)["hub.home.missing"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        capture("Home with an old calendar")
        app.buttons["hub.tab.brain"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your notes and their connections did not load."].firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        capture("Brain that did not load")
        app.buttons["hub.tab.data"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(waitUntilHittable(app.descendants(matching: .any)["hub.home.missing"].firstMatch, timeout: 1), "Data has all it needs")
    }

    /// The Apps tab: apps open full screen, a long press has their options.
    @MainActor
    func testAppsTab() {
        let app = readFixtureApp()
        openData("apps", app)
        let tracker = app.buttons["hub.apps.app.6b1f0c52-3c1d-4b57-8a53-0e9f6f1d2a01"]
        XCTAssertTrue(tracker.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["hub.apps.new"].exists)
        sleep(1)
        capture("Apps")
        tracker.press(forDuration: 2)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 15))
        capture("App options")
        app.buttons["Delete"].firstMatch.tap()
        let undo = app.buttons["hub.apps.undo"].firstMatch
        XCTAssertTrue(waitUntilHittable(undo, timeout: 8))
        XCTAssertFalse(tracker.exists, "Deleted right away")
        capture("App deleted")
        undo.tap()
        XCTAssertTrue(tracker.waitForExistence(timeout: 8), "And back again")
        tracker.press(forDuration: 2)
        XCTAssertTrue(app.buttons["Open"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Water tracker"].waitForExistence(timeout: 25))
        _ = app.webViews.firstMatch.descendants(matching: .staticText).firstMatch.waitForExistence(timeout: 60)
        sleep(1)
        capture("App running")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(tracker, timeout: 5))
    }

    /// The same screens with large text. Another test hides a tile and the
    /// phone remembers it, so this one starts with every tile shown.
    @MainActor
    func testHomeWithLargeText() {
        let app = XCUIApplication()
        app.launchArguments = ["--hub-native-home-fixture", "--hub-native-read-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
                               "-hub.home.tiles.hidden", ""]
        launchQuietly(app)
        XCTAssertTrue(app.buttons["hub.tile.stocks"].waitForExistence(timeout: 20))
        sleep(2)
        capture("Home large text")
        openDrawer(app)
        sleep(1)
        capture("Projects and chats large text")
    }

    @MainActor
    func testNativeKnowledgeShowsNoteSourceAndCurationEvidence() {
        let app = readFixtureApp()
        openKnowledge(app)

        let graph = app.buttons["Graph view"]
        XCTAssertTrue(graph.waitForExistence(timeout: 5))
        XCTAssertEqual(graph.value as? String, "Brain")
        sleep(2)
        capture("Knowledge brain")
        graph.tap()
        let flat = app.buttons["2D"]
        XCTAssertTrue(flat.waitForExistence(timeout: 5))
        flat.tap()
        // The menu takes a moment to close on a slow Mac, and the button keeps its old value until then.
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "2D"), object: graph)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 15), .completed)
        capture("Knowledge graph")
        // The graph's zoom buttons change the zoom.
        let zoomIn = app.buttons["Zoom in"].firstMatch
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 5))
        XCTAssertEqual(zoomIn.value as? String, "100%")
        zoomIn.tap()
        XCTAssertEqual(zoomIn.value as? String, "125%")
        app.buttons["Fit graph"].firstMatch.tap()
        XCTAssertEqual(zoomIn.value as? String, "100%")
        let search = app.textFields["Find records"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("choosing the tools")
        let record = app.buttons["hub.knowledge.record.note-project"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        capture("Knowledge search results")
        XCTAssertTrue(waitUntilHittable(record, timeout: 5), "Results show above the keyboard")
        record.tap()
        let source = app.staticTexts["Sketch the first release before choosing the tools."]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["First release"].exists)
        XCTAssertTrue(app.buttons["Copy code"].exists)
        XCTAssertTrue(app.buttons["Connections and sources"].exists)
        XCTAssertEqual(app.webViews.count, 0)
        let sources = app.buttons["Sources"]
        if !sources.isHittable { app.scrollViews.firstMatch.swipeUp() }
        sources.tap()
        XCTAssertTrue(app.staticTexts["Planning evidence"].waitForExistence(timeout: 5))
        app.buttons["Import"].tap()
        XCTAssertTrue(app.navigationBars["Original source"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["The release plan starts with a sketch."].waitForExistence(timeout: 5))
        app.navigationBars["Original source"].buttons.firstMatch.tap()
        if !app.buttons["Local graph"].isHittable { app.scrollViews.firstMatch.swipeDown() }
        app.buttons["Local graph"].tap()
        let allKnowledge = app.buttons["hub.knowledge.leave-local-graph"]
        XCTAssertTrue(allKnowledge.waitForExistence(timeout: 5))
        capture("Knowledge local graph")
        allKnowledge.tap()
        backToHome(app)

        app.buttons["Workspace tools"].tap()
        app.buttons["Activity"].tap()
        let review = app.buttons["Review changes"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Read source record"].exists)
        capture("Knowledge AI activity")
        let details = app.buttons["Details"].firstMatch
        details.tap()
        XCTAssertTrue(app.staticTexts["1 model attempts"].waitForExistence(timeout: 3))
        details.tap()
        review.tap()
        let memories = app.buttons["Memories"]
        XCTAssertTrue(memories.waitForExistence(timeout: 5))
        memories.tap()
        XCTAssertTrue(app.staticTexts["First release planning"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sketch the first release"].exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Knowledge review")
    }

    @MainActor
    func testNativeGeneralSettingsDisplaySharedHUBPreferences() {
        let app = readFixtureApp()
        let tools = app.buttons["Workspace tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        tools.tap()
        // The drawer slides in; tapping Settings mid-animation can miss it, so
        // wait until it is hittable and retry once if the sheet did not open.
        let settings = app.buttons["Settings"].firstMatch
        let general = app.buttons["hub.settings.general"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        if !waitUntilHittable(settings, timeout: 8) {
            // Diagnostics for a panel button that exists but reports not hittable.
            capture("Settings not hittable")
            print("HUB-DIAG settings frame=\(settings.frame) window=\(app.windows.firstMatch.frame) hittable=\(settings.isHittable)")
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            settings.tap()
        }
        if !general.waitForExistence(timeout: 8), waitUntilHittable(settings, timeout: 3) {
            settings.tap()
        }
        XCTAssertTrue(general.waitForExistence(timeout: 8))
        general.tap()

        XCTAssertTrue(app.navigationBars["General"].waitForExistence(timeout: 5))
        for value in ["English", "Go in right away", "Short"] {
            let preference = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", value, value)).firstMatch
            if !preference.exists { app.swipeUp() }
            XCTAssertTrue(preference.exists, "Missing preference \(value)")
        }
        XCTAssertEqual(app.webViews.count, 0)
        capture("General settings")

        app.navigationBars["General"].buttons["Settings"].tap()
        let backup = app.buttons["hub.settings.backup"].firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 8))
        backup.tap()
        let copy = app.buttons["hub.backup.copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 8))
        capture("Backup")
        copy.tap()
        let getBack = app.buttons["Put it in Documents on the PC"].firstMatch
        XCTAssertTrue(getBack.waitForExistence(timeout: 5))
        getBack.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hub.backup.restored"].firstMatch.waitForExistence(timeout: 8))
        let showCode = app.buttons["hub.backup.showCode"].firstMatch
        for _ in 0..<3 where !waitUntilHittable(showCode, timeout: 2) { app.swipeUp() }
        showCode.tap()
        XCTAssertTrue(app.staticTexts["hub.backup.code"].firstMatch.waitForExistence(timeout: 8))
        capture("Backup in iCloud")
        app.navigationBars["Backup"].buttons["Settings"].tap()
        let notifications = app.buttons["hub.settings.notifications"].firstMatch
        for _ in 0..<3 where !waitUntilHittable(notifications, timeout: 2) { app.swipeUp() }
        notifications.tap()
        let history = app.buttons["hub.notifications.history"].firstMatch
        for _ in 0..<3 where !waitUntilHittable(history, timeout: 2) { app.swipeUp() }
        history.tap()
        XCTAssertTrue(app.navigationBars["Latest notifications"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["hub.notifications.row"].firstMatch.waitForExistence(timeout: 5), "What was sent is listed")
        capture("Latest notifications")
        app.navigationBars["Latest notifications"].buttons.firstMatch.tap()
        let back = app.navigationBars.buttons["Settings"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        // One assistant with the user's own modes instead of characters and personalities.
        // Settings rows are buttons; querying every descendant has timed out on hosted runners.
        let models = app.buttons["hub.settings.models"].firstMatch
        XCTAssertTrue(models.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["hub.settings.voice-personalities"].exists)
        models.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hub.modes.row.Smart"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["hub.modes.row.Study"].exists)
        capture("Modes")
        app.navigationBars["Modes"].buttons["Settings"].tap()
        // The look: a colour, the glow and the way back to the original.
        let theme = app.buttons["hub.settings.theme"].firstMatch
        if !theme.isHittable { app.swipeDown() }
        XCTAssertTrue(waitUntilHittable(theme, timeout: 8))
        theme.tap()
        XCTAssertTrue(app.buttons["Lime"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Lime"].isSelected, "Lime is the original colour")
        sleep(1)
        capture("Theme")
        app.buttons["Blue"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Lime"].isSelected)
        app.swipeUp()
        sleep(1)
        capture("Theme changed")
        let reset = app.buttons["hub.theme.reset"].firstMatch
        for _ in 0..<3 where !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertFalse(reset.isEnabled, "Back to the original look")
        app.navigationBars["Theme"].buttons["Settings"].tap()
        let usage = app.buttons["hub.settings.usage"].firstMatch
        if !usage.isHittable { app.swipeUp() }
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        usage.tap()
        let claude = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "86% used", "86% used")).firstMatch
        XCTAssertTrue(claude.waitForExistence(timeout: 5), "Claude Code limits are shown")
        capture("Claude Code limits")
        let remaining = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "58% used", "58% used")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        let updated = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Updated ")).firstMatch
        XCTAssertTrue(updated.exists)
        let credit = app.staticTexts["Account credits"].firstMatch
        if !credit.isHittable { app.swipeUp() }
        XCTAssertTrue(credit.exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Usage limits")
    }

    /// A mode is made in Settings from a chat, chosen there, and deleted again.
    @MainActor
    func testAModeIsMadeAndChosenInAChat() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openMain(app)
        let button = app.buttons["hub.chat.mode"].firstMatch
        XCTAssertTrue(waitUntilHittable(button, timeout: 15), "The chat shows its mode")
        XCTAssertEqual(button.label, "Mode: Smart")
        // While a reply is written the list opens, but nothing can be chosen.
        button.tap()
        let study = app.buttons["Study"].firstMatch
        XCTAssertTrue(study.waitForExistence(timeout: 5), "All modes are listed")
        XCTAssertFalse(study.isEnabled)
        sleep(1)
        capture("Modes while it replies")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75)).tap()
        XCTAssertTrue(study.waitForNonExistence(timeout: 5))
        let stop = app.buttons["hub.chat.stop"]
        XCTAssertTrue(waitUntilHittable(stop, timeout: 8))
        stop.tap()
        XCTAssertTrue(app.staticTexts["Stopped"].waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(study.waitForExistence(timeout: 5) && study.isEnabled, "All modes can be chosen")
        sleep(1)
        capture("Modes in a chat")
        app.buttons["Edit modes"].firstMatch.tap()
        let new = app.descendants(matching: .any)["hub.modes.new"].firstMatch
        XCTAssertTrue(waitUntilHittable(new, timeout: 10))
        new.tap()
        let name = app.textFields["hub.mode.name"].firstMatch
        XCTAssertTrue(waitUntilHittable(name, timeout: 8))
        name.tap()
        name.typeText("Study")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Choose another name")).firstMatch.waitForExistence(timeout: 5),
                      "Two modes cannot share a name")
        name.tap()
        name.typeText(" cooking")
        capture("New mode")
        app.buttons["Save"].firstMatch.tap()
        let row = app.descendants(matching: .any)["hub.modes.row.Study cooking"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The new mode is in the list")
        capture("Modes with a new one")
        let hands = app.descendants(matching: .any)["hub.modes.computer"].firstMatch
        for _ in 0..<4 where !waitUntilHittable(hands, timeout: 1) { app.swipeUp() }
        XCTAssertTrue(hands.exists, "The model for the PC can be chosen")
        XCTAssertTrue(app.descendants(matching: .any)["hub.modes.newChats"].firstMatch.exists)
        capture("Default mode and computer use")
        app.navigationBars["Modes"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitUntilHittable(button, timeout: 8))
        button.tap()
        let choice = app.buttons["Study cooking"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "And in the chat")
        choice.tap()
        let chosen = NSPredicate(format: "label == %@", "Mode: Study cooking")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: button)], timeout: 8), .completed)
        // Deleting it gives the chat back to the mode of new chats.
        button.tap()
        app.buttons["Edit modes"].firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(row, timeout: 8))
        row.tap()
        let delete = app.buttons["hub.mode.delete"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        for _ in 0..<6 where !waitUntilHittable(delete, timeout: 1) { app.swipeUp() }
        capture("Mode end")
        delete.tap()
        let sure = app.sheets.buttons["Delete mode"].firstMatch
        if sure.waitForExistence(timeout: 4) { sure.tap() } else { app.buttons.matching(identifier: "Delete mode").allElementsBoundByIndex.last?.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["hub.modes.row.Study"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(row.exists, "Gone from the list")
        app.navigationBars["Modes"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitUntilHittable(button, timeout: 8))
        let back = NSPredicate(format: "label == %@", "Mode: Smart")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: back, object: button)], timeout: 8), .completed)
    }

    /// Projects, their threads and what can be done with them.
    @MainActor
    func testProjectsHoldThreadsAndTheirControls() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openDrawer(app)
        XCTAssertFalse(app.buttons["hub.chat.home"].exists, "Holding and swiping up opens no chat")
        let main = app.buttons["hub.chat.main"], thesis = app.buttons["hub.channel.\(Self.thesis)"], move = app.buttons["hub.channel.\(Self.move)"]
        XCTAssertTrue(main.waitForExistence(timeout: 8), "The ongoing conversation is on top")
        XCTAssertTrue(thesis.waitForExistence(timeout: 8))
        XCTAssertLessThan(main.frame.minY, thesis.frame.minY)
        XCTAssertTrue(app.buttons["hub.chat.fixture-soup"].waitForExistence(timeout: 5), "Quick chats follow the projects")
        let chapter = app.buttons["hub.channel.\(Self.chapter)"]
        XCTAssertTrue(chapter.exists, "A project inside another shows right under it")
        XCTAssertGreaterThan(chapter.frame.minY, thesis.frame.minY)
        XCTAssertTrue(chapter.label.contains("Working"))
        XCTAssertFalse(app.buttons["hub.chat.fixture-old-trip"].exists, "Archived chats are not in the way")
        sleep(1)
        capture("Projects and quick chats")

        thesis.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Change the order"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Pin"].exists && app.buttons["Archive"].exists)
        capture("Project options")
        app.buttons["Change the order"].tap()
        XCTAssertTrue(app.navigationBars["Order of projects"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Order of projects")
        app.navigationBars.buttons.firstMatch.tap()

        // A project opens its main chat, which hands out work and presents it.
        XCTAssertTrue(waitUntilHittable(thesis, timeout: 5))
        thesis.tap()
        let title = app.buttons["hub.chat.channelInfo"]
        XCTAssertTrue(app.buttons["hub.chat.started.fixture-count"].waitForExistence(timeout: 10), "Work it handed out has a card")
        XCTAssertTrue(title.label.contains("Thesis"))
        sleep(2)
        capture("Main chat of a project")
        let origin = app.buttons["hub.chat.origin"]
        for _ in 0..<6 where !origin.isHittable { app.swipeDown() }
        XCTAssertTrue(waitUntilHittable(origin, timeout: 5), "A result says which thread it came from")
        XCTAssertTrue(origin.label.contains("Outline of chapter 2"))
        capture("Work that came back from a thread")

        // Its name opens everything about the project: tasks by how they stand.
        title.tap()
        XCTAssertTrue(app.navigationBars["Thesis"].waitForExistence(timeout: 5))
        let outline = app.buttons["hub.chat.fixture-outline"], review = app.buttons["hub.chat.fixture-project-chat"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(review.label.contains("Waiting for you"))
        XCTAssertFalse(app.buttons["hub.chat.fixture-thesis-thread"].exists, "The main chat is not a task")
        XCTAssertFalse(app.buttons["hub.chat.fixture-title"].exists, "Done work is on a page of its own")
        sleep(1)
        capture("Project page")
        review.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Continue in a copy"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Mark as unread"].exists && app.buttons["Move to project"].exists)
        XCTAssertFalse(app.buttons["Stop"].exists, "Only a chat that works can be stopped")
        capture("Thread options")
        app.buttons["Mark as unread"].tap()
        let unread = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Unread"), object: review)
        XCTAssertEqual(XCTWaiter.wait(for: [unread], timeout: 8), .completed)

        // The other controls of the project are in its menu.
        app.buttons["hub.project.options"].tap()
        XCTAssertTrue(app.buttons["New project inside"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Remove project"].exists)
        capture("Project page options")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.92)).tap()

        // What was made and found, then files and instructions, below the tasks.
        let made = app.buttons["hub.project.made.all"]
        for _ in 0..<3 where !waitUntilHittable(made, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(made.exists, "What was made here is on the page")
        sleep(1)
        capture("Project page, made and found")
        let files = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Files")).firstMatch
        for _ in 0..<4 where !waitUntilHittable(files, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(files, timeout: 5))
        files.tap()
        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Outline.txt")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8), "Files of a project inside show too")
        capture("Project files")
        app.navigationBars.buttons.firstMatch.tap()
        // The page kept its place, where this row can still be below the edge.
        let instructions = app.buttons["Instructions and note"].firstMatch
        for _ in 0..<4 where !waitUntilHittable(instructions, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(instructions, timeout: 5))
        instructions.tap()
        XCTAssertTrue(app.textViews["hub.project.note"].waitForExistence(timeout: 5))
        capture("Project instructions and note")
        app.navigationBars.buttons.firstMatch.tap()

        // A thread keeps its own name, with its project under it.
        for _ in 0..<5 where !waitUntilHittable(outline, timeout: 2) { app.swipeDown() }
        XCTAssertTrue(waitUntilHittable(outline, timeout: 5))
        outline.tap()
        XCTAssertTrue(app.staticTexts["Add a short limitations section."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Yesterday"].exists && app.staticTexts["Today"].exists, "Day dividers")
        XCTAssertTrue(app.buttons["hub.chat.channelInfo"].label.contains("Thesis"))
        XCTAssertTrue(app.descendants(matching: .any)["hub.chat.draft"].firstMatch.exists, "Every thread takes new messages")
        capture("Thread with day dividers")
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(app.buttons["hub.chat.started.fixture-count"].waitForExistence(timeout: 8), "Back leads to the main chat of the project")
        sleep(1)
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(waitUntilHittable(move, timeout: 5), "And from there to the projects")

        // A project nobody talked in yet says what its main chat is for.
        move.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hub.chat.leadWelcome"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        capture("New project's main chat")
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(waitUntilHittable(move, timeout: 5))
        app.buttons["hub.drawer.close"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tile.stocks"], timeout: 5))
    }

    /// Everything that waits for the user stands on Home, from all projects.
    @MainActor
    func testWhatNeedsYouIsOnHome() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-needs-you-fixture"])
        let question = app.buttons["hub.needsYou.chat:fixture-project-chat"], all = app.buttons["hub.needsYou.all"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        XCTAssertTrue(question.label.contains("Thesis"))
        XCTAssertTrue(app.buttons["Approve"].exists && app.buttons["Deny"].exists)
        sleep(1)
        capture("What needs you on Home")
        all.tap()
        XCTAssertTrue(app.navigationBars["Needs you"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["hub.needsYou.job:job-backup"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Everything that needs you")
    }

    /// A thread the user starts, the card in the main chat, and closing work.
    @MainActor
    func testThreadsAreStartedClosedAndFound() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openDrawer(app)
        let thesis = app.buttons["hub.channel.\(Self.thesis)"]
        XCTAssertTrue(waitUntilHittable(thesis, timeout: 8))
        thesis.tap()
        let new = app.buttons["hub.chat.newThread"]
        XCTAssertTrue(waitUntilHittable(new, timeout: 10), "The main chat of a project starts threads")
        new.tap()
        let task = app.textViews["hub.thread.new.task"], start = app.buttons["hub.thread.new.start"]
        XCTAssertTrue(task.waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        task.tap()
        task.typeText("Check the spelling of chapter 1")
        capture("New thread in a project")
        start.tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "hub.chat.started.", "Check the spelling")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), "It has a card in the main chat until its result is back")
        XCTAssertTrue(waitUntilHittable(new, timeout: 10), "The sheet is gone once the thread runs")
        // At its end, where the new card stands, and not half behind the message bar.
        let bar = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        let end = Date().addingTimeInterval(8)
        while card.frame.maxY >= bar.frame.minY, Date() < end { usleep(300_000) }
        XCTAssertLessThan(card.frame.maxY, bar.frame.minY, "The chat goes to its end; the card is at \(card.frame), the bar at \(bar.frame)")
        sleep(1)
        capture("Started thread in the main chat")

        app.buttons["hub.chat.channelInfo"].tap()
        let search = app.textFields["hub.project.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["hub.project.newThread"].exists)
        sleep(1)
        capture("Project page with its tasks")
        search.tap()
        search.typeText("title")
        XCTAssertTrue(app.buttons["hub.chat.fixture-title"].waitForExistence(timeout: 5), "Search finds done work too")
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.chat.fixture-title"], timeout: 5), "The keyboard does not cover what was found")
        sleep(1)
        capture("Search in a project")
        search.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "\n")

        let outline = app.buttons["hub.chat.fixture-outline"]
        for _ in 0..<4 where !waitUntilHittable(outline, timeout: 2) { app.swipeUp() }
        outline.tap()
        let done = app.buttons["hub.thread.done"]
        XCTAssertTrue(waitUntilHittable(done, timeout: 8), "Only the user closes work")
        capture("Finished thread")
        done.tap()
        let list = app.buttons["hub.thread.list"]
        XCTAssertTrue(waitUntilHittable(list, timeout: 8))
        XCTAssertTrue(app.buttons["hub.thread.reopen"].exists)
        sleep(1)
        capture("Thread marked as done")
        list.tap()
        let resolved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Resolved")).firstMatch
        for _ in 0..<5 where !waitUntilHittable(resolved, timeout: 2) { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(resolved, timeout: 5))
        resolved.tap()
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        capture("Resolved threads")
    }

    /// Archiving with a way back, the archived list and searching everything.
    @MainActor
    func testArchiveUndoAndSearch() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openDrawer(app)
        let drill = app.buttons["hub.chat.fixture-drill"]
        XCTAssertTrue(waitUntilHittable(drill, timeout: 10))
        drill.swipeLeft()
        let archive = app.buttons["Archive"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        capture("Swipe on a chat")
        archive.tap()
        let undo = app.buttons["hub.threads.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(drill.exists)
        capture("Archived with undo")
        undo.tap()
        XCTAssertTrue(drill.waitForExistence(timeout: 8), "Undo brings it back")

        // Every chat by day, those of projects too.
        app.buttons["hub.projects.page.chats"].tap()
        let outline = app.buttons["hub.chat.fixture-outline"]
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        XCTAssertTrue(outline.label.contains("Thesis"), "It says which project it belongs to")
        XCTAssertTrue(drill.exists)
        sleep(1)
        capture("Every chat by day")
        app.buttons["hub.projects.page.archived"].tap()
        XCTAssertTrue(app.buttons["hub.chat.fixture-old-trip"].waitForExistence(timeout: 5))
        XCTAssertFalse(drill.exists)
        sleep(1)
        capture("Archived chats")
        XCTAssertFalse(app.buttons["hub.projects.new"].exists, "Nothing new is started from old chats")
        app.buttons["hub.projects.page.projects"].tap()
        XCTAssertTrue(waitUntilHittable(drill, timeout: 5), "And back to the projects")

        let search = app.textFields["hub.projects.search"]
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        search.typeText("October")
        XCTAssertTrue(app.buttons["hub.chat.fixture-old-trip"].waitForExistence(timeout: 5), "Archived chats are found too")
        app.buttons["Clear search"].tap()
        search.typeText("lemon")
        XCTAssertTrue(app.buttons["hub.chat.fixture-soup"].waitForExistence(timeout: 8), "Words inside a chat are found")
        XCTAssertTrue(app.buttons["hub.chat.fixture-soup"].label.contains("lemon"), "The words around the match show")
        XCTAssertFalse(app.buttons["hub.channel.\(Self.thesis)"].exists)
        sleep(1)
        capture("Search in projects and chats")
    }

    /// A tap on the assistant: an empty chat with the keyboard up. One nobody
    /// used is opened again and leaves nothing in the list.
    @MainActor
    func testQuickChatOpensReadyToType() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openTab("assistant", app)
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "Ready to type at once")
        sleep(1)
        capture("Quick chat")
        draft.typeText("Is oat milk fine for")
        let send = app.buttons["hub.chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: send)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tile.stocks"], timeout: 8), "Back to the tab under it")
        openDrawer(app)
        XCTAssertTrue(app.buttons["hub.chat.fixture-soup"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "New chat")).count, 1, "Only the button, no empty chat in the list")
        app.buttons["hub.drawer.close"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tab.assistant"], timeout: 5))
        openTab("assistant", app)
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "Is oat milk fine for", "What was typed is still there")
    }

    /// The first message of a new chat stays in sight while HUB takes it in.
    /// Then the assistant types, and its answer has its form from the start.
    @MainActor
    func testFirstMessageStaysAndTheAnswerKeepsItsForm() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openTab("assistant", app)
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        let words = "Is oat milk fine for pancakes"
        draft.typeText(words)
        let send = app.buttons["hub.chat.send"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: send)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        send.tap()
        let message = app.staticTexts[words].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "Shown at once")
        let typing = app.descendants(matching: .any)["hub.chat.typing"].firstMatch
        XCTAssertTrue(typing.waitForExistence(timeout: 5), "The assistant is typing")
        XCTAssertGreaterThan(typing.frame.minY, message.frame.minY, "Under the message")
        XCTAssertFalse(app.staticTexts["Thinking"].exists)
        capture("Typing bubble in a new chat")
        let end = Date().addingTimeInterval(11)
        while Date() < end { XCTAssertTrue(message.exists, "The message never leaves the chat") }

        let writing = app.descendants(matching: .any)["hub.chat.writing"].firstMatch
        XCTAssertTrue(writing.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Yes, it is"].waitForExistence(timeout: 5), "A heading without its marks")
        XCTAssertTrue(app.staticTexts["120 ml"].waitForExistence(timeout: 8), "A table while it is written")
        XCTAssertTrue(app.staticTexts["It browns a little"].waitForExistence(timeout: 5), "Half a link is only its words")
        XCTAssertTrue(app.buttons["hub.chat.stop"].exists, "It is still being written")
        XCTAssertFalse(typing.exists, "The words are there now")
        let raw = NSPredicate(format: "label CONTAINS '**' OR label CONTAINS '##' OR label CONTAINS '|--' OR label CONTAINS ']('")
        XCTAssertFalse(app.staticTexts.matching(raw).firstMatch.exists, "No marks in sight")
        capture("Answer while it is written")
        let title = app.staticTexts["Yes, it is"].frame
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: writing)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 25), .completed)
        XCTAssertEqual(app.staticTexts["Yes, it is"].frame.height, title.height, accuracy: 1, "It looks the same when it is done")
        XCTAssertFalse(typing.exists)
        XCTAssertTrue(message.exists)
        sleep(1)
        capture("Answer when it is done")
    }
    /// The Notes tab: write a note, come back to it, find it again.
    @MainActor
    func testNotesTab() {
        let app = readFixtureApp()
        openData("notes", app)
        let new = app.buttons["hub.notes.new"]
        XCTAssertTrue(waitUntilHittable(new, timeout: 8))
        new.tap()
        let text = app.textViews["hub.note.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "A new note is ready to type in")
        text.typeText("Packing list\n")
        app.buttons["hub.note.checklist"].tap()
        text.typeText("Socks")
        XCTAssertTrue(app.buttons["hub.note.mic"].exists)
        capture("New note")
        func says(_ word: String, _ expected: Bool) {
            let format = expected ? "value CONTAINS %@" : "NOT (value CONTAINS %@)"
            let there = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, word), object: text)
            XCTAssertEqual(XCTWaiter.wait(for: [there], timeout: 5), .completed, "\(word): \(expected)")
        }
        says("Socks", true)
        app.buttons["hub.note.undo"].tap()
        says("Socks", false)
        app.buttons["hub.note.redo"].tap()
        says("Socks", true)
        says("Packing list", true)
        app.navigationBars.buttons.firstMatch.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Packing list")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "The note is in the list")
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tab.home"], timeout: 5))
        sleep(1)
        // One long sentence and nothing else: the card shows it, not an empty page.
        new.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        text.typeText("What if everything around us is only stored data, and moving a mind to a machine is just copying a file from one place to another, with nobody who can tell the difference afterwards")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "What if everything")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tab.home"], timeout: 5))
        sleep(1)
        capture("Notes")
        let search = app.textFields["hub.notes.search"]
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        search.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No notes found"].waitForExistence(timeout: 5))
        app.buttons["Clear search"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        app.buttons["hub.notes.options"].tap()
        XCTAssertTrue(app.buttons["Folders"].waitForExistence(timeout: 5))
        app.buttons["View as List"].tap()
        sleep(1)
        capture("Notes as a list")
    }

    /// Styles in the bar, a drawing in the note, and its size with a finger.
    @MainActor
    func testNotesDrawAndResize() {
        let app = readFixtureApp()
        openData("notes", app)
        let new = app.buttons["hub.notes.new"]
        XCTAssertTrue(waitUntilHittable(new, timeout: 8))
        new.tap()
        let text = app.textViews["hub.note.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        text.typeText("A shelf for the hallway\n")
        app.buttons["hub.note.styles"].tap()
        app.buttons["Heading"].tap()
        text.typeText("Measures\n")
        app.buttons["Bold"].tap()
        XCTAssertTrue(app.buttons["Bold"].isSelected, "the bar shows what is on")
        text.typeText("80 cm wide")
        XCTAssertTrue(app.buttons["Bold"].isSelected, "Bold goes on after the first letter")
        sleep(1)
        capture("Note styles")

        app.buttons["hub.note.draw"].tap()
        let canvas = app.descendants(matching: .any)["hub.note.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        sleep(2)
        func stroke(_ from: CGVector, _ to: CGVector) {
            canvas.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: to))
        }
        stroke(CGVector(dx: 0.2, dy: 0.3), CGVector(dx: 0.8, dy: 0.3))
        stroke(CGVector(dx: 0.2, dy: 0.3), CGVector(dx: 0.2, dy: 0.7))
        stroke(CGVector(dx: 0.8, dy: 0.3), CGVector(dx: 0.8, dy: 0.7))
        sleep(1)
        capture("Note drawing")
        app.buttons["hub.note.drawn"].tap()
        let corner = app.descendants(matching: .any)["hub.note.resize"].firstMatch
        XCTAssertTrue(corner.waitForExistence(timeout: 8), "the new drawing can be resized at once")
        sleep(1)
        capture("Note picture chosen")
        let before = corner.frame.midX
        corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: corner.coordinate(withNormalizedOffset: CGVector(dx: -2.5, dy: 0.5)))
        sleep(1)
        XCTAssertLessThan(corner.frame.midX, before - 80, "smaller under the finger")
        capture("Note picture smaller")
        app.buttons["Done with the picture"].tap()
        XCTAssertFalse(corner.exists)
        app.buttons["hub.note.undo"].tap()
        sleep(1)
        capture("Note after undo")
    }

    /// The brain has the whole screen, with its search and domains on top.
    @MainActor
    func testBrainTab() {
        let app = readFixtureApp()
        openTab("brain", app)
        XCTAssertTrue(app.textFields["hub.brain.search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Coding Projects"].exists)
        sleep(3)
        capture("Brain")
        // The graph stays loaded behind Home and must not take its touches.
        openTab("home", app)
        let stocks = app.buttons["hub.tile.stocks"]
        XCTAssertTrue(waitUntilHittable(stocks, timeout: 10), "Home answers again after Brain")
        stocks.tap()
        XCTAssertTrue(app.textFields["hub.markets.search"].waitForExistence(timeout: 10))
    }

    /// A search lights up what it found; from there a tap leads to what is
    /// connected, back again, and into the text, always with the graph above.
    @MainActor
    func testBrainSearchLeadsThroughTheGraph() {
        let app = readFixtureApp(extraArguments: ["--hub-big-brain"])
        openTab("brain", app)
        let search = app.textFields["hub.brain.search"], count = app.staticTexts["hub.brain.count"]
        XCTAssertTrue(waitUntilOnScreen(search, timeout: 10))
        sleep(3)
        capture("Brain of a useful size")
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        search.typeText("oil")
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertEqual(count.label, "8 found")
        XCTAssertFalse(app.buttons["hub.tab.home"].exists, "the keyboard has the bottom of the screen")
        sleep(2)
        capture("Brain search while typing")
        search.typeText("\n")
        XCTAssertTrue(app.staticTexts["Oak bench"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["hub.tab.home"].waitForExistence(timeout: 5))
        sleep(2)
        capture("Brain found")

        app.buttons["hub.brain.card"].firstMatch.swipeLeft()
        XCTAssertTrue(app.staticTexts["2 of 8"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Finishing oils"].exists)
        sleep(2)
        capture("Brain next found")

        // On to something connected, and back.
        let door = app.buttons["Squeaky door"].firstMatch
        XCTAssertTrue(waitUntilOnScreen(door, timeout: 5))
        touch(door, app)
        let back = app.buttons["hub.brain.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Back to Finishing oils")
        sleep(2)
        capture("Brain walked on")
        app.buttons["hub.brain.read"].tap()
        XCTAssertTrue(app.staticTexts["Next time"].waitForExistence(timeout: 5), "the whole note, without leaving the graph")
        sleep(2)
        capture("Brain reading")
        back.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        app.buttons["hub.brain.open"].tap()
        let brain = app.navigationBars["Knowledge"].buttons["Brain"]
        XCTAssertTrue(brain.waitForExistence(timeout: 8))
        brain.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.brain.close"], timeout: 8), "back where they were")
        app.buttons["hub.brain.close"].tap()
        XCTAssertTrue(app.staticTexts["Brain"].waitForExistence(timeout: 5))

        app.buttons["Woodwork"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Birch shelf"].waitForExistence(timeout: 5), "a topic shows what is in it")
        sleep(2)
        capture("Brain topic")
        app.buttons["hub.brain.close"].tap()
        search.tap()
        search.typeText("zeppelin")
        XCTAssertTrue(app.staticTexts["hub.brain.nothing"].waitForExistence(timeout: 10))
        capture("Brain nothing found")
    }

    private static let thesis = "7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11"
    private static let chapter = "4f1b8a77-2c55-4c0e-9f6e-0d2b7a9c1e33"
    private static let move = "9a0c2e51-7b3d-4f8a-a1c6-5e2d9b4f7a10"

    @MainActor
    private func openTab(_ name: String, _ app: XCUIApplication) {
        let tab = app.buttons["hub.tab.\(name)"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
    }

    @MainActor
    private func openData(_ section: String, _ app: XCUIApplication) {
        openTab("data", app)
        let part = app.buttons["hub.data.\(section)"]
        XCTAssertTrue(waitUntilHittable(part, timeout: 8))
        part.tap()
    }

    /// The PC tab: its screen, folders, and a file that opens on the phone.
    @MainActor
    func testPCTabShowsItsScreenAndFiles() {
        let app = readFixtureApp()
        openTab("pc", app)
        for id in ["photos", "files", "paste", "copy"] { XCTAssertTrue(app.buttons["hub.pc.\(id)"].waitForExistence(timeout: 8), id) }
        XCTAssertTrue(app.buttons["hub.work.screen"].exists)
        let documents = app.buttons["hub.pc.folder.Documents"]
        XCTAssertTrue(documents.waitForExistence(timeout: 10))
        sleep(1)
        capture("PC")
        if !waitUntilHittable(documents, timeout: 3) { app.swipeUp() }
        documents.tap()
        let list = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Shopping list.txt")).firstMatch
        XCTAssertTrue(app.navigationBars["Documents"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitUntilHittable(list, timeout: 8))
        sleep(1)
        capture("PC folder")
        list.tap()
        XCTAssertTrue(app.navigationBars["Shopping list.txt"].waitForExistence(timeout: 20), "The file opens on the phone")
        // The system draws the text itself, in its own process and a little later.
        sleep(6)
        capture("PC file on the phone")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Documents"].waitForExistence(timeout: 8))
    }

    /// Files: by time and as pictures, found by what is inside them, renamed,
    /// deleted and brought back.
    @MainActor
    func testFilesAreFoundAndTidied() {
        let app = readFixtureApp()
        openData("files", app)
        func file(_ name: String) -> XCUIElement { app.buttons["hub.files.file.\(name)"].firstMatch }
        XCTAssertTrue(file("Balcony at noon.jpg").waitForExistence(timeout: 15))
        XCTAssertFalse(file("sunset_times.py").exists, "Program files have a part of their own")
        sleep(2)
        capture("Files")
        app.buttons["hub.files.kind.picture"].tap()
        XCTAssertTrue(file("Plant list.txt").waitForNonExistence(timeout: 5))
        app.buttons["hub.files.view"].tap()
        app.buttons.matching(NSPredicate(format: "label == %@", "Pictures")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        sleep(2)
        capture("Files as pictures")
        app.buttons["hub.files.view"].tap()
        app.buttons["List"].firstMatch.tap()
        app.buttons["hub.files.kind.all"].tap()

        let search = app.textFields["hub.files.search"]
        search.tap()
        search.typeText("balcony")
        XCTAssertTrue(app.staticTexts["On your PC"].waitForExistence(timeout: 10))
        XCTAssertTrue(file("Plant list.txt").exists, "Found by the words inside it")
        XCTAssertFalse(file("Kitchen window.jpg").exists)
        capture("Files found")
        app.buttons["Clear search"].firstMatch.tap()
        app.swipeDown()

        let photo = file("Balcony at noon.jpg")
        XCTAssertTrue(waitUntilHittable(photo, timeout: 8))
        photo.press(forDuration: 1.2)
        let rename = app.buttons["Rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        sleep(1)
        capture("File options")
        rename.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" in June")
        app.alerts.buttons["Rename"].tap()
        let renamed = file("Balcony at noon in June.jpg")
        XCTAssertTrue(waitUntilHittable(renamed, timeout: 8), "The ending stays")
        renamed.tap()
        XCTAssertTrue(app.navigationBars["Balcony at noon in June.jpg"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["hub.file.picture"].firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        capture("File opened")
        app.buttons["hub.files.more"].tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["hub.files.undo"].waitForExistence(timeout: 8))
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The search does not come back by itself")
        sleep(1)
        capture("File deleted")
        app.buttons["hub.files.view"].tap()
        app.buttons["Recently deleted"].firstMatch.tap()
        let recover = app.buttons["Recover Balcony at noon in June.jpg"]
        XCTAssertTrue(waitUntilHittable(recover, timeout: 8))
        sleep(1)
        capture("Files deleted lately")
        recover.tap()
        XCTAssertTrue(recover.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(renamed, timeout: 8))
        app.buttons["hub.files.pc"].tap()
        let documents = app.buttons["hub.pc.place.Documents"]
        XCTAssertTrue(waitUntilHittable(documents, timeout: 8))
        documents.tap()
        XCTAssertTrue(app.navigationBars["Documents"].waitForExistence(timeout: 8))
        sleep(2)
        capture("PC folder from Files")
    }

    /// Data keeps notes, apps, 3D models and files apart.
    @MainActor
    func testDataKeepsItsPartsApart() {
        let app = readFixtureApp()
        for section in ["notes", "apps", "models", "files"] {
            openData(section, app)
            XCTAssertTrue(app.buttons["hub.data.\(section)"].isSelected, section)
        }
        sleep(1)
        capture("Files in Data")
        // A swipe goes to the part beside it.
        app.swipeRight()
        let models = app.buttons["hub.data.models"]
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: models)
        XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 5), .completed, "Swiping back from Files opens 3D models")
    }

    /// A real finger lands beside the symbol and slides a little. Every such
    /// touch must count the first time.
    @MainActor
    func testButtonsWorkWithACarelessFinger() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        // Back leads to the projects, where the chat was opened from.
        let back = app.buttons["hub.chat.home"], main = app.buttons["hub.chat.main"]
        // A reply is running in this chat all the while.
        for (x, y, slide) in [(0.12, 0.5, 0.0), (0.9, 0.85, 0.0), (0.5, 0.5, 14.0), (0.4, 0.5, 34.0)] as [(CGFloat, CGFloat, CGFloat)] {
            openMain(app)
            XCTAssertTrue(waitUntilOnScreen(back, timeout: 10))
            sloppyTap(back, x, y, slide: slide)
            XCTAssertTrue(waitUntilHittable(main, timeout: 5), "Back at \(x), \(y), sliding \(slide)")
        }
        app.terminate()
        for (x, y) in [(0.08, 0.5), (0.9, 0.12), (0.5, 0.95)] as [(CGFloat, CGFloat)] {
            let viewer = readFixtureApp(extraArguments: ["--hub-native-live-fixture", "pc"])
            let float = viewer.descendants(matching: .any)["hub.live.float"].firstMatch, close = viewer.buttons["hub.live.close"]
            XCTAssertTrue(float.waitForExistence(timeout: 30))
            float.tap()
            XCTAssertTrue(waitUntilOnScreen(close, timeout: 15))
            // A tap on the picture hides the other controls, never Close.
            viewer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
            XCTAssertTrue(close.exists)
            sloppyTap(close, x, y, slide: 4)
            XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Close at \(x), \(y)")
            viewer.terminate()
        }
    }

    /// Pulled up a little and let go, the drawer goes back; pulled up it stays,
    /// and pulled down by its top it closes.
    @MainActor
    func testTheDrawerFollowsTheFinger() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        let assistant = app.buttons["hub.tab.assistant"], close = app.buttons["hub.drawer.close"]
        XCTAssertTrue(waitUntilOnScreen(assistant, timeout: 20))
        let start = assistant.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -45)), withVelocity: 60, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertFalse(close.exists, "Let go after a little way: down again, and no chat opened")
        XCTAssertFalse(app.buttons["hub.chat.home"].exists)
        openDrawer(app)
        XCTAssertTrue(waitUntilOnScreen(close, timeout: 8))
        sleep(1)
        capture("Drawer pulled up")
        let top = close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 320)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Pulled down again")
        XCTAssertTrue(waitUntilHittable(assistant, timeout: 5))
    }

    /// Another app for a moment, or iOS ending HUB: the chat and its unsent words stay.
    @MainActor
    func testComingBackShowsTheSameChat() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-keep-place"])
        // A second try starts in the chat the first one left open.
        if app.buttons["hub.chat.home"].waitForExistence(timeout: 3) { app.buttons["hub.chat.home"].tap() }
        openMain(app)
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("Half a thought")
        // A slow Mac still hands over letters after typing returns.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ENDSWITH %@", "Half a thought"), object: draft)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 15), .completed)
        let words = draft.value as? String
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.buttons["hub.chat.home"].waitForExistence(timeout: 8), "Still in the chat")
        XCTAssertEqual(draft.value as? String, words)
        // More than once: it once came back to Home instead.
        for round in 1...3 {
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.terminate()
            launchQuietly(app)
            let again = app.buttons["hub.chat.home"].waitForExistence(timeout: 20)
            let notes = app.staticTexts["hub.place.notes"]
            XCTAssertTrue(again, "Round \(round): the chat opens again after iOS ended the app. \(notes.exists ? notes.label : "no notes")")
            XCTAssertEqual(draft.value as? String, words)
        }
        capture("Back in the same chat")
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.tile.stocks"], timeout: 8))
    }

    @MainActor
    private func sloppyTap(_ element: XCUIElement, _ x: CGFloat, _ y: CGFloat, slide: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        if slide == 0 { start.tap() } else { start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: slide, dy: 2))) }
    }

    /// Holds the assistant in the bar and swipes up: projects and earlier chats.
    @MainActor
    private func openDrawer(_ app: XCUIApplication) {
        let assistant = app.buttons["hub.tab.assistant"]
        XCTAssertTrue(waitUntilOnScreen(assistant, timeout: 20))
        let start = assistant.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)))
        XCTAssertTrue(app.buttons["hub.drawer.close"].waitForExistence(timeout: 8), "Projects and chats come up")
    }

    /// Opens the ongoing conversation, the first row of the projects.
    @MainActor
    private func openMain(_ app: XCUIApplication) {
        let main = app.buttons["hub.chat.main"]
        if !main.exists { openDrawer(app) }
        XCTAssertTrue(waitUntilOnScreen(main, timeout: 10))
        touch(main, app)
        XCTAssertTrue(app.descendants(matching: .any)["hub.chat.home"].firstMatch.waitForExistence(timeout: 10), "The chat opens")
    }

    @MainActor
    func testNativeChatStopWaitsForTheTurnToEndAndKeepsTheDraft() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        openMain(app)
        XCTAssertTrue(app.staticTexts["Collecting fixture references…"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.images["Fixture screenshot.png"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Save screenshot to Files"].exists)

        let more = app.buttons["hub.chat.more"], voice = app.buttons["hub.chat.voice"], stop = app.buttons["hub.chat.stop"]
        let dictate = app.buttons["hub.chat.dictate"]
        XCTAssertTrue(more.exists && dictate.exists && stop.exists)
        XCTAssertFalse(voice.exists, "While it works the round button stops it")
        XCTAssertLessThanOrEqual(more.frame.maxX, dictate.frame.minX)
        XCTAssertLessThanOrEqual(dictate.frame.maxX, stop.frame.minX)
        XCTAssertEqual(more.frame.midY, stop.frame.midY, accuracy: 4, "One slim row")
        capture("Conversation before Stop")
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        draft.tap()
        let dismissKeyboard = app.buttons["Hide keyboard"]
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 15), "The keyboard opens")
        draft.typeText("Keep this draft")
        // With something typed the round button sends; Stop stands apart.
        let send = app.buttons["hub.chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5) && send.isEnabled, "A message can be sent while it works")
        XCTAssertLessThanOrEqual(stop.frame.maxX, send.frame.minX)
        capture("Writing while it works")
        stop.tap()
        XCTAssertTrue(app.staticTexts["Stopped"].waitForExistence(timeout: 8))
        XCTAssertFalse(stop.exists)
        XCTAssertFalse(dismissKeyboard.exists)
        XCTAssertFalse(app.staticTexts["Collecting fixture references…"].exists)
        XCTAssertEqual(draft.value as? String, "Keep this draft")
        XCTAssertTrue(app.buttons["hub.chat.send"].isEnabled)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Conversation after Stop")
        // The steps are one line in the chat's menu, not a second tab.
        XCTAssertFalse(app.segmentedControls.firstMatch.exists, "No Chat/Trajectory tab bar")
        app.buttons["Chat options"].firstMatch.tap()
        let steps = app.buttons["hub.chat.trajectory"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        steps.tap()
        XCTAssertTrue(app.buttons["Back to chat"].waitForExistence(timeout: 3))
        sleep(1)
        capture("Steps")
        app.buttons["Back to chat"].tap()

        more.tap()
        XCTAssertTrue(app.buttons["hub.chat.photos"].waitForExistence(timeout: 5) && app.buttons["hub.chat.files"].exists)
        for title in ["Paste", "Skills", "New research", "Your research", "Instructions", "Made in this chat"] { XCTAssertTrue(app.buttons[title].exists, title) }
        sleep(1)
        capture("Plus menu")
        app.buttons["Made in this chat"].tap()
        let file = app.buttons["hub.chat.output.\(String(repeating: "d", count: 64))"]
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        XCTAssertTrue(app.staticTexts["Fixture meeting notes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save to Files"].exists)
        XCTAssertTrue(app.buttons["Share output"].exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Conversation file output")
    }

    /// Skills from the plus menu: in groups, switched, opened, changed, added.
    @MainActor
    func testNativeKnowledgeSkillsFindsExistingWorkflows() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-skills-fixture"])
        openMain(app)
        let mark = app.buttons["hub.chat.skill.learn"]
        XCTAssertTrue(mark.waitForExistence(timeout: 15), "A reply says which skill it was made with")
        XCTAssertTrue(app.buttons["hub.chat.skill.deep-research"].exists && app.buttons["hub.chat.skill.weekly-review"].exists)
        sleep(1)
        capture("Skills used in a chat")
        // The picture in the newest reply can leave it above the screen.
        for _ in 0..<6 where !waitUntilHittable(mark, timeout: 1) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(waitUntilHittable(mark, timeout: 5), "Scrolling back reaches the earlier reply")
        mark.tap()
        XCTAssertTrue(app.navigationBars["Learn"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["hub.skill.instructions"].waitForExistence(timeout: 8))
        sleep(1)
        capture("Skill opened from a chat")
        app.navigationBars.buttons.firstMatch.tap()

        let more = app.buttons["hub.chat.more"]
        XCTAssertTrue(waitUntilHittable(more, timeout: 8))
        more.tap()
        let entry = app.buttons["hub.chat.add.commands"]
        XCTAssertTrue(waitUntilHittable(entry, timeout: 5))
        entry.tap()
        let learn = app.buttons["hub.skills.open.learn"]
        XCTAssertTrue(learn.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["What HUB can do"].exists, "Commands and tools are on a page of their own")
        sleep(1)
        capture("Skills")
        let toggle = app.switches["hub.skills.switch.canvas-design"]
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.tap()
        XCTAssertTrue(waitForValue("0", of: toggle))
        app.swipeUp()
        XCTAssertTrue(app.buttons["hub.skills.open.label-photo"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["hub.skills.switch.label-photo"].value as? String, "0")
        sleep(1)
        capture("Skills further down")

        let search = app.textFields["Find a skill"]
        search.tap()
        search.typeText("Weekly")
        let review = app.buttons["hub.skills.open.weekly-review"]
        XCTAssertTrue(waitUntilHittable(review, timeout: 5))
        XCTAssertFalse(learn.exists)
        review.tap()
        XCTAssertTrue(app.buttons["hub.skill.edit"].waitForExistence(timeout: 5))
        sleep(1)
        capture("Own skill")
        app.buttons["hub.skill.edit"].tap()
        let content = app.textViews["hub.skill.content"]
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        XCTAssertEqual(content.value as? String, "Gather the latest updates.")
        XCTAssertFalse(app.buttons["hub.skill.save"].isEnabled)
        sleep(1)
        capture("Skill editor")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitUntilHittable(app.buttons["hub.skill.edit"], timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Clear search"].firstMatch.tap()

        let new = app.buttons["hub.skills.new"]
        for _ in 0..<4 where !new.isHittable { app.swipeUp() }
        XCTAssertTrue(waitUntilHittable(new, timeout: 5))
        new.tap()
        let name = app.textFields["hub.skill.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["hub.skill.describe"].exists)
        sleep(1)
        capture("New skill")
        name.tap()
        name.typeText("Bread day")
        let when = app.textViews["hub.skill.when"]
        when.tap()
        when.typeText("When I bake bread")
        // What is missing is said, instead of a button that does nothing.
        let save = app.buttons["hub.skill.save"]
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(app.buttons["Cancel"].exists, "Changes are not lost by going back")
        save.tap()
        let refusal = app.alerts["Not saved"]
        XCTAssertTrue(refusal.waitForExistence(timeout: 5))
        XCTAssertTrue(refusal.staticTexts["Write what to do. That is the skill itself."].exists)
        sleep(1)
        capture("Skill that cannot be saved yet")
        refusal.buttons["OK"].tap()
        sleep(1)
        content.tap()
        content.typeText("Start the dough in the morning.")
        save.tap()
        let bread = app.buttons["hub.skills.open.bread-day"]
        XCTAssertTrue(waitUntilHittable(bread, timeout: 8), "It stands with the user's own")
        bread.tap()
        let use = app.buttons["hub.skill.use"]
        XCTAssertTrue(waitUntilHittable(use, timeout: 5))
        use.tap()
        XCTAssertTrue(waitUntilHittable(more, timeout: 8))
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        XCTAssertEqual((draft.value as? String)?.trimmingCharacters(in: .whitespaces), "Use the \"Bread day\" skill:")
        sleep(1)
        capture("Skill chosen for a message")
        XCTAssertEqual(app.webViews.count, 0)
    }

    @MainActor
    private func waitForValue(_ value: String, of element: XCUIElement) -> Bool {
        let changed = NSPredicate { item, _ in (item as? XCUIElement)?.value as? String == value }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: element)], timeout: 5) == .completed
    }

    /// A visual the model made with hub_present opens as a canvas in the chat
    /// and runs its own script.
    @MainActor
    func testChatShowsAnInteractiveVisualFromTheModel() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture", "--hub-native-canvas-fixture", "--hub-native-voice-bar-fixture"])
        openMain(app)
        let title = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Pendulum simulator")).firstMatch
        let found = title.waitForExistence(timeout: 15)
        capture("Chat canvas state")
        if !found, app.buttons["Open canvas"].exists { app.buttons["Open canvas"].tap() }
        XCTAssertTrue(found || title.waitForExistence(timeout: 5), "Canvas title")
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20))
        // The web content loads its script after the view appears; slow runners need longer.
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 120), "The visual's own controls are shown")
        sleep(1)
        capture("Chat canvas")
        app.buttons["Expand canvas"].tap()
        sleep(1)
        capture("Chat canvas expanded")
        // Closing the visual leaves a card in the chat that opens it again.
        app.buttons["Hide canvas"].tap()
        let reopen = app.buttons["hub.chat.visual.reopen"]
        if !reopen.waitForExistence(timeout: 3) { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        capture("Chat canvas closed")
        reopen.tap()
        XCTAssertTrue(app.buttons["Hide canvas"].waitForExistence(timeout: 5))
        // A running voice call sits at the bottom within thumb reach, with the
        // user's words live and the only camera button.
        let bar = app.buttons["hub.voice.bar"]
        XCTAssertTrue(bar.exists)
        XCTAssertTrue(app.buttons["End voice call"].exists)
        XCTAssertGreaterThan(bar.frame.midY, app.windows.firstMatch.frame.height * 0.6, "The call bar is at the bottom")
        XCTAssertTrue(app.descendants(matching: .any)["hub.voice.hearing"].exists, "What the user says shows live")
        XCTAssertFalse(app.buttons["hub.chat.video"].exists, "One camera button during a call")
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 60), "The visual works again after reopening")
        sleep(1)
        capture("Call bar")

        // Video: the live camera with HUB's overlays (a stand-in scene here,
        // since the simulator has no camera).
        app.buttons["hub.voice.video"].tap()
        let close = app.buttons["hub.camera.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        sleep(2)
        capture("Video call overlays")
        app.buttons["Show what HUB sees"].tap()
        sleep(1)
        capture("Video call marks")
        app.buttons["Hide what HUB sees"].tap()
        // The other shapes: a text card, a way, an area and "not this one"; and a tap says "this one".
        app.buttons["hub.camera.clear"].tap()
        app.otherElements["hub.camera.picture"].coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.5)).tap()
        sleep(2)
        capture("Video call text and paths")
        close.tap()
        XCTAssertTrue(app.buttons["Hide canvas"].waitForExistence(timeout: 5))

        // During the call there is one bar: the chat's own message box steps aside.
        XCTAssertFalse(app.buttons["hub.chat.more"].exists, "One bar during a call")

        // No side drawers: in a chat the left edge goes back.
        func swipe(from x: CGFloat, to endX: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.55))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.55)))
        }
        swipe(from: 0.995, to: 0.3)
        XCTAssertFalse(app.buttons["Close panel"].waitForExistence(timeout: 2), "The right edge opens no drawer")
        // This chat was opened from the projects, so that is where back leads.
        swipe(from: 0.005, to: 0.8)
        let closeProjects = app.buttons["hub.drawer.close"]
        XCTAssertTrue(waitUntilOnScreen(closeProjects, timeout: 8))
        touch(closeProjects, app)
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: closeProjects)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed, "The projects close, also during a call")
        XCTAssertTrue(waitUntilOnScreen(app.buttons["hub.tab.home"], timeout: 8))
        sleep(1)
        capture("Home during a call")
    }

    /// Screenshots of the task and settings screens for visual review. A
    /// screen that cannot be reached is skipped; the tour asserts nothing.
    @MainActor
    func testNativeScreenTourForVisualReview() {
        let app = readFixtureApp()
        let tools = app.buttons["Workspace tools"]
        guard tools.waitForExistence(timeout: 20) else { return }
        tools.tap()
        let tasks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Schedule")).firstMatch
        if waitUntilHittable(tasks, timeout: 6) {
            sleep(1)
            tasks.tap()
            if !app.navigationBars["Schedule"].waitForExistence(timeout: 6), tasks.exists { tasks.tap() }
            sleep(3)
            capture("Schedule")
            backToHome(app)
            guard waitUntilHittable(tools, timeout: 6) else { return }
            tools.tap()
        }
        let settings = app.buttons["Settings"].firstMatch
        let general = app.buttons["hub.settings.general"].firstMatch
        guard waitUntilHittable(settings, timeout: 8) else { return }
        settings.tap()
        if !general.waitForExistence(timeout: 8), waitUntilHittable(settings, timeout: 3) { settings.tap() }
        guard general.waitForExistence(timeout: 8) else { return }
        capture("Settings")
        for title in ["Instructions", "Speech", "Tools", "Knowledge AI", "Email", "All models"] {
            let row = app.buttons[title].firstMatch
            if !row.exists || !row.isHittable { app.swipeUp(); sleep(1) }
            guard row.exists, row.isHittable else { continue }
            row.tap()
            sleep(3)
            capture(title)
            if title == "Speech" {
                app.swipeUp()
                sleep(1)
                capture("How it talks")
                app.swipeUp()
                sleep(1)
                capture("Speech end")
                app.swipeDown()
                app.swipeDown()
                sleep(1)
            }
            let back = app.navigationBars.buttons["Settings"].firstMatch
            guard back.exists, back.isHittable else { return }
            back.tap()
            guard app.navigationBars["Settings"].waitForExistence(timeout: 5) else { return }
        }
        capture("Settings end")
        app.swipeDown()
        sleep(1)
        // One of the modes last: it goes deeper.
        let models = app.buttons["hub.settings.models"].firstMatch
        guard models.waitForExistence(timeout: 5), models.isHittable else { return }
        models.tap()
        let chat = app.descendants(matching: .any)["hub.modes.row.Smart"].firstMatch
        guard chat.waitForExistence(timeout: 6) else { return }
        chat.tap()
        sleep(2)
        capture("One mode")
        let last = app.buttons["hub.mode.told"].firstMatch
        for _ in 0..<6 where !(last.exists && last.isHittable) { app.swipeUp(); sleep(1) }
        guard last.exists, last.isHittable else { return }
        last.tap()
        sleep(3)
        capture("What the model is told")
    }

    /// Settings, Knowledge AI: the photo switch is off, and the tidy-up is shown, applied and undone.
    @MainActor
    func testKnowledgeTidyUp() {
        let app = readFixtureApp()
        let tools = app.buttons["Workspace tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        tools.tap()
        let settings = app.buttons["Settings"].firstMatch, general = app.buttons["hub.settings.general"].firstMatch
        XCTAssertTrue(waitUntilHittable(settings, timeout: 8))
        settings.tap()
        if !general.waitForExistence(timeout: 8), waitUntilHittable(settings, timeout: 3) { settings.tap() }
        XCTAssertTrue(general.waitForExistence(timeout: 8))
        func scrollTo(_ element: XCUIElement) {
            for _ in 0..<8 where !waitUntilHittable(element, timeout: 1) { app.swipeUp() }
        }
        let knowledge = app.buttons["Knowledge AI"].firstMatch
        scrollTo(knowledge)
        knowledge.tap()
        let photos = app.switches["hub.knowledge.photos"].firstMatch
        XCTAssertTrue(app.navigationBars["Knowledge AI"].waitForExistence(timeout: 8))
        scrollTo(photos)
        XCTAssertEqual(photos.value as? String, "0", "Photos stay on the PC until the owner turns this on")
        capture("Knowledge AI photos")
        let tidy = app.buttons["Tidy up what HUB knows about me"].firstMatch
        scrollTo(tidy)
        tidy.tap()
        let look = app.buttons["Look for repeats"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 8))
        capture("Tidy up")
        look.tap()
        let apply = app.buttons["hub.tidy.apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 8))
        XCTAssertEqual(apply.label, "Remove 3 repeats")
        capture("Tidy up preview")
        apply.tap()
        let undo = app.buttons["hub.tidy.undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        capture("Tidy up applied")
        undo.tap()
        XCTAssertTrue(app.staticTexts["Undone. The facts are back."].waitForExistence(timeout: 8))
        capture("Tidy up undone")
    }

    /// Everything as a list, from the Brain tab's menu.
    @MainActor
    private func openKnowledge(_ app: XCUIApplication) {
        openTab("brain", app)
        let add = app.buttons["Add to your brain"], list = app.buttons["Everything as a list"]
        XCTAssertTrue(waitUntilOnScreen(add, timeout: 20))
        touch(add, app)
        XCTAssertTrue(waitUntilHittable(list, timeout: 8))
        list.tap()
        XCTAssertTrue(app.navigationBars["Knowledge"].waitForExistence(timeout: 10))
        sleep(1)
    }

    /// Pages slide in from the right; their back buttons lead Home again.
    @MainActor
    private func backToHome(_ app: XCUIApplication) {
        let tools = app.buttons["Workspace tools"], home = app.buttons["hub.tab.home"]
        for _ in 0..<5 {
            // A page can cover the tab bar while the bar still counts as there,
            // so every page is closed first.
            let back = app.navigationBars.buttons.firstMatch
            if back.exists && back.isHittable {
                back.tap()
                sleep(1)
                continue
            }
            guard waitUntilHittable(home, timeout: 5) else { continue }
            home.tap()
            if waitUntilHittable(tools, timeout: 15) { return }
            // iOS 27 can call a visible button "not hittable" here. What counts is
            // whether a finger on it opens the menu.
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "Home not hittable"; tree.lifetime = .keepAlways; add(tree)
            XCTAssertTrue(tools.exists && home.isSelected, "Home is back")
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: tools.frame.midX, dy: tools.frame.midY)).tap()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5), "A touch on Home's menu opens it")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.78)).tap()
            sleep(1)
            return
        }
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        // Asking whether something can be tapped while a page is still moving, and
        // it has no place on the screen yet, fails the whole test. Its frame goes first.
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists {
                let frame = element.frame
                if !frame.isEmpty, XCUIApplication().frame.contains(CGPoint(x: frame.midX, y: frame.midY)), element.isHittable { return true }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < end
        return false
    }

    /// There, enabled and at rest on the screen. The test tools can call a
    /// visible button "not hittable" for a long time; what a finger on it does
    /// is checked right after instead.
    @MainActor
    private func waitUntilOnScreen(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        var last = CGRect.null
        repeat {
            if element.exists, element.isEnabled {
                let frame = element.frame
                if !frame.isEmpty, frame == last, XCUIApplication().frame.contains(CGPoint(x: frame.midX, y: frame.midY)) { return true }
                last = frame
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < end
        return false
    }

    /// A finger on the middle of something, wherever it is.
    @MainActor
    private func touch(_ element: XCUIElement, _ app: XCUIApplication) {
        let frame = element.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    /// The system's share sheet runs outside the app and names its parts
    /// differently from one iOS to the next, so any of them counts.
    @MainActor
    private func waitForShareSheet(_ app: XCUIApplication) -> Bool {
        let parts = app.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@ OR identifier IN %@", ["Save to Files", "Copy", "AirDrop"], ["ActivityListView", "header.closeButton"]))
        return parts.firstMatch.waitForExistence(timeout: 30)
    }

    /// Closes it with its button, else with a finger where that button is, else by pulling it down.
    @MainActor
    private func closeShareSheet(_ app: XCUIApplication, until page: XCUIElement) -> Bool {
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        for step in 0..<4 {
            let named = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "header.closeButton", "Close")).firstMatch
            if named.exists, named.isHittable { named.tap() }
            else if step % 2 == 0 { at(0.905, 0.126).tap() }
            else { at(0.5, 0.11).press(forDuration: 0.05, thenDragTo: at(0.5, 0.95)) }
            if waitUntilHittable(page, timeout: 6) { return true }
        }
        return false
    }

    /// The test tools copy every system log line of the app to the console,
    /// which made the app itself wait on a slow Mac.
    @MainActor
    private func launchQuietly(_ app: XCUIApplication) {
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
        app.launchEnvironment["OS_ACTIVITY_MODE"] = "disable"
        app.launch()
    }

    @MainActor
    private func readFixtureApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--hub-native-home-fixture", "--hub-native-read-fixture",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extraArguments
        launchQuietly(app)
        return app
    }
}
