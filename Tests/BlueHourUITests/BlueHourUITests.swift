import XCTest

final class BlueHourUITests: XCTestCase {
    /// Layout check on a real device: the playing screen as it is, no scenario.
    @MainActor func testScreenshotOfPlayingScreen() {
        let app = launch(reset:false)
        if app.buttons["tutorial.close"].waitForExistence(timeout:3) { app.buttons["tutorial.close"].tap() }
        _ = app.otherElements["instrument.surface"].waitForExistence(timeout:5)
        sleep(1); capture("playing-screen",app)
    }
    @MainActor func launch(reset: Bool = true, playDuringHold: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = reset ? ["--reset-calibration"] : []
        if playDuringHold { app.launchArguments.append("--ui-test-play-during-hold") }
        app.launch(); return app
    }
    @MainActor func waitValue(_ app: XCUIApplication,_ token: String,timeout:Double = 8) {
        let match = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@",token),object:app.otherElements["instrument.surface"])
        XCTAssertEqual(XCTWaiter.wait(for:[match],timeout:timeout),.completed,"waiting for \(token)")
    }
    @MainActor func waitFor(_ element: XCUIElement,_ value: String,timeout:Double = 6) {
        let match = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",value),object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[match],timeout:timeout),.completed,"waiting for \(value)")
    }
    @MainActor func waitContains(_ element: XCUIElement,_ value: String,timeout:Double = 6) {
        let match = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@",value),object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[match],timeout:timeout),.completed,"Expected \(value), got \(String(describing:element.value))")
    }
    @MainActor func capture(_ name:String,_ app:XCUIApplication) {
        let attachment = XCTAttachment(screenshot:app.screenshot()); attachment.name = name
        attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor func ready(_ element:XCUIElement) {
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"isHittable == true"),object:element)],timeout:5),.completed)
    }
    @MainActor func tap(_ surface:XCUIElement,_ x:Double,_ y:Double) {
        surface.coordinate(withNormalizedOffset:.init(dx:x,dy:y)).tap()
    }
    @MainActor func mute(_ ring:XCUIElement) {
        let origin = ring.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        origin.press(forDuration:0.01,thenDragTo:origin.withOffset(.init(dx:55,dy:0)),withVelocity:.fast,thenHoldForDuration:0)
    }
    /// Visible text stays limited to compact pitch and chord labels. Their
    /// accessibility labels may carry language; the drawn text may not.
    @MainActor func assertSymbolic(_ app: XCUIApplication,_ expected: Int) {
        let text = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertLessThanOrEqual(text.count,expected+1,"Only the compact key may be drawn: \(text)")
        for label in text {
            XCTAssertNotNil(label.range(of:"^[A-G][♯♭]?m?$",options:.regularExpression),
                            "Visible words are forbidden; only a compact key/chord is allowed: \(label)")
        }
    }
    /// Tap arms the ring, the production fixture plays one real note through the
    /// renderer, and the second tap closes the loop.
    @MainActor func record(_ app: XCUIApplication,_ ring: XCUIElement,_ slot: Int) {
        ring.tap()
        waitValue(app,"recording:\(slot);")
        ring.tap()
        waitValue(app,"recording:-1;")
    }
    @MainActor func pause(_ seconds: Double) {
        let idle = XCTNSPredicateExpectation(predicate:NSPredicate(format:"1 == 2"),object:nil)
        idle.isInverted = true
        _ = XCTWaiter.wait(for:[idle],timeout:seconds)
    }

    @MainActor func testHarmonyLoopRecordsChangesAndRestoresPaused() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        app.buttons["harmony.current"].tap()
        let ring = app.buttons["layer.4"], chord = app.buttons["layer.4"]
        ready(ring)
        // One tap arms; the fixture then performs two chord choices.
        ring.tap()
        waitContains(ring,"Recording harmony")
        pause(0.6)
        ring.tap()
        waitContains(ring,"Harmony loop")
        let first = chord.value as? String ?? ""
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",first),object:chord)],timeout:25),.completed,
                       "The recorded progression must play on its own")
        capture("v3-harmony-loop-playing",app)
        app.buttons["register.1"].tap()
        app.buttons["transport"].tap()
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        app.buttons["harmony.current"].tap(); ready(ring)
        XCTAssertFalse((ring.value as? String ?? "").contains("Recording"),"Navigation/transport must never arm the outgoing ring")
        let paused = chord.value as? String ?? ""
        let remains = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",paused),object:chord)
        remains.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for:[remains],timeout:1),.completed)
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"mode:play;")
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        app.buttons["harmony.current"].tap(); ready(ring)
        XCTAssertTrue((ring.value as? String ?? "").contains("Harmony loop"))
        app.buttons["register.1"].tap()
        app.buttons["transport"].tap()
        app.buttons["harmony.current"].tap(); ready(ring)
        let restored = chord.value as? String ?? ""
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",restored),object:chord)],timeout:25),.completed)
        capture("v3-harmony-loop-restored",app)
    }

    @MainActor func testRapidHarmonyChangesThenHoldStayVisibleDuringSolo() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-calibration","--ui-test-fast-harmony"]
        app.launch(); waitValue(app,"mode:play;")
        app.buttons["harmony.current"].tap()
        let ring = app.buttons["layer.4"]
        ready(ring); ring.tap(); waitContains(ring,"changes: 5")
        pause(2.5); ring.tap(); waitContains(ring,"Harmony loop")
        waitContains(ring,"changes: 5")
        capture("rapid-harmony-events",app)
        app.buttons["register.1"].tap(); waitValue(app,"instrument:lead;")
        let navigation = app.buttons["harmony.current"]
        waitContains(navigation,"position")
        waitContains(navigation,"changes: 5")
        let previous = navigation.value as? String ?? ""
        let moved = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",previous),object:navigation)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:3),.completed)
        capture("solo-harmony-clock",app)
        navigation.tap(); ready(ring)
        waitContains(ring,"Harmony loop")
        waitContains(ring,"changes: 5")
        app.terminate(); app.launchArguments = ["--reset-calibration","--ui-test-held-harmony"]
        app.launch(); waitValue(app,"mode:play;")
        navigation.tap(); ready(ring); ring.tap(); waitContains(ring,"changes: 1")
        pause(2); ring.tap(); waitContains(ring,"Harmony loop")
        waitContains(ring,"changes: 1")
        capture("held-harmony-one-event",app)
        app.buttons["register.1"].tap(); waitContains(navigation,"changes: 1")
        waitContains(navigation,"position")
    }

    @MainActor func testHarmonyCircleLabelsCentreResetAndNavigation() {
        let app = launch(); waitValue(app,"mode:play;")
        let current = app.buttons["harmony.current"]
        XCTAssertFalse((current.value as? String ?? "").isEmpty)
        XCTAssertFalse(app.staticTexts["key.label"].exists,"The obsolete top-right key label is gone")
        XCTAssertFalse(app.buttons["instrument.melody"].exists)
        XCTAssertFalse(app.buttons["instrument.harmony"].exists)
        XCTAssertGreaterThanOrEqual(app.buttons["register.1"].frame.height,44)
        current.tap()
        let chord = app.buttons["harmony.chord.0"]
        ready(chord)
        // Every chord carries its own compact label inside the circle.
        XCTAssertFalse(app.buttons["harmony.chord.6"].exists)
        for index in 0..<6 {
            let node = app.buttons["harmony.chord.\(index)"]
            XCTAssertTrue(node.isHittable)
            XCTAssertGreaterThanOrEqual(node.frame.width,44)
            for other in 0..<index {
                XCTAssertFalse(node.frame.intersects(app.buttons["harmony.chord.\(other)"].frame),"Chord touch regions must not overlap")
            }
        }
        let chosen = String(chord.label.split(separator:",")[0])
        chord.tap()
        XCTAssertTrue(chord.isSelected)
        XCTAssertFalse(app.staticTexts["key.label"].exists)
        capture("v3-harmony-circle",app)
        // The centre releases harmony without deleting anything.
        app.buttons["harmony.off"].tap()
        XCTAssertFalse(chord.isSelected)
        chord.tap()
        XCTAssertTrue(chord.isSelected)
        let style = app.buttons["harmony.style"]
        if !style.label.hasPrefix("Pad;") { style.tap() }
        XCTAssertTrue(style.label.hasPrefix("Pad;"))
        style.tap(); XCTAssertTrue(style.label.contains("Arpeggio"))
        capture("v3-harmony-arpeggio",app)
        app.buttons["register.1"].tap()
        ready(app.otherElements["instrument.surface"])
        XCTAssertFalse(chord.exists)
        XCTAssertEqual(current.value as? String,chosen)
        tap(app.otherElements["instrument.surface"],0.50,0.52)
        capture("v3-harmony-coloured-trace",app)
        current.tap(); ready(chord)
        XCTAssertTrue(style.label.contains("Arpeggio"))
        capture("v3-harmony-return",app)
    }

    /// Native routing must recall a fading mark at its visible centre, refresh
    /// its lifetime, and eventually remove it. Basic controls persist across a
    /// cold launch; advanced sound/fingering controls are outside this app sheet.
    @MainActor func testFadingNoteRecallAndBasicSettingsPersist() {
        let app = launch(); waitValue(app,"mode:play;")
        assertSymbolic(app,0)
        let surface = app.otherElements["instrument.surface"]
        let centre = surface.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        // Keep the real touches within the 10-second lifetime; accessibility
        // snapshot waits must not accidentally turn this into an expiry test.
        centre.tap()
        centre.withOffset(.init(dx:0,dy:-64)).tap()
        let note = (surface.value as? String ?? "").split(separator: ";").first { $0.hasPrefix("last:") }
        XCTAssertEqual(note, "last:62")
        centre.withOffset(.init(dx:54,dy:-64)).tap()
        centre.withOffset(.init(dx:0,dy:-64)).tap()
        if let note { waitValue(app, String(note) + ";") }
        waitValue(app,"rule:repeatNote;")
        capture("v4-fading-note-outlines",app)
        waitValue(app,"memory:0;",timeout:14)
        app.buttons["settings"].tap()
        let follow = app.descendants(matching:.any).matching(identifier:"sound.followHarmony").firstMatch
        ready(follow); waitFor(follow,"Off")
        assertSymbolic(app,1)
        XCTAssertFalse(app.buttons["rules.open"].exists)
        capture("follow-harmony-off",app)
        app.buttons["sound.followHarmony.on"].tap(); waitFor(follow,"On")
        capture("follow-harmony-on",app)
        app.buttons["settings.done"].tap()
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"mode:play;")
        waitValue(app,"memory:0;")
        app.buttons["settings"].tap(); ready(follow); waitFor(follow,"On")
        app.buttons["sound.followHarmony.off"].tap(); waitFor(follow,"Off")
        app.buttons["settings.done"].tap()
    }

    @MainActor func testFactorySoundsFollowInstrumentAndPersist() {
        let app = launch()
        waitValue(app,"mode:play;")
        let open = app.buttons["synth.open"]
        let selector = app.buttons["factory.open"]
        let close = app.buttons["synth.close"]
        app.buttons["register.0"].tap()
        open.tap(); ready(selector)
        XCTAssertEqual(selector.label, "Bass sounds")
        selector.tap()
        let trip = app.buttons["factory.Trip Hop Bass"]
        ready(trip); trip.tap()
        capture("bass-browser", app)
        app.buttons["factory.done"].tap()
        waitFor(selector,"Trip Hop Bass")
        capture("bass-panel", app)
        selector.tap()
        app.buttons["factory.Dusty Pluck"].tap()
        app.buttons["factory.cancel"].tap()
        waitFor(selector,"Trip Hop Bass")
        close.tap()
        open.swipeRight(); waitFor(open,"Dusty Pluck")
        app.buttons["register.1"].tap()
        waitFor(open,"Custom")
        open.tap(); app.buttons["factory.next"].tap()
        waitFor(selector,"Warm Ribbon")
        close.tap()
        app.buttons["register.0"].tap(); waitFor(open,"Dusty Pluck")
        app.terminate(); app.launchArguments = []; app.launch()
        waitValue(app,"register:0;"); waitFor(open,"Dusty Pluck")
        app.buttons["register.1"].tap(); waitFor(open,"Warm Ribbon")
        app.buttons["harmony.current"].tap()
        open.tap(); ready(selector)
        XCTAssertEqual(selector.label,"Pad sounds")
        app.buttons["factory.next"].tap()
        waitFor(selector,"Glacial Choir")
        app.buttons["harmony.sound.arpeggio"].tap()
        XCTAssertEqual(selector.label,"Arpeggio sounds")
        app.buttons["factory.next"].tap(); waitFor(selector,"Star Drops")
        app.buttons["harmony.sound.pad"].tap(); waitFor(selector,"Glacial Choir")
    }

    @MainActor func testPresetRecallWhileRecordingAndAfterRelaunch() {
        let app = launch(playDuringHold:true)
        waitValue(app,"mode:play;")
        let open = app.buttons["synth.open"]
        ready(open); open.tap()
        let cutoff = app.descendants(matching:.any).matching(identifier:"synth.cutoff").firstMatch
        ready(cutoff)
        let original = cutoff.value as? String
        app.buttons["synth.save"].tap()
        app.buttons["synth.slot.1"].tap()
        let knob = cutoff.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        knob.press(forDuration:0.05,thenDragTo:knob.withOffset(.init(dx:0,dy:-48)),withVelocity:.slow,thenHoldForDuration:0)
        guard let edited = cutoff.value as? String else { return XCTFail("Missing cutoff value") }
        XCTAssertNotEqual(original,edited)
        app.buttons["synth.save"].tap()
        app.buttons["synth.slot.3"].tap()
        capture("two-presets",app)
        app.buttons["synth.close"].tap()
        waitFor(open,"Preset 3")
        let ring = app.buttons["layer.0"]
        ring.tap(); waitValue(app,"recording:0;")
        open.tap(); waitValue(app,"recording:0;")
        open.swipeRight(); waitFor(open,"Preset 1")
        waitValue(app,"recording:0;")
        ring.tap(); waitValue(app,"layers:1;")
        app.terminate(); app.launchArguments = []; app.launch()
        waitValue(app,"mode:play;")
        waitFor(open,"Preset 1")
        open.swipeRight(); waitFor(open,"Preset 3")
        open.tap(); ready(cutoff); waitFor(cutoff,edited)
        app.buttons["synth.close"].tap()
        app.buttons["harmony.current"].tap()
        waitFor(open,"Custom")
    }

    /// The restored knob must keep its edit when system settings are reread on
    /// foreground activation, and after a cold launch.
    @MainActor func testSynthCutoffSurvivesBackgroundAndRelaunch() {
        let app = launch(); waitValue(app,"mode:play;")
        let open = app.buttons["synth.open"]
        ready(open); open.tap()
        let cutoff = app.descendants(matching:.any).matching(identifier:"synth.cutoff").firstMatch
        ready(cutoff)
        // The named sound selector is the only text on the default panel.
        XCTAssertEqual(app.staticTexts.allElementsBoundByIndex.map(\.label), ["TENOR", "Choose sound"])
        let before = cutoff.value as? String
        let knob = cutoff.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.4))
        knob.press(forDuration:0.05,thenDragTo:knob.withOffset(.init(dx:0,dy:-48)),withVelocity:.slow,thenHoldForDuration:0)
        guard let edited = cutoff.value as? String else { return XCTFail("Cutoff must expose its value") }
        XCTAssertNotEqual(edited,before,"Dragging the cutoff knob must change its value")
        app.buttons["synth.close"].tap()
        XCUIDevice.shared.press(.home); app.activate(); ready(open)
        open.tap(); ready(cutoff); waitFor(cutoff,edited)
        app.buttons["synth.close"].tap()
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"mode:play;")
        open.tap(); ready(cutoff); waitFor(cutoff,edited)
        capture("restored-symbolic-synth",app)
        app.buttons["synth.close"].tap()
    }

    /// Settings.bundle must be discoverable in iOS and its scalar edits must
    /// reach the interpreter when the app returns to the foreground.
    @MainActor func testSystemSettingsChangeNoteMemoryCapacity() {
        let app = launch(); waitValue(app,"mode:play;")
        let preferences = XCUIApplication(bundleIdentifier:"com.apple.Preferences")
        preferences.launch()
        for _ in 0..<6 {
            let back = preferences.buttons["BackButton"]
            if !back.exists { break }
            back.tap()
        }
        let apps = preferences.descendants(matching:.any).matching(identifier:"Apps").firstMatch
        for _ in 0..<8 {
            if apps.isHittable { break }
            preferences.swipeUp()
        }
        ready(apps); apps.tap()
        let instrument = preferences.descendants(matching:.any).matching(identifier:"Vibophone").firstMatch
        for _ in 0..<8 {
            if instrument.isHittable { break }
            preferences.swipeUp()
        }
        ready(instrument); instrument.tap()
        let touch = preferences.descendants(matching:.any).matching(identifier:"Touch & note memory").firstMatch
        ready(touch); touch.tap()
        let count = preferences.cells.containing(.staticText,identifier:"Remembered notes").firstMatch
        ready(count)
        XCTAssertEqual(count.buttons.firstMatch.value as? String,"10",
                      "New installations should remember ten notes: \(count.debugDescription)")
        count.tap()
        let two = preferences.buttons["2"]
        ready(two); two.tap()
        capture("system-note-memory-settings",preferences)
        app.activate(); waitValue(app,"mode:play;")
        let centre = app.otherElements["instrument.surface"].coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        centre.tap()
        centre.withOffset(.init(dx:0,dy:-64)).tap()
        centre.withOffset(.init(dx:54,dy:-64)).tap()
        waitValue(app,"memory:2;")
    }

    @MainActor func testThreeRegistersRetapOctaveAndStableNavigation() {
        let app = launch(); waitValue(app,"mode:play;")
        let controls = (0...2).map { app.buttons["register.\($0)"] }
        for control in controls {
            ready(control)
            XCTAssertGreaterThanOrEqual(control.frame.height,44)
            XCTAssertGreaterThanOrEqual(control.frame.width,44)
            XCTAssertEqual(control.frame.width,controls[0].frame.width,accuracy:1)
        }
        let frames = controls.map(\.frame)
        XCTAssertTrue(controls[1].isSelected)
        controls[1].tap(); waitValue(app,"octave:1;")
        waitFor(controls[1],"Upper octave")
        capture("next-register-upper",app)
        controls[1].tap(); waitValue(app,"octave:0;")
        controls[0].tap(); waitValue(app,"octave:-1;")
        XCTAssertTrue(controls[0].isSelected)
        controls[0].tap(); waitValue(app,"octave:0;")
        controls[2].tap(); waitValue(app,"octave:1;")
        waitFor(controls[2],"Normal octave")
        let navigation = app.buttons["harmony.current"]
        navigation.tap(); ready(app.buttons["layer.4"])
        ready(app.buttons["harmony.chord.0"])
        for (index,control) in controls.enumerated() {
            XCTAssertFalse(control.isSelected)
            XCTAssertEqual(control.frame,frames[index])
            XCTAssertEqual(control.value as? String,"Open instrument")
        }
        controls[2].tap(); waitValue(app,"instrument:lead;")
        waitFor(controls[2],"Normal octave")
        XCTAssertFalse(app.buttons["instrument.bass"].exists)
        XCTAssertFalse(app.buttons["instrument.lead"].exists)
        capture("next-register-base",app)
    }

    @MainActor func testFiveDemonstrationsCanBeTriedAndClosedWithoutAnswers() {
        let app = launch(); waitValue(app,"mode:play;")
        app.buttons["settings"].tap(); app.buttons["tutorial.open"].tap()
        waitValue(app,"mode:tutorial;"); waitValue(app,"topic:0;")
        let surface = app.otherElements["instrument.surface"]
        ready(surface)
        tap(surface,0.5,0.5); waitValue(app,"last:61;")
        // A held finger can move through the demonstration without answering a study.
        surface.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5)).press(forDuration:0.1,
            thenDragTo:surface.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5)).withOffset(.init(dx:0,dy:-60)))
        waitValue(app,"voices:0;"); waitValue(app,"topic:0;")
        // Each page is captured mid-animation, where its gesture is visible.
        let names = ["memory","registers","fingers","loops","harmony"]
        let settle = [5.9,1.3,1.0,2.6,3.4]
        app.buttons["tutorial.listen"].tap(); Thread.sleep(forTimeInterval:settle[0])
        assertSymbolic(app,0); capture("tutorial-0-\(names[0])",app)
        for topic in 1...4 {
            app.buttons["tutorial.next"].tap(); waitValue(app,"topic:\(topic);")
            Thread.sleep(forTimeInterval:settle[topic])
            assertSymbolic(app,0)
            capture("tutorial-\(topic)-\(names[topic])",app)
        }
        app.buttons["tutorial.next"].tap(); waitValue(app,"topic:0;")
        app.buttons["tutorial.previous"].tap(); waitValue(app,"topic:4;")
        for topic in [3,2] { app.buttons["tutorial.previous"].tap(); waitValue(app,"topic:\(topic);") }
        surface.tap(withNumberOfTaps:1,numberOfTouches:3)
        waitValue(app,"poly:3;"); waitValue(app,"voices:0;")
        app.buttons["tutorial.close"].tap(); waitValue(app,"mode:play;")
        // Opened from harmony, the demonstration plays on the melodic surface
        // and closing it returns to harmony.
        app.buttons["harmony.current"].tap(); ready(app.buttons["harmony.chord.0"])
        app.buttons["settings"].tap(); app.buttons["tutorial.open"].tap()
        waitValue(app,"mode:tutorial;"); waitValue(app,"instrument:lead;")
        app.buttons["tutorial.close"].tap(); ready(app.buttons["harmony.chord.0"])
        XCTAssertFalse(app.otherElements["instrument.surface"].exists,"Closing returns to the harmony circle")
        app.terminate(); app.launchArguments = []; app.launch(); ready(app.buttons["harmony.current"])
    }


    /// Arming alone records nothing; a second tap before any new note cancels it
    /// and leaves the previous take, its mute state and its audio untouched.
    @MainActor func testArmingWithoutNewNotePreservesLayerAndFlickTogglesSlot() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        let a = app.buttons["layer.0"], b = app.buttons["layer.1"]
        record(app,a,0); waitValue(app,"layers:1;")
        record(app,b,1); waitValue(app,"layers:3;")
        let origin = a.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        origin.press(forDuration:0.01,thenDragTo:origin.withOffset(.init(dx:55,dy:0)),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue((a.value as? String ?? "").contains("muted"))
        XCTAssertTrue((b.value as? String ?? "").contains("recorded"))
        capture("v3-active-contrast",app)
        origin.press(forDuration:0.01,thenDragTo:origin.withOffset(.init(dx:55,dy:0)),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue((a.value as? String ?? "").contains("recorded"))
        app.buttons["transport"].tap()
        let before = a.value as? String
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:3;")
        // No fixture now: arming and cancelling must never replace a take.
        a.tap(); waitValue(app,"armed:0;"); pause(0.4)
        a.tap(); waitValue(app,"armed:-1;"); waitValue(app,"recording:-1;")
        XCTAssertEqual(a.value as? String,before)
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        let empty = app.buttons["layer.2"]
        empty.doubleTap(); waitValue(app,"armed:-1;"); waitValue(app,"layers:3;")
        capture("v3-paused-contrast",app)
    }

    @MainActor func testTapRecordingTransportAndReplacement() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        let slot = app.buttons["layer.0"], transport = app.buttons["transport"]
        let harmony = app.buttons["harmony.current"]
        XCTAssertTrue(transport.exists); XCTAssertTrue(harmony.exists)
        XCTAssertTrue(app.buttons["register.0"].exists); XCTAssertTrue(app.buttons["register.1"].exists)
        XCTAssertFalse(app.buttons["layer.mute"].exists)
        XCTAssertFalse(transport.isEnabled)
        // Arming alone must not start the period or capture silence.
        slot.tap()
        waitValue(app,"recording:0;")
        XCTAssertEqual((slot.value as? String ?? ""),"Recording; tap to close the loop")
        capture("v3-recording-indicator",app)
        XCTAssertTrue(app.otherElements["recording.indicator"].exists,"A restrained red dot shows the take is live")
        slot.tap(); waitValue(app,"layers:1;")
        XCTAssertFalse(app.otherElements["recording.indicator"].exists)
        XCTAssertEqual(transport.label,"Pause all loops")
        capture("v3-playing-controls",app)
        mute(slot); XCTAssertTrue((slot.value as? String ?? "").contains("muted"))
        record(app,slot,0)
        XCTAssertFalse((slot.value as? String ?? "").contains("muted"))
        transport.tap(); XCTAssertEqual(transport.label,"Play loops")
        transport.tap(); XCTAssertEqual(transport.label,"Pause all loops")
        mute(slot); XCTAssertTrue((slot.value as? String ?? "").contains("muted"))
        capture("v3-loop-switches",app)
        record(app,app.buttons["layer.1"],1); waitValue(app,"layers:3;")
        XCTAssertTrue((slot.value as? String ?? "").contains("muted"),"Other layer remains off")
    }

    @MainActor func testPlayingLoopsSurviveHomeButPausedLoopsStayPaused() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        record(app,app.buttons["layer.0"],0); waitValue(app,"playing:1;")
        XCUIDevice.shared.press(.home); pause(2)
        app.activate(); waitValue(app,"playing:1;"); waitValue(app,"engine:1;")
        waitValue(app,"voices:0;"); waitValue(app,"recording:-1;")
        app.buttons["transport"].tap(); waitValue(app,"playing:0;")
        XCUIDevice.shared.press(.home); pause(1)
        app.activate(); waitValue(app,"playing:0;")
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        app.buttons["transport"].tap(); waitValue(app,"playing:1;")
    }

    @MainActor func testGeneralSpeedControlHasNeutralAndPersists() {
        let app = launch(); waitValue(app,"mode:play;")
        app.buttons["settings"].tap()
        let speed = app.sliders["playback.speed"]; ready(speed)
        waitContains(speed,"100%")
        func drag(from x:CGFloat, offset:CGFloat = 0, to target:CGFloat, beyond:CGFloat = 0) {
            speed.coordinate(withNormalizedOffset:.init(dx:x,dy:0.5)).withOffset(.init(dx:offset,dy:0))
                .press(forDuration:0.05,thenDragTo:speed.coordinate(withNormalizedOffset:.init(dx:target,dy:0.5)).withOffset(.init(dx:beyond,dy:0)),withVelocity:.slow,thenHoldForDuration:0)
        }
        // Native normalized adjustments miss this capsule thumb; use actual
        // drags, overshooting the endpoints to exercise their true bounds.
        drag(from:0.5,to:1,beyond:30); waitContains(speed,"200%")
        drag(from:1,offset:-8,to:0,beyond:-30); waitContains(speed,"50%")
        drag(from:0,offset:8,to:0.5); waitContains(speed,"100%")
        capture("settings-speed-neutral",app)
        drag(from:0.5,to:1,beyond:30); waitContains(speed,"200%")
        app.buttons["settings.done"].tap()
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"mode:play;")
        app.buttons["settings"].tap(); ready(speed); waitContains(speed,"200%")
        drag(from:1,offset:-8,to:0.5); waitContains(speed,"100%")
    }

    @MainActor func testVerticalDragChangesVolumeAndKeepsLayer() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        let slot = app.buttons["layer.0"]
        record(app,slot,0); waitValue(app,"layers:1;")
        let before = slot.value as? String
        let origin = slot.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        origin.press(forDuration:0.01,thenDragTo:origin.withOffset(.init(dx:0,dy:-55)),withVelocity:.slow,thenHoldForDuration:0)
        // At unity, dragging upward remains at unity.
        XCTAssertEqual(slot.value as? String,before)
        origin.press(forDuration:0.01,thenDragTo:origin.withOffset(.init(dx:0,dy:32)),withVelocity:.slow,thenHoldForDuration:0)
        XCTAssertNotEqual(slot.value as? String,before)
        XCTAssertTrue((slot.value as? String ?? "").contains("recorded"))
        waitValue(app,"layers:1;")
        let changed = slot.value as? String
        XCUIDevice.shared.press(.home); app.activate(); ready(slot)
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:1;")
        XCTAssertEqual(slot.value as? String,changed)
        capture("v3-layer-volume",app)
    }

    /// A populated ring deletes on double tap. Deliberate record taps outside
    /// the double-tap window still arm and cancel without touching saved audio.
    @MainActor func testDoubleTapDeletesExactlyOneRingAndSingleTapsStaySafe() {
        let app = launch(playDuringHold:true); waitValue(app,"mode:play;")
        let a = app.buttons["layer.0"], b = app.buttons["layer.1"]
        record(app,a,0); waitValue(app,"layers:1;")
        record(app,b,1); waitValue(app,"layers:3;")
        // Relaunch without the fixture: no new note can start a take, so these
        // presses can only arm, cancel, or delete.
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:3;")
        let firstValue = a.value as? String
        XCTAssertTrue((firstValue ?? "").contains("recorded"))
        XCTAssertTrue((b.value as? String ?? "").contains("recorded"))
        a.tap(); waitValue(app,"armed:0;"); pause(0.4)
        a.tap(); waitValue(app,"armed:-1;")
        XCTAssertEqual(firstValue,a.value as? String)
        waitValue(app,"layers:3;")
        let origin = a.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        // An ambiguous diagonal ends the press without deleting anything.
        origin.press(forDuration:0.05,thenDragTo:origin.withOffset(.init(dx:45,dy:-45)))
        waitValue(app,"layers:3;")
        XCTAssertEqual(firstValue,a.value as? String)
        waitValue(app,"voices:0;"); capture("v3-refined-loops",app)
        // Loops start paused after a relaunch; play them, then silence this one.
        app.buttons["transport"].tap()
        XCTAssertEqual(app.buttons["transport"].label,"Pause all loops")
        mute(a)
        XCTAssertTrue((a.value as? String ?? "").contains("muted"))
        XCUIDevice.shared.press(.home); app.activate(); ready(a)
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:3;")
        XCTAssertEqual(a.value as? String,firstValue?.replacingOccurrences(of:"recorded",with:"muted"))
        // A double tap cancels its provisional capture before deleting exactly B.
        b.doubleTap()
        waitValue(app,"layers:1;")
        XCTAssertTrue((a.value as? String ?? "").contains("muted"))
        capture("v3-loop-double-tap-deleted",app)
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:1;")
    }

    @MainActor func testLowRegisterUsesNormalGesture() {
        let app = launch(); waitValue(app,"mode:play;")
        app.buttons["register.0"].tap(); waitValue(app,"octave:-1;")
        let surface = app.otherElements["instrument.surface"]
        tap(surface,0.5,0.5); waitValue(app,"last:45;")
        let start = surface.coordinate(withNormalizedOffset:.init(dx:0.46,dy:0.70))
        start.press(forDuration:0.01,thenDragTo:start.withOffset(.init(dx:0,dy:-30)),withVelocity:.fast,thenHoldForDuration:0)
        waitValue(app,"voices:0;")
        XCTAssertFalse((surface.value as? String ?? "").contains("pluck:"))
        app.buttons["register.2"].tap(); waitValue(app,"octave:1;")
        tap(surface,0.5,0.5); waitValue(app,"voices:0;")
    }

    @MainActor func testGlissandoLeavesOnePlayableMemory() {
        let app = launch(); waitValue(app,"mode:play;")
        let surface = app.otherElements["instrument.surface"]
        ready(surface)
        let start = surface.coordinate(withNormalizedOffset:.init(dx:0.45,dy:0.78))
        let finish = surface.coordinate(withNormalizedOffset:.init(dx:0.57,dy:0.29))
        start.press(forDuration:0.08,thenDragTo:finish,withVelocity:.slow,thenHoldForDuration:0)
        waitValue(app,"voices:0;"); waitValue(app,"memory:1;")
        let finalPitch = (surface.value as? String ?? "").split(separator:";").first { $0.hasPrefix("last:") }
        XCTAssertNotNil(finalPitch)
        finish.tap(); waitValue(app,"rule:repeatNote;")
        if let finalPitch { waitValue(app,String(finalPitch)+";") }
        waitValue(app,"memory:1;")
        capture("glissando-single-memory",app)
    }


    /// Notes still sound in the strip above the loop controls, but cannot leave
    /// a retained target there. Geometry comes from the actual native controls.
    @MainActor func testLoopSafeZonePlaysWithoutRemembering() {
        let app = launch(); waitValue(app,"mode:play;")
        let surface = app.otherElements["instrument.surface"]
        let innerLoop = app.buttons["layer.1"]
        ready(surface); ready(innerLoop)
        let frame = surface.frame
        let endY = innerLoop.frame.minY - 4
        XCTAssertGreaterThan(endY,frame.minY)
        XCTAssertLessThan(endY,frame.maxY)
        let finish = surface.coordinate(withNormalizedOffset:.init(dx:0.5,dy:(endY-frame.minY)/frame.height))
        let start = surface.coordinate(withNormalizedOffset:.init(dx:0.5,dy:0.5))
        finish.tap(); waitValue(app,"voices:0;"); waitValue(app,"memory:0;")
        XCTAssertFalse((surface.value as? String ?? "").contains("last:-1;"),"The safe strip remains playable")
        start.press(forDuration:0.08,thenDragTo:finish,withVelocity:.slow,thenHoldForDuration:0)
        waitValue(app,"voices:0;"); waitValue(app,"memory:0;")
        capture("loop-safe-zone-without-memory",app)
    }

    @MainActor func testRegistersShareFourLayersAndHarmonyNavigationNeverRecords() {
        let app = launch(playDuringHold:true); waitValue(app,"instrument:lead;")
        app.buttons["register.0"].tap()
        record(app,app.buttons["layer.0"],0); waitValue(app,"layers:1;")
        app.buttons["register.1"].tap(); waitValue(app,"layers:1;")
        record(app,app.buttons["layer.1"],1); waitValue(app,"layers:3;")
        app.buttons["register.2"].tap(); waitValue(app,"layers:3;")
        app.buttons["harmony.current"].tap(); ready(app.buttons["layer.4"])
        XCTAssertTrue((app.buttons["layer.4"].value as? String ?? "").contains("Tap and choose chords"))
        XCTAssertFalse(app.buttons["layer.0"].exists)
        app.buttons["register.0"].tap(); waitValue(app,"layers:3;")
        app.buttons["transport"].tap()
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:3;")
        XCTAssertEqual(app.buttons["transport"].label,"Play loops")
        capture("next-shared-layers",app)
    }



    @MainActor func testRecordedTouchesLightUpEveryPlayingLoopAndRestore() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-calibration", "--ui-test-play-during-hold", "--ui-test-visible-loop-touches"]
        app.launch()
        waitValue(app,"mode:play;")
        ready(app.buttons["layer.0"])
        record(app,app.buttons["layer.0"],0)
        ready(app.buttons["layer.1"])
        record(app,app.buttons["layer.1"],1)
        let surface = app.otherElements["instrument.surface"]
        let shown = XCTNSPredicateExpectation(predicate:NSPredicate(format:"NOT (value CONTAINS %@)","loopTouches:0;"),object:surface)
        XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:5),.completed)
        capture("v3-3-loop-touch-playback",app)
        app.buttons["transport"].tap(); waitValue(app,"loopTouches:0;")
        app.terminate(); app.launchArguments = []; app.launch(); waitValue(app,"layers:3;")
        app.buttons["transport"].tap()
        let restored = XCTNSPredicateExpectation(predicate:NSPredicate(format:"NOT (value CONTAINS %@)","loopTouches:0;"),object:surface)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:5),.completed)
    }

}

