import Foundation

/// 自定义注入区：想美化/魔改网页界面，就编辑下面的 CSS / JS。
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

    // MARK: - 页面样式（排版优化）

    static let css: String = """
    /* ============ 1. 长公式 / 代码 / 表格：横向可滑动 ============ */
    mjx-container,
    math,
    [class*="math-block"],
    [class*="math-inline"],
    [class*="equation"],
    [class*="formula"] {
        max-width: 100% !important;
        overflow-x: auto !important;
        overflow-y: hidden !important;
        -webkit-overflow-scrolling: touch !important;
        font-size: 95% !important;
    }
    mjx-container {
        padding-bottom: 2px !important;
    }

    pre,
    table,
    code-block,
    .markdown pre,
    .markdown table,
    .code-block {
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }

    /* ============ 2. 底部输入框压缩 ============ */
    rich-textarea,
    .text-input-field,
    .input-area,
    .input-area-container,
    [contenteditable="true"] {
        font-size: 14px !important;
    }
    rich-textarea .ql-editor,
    .text-input-field .ql-editor,
    [contenteditable="true"] {
        min-height: 0 !important;
        padding-top: 4px !important;
        padding-bottom: 4px !important;
    }
    /* 包住输入区的胶囊容器，压掉多余高度 */
    div:has(> rich-textarea),
    div:has(> rich-textarea) > div {
        min-height: 0 !important;
        padding-top: 0 !important;
        padding-bottom: 0 !important;
    }

    /* ============ 3. 正文排版 ============ */
    model-response,
    message-content,
    .response-container,
    .markdown {
        line-height: 1.62 !important;
        letter-spacing: .1px !important;
        word-break: break-word;
    }
    p {
        margin: .45em 0 !important;
    }
    ul, ol {
        margin: .35em 0 !important;
        padding-inline-start: 1.35em !important;
    }
    li {
        margin: .22em 0 !important;
    }
    h1, h2, h3, h4 {
        margin: .6em 0 .35em !important;
        line-height: 1.35 !important;
    }
    blockquote {
        margin: .5em 0 !important;
        padding-inline-start: .8em !important;
    }
    img {
        max-width: 100% !important;
        height: auto !important;
    }
    """

    // MARK: - 运行时脚本（样式兜底：类名混淆时靠它生效）

    /// 1) 所有超出屏幕宽度的公式/代码/表格变成可横向滑动
    /// 2) 兜底扫描最新一条回答里的超宽块级元素
    /// 3) 压缩底部输入框（contenteditable 及其祖先链）
    private static let js: String = """
    (function () {
        'use strict';

        function markScrollable(el) {
            if (!el || el.dataset.gwScroll === '1') return;
            el.dataset.gwScroll = '1';
            el.style.overflowX = 'auto';
            el.style.overflowY = 'hidden';
            el.style.maxWidth = '100%';
            el.style.webkitOverflowScrolling = 'touch';
        }

        var MATH_SELECTOR = 'mjx-container, math, pre, table, code-block,'
            + ' [class*="math"], [class*="equation"], [class*="formula"]';

        function fixMath() {
            var list = document.querySelectorAll(MATH_SELECTOR);
            for (var i = 0; i < list.length; i++) markScrollable(list[i]);
        }

        function fixOverflowingBlocks() {
            var vw = document.documentElement.clientWidth;
            var msgs = document.querySelectorAll('model-response');
            if (!msgs.length) return;
            // 只扫最新一条回答，避免流式输出时反复全量扫描
            var root = msgs[msgs.length - 1];
            var nodes = root.querySelectorAll('div, p');
            for (var i = 0; i < nodes.length; i++) {
                var el = nodes[i];
                if (el.scrollWidth > vw + 2) markScrollable(el);
            }
        }

        function shrinkComposer() {
            var ed = document.querySelector('[contenteditable="true"]');
            if (!ed) return;
            ed.style.minHeight = '0';
            var node = ed;
            for (var i = 0; i < 7 && node && node !== document.body; i++) {
                var cs = getComputedStyle(node);
                node.style.minHeight = '0';
                if (parseFloat(cs.paddingTop) > 10) node.style.paddingTop = '6px';
                if (parseFloat(cs.paddingBottom) > 10) node.style.paddingBottom = '6px';
                if (parseFloat(cs.marginTop) > 10) node.style.marginTop = '4px';
                node = node.parentElement;
            }
        }

        var scheduled = false;
        function runAll() {
            if (scheduled) return;
            scheduled = true;
            setTimeout(function () {
                scheduled = false;
                try {
                    fixMath();
                    fixOverflowingBlocks();
                    shrinkComposer();
                } catch (e) {}
            }, 300);
        }

        function boot() {
            runAll();
            // 流式输出会不断插入节点，用防抖的 MutationObserver 跟踪
            var mo = new MutationObserver(runAll);
            mo.observe(document.body, { childList: true, subtree: true });
            window.addEventListener('resize', runAll);
            window.addEventListener('orientationchange', runAll);
        }

        if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', boot);
        } else {
            boot();
        }
    })();
    """

    /// 完整注入脚本：挂 CSS + 执行 JS（无需改动）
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

            \(js)
        })();
        """
    }
}
