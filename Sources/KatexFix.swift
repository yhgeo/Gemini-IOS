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
                    'xrightarrow', 'xleftarrow', 'left(', 'left['];

        function needsFix(el) {
            if (el.dataset.gwRendered === '1') return false;
            var tex = el.getAttribute('data-math') || '';
            if (!tex) return false;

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
            try {
                var tex = el.getAttribute('data-math');
                var inline = el.classList.contains('math-inline');
                el.dataset.gwRendered = '1';
                window.katex.render(tex, el, {
                    displayMode: !inline,
                    throwOnError: false,
                    output: 'html',
                    strict: false
                });
            } catch (e) {}
        }

        // 清理底部渐变遮罩 + 钉住深灰底色
        function cleanBottom() {
            try {
                var vh = window.innerHeight || 800;
                var vw = window.innerWidth || 390;
                var nodes = document.querySelectorAll('div, section, aside, footer');
                for (var i = 0; i < nodes.length; i++) {
                    var el = nodes[i];
                    var r = el.getBoundingClientRect();
                    if (r.height > 300 || r.width < vw * 0.7) continue;
                    if (r.bottom < vh - 260) continue;
                    var cs = getComputedStyle(el);
                    if (cs.backgroundImage && cs.backgroundImage.indexOf('gradient') >= 0) {
                        el.style.backgroundImage = 'none';
                    }
                }
                var dark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
                if (dark) {
                    document.documentElement.style.backgroundColor = '#1b1c1d';
                    if (document.body) document.body.style.backgroundColor = '#1b1c1d';
                }
            } catch (e) {}
        }

        function run() {
            cleanBottom();
            var nodes = document.querySelectorAll('[data-math]');
            for (var i = 0; i < nodes.length; i++) {
                if (needsFix(nodes[i])) render(nodes[i]);
            }
        }

        // 等首屏渲染稳定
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
