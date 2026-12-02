import SwiftUI
import WebKit

struct GeminiWebView: UIViewRepresentable {
    static let homeURL = URL(string: "https://gemini.google.com/app")!

    /// 加载状态回调：true = 正在加载，false = 完成/失败
    var onLoadingChanged: (Bool) -> Void = { _ in }
    /// 页面底色回调：让状态栏区域 / 底边与页面颜色一致
    var onBackgroundChanged: (UIColor) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(onLoadingChanged: onLoadingChanged, onBackgroundChanged: onBackgroundChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 登录态（Google 账号 Cookie）持久保存
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        // 注入层（见 Tweaks.swift）
        let script = WKUserScript(
            source: Tweaks.userScriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(script)

        // 公式重渲染：打包进 App 的 KaTeX + 修复脚本
        // （Gemini 输出的公式里伸延符号的 <svg> 被裁掉，只有自己重画才能恢复根号）
        if let katexURL = Bundle.main.url(forResource: "katex.min", withExtension: "js"),
           let katexSource = try? String(contentsOf: katexURL, encoding: .utf8) {
            let combined = katexSource + "\n;\n" + KatexFix.script
            config.userContentController.addUserScript(WKUserScript(
                source: combined,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            ))
        }

        // 禁止页面缩放：尽早锁定 viewport + 拦截手势
        let viewportLock = WKUserScript(
            source: Tweaks.viewportLockScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(viewportLock)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true   // 侧滑返回
        // 关键：关闭不透明层。WKWebView 首帧绘制前默认铺白底，
        // 这是"启动屏已深色、打开仍白闪一下"的真正来源。
        webView.isOpaque = false
        webView.scrollView.backgroundColor = .clear
        // 关键：关闭 UIKit 的自动安全区内缩。
        // 默认行为会给滚动视图加 contentInset，页面布局视口随之变矮，
        // 底部安全区就成了"没有内容、只剩底色"的死区（可视面积实际变小）。
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero

        // 启动底色固定深色（#131314），开屏不再白闪；
        // 页面加载完成后由 syncBackground 校准为真实颜色
        let initial = Coordinator.geminiBackground(dark: true)
        webView.backgroundColor = initial
        Coordinator.keyWindow()?.backgroundColor = initial
        if #available(iOS 15.0, *) {
            webView.underPageBackgroundColor = initial
        }

        // UA 标识（见 Tweaks.userAgentMode）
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
        context.coordinator.webView = webView

        // 双指轻点 = 诊断（复制页面公式信息到剪贴板，可一键切换 UA 对比渲染）
        let diagnostic = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDiagnosticTap(_:))
        )
        diagnostic.numberOfTouchesRequired = 2
        diagnostic.cancelsTouchesInView = false
        webView.addGestureRecognizer(diagnostic)

        webView.load(URLRequest(url: Self.homeURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var webView: WKWebView?
        private let onLoadingChanged: (Bool) -> Void
        private let onBackgroundChanged: (UIColor) -> Void

        init(onLoadingChanged: @escaping (Bool) -> Void,
             onBackgroundChanged: @escaping (UIColor) -> Void) {
            self.onLoadingChanged = onLoadingChanged
            self.onBackgroundChanged = onBackgroundChanged
        }

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            webView?.reload()
        }

        // MARK: - 诊断（双指轻点 → 导出 JSON 文件）

        @objc func handleDiagnosticTap(_ recognizer: UITapGestureRecognizer) {
            guard let webView else { return }
            webView.evaluateJavaScript(Tweaks.diagnosticScript) { [weak self] result, error in
                let text: String
                if let result = result as? String {
                    text = result
                } else {
                    text = "{\"error\":\"\(error?.localizedDescription ?? "unknown")\"}"
                }
                self?.exportDiagnostic(text)
            }
        }

        /// 写入 App 沙盒 Documents（Files App 可见），并弹出系统分享面板
        private func exportDiagnostic(_ text: String) {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "GeminiDiag-\(formatter.string(from: Date())).json"

            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = docs.appendingPathComponent(name)

            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? text.write(to: tmp, atomically: true, encoding: .utf8)
                shareFile(tmp)
                return
            }
            shareFile(url)
        }

        private func shareFile(_ url: URL) {
            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = vc.popoverPresentationController {
                pop.sourceView = webView
                pop.sourceRect = CGRect(
                    x: (webView?.bounds.midX ?? 0),
                    y: (webView?.bounds.midY ?? 0),
                    width: 1,
                    height: 1
                )
                pop.permittedArrowDirections = []
            }
            presentController(vc)
        }

        // MARK: - NavigationDelegate

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onLoadingChanged(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.scrollView.refreshControl?.endRefreshing()
            onLoadingChanged(false)
            // Gemini 是 SPA，背景色异步绘制，分三次校准
            syncBackground(with: webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak webView] in
                webView.map { self.syncBackground(with: $0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak webView] in
                webView.map { self.syncBackground(with: $0) }
            }
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            webView.scrollView.refreshControl?.endRefreshing()
            onLoadingChanged(false)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
            onLoadingChanged(false)
        }

        /// 读取网页实际背景色，同步到 WebView 与系统窗口，
        /// 让安全区（状态栏 / Home 指示条）与页面无缝衔接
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
                // 近黑钳制为深灰：避免安全区露出纯黑块（用户明确不要纯黑）
                let safe = Self.clampNearBlack(color)
                webView.backgroundColor = safe
                Self.keyWindow()?.backgroundColor = safe
                self.onBackgroundChanged(safe)
                if #available(iOS 15.0, *) {
                    webView.underPageBackgroundColor = color
                }
            }
        }

        /// 亮度低于 8% 的近黑一律换成 #1B1C1D，避免出现纯黑条带
        static func clampNearBlack(_ color: UIColor) -> UIColor {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return color }
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            guard luma < 0.08 else { return color }
            return UIColor(red: 27 / 255.0, green: 28 / 255.0, blue: 29 / 255.0, alpha: 1)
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

        // MARK: - UIDelegate（网页 alert / confirm / prompt）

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

        private func presentController(_ vc: UIViewController) {
            var top = Self.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            top?.present(vc, animated: true)
        }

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
