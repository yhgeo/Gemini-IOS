//
//  GMFTexRepair.c
//  GeminiMathFix
//
//  iosMath（MTMathListBuilder）的 TeX 兼容重写器。
//
//  设计原则：
//  1. 只做「字符串层面」的重写，不解析语义 —— 因为真正的判定器是 iosMath 自己，
//     上层会把每一级重写结果丢给 MTMathListBuilder，谁先解析成功就用谁。
//  2. 四级阶梯，越往后越激进：
//       0 归一化   —— 定界符、\c 残留、\displaystyle、\label、\vert 别名
//       1 环境     —— pmatrix/vmatrix → matrix + \left\right，array 列格式去竖线
//       2 命令     —— \xrightarrow/\substack/\overset/\underbrace/\operatorname…
//       3 兜底     —— 白名单外命令一律降级成普通字母，保证「至少不是源码」
//  3. 纯 C，可在桌面 gcc 上跑测试（见 Tweak/Tests/test_repair.c）。
//

#include "GMFTexRepair.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------ */
#pragma mark - 字符串缓冲

typedef struct {
    char  *buf;
    size_t len;
    size_t cap;
} sb_t;

static int sb_init(sb_t *b) {
    b->cap = 256;
    b->len = 0;
    b->buf = (char *)malloc(b->cap);
    if (!b->buf) return 0;
    b->buf[0] = 0;
    return 1;
}

static int sb_reserve(sb_t *b, size_t need) {
    if (b->len + need + 1 <= b->cap) return 1;
    size_t cap = b->cap;
    while (b->len + need + 1 > cap) cap *= 2;
    char *p = (char *)realloc(b->buf, cap);
    if (!p) return 0;
    b->buf = p;
    b->cap = cap;
    return 1;
}

static void sb_putc(sb_t *b, char c) {
    if (!sb_reserve(b, 1)) return;
    b->buf[b->len++] = c;
    b->buf[b->len] = 0;
}

static void sb_putn(sb_t *b, const char *s, size_t n) {
    if (!n) return;
    if (!sb_reserve(b, n)) return;
    memcpy(b->buf + b->len, s, n);
    b->len += n;
    b->buf[b->len] = 0;
}

static void sb_puts(sb_t *b, const char *s) { sb_putn(b, s, strlen(s)); }

/* ------------------------------------------------------------------ */
#pragma mark - 扫描辅助

