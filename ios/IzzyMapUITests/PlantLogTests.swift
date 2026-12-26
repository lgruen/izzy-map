import XCTest

/// The plant log end to end, offline: nothing is kept until she says so;
/// kept, it is in Identify, in the diary, and has a page to edit; the
/// seeded log's filter, page and map card.
final class PlantLogUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    func testKeepAPlantFromIdentify() throws {
        let app = offlineApp(["-plantIDFake", "species", "-plantIDPickStub", "YES", "-plantIDLocation", " -42.88,147.32",
                              "-stubNetwork", "offline", "-pinsInMemory", "YES"])
        app.launch()
        let wait = patience(20)
        XCTAssertTrue(eventually(wait) { app.buttons["plant-id-button"].isHittable })
        app.buttons["plant-id-button"].tap()
        XCTAssertTrue(app.buttons["plant-id-library"].appears(within: wait))
        XCTAssertFalse(any(app, "plant-log-recent").exists, "an empty log takes no room")
        app.buttons["plant-id-library"].tap()
        XCTAssertTrue(eventually(wait) { app.buttons["plant-id-identify"].isEnabled })
        app.buttons["plant-id-identify"].tap()
        let keep = app.buttons["plant-log-keep"]
        XCTAssertTrue(keep.appears(within: wait), "Keep in my plant log")
        shot("plant-log-keep")
        keep.tap()
        XCTAssertTrue(app.buttons["plant-log-open"].appears(within: wait), "kept")
        shot("plant-log-kept")
        app.buttons["plant-log-open"].tap()
        let name = any(app, "plant-log-name")
        XCTAssertTrue(name.appears(within: wait))
        XCTAssertTrue(name.label.contains("Acacia dealbata"), name.label)
        // the drawn photo has no position: said, not guessed from "here"
        XCTAssertTrue(any(app, "plant-log-no-place").exists)
        shot("plant-log-page-new")
        app.buttons["plant-log-right"].tap()
        XCTAssertTrue(eventually(wait) { self.any(app, "plant-log-verdict").label.hasPrefix("You and IzzyMap") })
    }

    /// Taps a row once the sheet it came up in stands still: a tap on a
    /// sheet still sliding up lands beside it.
    @MainActor
    private func tapSettled(_ row: XCUIElement) {
        var last = CGRect.null
        _ = eventually(patience(5)) {
            defer { last = row.frame }
            return row.isHittable && row.frame == last
        }
        row.tap()
    }

    /// Drags the Layers list up by coordinates, as LayersTests does: XCUITest
    /// reports the iPad popover's list with an empty visible frame.
    @MainActor
    private func scrollLayers(_ app: XCUIApplication) {
        let title = app.navigationBars["Layers"]
        guard title.appears(within: patience(20)) else { return }
        let bar = title.frame, origin = app.coordinate(withNormalizedOffset: .zero)
        let bottom = app.windows.firstMatch.frame.maxY - 60
        origin.withOffset(CGVector(dx: bar.midX, dy: min(bar.maxY + 360, bottom)))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: bar.midX, dy: bar.maxY + 40)))
    }

    @MainActor
    func testDiaryFilterPageAndTag() throws {
        let app = offlineApp(["-pinsInMemory", "YES", "-debugSeedPlants", "YES", "-stubNetwork", "offline", "-openLayers", "YES"])
        app.launch()
        let wait = patience(20)
        let row = app.buttons["layers-plant-log"]
        for _ in 0 ..< 6 where !(row.exists && row.isHittable) { scrollLayers(app) }
        XCTAssertTrue(eventually(wait) { row.isHittable }, "Layers ▸ Plant log")
        row.tap()
        let scoparia = app.buttons["plant-log-row-Richea scoparia"]
        XCTAssertTrue(scoparia.appears(within: wait))
        shot("plant-log-diary")
        app.buttons["plant-log-filter-wet feet"].tap()
        XCTAssertTrue(eventually(wait) { !scoparia.exists }, "the tag narrows the diary")
        XCTAssertTrue(app.buttons["plant-log-row-Blandfordia punicea"].exists)
        shot("plant-log-filtered")
        app.buttons["plant-log-filter-wet feet"].tap()
        XCTAssertTrue(scoparia.appears(within: wait))
        tapSettled(scoparia)
        XCTAssertTrue(any(app, "plant-log-name").appears(within: wait))
        shot("plant-log-page")
        let add = app.buttons["plant-tag-add"]
        for _ in 0 ..< 5 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        let field = app.textFields["plant-tag-field"]
        XCTAssertTrue(field.appears(within: wait))
        field.typeText("prickly\n")
        XCTAssertTrue(app.buttons["plant-tag-prickly"].appears(within: wait))
        shot("plant-log-page-tags")
    }

    /// With the developer's map packs: the community mapped at the spot,
    /// "Show on map" → the mark and its card, and Move by a tap.
    @MainActor
    func testCommunityMapCardAndMove() throws {
        try XCTSkipUnless(StatesTests.hasPacks, "no local packs")
        let app = offlineApp(["-pinsInMemory", "YES", "-debugSeedPlants", "YES", "-debugSeedPins", "6", "-stubNetwork", "offline",
                              "-openLayers", "YES", "-layerState", StatesTests.hex("{}"),
                              "-dataDir", StatesTests.dataDir.path(percentEncoded: false)])
        app.launch()
        let wait = patience(30)
        let row = app.buttons["layers-plant-log"]
        XCTAssertTrue(app.navigationBars["Layers"].appears(within: wait))
        shot("plant-log-layers")
        for _ in 0 ..< 6 where !(row.exists && row.isHittable) { scrollLayers(app) }
        row.tap()
        let gunnii = app.buttons["plant-log-row-Nothofagus gunnii"]
        XCTAssertTrue(gunnii.appears(within: wait))
        tapSettled(gunnii)
        XCTAssertTrue(any(app, "plant-log-community").appears(within: wait), "the community at the spot")
        shot("plant-log-community")
        app.buttons["plant-log-show"].tap()
        let card = any(app, "plant-card")
        XCTAssertTrue(card.appears(within: wait), "its card on the map")
        let map = any(app, "map")
        XCTAssertTrue(eventually(wait) { map.value as? String == "idle" })
        sleep(1)
        shot("plant-log-map-card")
        app.buttons["plant-card-move"].tap()
        XCTAssertTrue(any(app, "pin-move-bar").appears(within: wait))
        shot("plant-log-move")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.3)).tap()
        XCTAssertTrue(eventually(wait) { !self.any(app, "pin-move-bar").exists && card.exists }, "placed, its card open again")
        sleep(2)
        shot("plant-log-moved")
    }
}
