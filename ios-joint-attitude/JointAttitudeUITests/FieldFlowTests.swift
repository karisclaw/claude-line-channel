import XCTest

/// The app end to end in the simulator: does it open, take a measurement, keep it, and
/// draw it. Also leaves a picture of each screen for whoever is reading the build.
@MainActor
final class FieldFlowTests: XCTestCase {

    private func launch(_ arguments: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = arguments + ["-AppleLanguages", "(zh-Hant)"]
        app.launch()
        return app
    }

    /// The simulator can write to the machine it runs on, which is simpler than digging
    /// attachments out of a result bundle.
    private func picture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    func testAMeasurementIsTakenKeptAndDescribed() {
        let app = launch()
        let measure = app.buttons["量測"].firstMatch
        XCTAssertTrue(app.staticTexts["liveAttitude"].waitForExistence(timeout: 30))

        // The simulated phone lies with its back on a 42/137 plane.
        XCTAssertEqual(app.staticTexts["liveAttitude"].label, "42/137")
        picture("1-measure")

        // The tab carries the same word as the button, so take the one that is not a tab.
        let button = app.buttons.matching(NSPredicate(format: "label == '量測'"))
            .allElementsBoundByIndex.first { $0.frame.height > 55 && $0.frame.width > 200 } ?? measure
        button.tap()
        let accept = app.buttons["接受"]
        XCTAssertTrue(accept.waitForExistence(timeout: 20))
        picture("2-review")
        accept.tap()
        XCTAssertTrue(app.staticTexts["已儲存"].waitForExistence(timeout: 5))

        app.tabBars.buttons["紀錄"].tap()
        app.staticTexts["目前測站"].firstMatch.tap()
        let row = app.staticTexts["42/137"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["傾角／傾向"].waitForExistence(timeout: 5))
        picture("3-editor")

        // Kept across a relaunch, which is the only proof that it reached the disk.
        app.terminate()
        app.launch()
        app.tabBars.buttons["紀錄"].tap()
        app.staticTexts["目前測站"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["42/137"].firstMatch.waitForExistence(timeout: 10))
    }

    func testTheAnalysisFindsThePlantedSets() {
        let app = launch("-demo")
        app.tabBars.buttons["紀錄"].tap()
        picture("4-records")
        app.tabBars.buttons["分析"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '下半球，50 個極點'"))
                .firstMatch.waitForExistence(timeout: 20)
        )
        picture("5-analysis")

        // The list only builds the rows near the screen, so scroll until each is there.
        for number in 1...3 {
            let row = app.staticTexts
                .matching(NSPredicate(format: "label BEGINSWITH %@", "第 \(number) 組")).firstMatch
            for _ in 0..<5 where !row.waitForExistence(timeout: 4) {
                app.swipeUp(velocity: .slow)
            }
            picture("6-sets")
            XCTAssertTrue(
                row.exists,
                "set \(number) missing; on screen: \(app.staticTexts.allElementsBoundByIndex.map(\.label))"
            )
        }
    }
}
