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
    @State private var isLoading = true

    var body: some View {
        ZStack {
            // 兜底底色：与网页安全区外露区域一致，避免任何缝隙
            Color(.systemBackground)
                .ignoresSafeArea()

            // WebView 只占安全区，顶部不会被状态栏遮挡；
            // 安全区外颜色由 WebView.swift 的 syncBackground 同步
            GeminiWebView(onLoadingChanged: { isLoading = $0 })

            // 加载指示：替代白屏，弱化等待焦虑
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(20)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color(.secondarySystemBackground))
                    )
            }
        }
        .animation(.easeOut(duration: 0.2), value: isLoading)
    }
}
