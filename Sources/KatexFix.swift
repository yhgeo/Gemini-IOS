import Foundation

/// 公式重渲染修复。
///
/// 背景：诊断显示 Gemini 输出的 KaTeX 结构里有 `.sqrt` 但 **没有任何 `<svg>`**
/// —— 根号（以及 widehat / overbrace / 长箭头这类伸延符号）的矢量路径被裁掉了，
/// CSS 无法恢复不存在的节点。
///
/// 方案：把 KaTeX 运行库打包进 App，用公式节点上的 `data-math`（原始 TeX）重新渲染。
/// 只处理"TeX 含伸延命令但 HTML 层无 svg"的节点，其余公式原样不动。
enum KatexFix {

    static let script: String = """
    (function () {
        'use strict';
        if (window.__gwKatexFix) return;
        window.__gwKatexFix = true;
        if (!window.katex) return;

        var KEYS = ['sqrt', 'widehat', 'overbrace', 'underbrace',
                    'xrightarrow', 'xleftarrow', 'left(', 'left[',
                    'begin{'];

        // KaTeX 不支持 array 列格式里的竖线（如 {ccc|c}），渲染会抛错
        // 并把原始 TeX 以红字吐出。渲染前统一清洗掉竖线。
        var SANITIZE_VERSION = '2';

        // 重建 array 列格式：只保留 l / c / r。
        // 上游常把竖线写成非法命令（如 {ccc\\c}），KaTeX 会直接报
        // Undefined control sequence，所以不能只去竖线，要整段重建。
        function sanitize(tex) {
            return tex.replace(/\\\\begin\\{(array|tabular)\\}\\{([^{}]*)\\}/g,
                function (m, env, spec) {
                    var cols = spec.replace(/[^lcr]/g, '');
                    if (!cols) cols = 'c';
                    return '\\\\begin{' + env + '}{' + cols + '}';
                });
        }

        function needsFix(el) {
            var tex = el.getAttribute('data-math') || '';
            if (!tex) return false;

            if (el.dataset.gwSan !== SANITIZE_VERSION) {
                el.dataset.gwSan = SANITIZE_VERSION;
                el.dataset.gwTry = '0';
                delete el.dataset.gwRendered;
            }
            var tries = parseInt(el.dataset.gwTry || '0', 10);
            if (tries >= 5) return false;

            // 已经渲染失败（红字）的节点，永远优先重试
            if (el.querySelector('.katex-error')) return true;

            if (el.dataset.gwRendered === '1') return false;

            var hit = false;
            for (var i = 0; i < KEYS.length; i++) {
                if (tex.indexOf(KEYS[i]) >= 0) { hit = true; break; }
            }
            if (!hit) return false;

            var html = el.querySelector('.katex-html');
            if (!html) return true;
            return html.querySelectorAll('svg').length === 0;
        }

        function render(el) {
            var tex = el.getAttribute('data-math');
            if (!tex) return;

            var inline = el.classList.contains('math-inline');
            var tries = parseInt(el.dataset.gwTry || '0', 10) + 1;
            el.dataset.gwTry = String(tries);

            try {
                window.katex.render(sanitize(tex), el, {
                    displayMode: !inline,
                    throwOnError: false,
                    output: 'html',
                    strict: false
                });
            } catch (e) {
                return;
            }

            // 只有真正渲染成功才打标记；仍报错则留待下一轮重试
            if (!el.querySelector('.katex-error')) {
                el.dataset.gwRendered = '1';
            }
        }

        // 清理底部渐变 + 钉住深灰底色
        function cleanBottom() {
            try {
                var vw = window.innerWidth || 390;
                var vh = window.innerHeight || 800;

                // 1) 从底部取点向上逐层清掉带渐变的背景层
                //    （不再按高度过滤：页面背景层是全高的，旧逻辑会漏掉）
                var points = [[vw / 2, vh - 20], [vw / 2, vh - 90], [vw / 2, vh - 180]];
                for (var p = 0; p < points.length; p++) {
                    var node = document.elementFromPoint(points[p][0], points[p][1]);
                    for (var k = 0; k < 8 && node; k++) {
                        var cs = getComputedStyle(node);
                        if (cs.backgroundImage && cs.backgroundImage.indexOf('gradient') >= 0) {
                            node.style.backgroundImage = 'none';
                        }
                        node = node.parentElement;
                    }
                }

                // 2) 视口底部附近的窄条遮罩（原逻辑保留，范围放宽到 400px 高）
                var bars = document.querySelectorAll('div, section, aside, footer');
                for (var i = 0; i < bars.length; i++) {
                    var el = bars[i];
                    var r = el.getBoundingClientRect();
                    if (r.height > 400 || r.width < vw * 0.7) continue;
                    if (r.bottom < vh - 300) continue;
                    var bcs = getComputedStyle(el);
                    if (bcs.backgroundImage && bcs.backgroundImage.indexOf('gradient') >= 0) {
                        el.style.backgroundImage = 'none';
                    }
                }

                // 3) 深色下把根底色钉成深灰
                var dark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
                if (dark) {
                    document.documentElement.style.backgroundImage = 'none';
                    document.documentElement.style.backgroundColor = '#1b1c1d';
                    if (document.body) {
                        document.body.style.backgroundImage = 'none';
                        document.body.style.backgroundColor = '#1b1c1d';
                    }
                }
            } catch (e) {}
        }

        // 裸 .katex-error 节点：没有 data-math 祖先，文本本身就是 TeX。
        // 直接读文本、原地重渲染，并去掉红色报错样式。
        function fixErrorNodes() {
            var errs = document.querySelectorAll('.katex-error');
            for (var i = 0; i < errs.length; i++) {
                var e = errs[i];
                if (e.closest('[data-math]')) continue;      // 有容器的走主流程
                var tries = parseInt(e.dataset.gwErrTry || '0', 10);
                if (tries >= 3) continue;

                var tex = (e.textContent || '').trim();
                if (!tex || tex.length < 2) continue;
                e.dataset.gwErrTry = String(tries + 1);

                var wide = e.getBoundingClientRect().width >
                           (window.innerWidth || 390) * 0.6;
                try {
                    window.katex.render(sanitize(tex), e, {
                        displayMode: wide,
                        throwOnError: false,
                        output: 'html',
                        strict: false
                    });
                } catch (err) { continue; }

                if (!e.querySelector('.katex-error')) {
                    e.classList.remove('katex-error');
                    e.style.color = 'inherit';
                }
            }
        }

        var lastMathCount = -1;

        function run() {
            cleanBottom();
            fixErrorNodes();

            // 节点数量没变就跳过公式扫描（流式输出时避免重复遍历）
            var nodes = document.querySelectorAll('[data-math]');
            if (nodes.length === lastMathCount) return;
            lastMathCount = nodes.length;

            for (var i = 0; i < nodes.length; i++) {
                if (needsFix(nodes[i])) render(nodes[i]);
            }
        }

        // 渐变遮罩必须尽早清：首帧 + 多次追赶，避免打开会话闪一下
        var early = [0, 60, 150, 350, 700, 1200];
        for (var e = 0; e < early.length; e++) {
            (function (delay) {
                setTimeout(function () {
                    try { cleanBottom(); fixErrorNodes(); } catch (err) {}
                }, delay);
            })(early[e]);
        }

        // 公式重渲染等布局稳定后再做
        setTimeout(run, 1800);

        var pending = null;
        var mo = new MutationObserver(function () {
            if (pending) return;
            pending = setTimeout(function () { pending = null; run(); }, 1500);
        });
        mo.observe(document.body, { childList: true, subtree: true });
    })();
    """
}