extension BlueHourUITests {
    @MainActor func testPerformanceLibrarySavesTrimsReplaysAndSharesRenderedMix() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-calibration", "--reset-performance-library", "--ui-test-play-during-hold"]
        app.launch()
        waitValue(app, "mode:play;")
        let surface = app.otherElements["instrument.surface"]
        ready(surface)
        let ring = app.buttons["layer.0"]
        ready(ring)
        record(app, ring, 0)
        let centre = surface.coordinate(withNormalizedOffset: .init(dx: 0.46, dy: 0.47))
        centre.press(forDuration: 0.25, thenDragTo: centre.withOffset(.init(dx: 63, dy: -85)),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        capture("performance-live-over-loop", app)
        app.buttons["settings"].tap()
        app.buttons["performance.library"].tap()
        let save = app.buttons["library-save-recent"]
        ready(save)
        save.tap()
        let play = app.buttons["take-preview-play"]
        ready(play)
        capture("performance-review", app)
        play.tap()
        XCTAssertTrue(app.buttons["take-preview-pause"].waitForExistence(timeout: 4))
        let start = app.sliders["take-trim-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        start.adjust(toNormalizedSliderPosition: 0.2)
        let end = app.sliders["take-trim-end"]
        end.adjust(toNormalizedSliderPosition: 0.8)
        let share = app.buttons["take-share-video"]
        if !share.isHittable { app.swipeUp() }
        ready(share)
        share.tap()
        // Video encoding on a loaded simulator may outlast sheet presentation.
        let cancelExport = app.buttons["take-export-cancel"]
        if cancelExport.waitForExistence(timeout: 3) {
            XCTAssertTrue(cancelExport.waitForNonExistence(timeout: 120), "Video export stalled")
        }
        let shareSheet = app.descendants(matching: .any).matching(identifier: "take-share-sheet").firstMatch
        let shareAction = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Copy", "AirDrop")).firstMatch
        let shareShown = shareSheet.waitForExistence(timeout: 7) || shareAction.waitForExistence(timeout: 10)
        XCTAssertTrue(shareShown, "System share sheet should open; library errors: \(app.alerts.debugDescription)")
        capture("performance-share", app)

        app.terminate()
        app.launchArguments = []
        app.launch()
        waitValue(app, "mode:play;")
        app.buttons["settings"].tap()
        app.buttons["performance.library"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-take-")).firstMatch
        ready(saved)
        capture("performance-library-take", app)
        saved.tap()
        ready(play)
        let restoredStart = app.sliders["take-trim-start"].value as? String ?? ""
        XCTAssertTrue(restoredStart.hasPrefix("0:") && restoredStart != "0:00.0", restoredStart)
        capture("performance-restored-review", app)
    }

    @MainActor func testPerformanceLibraryArchivesAndRestoresEditableLoop() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-calibration", "--reset-performance-library", "--ui-test-play-during-hold"]
        app.launch()
        waitValue(app, "mode:play;")
        let ring = app.buttons["layer.0"]
        ready(ring)
        record(app, ring, 0)
        app.buttons["settings"].tap()
        app.buttons["performance.library"].tap()
        app.swipeUp()
        let archive = app.buttons["library-archive-idea"]
        ready(archive)
        archive.tap()
        let restore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-restore-")).firstMatch
        ready(restore)
        capture("performance-library-idea", app)
        app.buttons["library-done"].tap()
        ready(ring)
        ring.doubleTap()
        waitValue(app, "layers:0;")
        app.buttons["settings"].tap()
        app.buttons["performance.library"].tap()
        app.swipeUp()
        ready(restore)
        restore.tap()
        let confirm = app.buttons.matching(identifier: "library-confirm-restore").firstMatch
        ready(confirm)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["library-restore-status"].waitForExistence(timeout: 8))
        app.buttons["library-done"].tap()
        waitValue(app, "layers:1;")
    }
}
