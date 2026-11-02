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
        // 不使用 ignoresSafeArea：WebView 只占据安全区，
        // 顶部内容不会被状态栏/刘海遮挡；
        // 安全区外露出的背景色由 WebView.swift 里的 syncBackground
        // 动态同步为网页背景色，因此不会出现黑边。
        GeminiWebView()
    }
}
