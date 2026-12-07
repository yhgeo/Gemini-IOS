//
//  GMFShared.h
//  GeminiMathFix
//
//  注入层共享声明：日志、计数器、诊断入口。
//

#ifndef GMF_SHARED_H
#define GMF_SHARED_H

#import <Foundation/Foundation.h>
#include <stddef.h>

#define GMF_VERSION "1.9.0"
#define GMF_BUILD   "10"

/// 编译期内嵌的字体（tools/embed_font.py 生成）。weak：没生成也能编过。
extern const unsigned char gmf_font_otf[] __attribute__((weak));
extern const size_t gmf_font_otf_len __attribute__((weak));

/// 标记：已经抢救过的 attributed string 不再二次处理
extern NSString *const GMFMarkerAttribute;

/// 打点（计数）
void GMFBump(NSString *key);

/// 事件日志（环形缓冲，最多 300 条）
void GMFLogEvent(NSString *kind, NSString *src, NSString *tex, NSString *fixed, int stage);

/// 诊断：收集 → 写 Documents/gmf-diag-<ts>.json → 弹分享面板
void GMFPresentDiagnostics(void);

/// 当前计数器快照
NSDictionary *GMFCounterSnapshot(void);

/// 当前事件快照
NSArray *GMFEventSnapshot(void);

/// 各 hook 是否装上（诊断用）
NSDictionary *GMFHookStatus(void);

/// 给 key window 挂诊断手势（双指双击 / 双指三击 / 三指双击）
void GMFInstallDiagnosticGestures(void);

/// 未捕获异常写 Documents/gmf-crash-exception.log
void GMFInstallExceptionHandler(void);

/// 常驻心跳：启动 3s 后 + 每 10s 更新 Documents/gmf-live.json（无需手势）
void GMFStartAutoReport(void);

/// 启动自检：上次没活过 10 秒就判定崩溃，自动进入安全模式（跳过最激进的 salvage）
void GMFBootCheck(void);

/// 安全模式（崩溃后自动开启，连续 3 次正常启动后自动解除）
BOOL GMFSafeMode(void);

#endif /* GMF_SHARED_H */
