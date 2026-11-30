import SwiftUI
import WebKit

struct GeminiWebView: UIViewRepresentable {
    static let homeURL = URL(string: "https://gemini.google.com/app")!

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 登录态（Google 账号 Cookie）持久保存
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // 允许页面 JS 触发 window.open（登录弹窗等），由 decidePolicy 统一接管
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // 注入自定义 CSS/JS（见 Tweaks.swift，可自行修改）
        let script = WKUserScript(
            source: Tweaks.userScriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(script)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true   // 侧滑返回
        // 启动时先按系统深/浅色预估 Gemini 的底色，消除冷启动时的黑边闪烁；
        // 页面加载完成后再由 syncBackground 校准为真实颜色
        let initial = Coordinator.geminiBackground(
            dark: webView.traitCollection.userInterfaceStyle == .dark
        )
        webView.backgroundColor = initial
        Coordinator.keyWindow()?.backgroundColor = initial
        if #available(iOS 15.0, *) {
            webView.underPageBackgroundColor = initial
        }
        // UA 标识（见 Tweaks.userAgentMode），避免被引导跳转官方 App
        if let ua = Tweaks.userAgent {
            webView.customUserAgent = ua
        }

        // 下拉刷新
        let refresh = UIRefreshControl()
        refresh.addTarget(
            context.coordinator,
            action: #selector(Coordinator.pullToRefresh(_:)),
            for: .valueChanged
        )
        webView.scrollView.refreshControl = refresh

        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        // 下滑手势即可收起键盘
        webView.scrollView.keyboardDismissMode = .interactive
        context.coordinator.webView = webView

        webView.load(URLRequest(url: Self.homeURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var webView: WKWebView?
        /// 失败自动重试的次数上限（每个页面导航重置）
        private var retriedCount = 0

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            webView?.reload()
        }

        // MARK: - NavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            retriedCount = 0
            webView.scrollView.refreshControl?.endRefreshing()
            // Gemini 是单页应用，背景色在加载完成后才异步绘制，
            // 因此除立即同步外再做两次延时重试
            syncBackground(with: webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak webView] in
                webView.map { self.syncBackground(with: $0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak webView] in
                webView.map { self.syncBackground(with: $0) }
            }
        }

        /// 读取网页实际背景色，同步到 WebView 与系统窗口的
        /// 安全区/未覆盖区域底色，使颜色无缝衔接（消除黑边）
        private func syncBackground(with webView: WKWebView) {
            let js = """
            (function() {
                var b = getComputedStyle(document.body).backgroundColor;
                var h = getComputedStyle(document.documentElement).backgroundColor;
                return (b && b !== 'rgba(0, 0, 0, 0)') ? b : h;
            })();
            """
            webView.evaluateJavaScript(js) { [weak webView] result, _ in
                guard let webView,
                      let css = result as? String,
                      let color = Self.color(fromCSSColor: css) else { return }
                webView.backgroundColor = color
                Self.keyWindow()?.backgroundColor = color
                if #available(iOS 15.0, *) {
                    webView.underPageBackgroundColor = color
                }
            }
        }

        /// Gemini 默认底色：深色 #131314，浅色纯白
        static func geminiBackground(dark: Bool) -> UIColor {
            dark
                ? UIColor(red: 19 / 255.0, green: 19 / 255.0, blue: 20 / 255.0, alpha: 1)
                : .white
        }

        static func keyWindow() -> UIWindow? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first { $0.isKeyWindow }
        }

        /// 解析 "rgb(r, g, b)" / "rgba(r, g, b, a)"
        private static func color(fromCSSColor css: String) -> UIColor? {
            let parts = css.split(whereSeparator: { !"0123456789.".contains($0) })
                .compactMap { Double($0) }
            guard parts.count >= 3 else { return nil }
            return UIColor(
                red: CGFloat(parts[0] / 255.0),
                green: CGFloat(parts[1] / 255.0),
                blue: CGFloat(parts[2] / 255.0),
                alpha: 1
            )
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            webView.scrollView.refreshControl?.endRefreshing()
            // 网络抖动时自动重试一次，避免直接白屏
            let nsError = error as NSError
            guard retriedCount < 1,
                  nsError.domain == NSURLErrorDomain,
                  nsError.code != NSURLErrorCancelled else { return }
            retriedCount += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak webView] in
                webView?.load(URLRequest(url: GeminiWebView.homeURL))
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            // 新窗口（target=_blank / window.open）：
            //  - Google 系页面（登录、帮助等）在应用内加载
            //  - 其他外部链接交给系统 Safari
            if navigationAction.targetFrame == nil {
                if url.host?.contains("google.") == true {
                    webView.load(URLRequest(url: url))
                } else {
                    UIApplication.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        // MARK: - UIDelegate（保证网页内 alert/confirm/prompt 弹窗可用）

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
            present(alert)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            present(alert)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            present(alert)
        }

        // MARK: - Private

        private func present(_ alert: UIAlertController) {
            var top = Self.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            top?.present(alert, animated: true)
        }

        private static var rootViewController: UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            return window?.rootViewController
        }
    }
}
