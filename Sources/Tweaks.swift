import Foundation

/// 页面注入层：CSS 负责静态样式，JS 负责结构兜底（Google 类名混淆，纯选择器不可靠）。
/// 铁律：不改网页祖先链的尺寸属性，只做"加包装层"和"局部样式"，避免布局塌陷。
enum Tweaks {

    // MARK: - UA 标识

    /// - .iPad：推荐。平板版网页，不引导跳官方 App，字号适合手机
    /// - .desktop：电脑端标识，不跳转，但桌面布局会被缩放，文字偏小
    /// - .mobile：手机端标识，会出现"打开 App"引导（不推荐）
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
            return nil
        }
    }

    // MARK: - 静态样式

    static let css: String = """
    html {
        overscroll-behavior: none;
    }

    /* ===== 1. 代码块 / 表格：块级元素，横向滚动无副作用 ===== */
    pre,
    table,
    code-block,
    .code-block {
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }

    /* ===== 2. 公式：绝不裁剪 =====
       上一版用 overflow-y: hidden 导致根号横线被切掉变空白，
       这里只限宽度；超宽公式由 JS 包一层 .gw-hscroll 横向滑动 */
    mjx-container,
    math {
        max-width: 100% !important;
    }
    .gw-hscroll {
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }
    .gw-hscroll::-webkit-scrollbar {
        display: none;
    }

    /* ===== 3. 输入框：只压编辑器自身，不动祖先布局 =====
       上一版清祖先 min-height 导致键盘弹出后整列塌陷、页面全黑 */
    rich-textarea .ql-editor,
    .text-input-field .ql-editor {
        min-height: 24px !important;
        padding-top: 6px !important;
        padding-bottom: 6px !important;
    }

    /* ===== 4. 正文排版 ===== */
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

    // MARK: - 运行时脚本

    /// 职责：
    /// 1) 超宽块级公式包一层横向滚动容器（不裁剪、不破坏行内公式）
    /// 2) 代码块 / 表格开启横向滚动
    /// 3) 观察器只扫最新一条回答，700ms 防抖，避免流式输出时反复全量扫描
    private static let js: String = """
    (function () {
        'use strict';
        if (window.__gwTweaksRunning) return;
        window.__gwTweaksRunning = true;

        var SCROLL_CLASS = 'gw-hscroll';
        var SAFE_PARENTS = { DIV: 1, SECTION: 1, BODY: 1, 'MODEL-RESPONSE': 1, 'MESSAGE-CONTENT': 1 };

        function canWrap(el) {
            var p = el.parentElement;
            if (!p || p.classList.contains(SCROLL_CLASS)) return false;
            return !!SAFE_PARENTS[p.tagName];
        }

        function isWide(el) {
            var vw = document.documentElement.clientWidth || 375;
            if (el.scrollWidth > el.clientWidth + 2) return true;
            return el.getBoundingClientRect().width > vw - 6;
        }

        function wrap(el) {
            var box = document.createElement('div');
            box.className = SCROLL_CLASS;
            el.parentNode.insertBefore(box, el);
            box.appendChild(el);
        }

        function scan(scope) {
            var root = scope || document;
            var maths = root.querySelectorAll('mjx-container, math');
            for (var i = 0; i < maths.length; i++) {
                var el = maths[i];
                if (canWrap(el) && isWide(el)) wrap(el);
            }
            var blocks = root.querySelectorAll('pre, table, code-block');
            for (var j = 0; j < blocks.length; j++) {
                blocks[j].style.overflowX = 'auto';
                blocks[j].style.webkitOverflowScrolling = 'touch';
            }
        }

        var pending = null;
        function schedule() {
            if (pending) return;
            pending = setTimeout(function () {
                pending = null;
                try {
                    var msgs = document.querySelectorAll('model-response');
                    scan(msgs.length ? msgs[msgs.length - 1] : null);
                } catch (e) {}
            }, 700);
        }

        function boot() {
            scan();
            var mo = new MutationObserver(schedule);
            mo.observe(document.body, { childList: true, subtree: true });
            window.addEventListener('resize', schedule, { passive: true });
            window.addEventListener('orientationchange', schedule, { passive: true });
        }

        if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', boot);
        } else {
            boot();
        }
    })();
    """

    /// 完整注入脚本：挂 CSS + 执行 JS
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
