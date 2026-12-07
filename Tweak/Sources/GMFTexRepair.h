//
//  GMFTexRepair.h
//  GeminiMathFix
//
//  iosMath 的 TeX 兼容层：纯 C，无 Foundation 依赖，
//  便于在桌面端用 gcc 直接编译跑单元测试。
//

#ifndef GMF_TEX_REPAIR_H
#define GMF_TEX_REPAIR_H

#include <stddef.h>

/// 重写阶梯级数（0..GMF_STAGE_COUNT-1），越往后越激进。
#define GMF_STAGE_COUNT 4

/// 按指定阶梯重写 TeX。返回 malloc 出来的字符串，调用方负责 free。
/// 任何输入都返回非 NULL（除非内存分配失败）。
char *gmf_repair(const char *tex, int stage);

/// 阶梯名称，用于诊断输出。
const char *gmf_stage_name(int stage);

/// 粗判：这段文本里是否出现了 TeX 痕迹（反斜杠命令 / $ 定界 / \begin）。
int gmf_looks_like_tex(const char *s);

/// 判断字符串里是否含 iosMath 明确不支持的构造，用于决定是否值得重试。
int gmf_has_unsupported(const char *s);

/// 运行期探测：把「iosMath 实测解析失败」的命令登记下来，
/// 3 级阶梯只删这些，不再靠手写白名单猜。
void gmf_reset_command_support(void);
void gmf_set_command_support(const char *name, int supported);
int  gmf_command_unsupported(const char *name);
int  gmf_unsupported_count(void);

/// 环境 / 带参命令的能力探测（array / matrix / cases / aligned / null-delim / dfrac …）
void gmf_reset_features(void);
void gmf_set_feature(const char *key, int ok);
int  gmf_feature(const char *key);

#endif /* GMF_TEX_REPAIR_H */