static size_t skip_ws(const char *s, size_t i) {
    while (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r') i++;
    return i;
}

/// s[open] == '{'，返回配对 '}' 的下标，失败返回 -1。
static long match_brace(const char *s, size_t open) {
    int depth = 0;
    for (size_t i = open; s[i]; i++) {
        if (s[i] == '\\' && s[i + 1]) { i++; continue; }
        if (s[i] == '{') depth++;
        else if (s[i] == '}') {
            depth--;
            if (depth == 0) return (long)i;
        }
    }
    return -1;
}

/// 读一个 {…} 组，返回内容区间，i 前进到组后。
static int read_group(const char *s, size_t *i, size_t *st, size_t *ln) {
    size_t j = skip_ws(s, *i);
    if (s[j] != '{') return 0;
    long e = match_brace(s, j);
    if (e < 0) return 0;
    *st = j + 1;
    *ln = (size_t)(e - j - 1);
    *i = (size_t)e + 1;
    return 1;
}

/// 读一个 […] 可选参数。
static int read_opt(const char *s, size_t *i, size_t *st, size_t *ln) {
    size_t j = skip_ws(s, *i);
    if (s[j] != '[') return 0;
    int depth = 0;
    size_t k = j;
    for (; s[k]; k++) {
        if (s[k] == '[') depth++;
        else if (s[k] == ']') {
            depth--;
            if (depth == 0) break;
        }
    }
    if (!s[k]) return 0;
    *st = j + 1;
    *ln = k - j - 1;
    *i = k + 1;
    return 1;
}

/// 读一个 \left / \right 后面的定界符，统一成 iosMath 认识的形式。
static int read_delim(const char *s, size_t *i, char *out, size_t outsz) {
    size_t p = skip_ws(s, *i);
    if (!s[p]) return 0;

    if (s[p] == '\\') {
        size_t j = p + 1, k = j;
        while (s[k] && isalpha((unsigned char)s[k])) k++;
        if (k == j) {                       /* \{ \| \} 这类控制符 */
            char sym = s[j];
            if (!sym) return 0;
            if (sym == '|') {
                snprintf(out, outsz, "\\|");
            } else {
                out[0] = '\\';
                out[1] = sym;
                out[2] = 0;
            }
            *i = j + 1;
            return 1;
        }
        char nm[24];
        size_t nl = k - j;
        if (nl > sizeof nm - 1) nl = sizeof nm - 1;
        memcpy(nm, s + j, nl);
        nm[nl] = 0;

        const char *map = NULL;
        if (!strcmp(nm, "vert") || !strcmp(nm, "lvert") || !strcmp(nm, "rvert")) map = "|";
        else if (!strcmp(nm, "Vert") || !strcmp(nm, "lVert") || !strcmp(nm, "rVert")) map = "\\|";
        else if (!strcmp(nm, "lbrace")) map = "\\{";
        else if (!strcmp(nm, "rbrace")) map = "\\}";
        else if (!strcmp(nm, "langle")) map = "\\langle";
        else if (!strcmp(nm, "rangle")) map = "\\rangle";
        else if (!strcmp(nm, "lfloor")) map = "\\lfloor";
        else if (!strcmp(nm, "rfloor")) map = "\\rfloor";
        else if (!strcmp(nm, "lceil"))  map = "\\lceil";
        else if (!strcmp(nm, "rceil"))  map = "\\rceil";
        else if (!strcmp(nm, "backslash")) map = "\\backslash";

        if (map) {
            snprintf(out, outsz, "%s", map);
            *i = k;
            return 1;
        }
        out[0] = '\\';
        size_t w = 1;
        for (size_t t = 0; t < nl && w + 1 < outsz; t++) out[w++] = nm[t];
        out[w] = 0;
        *i = k;
        return 1;
    }

    char ch = s[p];
    if (strchr("()[]|.<>/", ch) || ch == '{' || ch == '}') {
        out[0] = ch;
        out[1] = 0;
        *i = p + 1;
        return 1;
    }
    return 0;
}

/* ------------------------------------------------------------------ */
#pragma mark - 运行期探测出的「iosMath 不支持」命令表

#define GMF_MAX_UNSUPPORTED 256

static char gUnsupported[GMF_MAX_UNSUPPORTED][24];
static int  gUnsupportedCount = 0;

void gmf_reset_command_support(void) {
    gUnsupportedCount = 0;
}

void gmf_set_command_support(const char *name, int supported) {
    if (supported || !name || !name[0]) return;
    if (gUnsupportedCount >= GMF_MAX_UNSUPPORTED) return;
    size_t n = strlen(name);
    if (n >= sizeof gUnsupported[0]) n = sizeof gUnsupported[0] - 1;
    memcpy(gUnsupported[gUnsupportedCount], name, n);
    gUnsupported[gUnsupportedCount][n] = 0;
    gUnsupportedCount++;
}

int gmf_command_unsupported(const char *name) {
    if (!name) return 0;
    for (int i = 0; i < gUnsupportedCount; i++) {
        if (!strcmp(gUnsupported[i], name)) return 1;
    }
    return 0;
}

int gmf_unsupported_count(void) { return gUnsupportedCount; }

/// 探测失败时的等价替换（挑 iosMath 更可能认识的写法）
static const char *gmf_fallback_for(const char *name) {
    if (!strcmp(name, "lt")) return "<";
    if (!strcmp(name, "gt")) return ">";
    if (!strcmp(name, "Longleftrightarrow")) return "\\Leftrightarrow";
    if (!strcmp(name, "Longrightarrow")) return "\\Rightarrow";
    if (!strcmp(name, "Longleftarrow")) return "\\Leftarrow";
    if (!strcmp(name, "longrightarrow")) return "\\rightarrow";
    if (!strcmp(name, "longleftarrow")) return "\\leftarrow";
    if (!strcmp(name, "longleftrightarrow")) return "\\leftrightarrow";
    if (!strcmp(name, "iiint") || !strcmp(name, "iint")) return "\\int";
    if (!strcmp(name, "qquad")) return "\\quad";
    if (!strcmp(name, "cdots") || !strcmp(name, "vdots") || !strcmp(name, "ddots")) return "\\ldots";
    if (!strcmp(name, "neq")) return "\\ne";
    if (!strcmp(name, "le")) return "\\leq";
    if (!strcmp(name, "ge")) return "\\geq";
    if (!strcmp(name, "varnothing")) return "\\emptyset";
    if (!strcmp(name, "lvert") || !strcmp(name, "rvert") || !strcmp(name, "vert")) return "|";
    if (!strcmp(name, "lVert") || !strcmp(name, "rVert") || !strcmp(name, "Vert")) return "\\|";
    return NULL;
}

/* ------------------------------------------------------------------ */
#pragma mark - iosMath 支持的命令白名单

static const char *kWhitelist =
    "frac dfrac tfrac binom dbinom tbinom sqrt root "
    "left right overline underline hat check tilde acute grave dot ddot breve bar vec "
    "widehat widetilde "
    "mathrm mathbf mathit mathsf mathtt mathcal mathbb mathfrak mathscr text textrm textbf textit texttt "
    "operatorname displaystyle textstyle scriptstyle scriptscriptstyle limits nolimits "
    "sum prod coprod int iint iiint oint bigcup bigcap bigvee bigwedge bigoplus bigotimes bigodot "
    "biguplus bigsqcup to rightarrow leftarrow Rightarrow Leftarrow leftrightarrow Leftrightarrow "
    "longrightarrow longleftarrow Longrightarrow Longleftarrow longleftrightarrow Longleftrightarrow "
    "uparrow downarrow updownarrow Uparrow Downarrow Updownarrow mapsto implies impliedby iff "
    "in ni notin subset supset subseteq supseteq cup cap setminus emptyset varnothing "
    "forall exists nexists neg lnot land lor wedge vee oplus otimes perp parallel angle triangle "
    "odot star ast circ bullet pm mp times div cdot cap cup uplus sqcap sqcup wr diamond "
    "bigtriangleup bigtriangledown triangleleft triangleright lhd rhd unlhd unrhd "
    "leq le geq ge neq ne equiv sim simeq approx cong propto ll gg prec succ preceq succeq "
    "partial infty nabla aleph hbar ell wp Re Im imath jmath "
    "alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi "
    "omicron pi varpi rho varrho sigma varsigma tau upsilon phi varphi chi psi omega "
    "Gamma Delta Theta Lambda Xi Pi Sigma Upsilon Phi Psi Omega varkappa digamma "
    "ldots cdots vdots ddots dots quad qquad "
    "lbrace rbrace lbrack rbrack langle rangle lvert rvert lVert rVert vert Vert backslash "
    "prime surd top bot flat natural sharp checkmark degree "
    "begin end matrix pmatrix bmatrix Bmatrix vmatrix Vmatrix array cases aligned gathered split "
    "choose atop above over brace brack colon "
    "sin cos tan cot sec arcsin arccos arctan sinh cosh tanh log ln lg exp "
    "lim limsup liminf max min sup inf det dim ker deg gcd hom arg Pr";

static int in_whitelist(const char *name) {
    size_t nl = strlen(name);
    const char *p = kWhitelist;
    while (*p) {
        const char *q = p;
        while (*q && *q != ' ') q++;
        size_t len = (size_t)(q - p);
        if (len == nl && !strncmp(p, name, nl)) return 1;
        p = (*q == ' ') ? q + 1 : q;
    }
    return 0;
}

/* ------------------------------------------------------------------ */
#pragma mark - 块首反斜杠还原

/* 上游 markdown 会把块首的反斜杠当转义符吞掉：
       \left(        → left(
       \begin{cases} → begin{cases}
   这里按「首单词是否白名单命令 + 后面紧跟 { ( [ 空格 或结尾」判定，
   并要求整串确实有 TeX 特征（{ \ _ ^），避免把普通英文句子误判。 */
static int gmf_leading_command_len(const char *s, size_t *out_len) {
    static const char *cmds[] = {
        "left", "right", "begin", "end", "frac", "dfrac", "tfrac", "binom", "sqrt", "root",
        "sum", "prod", "coprod", "int", "iint", "iiint", "oint", "lim", "log", "ln", "exp",
        "sin", "cos", "tan", "cot", "sec", "max", "min", "det", "gcd",
        "text", "textrm", "textbf", "textit", "mathrm", "mathbf", "mathit", "mathsf",
        "mathtt", "mathcal", "mathbb", "mathfrak", "operatorname",
        "overline", "underline", "hat", "bar", "vec", "dot", "ddot", "tilde", "widehat",
        "widetilde", "overrightarrow", "overleftarrow", "underbrace", "overbrace",
        "alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta", "theta",
        "lambda", "mu", "nu", "xi", "pi", "rho", "sigma", "tau", "phi", "chi", "psi", "omega",
        "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Phi", "Psi", "Omega",
        "partial", "infty", "nabla", "forall", "exists", "emptyset", "varnothing",
        "pm", "mp", "times", "div", "cdot", "ast", "star", "circ", "bullet",
        "le", "leq", "ge", "geq", "neq", "ne", "approx", "equiv", "sim", "propto",
        "in", "notin", "subset", "subseteq", "supset", "supseteq", "cup", "cap",
        "Rightarrow", "Leftarrow", "leftrightarrow", "Leftrightarrow",
        "rightarrow", "leftarrow", "longrightarrow", "longleftarrow", "mapsto",
        "xrightarrow", "xleftarrow", "substack", "overset", "underset", "stackrel",
        "quad", "qquad", "boxed", "textcolor", "displaystyle", "limits",
        "array", "matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix", "cases",
        "aligned", "gathered", "split", "label", "tag",
        NULL
    };
    size_t n = strlen(s);
    size_t i = 0;
    while (i < n && isalpha((unsigned char)s[i])) i++;
    if (i < 2) return 0;

    for (int k = 0; cmds[k]; k++) {
        if (strlen(cmds[k]) != i || strncmp(cmds[k], s, i) != 0) continue;
        char nx = s[i];
        if (nx == 0 || nx == '{' || nx == '(' || nx == '[' || nx == ' ' || nx == '\\') {
            *out_len = i;
            return 1;
        }
    }
    return 0;
}

/* ------------------------------------------------------------------ */
#pragma mark - 主重写

/// 数一段正文里每行最多的单元格数（& 分隔，\\ 换行）
static int gmf_count_columns(const char *s, size_t start, size_t end) {
    int maxcols = 1, cols = 1;
    for (size_t i = start; i < end && s[i]; i++) {
        if (s[i] == '\\' && i + 1 < end) {
            if (s[i + 1] == '\\') {
                if (cols > maxcols) maxcols = cols;
                cols = 1;
                i++;
                continue;
            }
            i++;
            continue;
        }
        if (s[i] == '&') cols++;
    }
    if (cols > maxcols) maxcols = cols;
    return maxcols;
}

static char *rewrite(const char *src, int stage) {
    sb_t o;
    if (!sb_init(&o)) return NULL;

    size_t n = strlen(src);
    size_t i = 0;

    while (i < n) {
        unsigned char c = (unsigned char)src[i];

        if (c != '\\') {
            sb_putc(&o, (char)c);
            i++;
            continue;
        }

        size_t j = i + 1;
        if (j >= n) {
            sb_putc(&o, '\\');
            break;
        }

        /* ---- 控制符（非字母命令） ---- */
        if (!isalpha((unsigned char)src[j])) {
            char sym = src[j];

            if (sym == '\\') {                       /* 换行 \\，吞掉 [2pt] 这类行距 */
                sb_puts(&o, "\\\\");
                size_t k = skip_ws(src, j + 1);
                if (src[k] == '[') {
                    size_t e = k + 1;
                    while (src[e] && src[e] != ']') e++;
                    if (src[e] == ']') k = e + 1;
                }
                i = k;
                continue;
            }

            if (sym == 'c') {                        /* 上游把 | 写成 \c 的残留 */
                size_t k = skip_ws(src, j + 1);
                if (src[k] == '{') {                 /* 真 cedilla：去命令留内容 */
                    size_t st, ln;
                    if (read_group(src, &k, &st, &ln)) {
                        sb_putn(&o, src + st, ln);
                        i = k;
                        continue;
                    }
                }
                sb_putc(&o, '|');
                i = j + 1;
                continue;
            }

            if (sym == '!') { i = j + 1; continue; } /* 负细空格，iosMath 不认 */
            if (sym == '|') { sb_puts(&o, "\\|"); i = j + 1; continue; }

            sb_putc(&o, '\\');
            sb_putc(&o, sym);
            i = j + 1;
            continue;
        }

        /* ---- 字母命令 ---- */
        size_t k = j;
        while (k < n && isalpha((unsigned char)src[k])) k++;

        char name[48];
        size_t nl = k - j;
        if (nl >= sizeof name) nl = sizeof name - 1;
        memcpy(name, src + j, nl);
        name[nl] = 0;
        i = k;

        /* ================= 0 级：归一化 ================= */
        if (!strcmp(name, "displaystyle") || !strcmp(name, "textstyle") ||
            !strcmp(name, "scriptstyle") || !strcmp(name, "scriptscriptstyle") ||
            !strcmp(name, "limits") || !strcmp(name, "nolimits") ||
            !strcmp(name, "nonumber") || !strcmp(name, "notag") ||
            !strcmp(name, "allowbreak") || !strcmp(name, "hfill") ||
            !strcmp(name, "noindent") || !strcmp(name, "hline")) {
            i = skip_ws(src, i);
            continue;
        }

        if (!strcmp(name, "label") || !strcmp(name, "tag")) {
            size_t p = i;
            if (src[p] == '*') p++;
            size_t st, ln;
            if (read_group(src, &p, &st, &ln)) i = p;
            continue;
        }

        /* \c 在字母命令分支里也会命中（\c x 的 name 就是 "c"），
           上游把竖线写成 \c 的残留在这里兜住 */
        if (!strcmp(name, "c")) {
            size_t p = skip_ws(src, i);
            if (src[p] == '{') {                     /* 真 cedilla：\c{c} → c */
                size_t st, ln;
                if (read_group(src, &p, &st, &ln)) {
                    sb_putn(&o, src + st, ln);
                    i = p;
                    continue;
                }
            }
            sb_putc(&o, '|');
            continue;
        }

        if (!strcmp(name, "vert") || !strcmp(name, "lvert") || !strcmp(name, "rvert")) {
            /* \vert 紧跟裸 | 或空组 {} 时一并吞掉：\vert{}A\vert{} → |A| */
            size_t p = skip_ws(src, i);
            if (src[p] == '|') {
                i = p + 1;
            } else if (src[p] == '{') {
                size_t st, ln;
                if (read_group(src, &p, &st, &ln) && ln == 0) i = p;
            }
            sb_putc(&o, '|');
            continue;
        }
        if (!strcmp(name, "Vert") || !strcmp(name, "lVert") || !strcmp(name, "rVert")) {
            sb_puts(&o, "\\|");
            continue;
        }
        if (!strcmp(name, "lbrace")) { sb_puts(&o, "\\{"); continue; }
        if (!strcmp(name, "rbrace")) { sb_puts(&o, "\\}"); continue; }

        if (!strcmp(name, "middle")) {
            size_t p = i;
            char d[16];
            if (read_delim(src, &p, d, sizeof d)) i = p;
            continue;
        }

        /* ================= 定界符 ================= */
        if (!strcmp(name, "left") || !strcmp(name, "right")) {
            size_t p = i;
            char d[24];
            if (read_delim(src, &p, d, sizeof d)) {
                sb_putc(&o, '\\');
                sb_puts(&o, name);
                sb_puts(&o, d);
                i = p;
                continue;
            }
            sb_putc(&o, '\\');
            sb_puts(&o, name);
            continue;
        }

        /* ================= 1 级：环境 ================= */
        if (!strcmp(name, "begin") || !strcmp(name, "end")) {
            if (stage < 1) {                       /* 0 级只归一化，不动环境 */
                sb_putc(&o, '\\');
                sb_puts(&o, name);
                continue;
            }
            int is_begin = (name[0] == 'b');
            size_t p = i, st, ln;
            if (!read_group(src, &p, &st, &ln)) {
                sb_putc(&o, '\\');
                sb_puts(&o, name);
                continue;
            }
            char env[32];
            size_t el = ln < sizeof env - 1 ? ln : sizeof env - 1;
            memcpy(env, src + st, el);
            env[el] = 0;

            if (stage >= 1) {
                const char *ld = NULL, *rd = NULL;
                int is_matrix = 0;

                if (!strcmp(env, "pmatrix"))      { ld = "(";  rd = ")";  is_matrix = 1; }
                else if (!strcmp(env, "bmatrix")) { ld = "[";  rd = "]";  is_matrix = 1; }
                else if (!strcmp(env, "Bmatrix")) { ld = "\\{"; rd = "\\}"; is_matrix = 1; }
                else if (!strcmp(env, "vmatrix")) { ld = "|";  rd = "|";  is_matrix = 1; }
                else if (!strcmp(env, "Vmatrix")) { ld = "\\|"; rd = "\\|"; is_matrix = 1; }
                else if (!strcmp(env, "matrix") || !strcmp(env, "smallmatrix")) { is_matrix = 1; }

                if (is_matrix) {
                    if (is_begin) {
                        if (ld) { sb_puts(&o, "\\left"); sb_puts(&o, ld); }
                        sb_puts(&o, "\\begin{matrix}");
                    } else {
                        sb_puts(&o, "\\end{matrix}");
                        if (rd) { sb_puts(&o, "\\right"); sb_puts(&o, rd); }
                    }
                    i = p;
                    continue;
                }

                if (!strcmp(env, "array") || !strcmp(env, "tabular")) {
                    if (is_begin) {
                        size_t q = p, sst, sln;
                        read_opt(src, &q, &sst, &sln);        /* 对齐位置 [t] */
                        char spec[80];
                        size_t w = 0;
                        if (read_group(src, &q, &sst, &sln)) {
                            for (size_t t = 0; t < sln && w + 1 < sizeof spec; t++) {
                                char ch = src[sst + t];
                                if (ch == 'l' || ch == 'c' || ch == 'r') spec[w++] = ch;
                            }
                            p = q;
                        }
                        if (!w) { spec[w++] = 'c'; }
                        spec[w] = 0;
                        sb_puts(&o, "\\begin{array}{");
                        sb_puts(&o, spec);
                        sb_putc(&o, '}');
                    } else {
                        sb_puts(&o, "\\end{array}");
                    }
                    i = p;
                    continue;
                }

                if (!strcmp(env, "aligned") || !strcmp(env, "split") ||
                    !strcmp(env, "eqnarray") || !strcmp(env, "eqnarray*")) {
                    if (is_begin) {
                        /* aligned 的列数必须按正文里的 & 数量算，
                           写死 {rl} 遇到 4 段（&= ... &\Longleftrightarrow& ...）就会越列报错 */
                        char endtag[64];
                        snprintf(endtag, sizeof endtag, "\\end{%s}", env);
                        const char *e = strstr(src + p, endtag);
                        size_t body_end = e ? (size_t)(e - src) : n;
                        int cols = gmf_count_columns(src, p, body_end);
                        if (cols < 1) cols = 2;
                        if (cols > 8) cols = 8;
                        sb_puts(&o, "\\begin{array}{");
                        for (int k = 0; k < cols; k++) sb_putc(&o, 'l');
                        sb_putc(&o, '}');
                    } else {
                        sb_puts(&o, "\\end{array}");
                    }
                    i = p;
                    continue;
                }
                if (!strcmp(env, "alignedat")) {
                    size_t q = p, sst, sln;
                    read_group(src, &q, &sst, &sln);
                    sb_puts(&o, is_begin ? "\\begin{array}{rl}" : "\\end{array}");
                    i = q;
                    continue;
                }
                if (!strcmp(env, "gathered")) {
                    sb_puts(&o, is_begin ? "\\begin{matrix}" : "\\end{matrix}");
                    i = p;
                    continue;
                }
                if (!strcmp(env, "cases")) {
                    sb_puts(&o, is_begin ? "\\left\\{\\begin{array}{ll}" : "\\end{array}\\right.");
                    i = p;
                    continue;
                }
                if (stage >= 3) {
                    sb_puts(&o, is_begin ? "\\begin{matrix}" : "\\end{matrix}");
                    i = p;
                    continue;
                }
            }

            sb_puts(&o, is_begin ? "\\begin{" : "\\end{");
            sb_putn(&o, src + st, ln);
            sb_putc(&o, '}');
            i = p;
            continue;
        }

        /* ================= 2 级：箭头 / 堆叠 ================= */
        if (stage >= 2 && (!strcmp(name, "xrightarrow") || !strcmp(name, "xleftarrow") ||
            !strcmp(name, "xRightarrow") || !strcmp(name, "xLeftarrow") ||
            !strcmp(name, "xleftrightarrow") || !strcmp(name, "xLeftrightarrow") ||
            !strcmp(name, "xlongrightarrow") || !strcmp(name, "xlongleftarrow"))) {

            const char *arrow = "\\longrightarrow";
            if (!strcmp(name, "xleftarrow") || !strcmp(name, "xlongleftarrow")) arrow = "\\longleftarrow";
            else if (!strcmp(name, "xRightarrow")) arrow = "\\Longrightarrow";
            else if (!strcmp(name, "xLeftarrow")) arrow = "\\Longleftarrow";
            else if (!strcmp(name, "xleftrightarrow") || !strcmp(name, "xLeftrightarrow"))
                arrow = "\\longleftrightarrow";

            size_t p = i, bst = 0, bln = 0, ast = 0, aln = 0;
            int has_below = read_opt(src, &p, &bst, &bln);
            if (!read_group(src, &p, &ast, &aln)) {
                sb_puts(&o, arrow);
                i = p;
                continue;
            }
            i = p;

            if (stage >= 3) {
                sb_puts(&o, arrow);
                sb_puts(&o, "^{");
                sb_putn(&o, src + ast, aln);
                sb_putc(&o, '}');
                if (has_below) {
                    sb_puts(&o, "_{");
                    sb_putn(&o, src + bst, bln);
                    sb_putc(&o, '}');
                }
            } else {
                sb_puts(&o, "\\overset{");
                sb_putn(&o, src + ast, aln);
                sb_puts(&o, "}{");
                if (has_below) {
                    sb_puts(&o, "\\underset{");
                    sb_putn(&o, src + bst, bln);
                    sb_puts(&o, "}{");
                    sb_puts(&o, arrow);
                    sb_putc(&o, '}');
                } else {
                    sb_puts(&o, arrow);
                }
                sb_putc(&o, '}');
            }
            continue;
        }

        if (stage >= 2 && !strcmp(name, "substack")) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_puts(&o, "\\begin{matrix}");
                sb_putn(&o, src + st, ln);
                sb_puts(&o, "\\end{matrix}");
                i = p;
                continue;
            }
        }

        if (stage >= 2 && (!strcmp(name, "overset") || !strcmp(name, "stackrel"))) {
            size_t p = i, ast, aln, bst, bln;
            if (read_group(src, &p, &ast, &aln) && read_group(src, &p, &bst, &bln)) {
                if (stage >= 3) {
                    sb_putc(&o, '{');
                    sb_putn(&o, src + bst, bln);
                    sb_puts(&o, "}^{");
                    sb_putn(&o, src + ast, aln);
                    sb_putc(&o, '}');
                } else {
                    sb_puts(&o, "\\overset{");
                    sb_putn(&o, src + ast, aln);
                    sb_puts(&o, "}{");
                    sb_putn(&o, src + bst, bln);
                    sb_putc(&o, '}');
                }
                i = p;
                continue;
            }
        }

        if (stage >= 2 && !strcmp(name, "underset")) {
            size_t p = i, ast, aln, bst, bln;
            if (read_group(src, &p, &ast, &aln) && read_group(src, &p, &bst, &bln)) {
                if (stage >= 3) {
                    sb_putc(&o, '{');
                    sb_putn(&o, src + bst, bln);
                    sb_puts(&o, "}_{");
                    sb_putn(&o, src + ast, aln);
                    sb_putc(&o, '}');
                } else {
                    sb_puts(&o, "\\underset{");
                    sb_putn(&o, src + ast, aln);
                    sb_puts(&o, "}{");
                    sb_putn(&o, src + bst, bln);
                    sb_putc(&o, '}');
                }
                i = p;
                continue;
            }
        }

        if (stage >= 2 && (!strcmp(name, "underbrace") || !strcmp(name, "overbrace"))) {
            int under = (name[0] == 'u');
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                size_t q = skip_ws(src, p);
                char op = under ? '_' : '^';
                if (src[q] == op) {
                    size_t r = skip_ws(src, q + 1), sst, sln;
                    if (read_group(src, &r, &sst, &sln)) {
                        sb_putc(&o, '{');
                        sb_putn(&o, src + st, ln);
                        sb_puts(&o, "}");
                        sb_putc(&o, op);
                        sb_puts(&o, "{");
                        sb_putn(&o, src + sst, sln);
                        sb_putc(&o, '}');
                        i = r;
                        continue;
                    }
                }
                sb_putc(&o, '{');
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        /* ================= 2 级：命令降级 ================= */
        if (stage >= 2 && !strcmp(name, "operatorname")) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_puts(&o, "\\mathrm{");
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        if (stage >= 2 && (!strcmp(name, "boldsymbol") || !strcmp(name, "bm"))) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_puts(&o, "\\mathbf{");
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        if (stage >= 2 && (!strcmp(name, "dfrac") || !strcmp(name, "tfrac"))) {
            sb_puts(&o, "\\frac");
            continue;
        }

        if (stage >= 2 && (!strcmp(name, "overrightarrow") || !strcmp(name, "overleftarrow") ||
            !strcmp(name, "overleftrightarrow"))) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_puts(&o, "\\vec{");
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        if (stage >= 2 && !strcmp(name, "textcolor")) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln) && read_group(src, &p, &st, &ln)) {
                sb_putc(&o, '{');
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        if (stage >= 2 && !strcmp(name, "color")) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) i = p;
            continue;
        }

        if (stage >= 2 && (!strcmp(name, "boxed") || !strcmp(name, "fbox"))) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_putc(&o, '{');
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        if (stage >= 2 && (!strcmp(name, "hspace") || !strcmp(name, "vspace") ||
            !strcmp(name, "phantom") || !strcmp(name, "hphantom") ||
            !strcmp(name, "vphantom") || !strcmp(name, "mathstrut"))) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) i = p;
            continue;
        }

        if (stage >= 1 && !strcmp(name, "implies"))    { sb_puts(&o, "\\Rightarrow"); continue; }
        if (stage >= 1 && !strcmp(name, "impliedby"))  { sb_puts(&o, "\\Leftarrow"); continue; }
        if (stage >= 1 && !strcmp(name, "iff"))        { sb_puts(&o, "\\Leftrightarrow"); continue; }
        if (stage >= 1 && (!strcmp(name, "dotsb") || !strcmp(name, "dotsc") ||
            !strcmp(name, "dotsi") || !strcmp(name, "dotsm") ||
            !strcmp(name, "dots")))      { sb_puts(&o, "\\ldots"); continue; }

        if (stage >= 3 && !strcmp(name, "text")) {
            size_t p = i, st, ln;
            if (read_group(src, &p, &st, &ln)) {
                sb_puts(&o, "\\mathrm{");
                sb_putn(&o, src + st, ln);
                sb_putc(&o, '}');
                i = p;
                continue;
            }
        }

        /* ================= 3 级：探测失败 / 白名单外一律降级 ================= */
        if (stage >= 3 && gmf_command_unsupported(name)) {
            const char *alt = gmf_fallback_for(name);
            if (alt) {
                sb_puts(&o, alt);
            } else if (!strcmp(name, "quad") || !strcmp(name, "qquad")) {
                sb_putc(&o, ' ');
            } else {
                sb_puts(&o, name);        /* 去掉反斜杠，至少当字母渲染 */
            }
            continue;
        }
        if (stage >= 3 && !in_whitelist(name)) {
            sb_puts(&o, name);
            continue;
        }

        sb_putc(&o, '\\');
        sb_puts(&o, name);
    }

    char *out = o.buf;
    if (!out) {
        out = (char *)malloc(1);
        if (out) out[0] = 0;
    }
    return out;
}

