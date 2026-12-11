import CoreGraphics
import XCTest

final class HubWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testNativeHomeDrawersPlannerAndKeyboard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--hub-native-home-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.webViews.count, 0)
        let add = app.buttons["More actions"]
        let voice = app.buttons["Speak"]
        let send = app.buttons["hub.home.send"]
        let dictate = app.buttons["hub.home.dictate"]
        XCTAssertTrue(add.exists && dictate.exists && voice.exists && send.exists)
        XCTAssertEqual(dictate.label, "Type with your voice")
        XCTAssertLessThanOrEqual(add.frame.maxX, dictate.frame.minX)
        XCTAssertLessThanOrEqual(dictate.frame.maxX, voice.frame.minX)
        XCTAssertLessThanOrEqual(voice.frame.maxX, send.frame.minX)
        capture("Home")
        // Home keeps Knowledge compact: no graph controls, just the domain strip.
        XCTAssertFalse(app.buttons["Zoom in"].exists)
        add.tap()
        XCTAssertTrue(app.buttons["Research…"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Choose character"].exists)
        XCTAssertTrue(app.buttons["Files"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let menuClosed = { XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["Research…"]) }
        if XCTWaiter.wait(for: [menuClosed()], timeout: 4) != .completed {
            capture("Menu still open")
            if add.isHittable { add.tap() }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [menuClosed()], timeout: 5), .completed)

        // No side drawers: the header's Channels button opens the channel list.
        XCTAssertFalse(app.buttons["Close panel"].exists)
        app.buttons["hub.home.channels"].tap()
        XCTAssertTrue(app.buttons["hub.channel.main"].waitForExistence(timeout: 5))
        backToHome(app)
        app.buttons["Workspace tools"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        capture("Workspace tools")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        let toolsClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["Settings"])
        XCTAssertEqual(XCTWaiter.wait(for: [toolsClosed], timeout: 5), .completed)

        // Home's Your day card is short: today, tomorrow and the to-dos for soon.
        let todo = app.buttons["hub.planner.todo.11111111-1111-4111-8111-111111111111"]
        if !todo.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(todo.waitForExistence(timeout: 7))
        XCTAssertFalse(app.buttons["hub.planner.agenda"].exists, "The full agenda lives on the Your day page")
        XCTAssertTrue(app.descendants(matching: .any)["hub.home.week"].exists, "Home shows this week")

        let composer = app.descendants(matching: .any)["hub.home.draft"].firstMatch
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Hide keyboard"].exists, "Home puts the keyboard away by scrolling, not a button")
        composer.typeText("Fixture draft")
        XCTAssertEqual(composer.value as? String, "Fixture draft")
        capture("Composer keyboard")
        // Scrolling the page (here, a drag on a visible card) puts the keyboard away.
        // Drag inside the visible part of the page, above the keyboard and composer.
        func dragPage(from start: CGFloat, to end: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: end)))
        }
        dragPage(from: 0.32, to: 0.18)
        let keyboard = app.keyboards.firstMatch
        let gone = { XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard) }
        if XCTWaiter.wait(for: [gone()], timeout: 5) != .completed {
            capture("Keyboard after scroll")
            dragPage(from: 0.18, to: 0.36)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [gone()], timeout: 5), .completed)
        XCTAssertEqual(composer.value as? String, "Fixture draft")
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
        XCTAssertEqual(graph.value as? String, "2D")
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
        if !record.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(record.waitForExistence(timeout: 5))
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
        let review = app.buttons["Review proposed changes"]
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
        let general = app.descendants(matching: .any)["hub.settings.general"].firstMatch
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

        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 5))
        for value in ["Dark", "English", "Conversation text size · 16", "Steer current turn", "Compact"] {
            let preference = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", value, value)).firstMatch
            if !preference.exists { app.swipeUp() }
            XCTAssertTrue(preference.exists, "Missing preference \(value)")
        }
        XCTAssertEqual(app.webViews.count, 0)
        capture("General settings")

        app.navigationBars["General"].buttons["Settings"].tap()
        // One assistant with three models instead of characters and personalities.
        XCTAssertFalse(app.descendants(matching: .any)["hub.settings.voice-personalities"].exists)
        let models = app.descendants(matching: .any)["hub.settings.models"].firstMatch
        XCTAssertTrue(models.waitForExistence(timeout: 5))
        models.tap()
        XCTAssertTrue(app.descendants(matching: .any)["hub.settings.models.chat"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["hub.settings.models.voice"].exists)
        capture("Models")
        app.navigationBars["Models"].buttons["Settings"].tap()
        let usage = app.descendants(matching: .any)["hub.settings.usage"].firstMatch
        if !usage.isHittable { app.swipeUp() }
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        usage.tap()
        let claude = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "86% used", "86% used")).firstMatch
        XCTAssertTrue(claude.waitForExistence(timeout: 5), "Claude Code limits are shown")
        capture("Claude Code limits")
        let remaining = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "42%", "42%")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        let updated = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Updated ")).firstMatch
        XCTAssertTrue(updated.exists)
        let credit = app.staticTexts["Account credits"].firstMatch
        if !credit.isHittable { app.swipeUp() }
        XCTAssertTrue(credit.exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Usage limits")
    }

    /// Swiping left on Home opens the channels: Main on top, then channels
    /// with their sub-channels. Each opens its one thread.
    @MainActor
    func testChannelsOpenTheirThreadAndInfo() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 20))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.55))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.55)))
        let main = app.buttons["hub.channel.main"]
        if !main.waitForExistence(timeout: 5) {
            capture("Home after swipe left")
            app.buttons["hub.home.channels"].tap()
        }
        XCTAssertTrue(main.waitForExistence(timeout: 5))
        sleep(1)
        print("HUB-DIAG after swipe: main hittable=\(main.isHittable) frame=\(main.frame)")
        if !main.isHittable {
            // The list a swipe opened does not take taps: compare with the button.
            capture("Channels from swipe, not hittable")
            backToHome(app)
            app.buttons["hub.home.channels"].tap()
            XCTAssertTrue(main.waitForExistence(timeout: 5))
            print("HUB-DIAG after button: main hittable=\(main.isHittable)")
        }
        let thesis = app.buttons["hub.channel.\(Self.thesis)"]
        let chapter = app.buttons["hub.channel.\(Self.chapter)"]
        XCTAssertTrue(thesis.waitForExistence(timeout: 8))
        XCTAssertTrue(chapter.exists, "Sub-channels sit under their channel")
        XCTAssertLessThan(main.frame.minY, thesis.frame.minY)
        XCTAssertLessThan(thesis.frame.minY, chapter.frame.minY)
        XCTAssertGreaterThan(chapter.frame.minX, thesis.frame.minX - 1)
        capture("Channels")

        let thesisInfo = app.buttons["hub.channelInfo.\(Self.thesis)"]
        print("HUB-DIAG info frame=\(thesisInfo.frame) hittable=\(thesisInfo.isHittable) row=\(thesis.frame)")
        thesisInfo.tap()
        if !app.navigationBars["Thesis"].waitForExistence(timeout: 5) {
            capture("Channels after info tap")
            print("HUB-DIAG the row info button did not open channel info")
            thesis.press(forDuration: 1.2)
            let menuInfo = app.buttons["Channel info"]
            if menuInfo.waitForExistence(timeout: 3) { menuInfo.tap() }
            print("HUB-DIAG after menu: nav=\(app.navigationBars["Thesis"].waitForExistence(timeout: 5))")
        }
        XCTAssertTrue(app.navigationBars["Thesis"].waitForExistence(timeout: 5))
        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Outline.txt")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8), "A sub-channel's files show in its channel")
        capture("Channel info")
        let oldChat = app.buttons["hub.oldChat.fixture-project-chat"]
        if !oldChat.waitForExistence(timeout: 3) || !oldChat.isHittable { app.swipeUp() }
        XCTAssertTrue(oldChat.waitForExistence(timeout: 8), "The project's older chats are filed in its channel")
        XCTAssertFalse(app.buttons["hub.oldChat.fixture-old-trip"].exists, "Chats outside the project stay in Main")
        capture("Channel info older chats")
        app.swipeDown()
        app.buttons["Instructions and note"].tap()
        XCTAssertTrue(app.textViews["hub.project.note"].waitForExistence(timeout: 5))
        capture("Project instructions and note")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Thesis"].waitForExistence(timeout: 5))
        let done = app.navigationBars["Thesis"].buttons["Done"]
        if done.exists { done.tap() } else { app.navigationBars.buttons.firstMatch.tap() }

        // Thesis opens its thread, with a line between days.
        XCTAssertTrue(thesis.waitForExistence(timeout: 5))
        thesis.tap()
        XCTAssertTrue(app.staticTexts["Add a short limitations section."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Yesterday"].exists && app.staticTexts["Today"].exists, "Day dividers")
        XCTAssertTrue(app.buttons["hub.chat.channelInfo"].exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Thread with day dividers")
        app.buttons["hub.chat.home"].tap()
        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 5))

        // Main's older chats open read-only, with a way into the thread.
        app.buttons["hub.home.channels"].tap()
        XCTAssertTrue(app.buttons["Main info"].waitForExistence(timeout: 5))
        app.buttons["Main info"].tap()
        let trip = app.buttons["hub.oldChat.fixture-old-trip"]
        if !trip.waitForExistence(timeout: 5) || !trip.isHittable { app.swipeUp() }
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        trip.tap()
        let readOnly = app.buttons["hub.chat.readOnly"]
        XCTAssertTrue(readOnly.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["hub.chat.draft"].exists, "Old chats take no new messages")
        XCTAssertTrue(app.staticTexts["Ideas for a long weekend in October?"].waitForExistence(timeout: 5))
        capture("Old chat read-only")
        readOnly.tap()
        XCTAssertTrue(app.buttons["hub.chat.homeStrip"].waitForExistence(timeout: 8))
        capture("Main thread")
    }

    /// Scrolling up from Home shows Main's past conversation with Home as a
    /// slim line on top; that line, or the Home button, brings Home back.
    @MainActor
    func testHomeScrollsUpIntoMainAndBack() {
        let app = readFixtureApp(extraArguments: ["--hub-native-chat-fixture"])
        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 20))
        let strip = app.buttons["hub.chat.homeStrip"]
        for _ in 0..<2 where !strip.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
            _ = strip.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(strip.exists, "Pulling Home down opens Main's conversation")
        XCTAssertTrue(app.staticTexts["Fixture request"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["hub.chat.home"].exists)
        capture("Main from Home")
        strip.tap()
        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 5))
        XCTAssertFalse(strip.exists)
    }

    private static let thesis = "7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11"
    private static let chapter = "4f1b8a77-2c55-4c0e-9f6e-0d2b7a9c1e33"

    /// Opens Main's thread from the channel list.
    @MainActor
    private func openMain(_ app: XCUIApplication) {
        let channels = app.buttons["hub.home.channels"]
        XCTAssertTrue(channels.waitForExistence(timeout: 20))
        channels.tap()
        let main = app.buttons["hub.channel.main"]
        XCTAssertTrue(main.waitForExistence(timeout: 5))
        main.tap()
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
        XCTAssertTrue(more.exists && dictate.exists && voice.exists && stop.exists)
        XCTAssertLessThanOrEqual(more.frame.maxX, dictate.frame.minX)
        XCTAssertLessThanOrEqual(dictate.frame.maxX, voice.frame.minX)
        XCTAssertLessThanOrEqual(voice.frame.maxX, stop.frame.minX)
        capture("Conversation before Stop")
        let draft = app.descendants(matching: .any)["hub.chat.draft"].firstMatch
        draft.tap()
        draft.typeText("Keep this draft")
        let dismissKeyboard = app.buttons["Hide keyboard"]
        XCTAssertTrue(dismissKeyboard.exists)
        stop.tap()
        XCTAssertTrue(app.staticTexts["Turn stopped"].waitForExistence(timeout: 8))
        XCTAssertFalse(stop.exists)
        XCTAssertFalse(dismissKeyboard.exists)
        XCTAssertFalse(app.staticTexts["Collecting fixture references…"].exists)
        XCTAssertEqual(draft.value as? String, "Keep this draft")
        XCTAssertTrue(app.buttons["hub.chat.send"].isEnabled)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Conversation after Stop")
        // The trajectory is one button in the header, not a second tab.
        XCTAssertFalse(app.segmentedControls.firstMatch.exists, "No Chat/Trajectory tab bar")
        app.buttons["hub.chat.trajectory"].tap()
        XCTAssertTrue(app.buttons["Back to chat"].waitForExistence(timeout: 3))
        sleep(1)
        capture("Trajectory")
        app.buttons["Back to chat"].tap()

        more.tap()
        app.buttons["Conversation outputs"].tap()
        let file = app.buttons["hub.chat.output.\(String(repeating: "d", count: 64))"]
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        XCTAssertTrue(app.staticTexts["Fixture meeting notes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save to Files"].exists)
        XCTAssertTrue(app.buttons["Share output"].exists)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Conversation file output")
    }

    @MainActor
    func testNativeKnowledgeSkillsFindsExistingWorkflows() {
        let app = readFixtureApp()
        openKnowledge(app)
        let manage = app.buttons["Manage Knowledge"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        app.buttons["Skills"].tap()
        let search = app.textFields["Find a skill"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("Weekly")
        let skill = app.buttons["hub.knowledge.skill.weekly-review"]
        XCTAssertTrue(skill.waitForExistence(timeout: 5))
        skill.tap()
        XCTAssertTrue(app.navigationBars["Edit skill"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["Workflow instructions"].value as? String, "Gather the latest updates.")
        XCTAssertFalse(app.textFields["Stable skill name"].isEnabled)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        XCTAssertEqual(app.webViews.count, 0)
        capture("Knowledge Skills")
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
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 10), "The visual's own controls are shown")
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
        close.tap()
        XCTAssertTrue(app.buttons["Hide canvas"].waitForExistence(timeout: 5))

        // During the call there is one bar: the chat's own message box steps aside.
        XCTAssertFalse(app.buttons["hub.chat.more"].exists, "One bar during a call")

        // No side drawers: in a chat the left edge goes back Home, and on
        // Home a swipe to the left opens the channels.
        func swipe(from x: CGFloat, to endX: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.55))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.55)))
        }
        swipe(from: 0.995, to: 0.3)
        XCTAssertFalse(app.buttons["Close panel"].waitForExistence(timeout: 2), "The right edge opens no drawer")
        swipe(from: 0.005, to: 0.8)
        XCTAssertTrue(app.buttons["hub.home.graphToggle"].waitForExistence(timeout: 5))
        swipe(from: 0.9, to: 0.15)
        XCTAssertTrue(app.buttons["hub.channel.main"].waitForExistence(timeout: 5))
        capture("Channels from Home")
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
            tasks.tap()
            sleep(3)
            capture("Schedule")
            backToHome(app)
            guard waitUntilHittable(tools, timeout: 6) else { return }
            tools.tap()
        }
        let settings = app.buttons["Settings"].firstMatch
        let general = app.descendants(matching: .any)["hub.settings.general"].firstMatch
        guard waitUntilHittable(settings, timeout: 8) else { return }
        settings.tap()
        if !general.waitForExistence(timeout: 8), waitUntilHittable(settings, timeout: 3) { settings.tap() }
        guard general.waitForExistence(timeout: 8) else { return }
        capture("Settings")
        for title in ["Models & providers", "Instructions", "Tools", "Speech", "Knowledge AI", "Telegram"] {
            let row = app.buttons[title].firstMatch
            guard row.exists, row.isHittable else { continue }
            row.tap()
            sleep(3)
            capture(title)
            let back = app.navigationBars.buttons["Settings"].firstMatch
            guard back.exists, back.isHittable else { return }
            back.tap()
            guard general.waitForExistence(timeout: 5) else { return }
        }
        // Characters last: it goes three screens deep.
        let characters = app.buttons["Models"].firstMatch
        guard characters.exists, characters.isHittable else { return }
        characters.tap()
        let mira = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Mira")).firstMatch
        guard mira.waitForExistence(timeout: 6) else { capture("Characters"); return }
        capture("Characters")
        mira.tap()
        sleep(2)
        capture("Character editor")
        let modelTab = app.buttons["Model"].firstMatch
        if modelTab.waitForExistence(timeout: 3) {
            modelTab.tap()
            let choose = app.descendants(matching: .any)["hub.character.model"].firstMatch
            if choose.waitForExistence(timeout: 8) {
                choose.tap()
                sleep(1)
                capture("Character model picker")
                let back = app.navigationBars["Model"].buttons.firstMatch
                if back.exists { back.tap(); sleep(1) }
            } else {
                capture("Character model tab")
            }
        }
        app.swipeUp()
        let lastRequest = app.buttons["Last model request"].firstMatch
        guard lastRequest.waitForExistence(timeout: 4), lastRequest.isHittable else { capture("Character editor end"); return }
        lastRequest.tap()
        sleep(3)
        capture("Last model request")
    }

    /// Knowledge opens from Graph mode: the Graph button hides Home's cards,
    /// then Explore opens the Knowledge page.
    @MainActor
    private func openKnowledge(_ app: XCUIApplication) {
        let toggle = app.buttons["hub.home.graphToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        toggle.tap()
        let explore = app.buttons["Explore knowledge"]
        XCTAssertTrue(explore.waitForExistence(timeout: 5))
        explore.tap()
        XCTAssertTrue(app.navigationBars["Knowledge"].waitForExistence(timeout: 5))
    }

    /// Pages slide in from the right; their back buttons lead Home again.
    @MainActor
    private func backToHome(_ app: XCUIApplication) {
        let tools = app.buttons["Workspace tools"]
        for _ in 0..<5 {
            if tools.exists && tools.isHittable { return }
            let back = app.navigationBars.buttons.firstMatch
            guard back.exists else { return }
            back.tap()
            sleep(1)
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
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        return XCTWaiter.wait(for: [hittable], timeout: timeout) == .completed
    }

    @MainActor
    private func readFixtureApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--hub-native-home-fixture", "--hub-native-read-fixture",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extraArguments
        app.launch()
        return app
    }
}
