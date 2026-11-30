import SwiftUI
import UIKit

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
    /// 背景色跟随网页实际底色（状态栏 / 底边不再是另一种颜色）
    @State private var background = UIColor(red: 27 / 255.0, green: 28 / 255.0, blue: 29 / 255.0, alpha: 1)

    private var backgroundColor: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        background.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    var body: some View {
        ZStack {
            backgroundColor
                .ignoresSafeArea()

            // 顶部保留安全区（页面内容不会被状态栏压住），
            // 底部铺到屏幕边缘（消除 Home 指示条上方那条留白）
            GeminiWebView(
                onLoadingChanged: { isLoading = $0 },
                onBackgroundChanged: { background = $0 }
            )
            .ignoresSafeArea(edges: .bottom)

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
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}
