import Foundation

/// 自定义注入区：想美化/魔改网页界面，就编辑下面的 CSS。
/// 注意：Google 经常更换前端类名，选择器失效后自行更新即可。
enum Tweaks {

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