/* ------------------------------------------------------------------ */
#pragma mark - 对外接口

char *gmf_repair(const char *tex, int stage) {
    if (!tex) {
        char *e = (char *)malloc(1);
        if (e) e[0] = 0;
        return e;
    }
    if (stage < 0) stage = 0;
    if (stage >= GMF_STAGE_COUNT) stage = GMF_STAGE_COUNT - 1;

    /* 去外层定界符：$$…$$ / $…$ / \[…\] / \(…\) */
    const char *s = tex;
    size_t len = strlen(s);
    while (len && (s[0] == ' ' || s[0] == '\n' || s[0] == '\t')) { s++; len--; }
    while (len && (s[len - 1] == ' ' || s[len - 1] == '\n' || s[len - 1] == '\t')) len--;

    char *trimmed = (char *)malloc(len + 1);
    if (!trimmed) return NULL;
    memcpy(trimmed, s, len);
    trimmed[len] = 0;

    if (len >= 4 && !strncmp(trimmed, "$$", 2) && !strcmp(trimmed + len - 2, "$$")) {
        memmove(trimmed, trimmed + 2, len - 4);
        trimmed[len - 4] = 0;
    } else if (len >= 2 && trimmed[0] == '$' && trimmed[len - 1] == '$') {
        memmove(trimmed, trimmed + 1, len - 2);
        trimmed[len - 2] = 0;
    } else if (len >= 4 && !strncmp(trimmed, "\\[", 2) && !strcmp(trimmed + len - 2, "\\]")) {
        memmove(trimmed, trimmed + 2, len - 4);
        trimmed[len - 4] = 0;
    } else if (len >= 4 && !strncmp(trimmed, "\\(", 2) && !strcmp(trimmed + len - 2, "\\)")) {
        memmove(trimmed, trimmed + 2, len - 4);
        trimmed[len - 4] = 0;
    }

    /* 块首反斜杠被 markdown 吃掉时补回来（left( → \left(，begin{cases} → \begin{cases}） */
    {
        size_t word = 0;
        if (gmf_leading_command_len(trimmed, &word) &&
            (strchr(trimmed, '{') || strchr(trimmed, '\\') ||
             strchr(trimmed, '_') || strchr(trimmed, '^'))) {
            size_t tl = strlen(trimmed);
            char *fixed = (char *)malloc(tl + 2);
            if (fixed) {
                fixed[0] = '\\';
                memcpy(fixed + 1, trimmed, tl + 1);
                free(trimmed);
                trimmed = fixed;
            }
        }
    }

    /* 单遍扫描进不了嵌套组（\xrightarrow{\substack{…}} 里的 \substack），
       所以跑到不动点为止：每遍只处理"当前最外层能识别的东西" */
    char *cur = trimmed;
    for (int pass = 0; pass < 6; pass++) {
        char *next = rewrite(cur, stage);
        if (!next) break;
        if (!strcmp(next, cur)) { free(next); break; }
        free(cur);
        cur = next;
    }
    return cur;
}

