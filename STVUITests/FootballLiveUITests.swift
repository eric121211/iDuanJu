import XCTest

final class FootballLiveUITests: XCTestCase {
    func testFootballTabOpensIndependentScoresHome() {
        let app = XCUIApplication()
        app.launch()

        let footballTab = app.buttons["tab.4"]
        XCTAssertTrue(footballTab.waitForExistence(timeout: 8))
        footballTab.tap()

        XCTAssertTrue(app.navigationBars["赛事中心"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars.buttons.matching(identifier: "Back").firstMatch.exists,
                       "赛事中心根页面不应显示返回按钮")

        // Existing root tabs remain present and retain their original indices.
        XCTAssertTrue(app.buttons["tab.0"].exists)
        XCTAssertTrue(app.buttons["tab.1"].exists)
        XCTAssertTrue(app.buttons["tab.2"].exists)
        XCTAssertTrue(app.buttons["tab.3"].exists)
        XCTAssertTrue(app.buttons["tab.4"].exists)
        XCTAssertLessThan(app.buttons["tab.4"].frame.midX, app.buttons["tab.3"].frame.midX,
                          "赛事入口应位于我的前面")
    }
}
