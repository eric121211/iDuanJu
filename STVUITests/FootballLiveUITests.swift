import XCTest

final class FootballLiveUITests: XCTestCase {
    func testFootballTabOpensIndependentScoresHome() {
        let app = XCUIApplication()
        app.launch()

        let footballTab = app.buttons["tab.4"]
        XCTAssertTrue(footballTab.waitForExistence(timeout: 8))
        footballTab.tap()

        // The sports tab is an independent module root: no native or custom back control.
        XCTAssertFalse(app.buttons["nav.back"].exists,
                       "赛事中心首页不应显示自定义返回按钮")
        XCTAssertFalse(app.navigationBars.buttons.matching(identifier: "Back").firstMatch.exists,
                       "赛事中心首页不应显示系统返回按钮")

        XCTAssertFalse(app.buttons["刷新赛事"].exists,
                       "赛事中心首页不应显示独立刷新按钮；保留下拉刷新")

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