const char *gmf_stage_name(int stage) {
    switch (stage) {
        case 0: return "normalize";
        case 1: return "environment";
        case 2: return "command";
        case 3: return "whitelist";
        default: return "?";
    }
}

int gmf_looks_like_tex(const char *s) {
    if (!s) return 0;
    if (strstr(s, "\\begin{")) return 1;
    if (strstr(s, "begin{")) return 1;      /* markdown 吃掉块首反斜杠的形态 */
    if (strstr(s, "\\frac") || strstr(s, "\\sqrt") || strstr(s, "\\left")) return 1;
    if (strstr(s, "\\vert") || strstr(s, "\\sum") || strstr(s, "\\int")) return 1;
    if (strchr(s, '$')) return 1;
    return 0;
}

int gmf_has_unsupported(const char *s) {
    if (!s) return 0;
    static const char *needles[] = {
        "\\begin{pmatrix}", "\\begin{bmatrix}", "\\begin{vmatrix}", "\\begin{Vmatrix}",
        "\\begin{cases}", "\\begin{aligned}", "\\begin{array}",
        "\\xrightarrow", "\\xleftarrow", "\\substack", "\\overset", "\\underset",
        "\\stackrel", "\\underbrace", "\\overbrace", "\\operatorname",
        "\\boldsymbol", "\\dfrac", "\\tfrac", "\\boxed", "\\textcolor",
        "\\overrightarrow", "\\left\\vert", "\\left\\Vert", "\\c ", "\\c\\",
        NULL
    };
    for (int i = 0; needles[i]; i++) {
        if (strstr(s, needles[i])) return 1;
    }
    return 0;
}
