import SwiftUI

@main
struct GeminiWebApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        GeminiWebView()
            // 铺满全屏（含刘海屏顶部和 Home 指示条底部），
            // 配合 WebView 动态底色，彻底消除上下黑边
            .ignoresSafeArea()
    }
}
