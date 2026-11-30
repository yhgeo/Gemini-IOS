import Foundation

/// 页面注入层。铁律（血泪教训）：
/// 1. 只改 CSS 属性，绝不移动 / 重排网页节点 —— 搬动 mjx-container 会破坏 Angular 渲染树，整页白屏
/// 2. 不碰祖先链尺寸属性 —— 批量清 min-height 会让主列塌陷，键盘弹出后黑屏
/// 3. 不在首屏渲染前介入 —— 延迟 1.5s，且只扫最新一条回答
/// 4. 全程 try/catch，连续异常自动自我禁用，宁可少优化也不能白屏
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

    /* ===== 1. 超宽公式：只加 class，display:block + 横向滚动 =====
       高度随内容，overflow-y 不设 hidden，根号横线不会被裁 */
    .gw-math-scroll {
        display: block !important;
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }

    /* ===== 2. 代码块 / 表格 ===== */
    .gw-block-scroll {
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }
    .gw-math-scroll::-webkit-scrollbar,
    .gw-block-scroll::-webkit-scrollbar {
        display: none;
    }

    /* ===== 3. 输入框：只压编辑器自身 ===== */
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

    // MARK: - 运行时脚本（只打标记，不动结构）

    private static let js: String = """
    (function () {
        'use strict';
        if (window.__gwTweaksRunning) return;
        window.__gwTweaksRunning = true;

        var MATH_CLASS = 'gw-math-scroll';
        var BLOCK_CLASS = 'gw-block-scroll';
        var errors = 0;

        function safe(fn) {
            try {
                fn();
            } catch (e) {
                errors += 1;
                if (errors > 3) window.__gwTweaksRunning = false;
            }
        }

        function markLatestReply() {
            var msgs = document.querySelectorAll('model-response');
            if (!msgs.length) return;
            var root = msgs[msgs.length - 1];
            var vw = document.documentElement.clientWidth || 375;

            var maths = root.querySelectorAll('mjx-container, math');
            for (var i = 0; i < maths.length; i++) {
                var el = maths[i];
                if (el.classList.contains(MATH_CLASS)) continue;
                if (el.scrollWidth > el.clientWidth + 2 ||
                    el.getBoundingClientRect().width > vw - 6) {
                    el.classList.add(MATH_CLASS);
                }
            }

            var blocks = root.querySelectorAll('pre, table, code-block');
            for (var j = 0; j < blocks.length; j++) {
                blocks[j].classList.add(BLOCK_CLASS);
            }
        }

        var pending = null;
        function schedule() {
            if (pending) return;
            pending = setTimeout(function () {
                pending = null;
                safe(markLatestReply);
            }, 800);
        }

        function boot() {
            safe(markLatestReply);
            var mo = new MutationObserver(schedule);
            mo.observe(document.body, { childList: true, subtree: true });
            window.addEventListener('resize', schedule, { passive: true });
        }

        // 等 Gemini 首屏渲染完成再介入，避免干扰框架启动
        setTimeout(function () { safe(boot); }, 1500);
    })();
    """

    /// 完整注入脚本：挂 CSS + 延迟执行 JS
    static var userScriptSource: String {
        let cssJSON = String(
            data: (try? JSONEncoder().encode(css)) ?? Data("".utf8),
            encoding: .utf8
        ) ?? ""

        return """
        (function() {
            if (window.__geminiWebPatched) return;
            window.__geminiWebPatched = true;
            try {
                var style = document.createElement('style');
                style.textContent = \(cssJSON);
                (document.head || document.documentElement).appendChild(style);
            } catch (e) {}

            \(js)
        })();
        """
    }
}
