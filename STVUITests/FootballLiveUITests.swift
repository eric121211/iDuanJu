import XCTest

final class FootballLiveUITests: XCTestCase {
    func testFootballTabOpensIndependentScoresHome() {
        let app = XCUIApplication()
        app.launchArguments.append("-football-ui-test-fixture")
        app.launch()

        let footballTab = app.buttons["tab.7"]
        XCTAssertTrue(footballTab.waitForExistence(timeout: 8))
        footballTab.tap()

        // The sports tab is an independent module root: no native or custom back control.
        XCTAssertFalse(app.buttons["nav.back"].exists,
                       "赛事中心首页不应显示自定义返回按钮")
        XCTAssertFalse(app.navigationBars.buttons.matching(identifier: "Back").firstMatch.exists,
                       "赛事中心首页不应显示系统返回按钮")

        XCTAssertFalse(app.buttons["刷新赛事"].exists,
                       "赛事中心首页不应显示独立刷新按钮；保留下拉刷新")

        // League/title content scrolls away; status and date controls stay pinned.
        let homeScroll = app.scrollViews["football.home.scrollView"]
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 8))
        let homeTitle = app.descendants(matching: .any)["football.home.title"]
        XCTAssertTrue(homeTitle.waitForExistence(timeout: 5))
        let stickyHeader = app.descendants(matching: .any)["football.home.stickyHeader"]
        let statusFilters = app.descendants(matching: .any)["football.home.statusFilters"]
        let dateSelector = app.buttons["football.home.dateButton"]
        let firstMatch = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "football.matchCard.")
        ).firstMatch
        XCTAssertTrue(firstMatch.waitForExistence(timeout: 5),
                      "固定赛事 fixture 必须提供比赛卡片，核心交互不得因 ESPN 在线数据缺失而跳过")
        homeScroll.swipeUp()
            XCTAssertFalse(homeTitle.isHittable,
                           "上滑后标题和联赛分类应自然滚出视口")
            XCTAssertTrue(statusFilters.isHittable,
                          "上滑后赛事状态筛选应固定在顶部")
            XCTAssertTrue(dateSelector.isHittable,
                          "上滑后日期选择栏应固定在状态筛选下方")
            XCTAssertTrue(stickyHeader.isHittable,
                          "吸顶筛选区域应保持可见")
            XCTAssertFalse(app.buttons["tab.7"].waitForExistence(timeout: 2),
                           "首页上滑时底部悬浮导航栏应同步隐藏")
            homeScroll.swipeDown()
            XCTAssertTrue(homeTitle.isHittable,
                          "只有向下滚动回顶部时标题和联赛分类才自然重新出现")
        XCTAssertTrue(app.buttons["tab.7"].waitForExistence(timeout: 3),
                      "首页下滑时底部导航栏应恢复")

        // Existing root tabs remain present and retain their original indices.
        XCTAssertTrue(app.buttons["tab.0"].exists)
        XCTAssertTrue(app.buttons["tab.1"].exists)
        XCTAssertTrue(app.buttons["tab.2"].exists)
        XCTAssertTrue(app.buttons["tab.3"].exists)
        XCTAssertTrue(app.buttons["tab.4"].exists)
        XCTAssertLessThan(app.buttons["tab.7"].frame.midX, app.buttons["tab.4"].frame.midX,
                          "赛事入口应位于我的前面")

        // A pushed match detail must hide the custom root tab bar, then restore it on pop.
        firstMatch.tap()
            XCTAssertTrue(app.buttons["football.detail.back"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["football.detail.navigationTitle"].waitForExistence(timeout: 5),
                          "详情页顶部应显示当前联赛标题")
            XCTAssertFalse(app.buttons["tab.4"].exists,
                           "比赛详情页不应显示底部根导航栏")

            // The compact scoreboard is pinned below the custom detail header after scrolling.
            let detailScroll = app.scrollViews["football.detail.scrollView"]
            XCTAssertTrue(detailScroll.waitForExistence(timeout: 5))
            detailScroll.swipeUp()
            let compactScore = app.descendants(matching: .any)["football.scoreHeader.compact"].firstMatch
            XCTAssertTrue(compactScore.waitForExistence(timeout: 5),
                          "上滑后比分卡片应固定在详情页顶部")
            detailScroll.swipeDown()
            XCTAssertFalse(compactScore.waitForExistence(timeout: 2),
                           "下滑回到顶部后应恢复完整比分卡片并隐藏精简卡片")

            app.buttons["football.detail.back"].tap()
        XCTAssertTrue(app.buttons["tab.7"].waitForExistence(timeout: 5),
                      "返回赛事列表后应恢复底部导航栏")
    }
}
