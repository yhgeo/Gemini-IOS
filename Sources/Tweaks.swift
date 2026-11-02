import Foundation

/// 自定义注入区：想美化/魔改网页界面，就编辑下面的 CSS。
/// 注意：Google 经常更换前端类名，选择器失效后自行更新即可。
enum Tweaks {

    // MARK: - UA 标识（决定 Google 服务器认为你是什么设备）

    /// - .iPad：推荐。以 iPad Safari 身份访问，返回平板版网页：
    ///   不会引导"打开官方 App"（解决自动跳转问题），布局和字号也适合手机屏幕
    /// - .desktop：电脑端标识。同样不会跳转官方 App，但按桌面布局缩放，文字偏小
    /// - .mobile：手机端标识（会出现官方 App 引导/跳转，即不推荐）
    enum UAMode { case iPad, desktop, mobile }

    static let userAgentMode: UAMode = .iPad

    static var userAgent: String? {
        switch userAgentMode {
        case .iPad:
            return "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/16.6 Mobile/15E148 Safari/604.1"
        case .desktop:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/17.6 Safari/605.1.15"
        case .mobile:
            return nil // 使用系统默认 UA
        }
    }

    // MARK: - 页面样式

    /// 注入到页面的 CSS（每次页面加载后自动应用）
    static let css: String = """
    /* 防止网页橡皮筋滚动时出现灰色底部 */
    html {
        overscroll-behavior: none;
    }
    /* 在这里追加你的自定义样式，例如：
    .banners-container { display: none !important; }   隐藏推广横幅
    body { -webkit-touch-callout: default; }           允许长按呼出菜单
    */
    """

    /// 完整注入脚本：负责把 CSS 挂到页面上（无需改动）
    static var userScriptSource: String {
        let cssJSON = String(
            data: (try? JSONEncoder().encode(css)) ?? Data("".utf8),
            encoding: .utf8
        ) ?? ""

        return """
        (function() {
            if (window.__geminiWebPatched) return;
            window.__geminiWebPatched = true;
            var style = document.createElement('style');
            style.textContent = \(cssJSON);
            (document.head || document.documentElement).appendChild(style);
        })();
        """
    }
}
