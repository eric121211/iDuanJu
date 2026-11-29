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

        // A pushed match detail must hide the custom root tab bar, then restore it on pop.
        let firstMatch = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "football.matchCard.")
        ).firstMatch
        if firstMatch.waitForExistence(timeout: 15) {
            firstMatch.tap()
            XCTAssertTrue(app.buttons["football.detail.back"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["tab.4"].exists,
                           "比赛详情页不应显示底部根导航栏")

            // The compact scoreboard is pinned below the custom detail header after scrolling.
            let detailScroll = app.scrollViews.firstMatch
            if detailScroll.waitForExistence(timeout: 3) {
                detailScroll.swipeUp()
                XCTAssertTrue(app.otherElements["football.scoreHeader.compact"].waitForExistence(timeout: 5),
                              "上滑后比分卡片应固定在顶部")
            }

            app.buttons["football.detail.back"].tap()
            XCTAssertTrue(app.buttons["tab.4"].waitForExistence(timeout: 5),
                          "返回赛事列表后应恢复底部导航栏")
        }
    }
}
