import Foundation

/// 页面注入层。铁律（血泪教训）：
/// 1. 只改 CSS 属性，绝不移动 / 重排网页节点 —— 搬动公式节点会破坏 Angular 渲染树，整页白屏
/// 2. 不碰祖先链尺寸属性 —— 批量清 min-height 会让主列塌陷，键盘弹出后黑屏
/// 3. 横向滚动只加在"显示级公式容器"，绝不加在整条消息或行内公式上
/// 4. 不做全文档 DOM 扫描 —— 选择器猜不中，还会在流式输出时吃满 CPU
/// 5. 诊断靠双指轻点，不靠猜
enum Tweaks {

    // MARK: - UA 标识

    enum UAMode { case iPad, desktop, mobile }

    static let userAgentMode: UAMode = .iPad

    static let iPadUA = "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
        + "Version/16.6 Mobile/15E148 Safari/604.1"

    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
        + "Version/17.6 Safari/605.1.15"

    static var userAgent: String? {
        switch userAgentMode {
        case .iPad: return iPadUA
        case .desktop: return desktopUA
        case .mobile: return nil
        }
    }

    // MARK: - 静态样式

    static let css: String = """
    html {
        overscroll-behavior: none;
        -webkit-text-size-adjust: 100%;
    }

    /* ===== 1. 显示级公式：唯一允许横向滚动的元素 =====
       Gemini 的显示公式是 .math-block / .math-display（内部 ms-katex / KaTeX）。
       padding 上下各 4px 给根号横线留出裁剪缓冲区（overflow 裁剪的是 padding box） */
    .math-block,
    .math-display {
        display: block !important;
        max-width: 100% !important;
        overflow-x: auto !important;
        overflow-y: visible !important;
        -webkit-overflow-scrolling: touch !important;
    }
    .math-block::-webkit-scrollbar,
    .math-display::-webkit-scrollbar {
        display: none;
    }

    /* ===== 2. 行内公式 / KaTeX 内部：只解裁切，不加滚动 ===== */
    .math-inline,
    ms-katex,
    .katex,
    .katex-display,
    mjx-container,
    math {
        overflow: visible !important;
    }

    /* ===== 2.1 根号修复（根因已确认）=====
       KaTeX 的根号由 <svg width="400em" height="1.08em"> 绘制，
       尺寸来自 SVG 表现属性；任何 CSS 的 height:auto / max-height
       都会覆盖表现属性，使高度塌陷到 0.078px，肉眼完全不可见。
       官方推荐修法：让 svg 高度继承父级 .hide-tail 的行内 height。 */
    .katex-html svg,
    .katex svg,
    ms-katex svg {
        height: inherit !important;
        max-height: none !important;
    }
    /* 恢复 KaTeX 对根号尾巴的裁剪语义（hide-tail 靠 overflow:hidden 截取可变宽度） */
    .katex .sqrt .hide-tail,
    ms-katex .sqrt .hide-tail {
        overflow: hidden !important;
    }

    /* ===== 2.2 根号/伸延符号重绘与配色 =====
       Google 官方论坛同类报告：暗色模式下公式不可见、长按选取才浮现，
       指向 WebKit 的 SVG 绘制 / 合成层问题。双保险：
       1) fill 强制跟随 currentColor，避免深色主题下黑底黑线
       2) 图层提升，逼 WebKit 单独合成并重绘该 SVG */
    .katex svg path,
    .katex svg use,
    ms-katex svg path,
    ms-katex svg use {
        fill: currentColor !important;
        stroke: currentColor !important;
    }
    .katex svg,
    ms-katex svg {
        will-change: transform;
        transform: translateZ(0);
        backface-visibility: hidden;
    }

    /* ===== 3. 代码块 / 表格 ===== */
    pre,
    table,
    code-block,
    .code-block {
        max-width: 100% !important;
        overflow-x: auto !important;
        -webkit-overflow-scrolling: touch !important;
    }

    /* ===== 4. 输入框：按实测 DOM 逐层压 =====
       实测高度：.ql-editor 34 → .single-line-format 58（padding 12×2）
                → .text-input-field 90（padding 16×2, min-height 48）
       目标：34 + 4×2 + 8×2 = 58px */
    .text-input-field.simplified-input-area,
    .simplified-input-area {
        min-height: 0 !important;
        padding: 8px 10px !important;
    }
    .single-line-format {
        padding: 4px 0 !important;
    }
    .text-input-field_textarea-inner,
    .text-input-field-main-area,
    .textarea-wrapper,
    rich-textarea.text-input-field_textarea,
    rich-textarea {
        min-height: 0 !important;
        padding-top: 0 !important;
        padding-bottom: 0 !important;
    }
    .ql-editor {
        min-height: 22px !important;
        padding: 4px 0 !important;
    }

    /* ===== 4.0 背景：深色下压平成纯深灰 =====
       Gemini 首页背景是一层 background-image 渐变（顶部亮、底部渐黑），
       只改 background-color 压不住，必须同时清 background-image；
       伪元素上的渐变也一并清掉 */
    @media (prefers-color-scheme: dark) {
        html,
        body {
            background-color: #1b1c1d !important;
            background-image: none !important;
        }
        body::before,
        body::after {
            background-image: none !important;
        }
    }

    /* ===== 4.02 输入区渐变遮罩（实测类名 input-gradient-overlay）=====
       这层遮罩在首帧就画出来，靠 JS 清理会闪一下；这里直接按类名关掉 */
    .input-gradient-overlay,
    .input-gradient-overlay::before,
    .input-gradient-overlay::after,
    input-container {
        background-image: none !important;
        -webkit-mask-image: none !important;
        mask-image: none !important;
        box-shadow: none !important;
    }

    /* ===== 4.03 去掉底部渐变遮罩 =====
       Gemini 在输入区上方铺了一层 linear-gradient 做可读性遮罩，
       深色下就是那条"渐变黑"。输入区本身已有底色，遮罩可以不要 */
    .input-area-container,
    .input-area-container::before,
    .input-area-container::after,
    .input-area,
    .input-area::before,
    .input-area::after {
        background-image: none !important;
        box-shadow: none !important;
    }

    /* ===== 4.05 底部安全区 =====
       viewport-fit=cover 后页面背景铺满屏底（消除渐变色差带），
       这里用 env() 把输入区抬到 Home 指示条上方，避免被遮挡 */
    .input-area-container,
    div:has(> .simplified-input-area) {
        padding-top: 4px !important;
        padding-bottom: calc(6px + env(safe-area-inset-bottom, 0px)) !important;
    }

    /* ===== 4.1 正文左右留白 =====
       Gemini 的 .markdown 是 content-box：只加 padding 会让内容盒
       变成 100% + 36px 并向右溢出（左侧有留白、右侧贴边）。
       必须同时改成 border-box 并锁定最大宽度。 */
    .markdown,
    message-content .markdown,
    model-response .markdown {
        box-sizing: border-box !important;
        max-width: 100% !important;
        padding-left: 18px !important;
        padding-right: 18px !important;
        margin-left: 0 !important;
        margin-right: 0 !important;
    }

    /* ===== 5. 排版：纵向完全交还网页默认，仅保留断词 ===== */
    model-response,
    message-content,
    .response-container,
    .markdown {
        word-break: break-word;
    }
    img {
        max-width: 100% !important;
        height: auto !important;
    }
    """

