import SwiftUI

@main
struct GeminiWebApp: App {
    init() {
        // HTTP 层缓存拉到最大：静态资源（JS/CSS/字体/头像）本地留存，
        // 二次启动不再全部回源。注意：会话内容走 POST 接口，浏览器层无法缓存。
        URLCache.shared = URLCache(
            memoryCapacity: 128 * 1024 * 1024,
            diskCapacity: 1024 * 1024 * 1024,
            diskPath: "geminiweb-urlcache"
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var isLoading = true

    /// 启动底色固定深色，消除开屏白色闪屏
    private let launchBackground = Color(red: 19 / 255.0, green: 19 / 255.0, blue: 20 / 255.0)

    var body: some View {
        ZStack {
            launchBackground
                .ignoresSafeArea()

            // WebView 只占安全区，顶部不会被状态栏遮挡；
            // 安全区外颜色由 WebView.swift 的 syncBackground 同步
            GeminiWebView(onLoadingChanged: { isLoading = $0 })

            // 加载指示：深色卡片，与开屏底色一致
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(20)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(.white.opacity(0.08))
                    )
            }
        }
        .animation(.easeOut(duration: 0.2), value: isLoading)
        // 键盘不改变 WebView 高度：
        // 弹出时不再挤压页面（消除会话跳动），收起时不再重排（消除缩放闪动）。
        // 输入框跟随由网页自身的 visualViewport 处理，与 Safari 行为一致。
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}
