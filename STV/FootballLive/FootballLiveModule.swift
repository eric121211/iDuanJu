import SwiftUI

/// 赛事中心一级页面入口。
/// 与 TVBox 一样由 App 外壳提供独立 Tab 的 NavigationStack；根页面不显示任何返回按钮，
/// 导航栏只由模块内的页面自己隐藏（详情页使用自定义返回样式）。
struct FootballLiveModuleView: View {
    var body: some View {
        FootballLiveHomeView()
    }
}