    // MARK: - 禁止页面缩放（documentStart 注入）

    static let viewportLockScript: String = """
    (function () {
        function lockViewport() {
            try {
                var metas = document.querySelectorAll('meta[name="viewport"]');
                for (var i = 0; i < metas.length; i++) {
                    metas[i].setAttribute('content',
                        'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover');
                }
                if (!metas.length) {
                    var m = document.createElement('meta');
                    m.name = 'viewport';
                    m.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
                    (document.head || document.documentElement).appendChild(m);
                }
            } catch (e) {}
        }

        lockViewport();
        document.addEventListener('DOMContentLoaded', lockViewport);

        ['gesturestart', 'gesturechange', 'gestureend'].forEach(function (name) {
            document.addEventListener(name, function (e) { e.preventDefault(); }, { passive: false });
        });

        document.addEventListener('touchmove', function (e) {
            if (e.touches && e.touches.length > 1) e.preventDefault();
        }, { passive: false });
    })();
    """

    // MARK: - 注入脚本（纯 CSS，无 DOM 扫描）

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
        })();
        """
    }

    // MARK: - 诊断脚本（双指轻点触发，结果复制到剪贴板）

    /// 输出：公式节点数量、首个公式的 HTML 片段、五层祖先链的计算样式、零高度后代清单。
    /// 目的：确认 Gemini 实际用的是 .math-block / ms-katex / .katex 中的哪一套，
    /// 以及根号元素是被裁切、零高度还是根本没渲染。
    static let diagnosticScript: String = """
    (function () {
        function cls(el) {
            var c = el.className;
            if (typeof c === 'string') return c.slice(0, 60);
            if (c && c.baseVal) return String(c.baseVal).slice(0, 60);
            return '';
        }
        function rect(el) {
            var r = el.getBoundingClientRect();
            return Math.round(r.width) + 'x' + Math.round(r.height);
        }

        var out = {
            url: location.href.slice(0, 80),
            ua: navigator.userAgent.slice(0, 90),
            vw: document.documentElement.clientWidth
        };

        var sel = '.math-block, .math-display, .math-inline, ms-katex, .katex';
        var nodes = document.querySelectorAll(sel);
        out.count = nodes.length;
        if (!nodes.length) {
            out.hint = 'NO_MATH_NODE';
            return JSON.stringify(out, null, 1);
        }

        var el = nodes[0];
        out.tag = el.tagName;
        out.class = cls(el);
        out.html = el.outerHTML.slice(0, 900);

        var chain = [];
        var n = el;
        for (var i = 0; i < 5 && n; i++) {
            var cs = getComputedStyle(n);
            chain.push({
                tag: n.tagName,
                cls: cls(n),
                display: cs.display,
                overflow: cs.overflow,
                height: cs.height,
                lineHeight: cs.lineHeight,
                fontSize: cs.fontSize,
                rect: rect(n)
            });
            n = n.parentElement;
        }
        out.chain = chain;

        var zeros = [];
        var kids = el.querySelectorAll('*');
        for (var j = 0; j < kids.length && zeros.length < 8; j++) {
            var r = kids[j].getBoundingClientRect();
            if (r.width > 0 && r.height < 1) {
                zeros.push(kids[j].tagName + '.' + cls(kids[j]) + ' ' + rect(kids[j]));
            }
        }
        out.zeroHeight = zeros;

        out.hasShadow = !!(el.shadowRoot);

        // 根号专项：按 data-math 中是否含 sqrt 定位（.sqrt 类可能根本不存在）
        var sqrtBlocks = [];
        var allMath = document.querySelectorAll('[data-math]');
        for (var m = 0; m < allMath.length; m++) {
            var tex = allMath[m].getAttribute('data-math') || '';
            if (tex.indexOf('sqrt') >= 0) sqrtBlocks.push(allMath[m]);
        }
        out.sqrtBlockCount = sqrtBlocks.length;

        if (sqrtBlocks.length) {
            var t = sqrtBlocks[0];
            out.sqrtTex = (t.getAttribute('data-math') || '').slice(0, 160);
            out.sqrtOuter = t.outerHTML.slice(0, 1800);

            var katexEl = t.querySelector('.katex');
            var htmlLayer = t.querySelector('.katex-html');
            out.hasKatex = !!katexEl;
            out.htmlLen = htmlLayer ? htmlLayer.textContent.length : -1;
            out.htmlRect = htmlLayer ? rect(htmlLayer) : 'none';

            if (katexEl) {
                var kcs = getComputedStyle(katexEl);
                out.katexColor = kcs.color;
                out.katexFillColor = kcs.webkitTextFillColor || kcs.color;
                out.katexOpacity = kcs.opacity;
                out.katexVisibility = kcs.visibility;
            }

            var svgs = t.querySelectorAll('svg');
            out.sqrtSvgTotal = svgs.length;
            out.sqrtSvg = [];
            for (var n = 0; n < svgs.length && n < 3; n++) {
                var s = svgs[n];
                var scs = getComputedStyle(s);
                out.sqrtSvg.push({
                    rect: rect(s),
                    fill: scs.fill,
                    color: scs.color,
                    cssHeight: scs.height,
                    attrHeight: s.getAttribute('height'),
                    attrWidth: s.getAttribute('width'),
                    parentClass: cls(s.parentElement)
                });
            }
        }

        // 渲染失败节点：定位 KaTeX 报错的原始 TeX 与重试次数
        try {
            var errNode = document.querySelector('.katex-error');
            if (errNode) {
                var host = errNode.closest('[data-math]');
                out.errorTex = host ? (host.getAttribute('data-math') || '').slice(0, 400) : null;
                out.errorText = (errNode.textContent || '').slice(0, 200);
                out.errorTry = host ? (host.dataset.gwTry || '0') : null;
                out.errorSan = host ? (host.dataset.gwSan || '-') : null;
                out.errorHost = host ? 'has-data-math' : 'bare';
                out.errorParent = errNode.parentElement ? (errNode.parentElement.tagName + '.' + cls(errNode.parentElement)) : '-';
            }
        } catch (e) {}

        // 底部元素栈：定位渐变来源（背景层通常全高，需单独采样）
        try {
            var bvw = document.documentElement.clientWidth || 390;
            var bvh = window.innerHeight || 800;
            var pts = [[bvw / 2, bvh - 20], [bvw / 2, bvh - 90], [bvw / 2, bvh - 180]];
            out.bottomStack = [];
            for (var q = 0; q < pts.length; q++) {
                var node = document.elementFromPoint(pts[q][0], pts[q][1]);
                var layer = [];
                for (var k2 = 0; k2 < 5 && node; k2++) {
                    var cs2 = getComputedStyle(node);
                    layer.push({
                        tag: node.tagName,
                        cls: cls(node),
                        rect: rect(node),
                        bgColor: cs2.backgroundColor,
                        bgImage: (cs2.backgroundImage || '').slice(0, 70),
                        opacity: cs2.opacity
                    });
                    node = node.parentElement;
                }
                out.bottomStack.push(layer);
            }
        } catch (e) {}

        // 输入框 DOM：用于精确定位（class 名混淆，需实测）
        try {
            var ed = document.querySelector('[contenteditable="true"]');
            if (ed) {
                var cchain = [];
                var node = ed;
                for (var c = 0; c < 7 && node; c++) {
                    var ccs = getComputedStyle(node);
                    cchain.push({
                        tag: node.tagName,
                        cls: cls(node),
                        rect: rect(node),
                        padding: ccs.padding,
                        margin: ccs.margin,
                        minHeight: ccs.minHeight
                    });
                    node = node.parentElement;
                }
                out.composerChain = cchain;
            }
        } catch (e) {}

        return JSON.stringify(out, null, 1);
    })();
    """
}
