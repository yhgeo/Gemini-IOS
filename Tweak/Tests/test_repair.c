//
//  test_repair.c — 桌面端单元测试（gcc 直接编译，不依赖 Foundation）
//
//  gcc -O2 -Wall -Wextra -o test_repair test_repair.c ../Sources/GMFTexRepair.c
//

#include "../Sources/GMFTexRepair.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *kCases[] = {
    /* 用户截图里那条：增广矩阵 + \vert 残留 */
    "\\vert|A\\vert = \\begin{vmatrix}\\lambda & -1 & -1 \\\\ -1 & \\lambda & -1 \\\\ -1 & -1 & \\lambda\\end{vmatrix}",
    /* 用户给的第二个公式：箭头 + substack */
    "\\begin{pmatrix} 1 & -1 & 3 & -2 \\\\ 0 & -2 & -1 & -2 \\\\ 0 & 0 & 1 & 0 \\\\ 0 & 0 & 0 & 0 \\end{pmatrix} \\xrightarrow{\\substack{r_1 - 3r_3,\\ r_2 + r_3 \\\\ -\\frac{1}{2}r_2,\\ r_1 + r_2}} \\begin{pmatrix} 1 & 0 & 0 & -1 \\\\ 0 & 1 & 0 & 1 \\\\ 0 & 0 & 1 & 0 \\\\ 0 & 0 & 0 & 0 \\end{pmatrix}",
    /* 截图里第三条：array 带竖线 */
    "\\bar{A} = \\left(\\begin{array}{ccc|c} 2 & -1 & -1 & 1 \\\\ -1 & 2 & -1 & -1 \\\\ -1 & -1 & 2 & 1 \\end{array}\\right)",
    /* 定界符 + 竖线别名 */
    "$\\left\\vert x \\right\\vert = \\sqrt{x^2}$",
    /* 上游把 | 写成 \c 的损坏形态 */
    "\\left\\{ x \\in \\mathbb{R} \\c x > 0 \\right\\}",
    /* aligned / cases / operatorname / underbrace */
    "\\begin{aligned} a &= b + c \\\\ d &= e \\end{aligned}",
    "f(x) = \\begin{cases} 1 & x > 0 \\\\ 0 & x \\le 0 \\end{cases}",
    "\\operatorname{rank}(A) + \\underbrace{a+b}_{n} = \\boxed{0}",
    /* 正常公式：任何一级都不该破坏它 */
    "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}",
    /* ===== 以下三条来自 1.txt：markdown 吃掉块首反斜杠 + 把 | 转义成 \| ===== */
    "left(\\begin{array}{ccc\\|ccc} 2 & 2 & 3 & 4 & 2 & 3 \\\\ 1 & -1 & 0 & 1 & 1 & 0 \\\\ -1 & 2 & 1 & -1 & 2 & 3 \\end{array}\\right) \\xrightarrow{r_1 \\leftrightarrow r_2} \\left(\\begin{array}{ccc\\|ccc} 1 & -1 & 0 & 1 & 1 & 0 \\\\ 2 & 2 & 3 & 4 & 2 & 3 \\\\ -1 & 2 & 1 & -1 & 2 & 3 \\end{array}\\right)",
    "begin{cases} u_1 = 2u_2 - 6i_2 \\\\ i_1 = \\frac{1}{4}u_2 - i_2 \\end{cases}",
    "begin{cases} \\alpha_2^T \\alpha_4 = 2x_1 + x_2 + x_3 = 0 \\\\  \\alpha_3^T \\alpha_4 = -x_1 + 2x_2 - 3x_3 = 0 \\end{cases}",
};

int main(void) {
    printf("GMF TeX repair test — %d cases, %d stages\n\n",
           (int)(sizeof kCases / sizeof kCases[0]), GMF_STAGE_COUNT);

    for (size_t c = 0; c < sizeof kCases / sizeof kCases[0]; c++) {
        printf("=== case %zu ===\nIN : %s\n", c, kCases[c]);
        for (int st = 0; st < GMF_STAGE_COUNT; st++) {
            char *out = gmf_repair(kCases[c], st);
            printf("[%d %-11s] %s\n", st, gmf_stage_name(st), out ? out : "(null)");
            free(out);
        }
        printf("\n");
    }

    /* 括号平衡检查：重写结果不能出现失衡的 {} */
    int bad = 0;
    for (size_t c = 0; c < sizeof kCases / sizeof kCases[0]; c++) {
        for (int st = 0; st < GMF_STAGE_COUNT; st++) {
            char *out = gmf_repair(kCases[c], st);
            if (!out) continue;
            int depth = 0, minDepth = 0;
            for (char *p = out; *p; p++) {
                if (*p == '\\' && p[1]) { p++; continue; }
                if (*p == '{') depth++;
                else if (*p == '}') { depth--; if (depth < minDepth) minDepth = depth; }
            }
            if (depth != 0 || minDepth < 0) {
                printf("!! 括号失衡 case %zu stage %d (depth=%d min=%d)\n%s\n",
                       c, st, depth, minDepth, out);
                bad++;
            }
            free(out);
        }
    }
    printf(bad ? "\nRESULT: %d 处括号失衡\n" : "\nRESULT: 括号全部平衡\n", bad);
    return bad ? 1 : 0;
}
