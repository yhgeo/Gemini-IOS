//
//  GMFDiagnostics.m
//  GeminiMathFix
//
//  诊断层。设计目标：一次导出就把「为什么没渲染」定位到具体环节。
//
//  v1.2.0 抗崩重写（前两版双指手势导出必崩）：
//   1. 重活全部挪到后台队列，手势回调里只做「取 UIKit 快照 + 落 lite 文件」
//      —— 手势回调里跑反射 + JSON，一旦重入 UIKit 布局就是死给你看
//   2. 每一步先写 gmf-diag-progress.log（带时间戳，立即 flush），
//      崩了也能知道崩在哪一步
//   3. 装 SIGSEGV/SIGBUS/SIGABRT/SIGILL/SIGFPE 处理器，写 gmf-crash-signal.log
//      + backtrace（ObjC 异常处理器抓不到 EXC_BAD_ACCESS，必须上信号）
//   4. 默认不再做「全类方法转储」（上一版唯一的大面积反射操作），
//      改成只转储已知目标类 + 名字清单
//   5. 视图树收窄到深度 5 / 80 节点
//
//  触发：双指三击
//

#import "GMFShared.h"
#import "GMFTexRepair.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <string.h>
#import <signal.h>
#import <execinfo.h>
#import <fcntl.h>
#import <unistd.h>

#if __has_include(<stdlib.h>)
#include <stdlib.h>
#else
extern void free(void *);
extern void *malloc(unsigned long);
extern void *calloc(unsigned long, unsigned long);
#endif

/* ------------------------------------------------------------------ */
#pragma mark - 存储

static NSMutableDictionary *gCounters = nil;
static NSMutableArray      *gEvents   = nil;
static NSMutableDictionary *gClassDump = nil;
static BOOL gInDiagnostics = NO;

static NSString *GMFClip(NSString *s, NSUInteger max) {
    if (!s) return @"";
    if (s.length <= max) return s;
    return [[s substringToIndex:max] stringByAppendingString:@"…"];
}

static void GMFEnsureStorage(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gCounters = [NSMutableDictionary dictionary];
        gEvents   = [NSMutableArray array];
    });
}

void GMFBump(NSString *key) {
    if (!key) return;
    GMFEnsureStorage();
    @synchronized (gCounters) {
        NSNumber *n = gCounters[key];
        gCounters[key] = @(n.integerValue + 1);
    }
}

void GMFLogEvent(NSString *kind, NSString *src, NSString *tex, NSString *fixed, int stage) {
    GMFEnsureStorage();
    NSMutableDictionary *e = [NSMutableDictionary dictionary];
    e[@"t"]     = @([[NSDate date] timeIntervalSince1970]);
    e[@"kind"]  = kind ?: @"";
    e[@"src"]   = src ?: @"";
    e[@"stage"] = @(stage);
    if (tex)   e[@"tex"]   = GMFClip(tex, 900);
    if (fixed) e[@"fixed"] = GMFClip(fixed, 900);
    @synchronized (gEvents) {
        [gEvents addObject:e];
        if (gEvents.count > 300) [gEvents removeObjectAtIndex:0];
    }
}

NSDictionary *GMFCounterSnapshot(void) {
    GMFEnsureStorage();
    @synchronized (gCounters) { return [gCounters copy] ?: @{}; }
}

NSArray *GMFEventSnapshot(void) {
    GMFEnsureStorage();
    @synchronized (gEvents) { return [gEvents copy] ?: @[]; }
}

/* ------------------------------------------------------------------ */
#pragma mark - 路径 / 进度 / 信号

static NSString *GMFDocsPath(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return docs ?: NSTemporaryDirectory();
}

static NSString *GMFFilePath(NSString *prefix) {
    return [GMFDocsPath() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@-%ld.json", prefix, (long)[[NSDate date] timeIntervalSince1970]]];
}

/// 每一步都落盘并立即 flush —— 崩了靠这个定位
static void GMFProgress(const char *step) {
    @try {
        NSString *p = [GMFDocsPath() stringByAppendingPathComponent:@"gmf-diag-progress.log"];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:p]) {
            [fm createFileAtPath:p contents:nil attributes:nil];
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!fh) return;
        [fh seekToEndOfFile];
        NSString *line = [NSString stringWithFormat:@"%.3f %s\n",
                          [[NSDate date] timeIntervalSince1970], step];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } @catch (NSException *e) {}
}

static char gSignalLogPath[1024] = {0};

static void GMFSignalHandler(int sig) {
    int fd = open(gSignalLogPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
        char hdr[64];
        int n = snprintf(hdr, sizeof hdr, "signal %d\n", sig);
        if (n > 0) write(fd, hdr, (size_t)n);
        void *frames[64];
        int cnt = backtrace(frames, 64);
        backtrace_symbols_fd(frames, cnt, fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void GMFInstallSignalHandlers(void) {
    NSString *p = [GMFDocsPath() stringByAppendingPathComponent:@"gmf-crash-signal.log"];
    const char *c = [p fileSystemRepresentation];
    if (c) {
        strncpy(gSignalLogPath, c, sizeof gSignalLogPath - 1);
        gSignalLogPath[sizeof gSignalLogPath - 1] = 0;
    }
    int sigs[] = {SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP};
    for (unsigned i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        signal(sigs[i], GMFSignalHandler);
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 启动自检 / 安全模式

static BOOL gSafeMode = NO;

BOOL GMFSafeMode(void) { return gSafeMode; }

static NSString *GMFBootPendingPath(void) {
    return [GMFDocsPath() stringByAppendingPathComponent:@"gmf-boot.pending"];
}

static NSString *GMFSafeLockPath(void) {
    return [GMFDocsPath() stringByAppendingPathComponent:@"gmf-safe.lock"];
}

void GMFBootCheck(void) {
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *pending = GMFBootPendingPath();
        NSString *lock = GMFSafeLockPath();

        /* 上次启动留下了 pending，说明没活过 10 秒 —— 判崩溃，锁 2 次安全模式。
           锁的格式是 "<build>:<次数>"，换了新版本自动作废，避免升级后还被旧崩溃锁住。 */
        if ([fm fileExistsAtPath:pending]) {
            [fm removeItemAtPath:pending error:NULL];
            NSString *v = [NSString stringWithFormat:@"%s:2", GMF_BUILD];
            [v writeToFile:lock atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            GMFBump(@"boot.crashDetected");
        }

        if ([fm fileExistsAtPath:lock]) {
            NSString *v = [NSString stringWithContentsOfFile:lock
                                                    encoding:NSUTF8StringEncoding
                                                       error:NULL];
            NSArray *parts = [v componentsSeparatedByString:@":"];
            NSString *lockBuild = parts.count > 0 ? parts[0] : @"";
            NSInteger n = parts.count > 1 ? [parts[1] integerValue] : 0;
            if (![lockBuild isEqualToString:@GMF_BUILD]) {
                [fm removeItemAtPath:lock error:NULL];      /* 版本变了，旧锁作废 */
                n = 0;
                GMFBump(@"boot.staleLockCleared");
            }
            gSafeMode = (n > 0);
            if (!gSafeMode) [fm removeItemAtPath:lock error:NULL];
        }

        [fm createFileAtPath:pending contents:[NSData data] attributes:nil];
        GMFBump(gSafeMode ? @"boot.safeMode" : @"boot.normal");

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @try {
                NSFileManager *m = [NSFileManager defaultManager];
                [m removeItemAtPath:GMFBootPendingPath() error:NULL];
                if (gSafeMode) {
                    NSString *lp = GMFSafeLockPath();
                    NSString *v = [NSString stringWithContentsOfFile:lp
                                                            encoding:NSUTF8StringEncoding
                                                               error:NULL];
                    NSArray *parts = [v componentsSeparatedByString:@":"];
                    NSInteger n = (parts.count > 1 ? [parts[1] integerValue] : 0) - 1;
                    if (n <= 0) {
                        [m removeItemAtPath:lp error:NULL];
                        GMFBump(@"boot.safeModeCleared");
                    } else {
                        NSString *nv = [NSString stringWithFormat:@"%s:%ld", GMF_BUILD, (long)n];
                        [nv writeToFile:lp
                             atomically:YES
                               encoding:NSUTF8StringEncoding
                                  error:NULL];
                    }
                }
                GMFBump(@"boot.alive10s");
            } @catch (NSException *e) {}
        });
    } @catch (NSException *e) {
        NSLog(@"[GMF] bootCheck exception: %@", e.reason);
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 类枚举（只取名字，不碰方法表）

/* 注意：objc_getClassList 在这个 App 里必崩（实测 SIGSEGV，
   栈底是 swift_getSingletonMetadata）——遍历到 Swift 单例类时触发元数据实例化。
   所以这里彻底不用全类枚举，改成固定候选名单 + NSClassFromString。 */

static NSArray<NSString *> *GMFMathClassNames(void) {
    static NSArray *cands = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cands = @[@"ROBChatCellLatexView", @"ROBChatLatexBlockCell", @"ROBParagraphParser",
                  @"ROBMathFontLoader", @"ROBIOSMathUILabelWrapper", @"ROBIOSMathUILabelWrapperImpl",
                  @"ROBINLatexBlock", @"ROBINLatexAnnotation", @"ROBLatexTextAttachment",
                  @"ROBMarkdownEditorViewController", @"MTMathListBuilder", @"MTMathUILabel",
                  @"MTMathListDisplay", @"MTMathList", @"MTMathTable", @"MTFontManager",
                  @"MTMathAtomFactory", @"MTMathStyle", @"MTMathSpace", @"MTMathColor"];
    });
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *n in cands) {
        if (NSClassFromString(n)) [out addObject:n];
    }
    return out;
}

static NSDictionary *GMFSafeDumpClass(Class cls, NSUInteger maxMethods) {
    if (!cls) return nil;
    @try {
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        Class sup = class_getSuperclass(cls);
        d[@"super"] = sup ? NSStringFromClass(sup) : @"";

        NSMutableArray *im = [NSMutableArray array];
        unsigned int n = 0;
        Method *ms = class_copyMethodList(cls, &n);
        if (ms) {
            for (unsigned int i = 0; i < n && i < maxMethods; i++) {
                const char *sn = sel_getName(method_getName(ms[i]));
                const char *te = method_getTypeEncoding(ms[i]);
                [im addObject:[NSString stringWithFormat:@"%s %s",
                               sn ? sn : "?", te ? te : ""]];
            }
            free(ms);
        }
        d[@"instance"] = im;

        NSMutableArray *cm = [NSMutableArray array];
        unsigned int cn = 0;
        Method *cms = class_copyMethodList(object_getClass(cls), &cn);
        if (cms) {
            for (unsigned int i = 0; i < cn && i < maxMethods; i++) {
                const char *sn = sel_getName(method_getName(cms[i]));
                const char *te = method_getTypeEncoding(cms[i]);
                [cm addObject:[NSString stringWithFormat:@"%s %s",
                               sn ? sn : "?", te ? te : ""]];
            }
            free(cms);
        }
        d[@"class"] = cm;
        return d;
    } @catch (NSException *e) {
        return @{ @"error": e.reason ?: @"exception" };
    }
}

static NSArray *kGMFKnownClasses(void) {
    return @[@"MTMathListBuilder", @"MTMathUILabel", @"MTMathListDisplay", @"MTMathTable",
             @"MTFontManager", @"ROBChatCellLatexView", @"ROBChatLatexBlockCell",
             @"ROBParagraphParser", @"ROBMathFontLoader", @"ROBIOSMathUILabelWrapperImpl"];
}

static NSDictionary *GMFKnownClassDump(void) {
    if (gClassDump) return gClassDump;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *n in kGMFKnownClasses()) {
        NSDictionary *d = GMFSafeDumpClass(NSClassFromString(n), 120);
        if (d) out[n] = d;
    }
    gClassDump = out;
    return out;
}


/* ------------------------------------------------------------------ */
#pragma mark - 视图树（浅层，主线程）

static void GMFWalkView(UIView *v, int depth, NSMutableArray *out) {
    if (!v || out.count >= 80 || depth > 5) return;
    @try {
        NSString *cls = NSStringFromClass([v class]) ?: @"?";
        CGRect f = v.frame;
        [out addObject:[NSString stringWithFormat:@"%@%@ {%0.f,%0.f %0.fx%0.f}%@",
                        [@"" stringByPaddingToLength:(NSUInteger)(depth * 2)
                                         withString:@" " startingAtIndex:0],
                        cls, f.origin.x, f.origin.y, f.size.width, f.size.height,
                        v.hidden ? @" hidden" : @""]];
        for (UIView *s in v.subviews) GMFWalkView(s, depth + 1, out);
    } @catch (NSException *e) {
        [out addObject:@"<walk exception>"];
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 顶层控制器

static UIWindow *GMFKeyWindow(void) {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        for (UIWindow *w in app.windows) {
            if (w.isKeyWindow) return w;
        }
        return app.windows.firstObject;
    } @catch (NSException *e) {
        return nil;
    }
}

static UIViewController *GMFTopViewController(void) {
    @try {
        UIViewController *vc = GMFKeyWindow().rootViewController;
        int guard = 0;
        while (vc.presentedViewController && guard++ < 8) vc = vc.presentedViewController;
        if ([vc isKindOfClass:[UINavigationController class]]) {
            vc = [(UINavigationController *)vc topViewController];
        }
        if ([vc isKindOfClass:[UITabBarController class]]) {
            vc = [(UITabBarController *)vc selectedViewController];
        }
        return vc;
    } @catch (NSException *e) {
        return nil;
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 报告片段

static NSDictionary *GMFEnvSection(void) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    @try {
        NSBundle *main = [NSBundle mainBundle];
        UIDevice *dev = [UIDevice currentDevice];
        r[@"gmf"] = @{ @"version": @GMF_VERSION, @"build": @GMF_BUILD };
        r[@"app"] = @{
            @"bundleId": [main bundleIdentifier] ?: @"",
            @"version": [main objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
            @"build": [main objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"",
            @"executable": [main objectForInfoDictionaryKey:@"CFBundleExecutable"] ?: @"",
        };
        r[@"system"] = @{
            @"ios": dev.systemVersion ?: @"",
            @"model": dev.model ?: @"",
            @"name": dev.name ?: @"",
        };
        r[@"screen"] = @{
            @"bounds": NSStringFromCGRect([UIScreen mainScreen].bounds),
            @"scale": @([UIScreen mainScreen].scale),
            @"dark": @(UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark),
        };
    } @catch (NSException *e) {
        r[@"error"] = e.reason ?: @"env";
    }
    return r;
}

static NSDictionary *GMFFontSection(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    @try {
        d[@"embeddedBytes"] = @(gmf_font_otf_len);
        d[@"LatinModernMath-Regular"] = @([UIFont fontWithName:@"LatinModernMath-Regular" size:12] != nil);
        d[@"LatinModernMath"] = @([UIFont fontWithName:@"LatinModernMath" size:12] != nil);
        d[@"Latin Modern Math"] = @([UIFont fontWithName:@"Latin Modern Math" size:12] != nil);
    } @catch (NSException *e) {
        d[@"error"] = e.reason ?: @"font";
    }
    return d;
}

static NSDictionary *GMFPrefsSection(void) {
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    @try {
        NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
        for (NSString *k in all) {
            if (![k hasPrefix:@"GMF"]) continue;
            id v = all[k];
            if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
                prefs[k] = v;
            }
        }
    } @catch (NSException *e) {
        prefs[@"error"] = e.reason ?: @"prefs";
    }
    return prefs;
}

/* ------------------------------------------------------------------ */
#pragma mark - 写盘

static BOOL GMFWriteJSON(NSDictionary *report, NSString *path) {
    @try {
        if (![NSJSONSerialization isValidJSONObject:report]) {
            report = @{ @"gmf": @{ @"version": @GMF_VERSION },
                        @"error": @"not-json-serializable" };
        }
        NSError *err = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:report
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:&err];
        if (!json) return NO;
        return [json writeToFile:path atomically:YES];
    } @catch (NSException *e) {
        return NO;
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 导出

/* 铁律：UIKit 只能在主线程碰。
   UIScreen / UITraitCollection / UIFont 全部在主线程抓成普通字典，
   后台队列只做反射 + JSON —— 上一版就是在这里崩的（启动 3s 后必崩）。 */

static NSDictionary *GMFMainSnapshot(BOOL withTree, NSArray **outTree) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    @try {
        [r addEntriesFromDictionary:GMFEnvSection()];
        r[@"hooks"] = GMFHookStatus();
        r[@"counters"] = GMFCounterSnapshot();

        NSArray *ev = GMFEventSnapshot();
        if (ev.count > 80) ev = [ev subarrayWithRange:NSMakeRange(ev.count - 80, 80)];
        r[@"events"] = ev;

        r[@"fontProbe"] = GMFFontSection();
        r[@"prefs"] = GMFPrefsSection();

        if (withTree) {
            NSMutableArray *tree = [NSMutableArray array];
            GMFWalkView(GMFKeyWindow(), 0, tree);
            r[@"viewTree"] = tree;
            if (outTree) *outTree = tree;
        }
    } @catch (NSException *e) {
        r[@"snapshotError"] = e.reason ?: @"snapshot";
    }
    return r;
}

/// 后台补上反射部分（纯 ObjC runtime，不碰 UIKit）
static void GMFAppendReflection(NSMutableDictionary *r) {
    @try { r[@"classes"] = GMFKnownClassDump(); }
    @catch (NSException *e) { r[@"classes"] = @{ @"error": e.reason ?: @"" }; }

    @try { r[@"mathClassNames"] = GMFMathClassNames(); }
    @catch (NSException *e) { r[@"mathClassNames"] = @[@"<exception>"]; }
}

/// 尽力镜像一份到「文件」App 一定能看到的地方（TrollStore 的 platform-application 权限下可写）
static void GMFMirror(NSString *path) {
    if (!path.length) return;
    NSArray *dirs = @[
        @"/var/mobile/Documents",
        @"/var/mobile/Library/Mobile Documents/com~apple~CloudDocs",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in dirs) {
        @try {
            if (![fm fileExistsAtPath:d]) continue;
            NSString *dest = [d stringByAppendingPathComponent:[path lastPathComponent]];
            [fm removeItemAtPath:dest error:NULL];
            if ([fm copyItemAtPath:path toPath:dest error:NULL]) {
                GMFBump(@"diag.mirror");
                NSLog(@"[GMF] mirrored → %@", dest);
            }
        } @catch (NSException *e) {}
    }
}

/// 常驻心跳：主线程抓快照，后台写文件。不按手势也一定有文件。
static NSDictionary *gLastCounters = nil;

static void GMFWriteLive(void) {
    if (![NSThread isMainThread]) return;

    @autoreleasepool {
        NSDictionary *counters = GMFCounterSnapshot();
        if (gLastCounters && [gLastCounters isEqualToDictionary:counters]) return;
        gLastCounters = counters;

        NSDictionary *snap = GMFMainSnapshot(NO, NULL);
        GMFProgress("live-snapshot");

        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool {
                NSMutableDictionary *rep = [snap mutableCopy];
                GMFAppendReflection(rep);
                NSString *p = [GMFDocsPath() stringByAppendingPathComponent:@"gmf-live.json"];
                BOOL ok = GMFWriteJSON(rep, p);
                GMFProgress(ok ? "live-written" : "live-failed");
                if (ok) GMFMirror(p);
            }
        });
    }
}

void GMFStartAutoReport(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @try { GMFWriteLive(); } @catch (NSException *e) {}
        [NSTimer scheduledTimerWithTimeInterval:10.0
                                        repeats:YES
                                          block:^(NSTimer *t) {
            @try { GMFWriteLive(); } @catch (NSException *e) {}
        }];
    });
}

static void GMFShowAlert(NSString *path) {
    @try {
        UIViewController *vc = GMFTopViewController();
        if (!vc) { NSLog(@"[GMF] no top VC, file: %@", path); return; }

        @try {
            UIPasteboard *pb = [UIPasteboard generalPasteboard];
            pb.string = path;
        } @catch (NSException *e) {}

        NSString *msg = [NSString stringWithFormat:
                         @"文件 App → 我的 iPhone → Gemini\n%@\n\n路径已复制到剪贴板",
                         [path lastPathComponent]];
        UIAlertController *ac =
            [UIAlertController alertControllerWithTitle:@"诊断已导出"
                                                message:msg
                                         preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好"
                                               style:UIAlertActionStyleDefault
                                             handler:nil]];
        [vc presentViewController:ac animated:YES completion:nil];
    } @catch (NSException *e) {
        NSLog(@"[GMF] alert exception: %@", e.reason);
    }
}

void GMFPresentDiagnostics(void) {
    if (gInDiagnostics) return;
    if (![NSThread isMainThread]) return;
    gInDiagnostics = YES;
    GMFProgress("gesture");

    NSDictionary *snap = GMFMainSnapshot(YES, NULL);
    GMFProgress("snapshot");

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSMutableDictionary *rep = [snap mutableCopy];
            GMFAppendReflection(rep);
            NSString *p = GMFFilePath(@"gmf-diag");
            BOOL ok = GMFWriteJSON(rep, p);
            GMFProgress(ok ? "diag-written" : "diag-failed");
            if (ok) GMFMirror(p);

            dispatch_async(dispatch_get_main_queue(), ^{
                GMFShowAlert(ok ? p : @"写入失败，见 Documents/gmf-diag-progress.log");
                gInDiagnostics = NO;
            });
        }
    });
}

/* ------------------------------------------------------------------ */
#pragma mark - 未捕获异常落盘

static void GMFExceptionHandler(NSException *e) {
    @try {
        NSString *txt = [NSString stringWithFormat:@"name: %@\nreason: %@\n\n%@",
                         e.name, e.reason,
                         [[e callStackSymbols] componentsJoinedByString:@"\n"]];
        NSString *p = [GMFDocsPath() stringByAppendingPathComponent:@"gmf-crash-exception.log"];
        [txt writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        GMFMirror(p);
        NSLog(@"[GMF] crash log: %@", p);
    } @catch (NSException *ignored) {}
}

void GMFInstallExceptionHandler(void) {
    NSSetUncaughtExceptionHandler(&GMFExceptionHandler);
    GMFInstallSignalHandlers();
}

/* ------------------------------------------------------------------ */
#pragma mark - 手势（双指双击）

@interface GMFDiagProxy : NSObject
- (void)onDiagGesture:(UIGestureRecognizer *)g;
@end

@implementation GMFDiagProxy
- (void)onDiagGesture:(UIGestureRecognizer *)g {
    GMFPresentDiagnostics();
}
@end

static GMFDiagProxy *gProxy = nil;

void GMFInstallDiagnosticGestures(void) {
    static BOOL installed = NO;
    static int tries = 0;
    if (installed) return;

    UIWindow *w = GMFKeyWindow();
    if (!w) {
        if (tries++ < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ GMFInstallDiagnosticGestures(); });
        }
        return;
    }

    if (!gProxy) gProxy = [[GMFDiagProxy alloc] init];

    UITapGestureRecognizer *g =
        [[UITapGestureRecognizer alloc] initWithTarget:gProxy action:@selector(onDiagGesture:)];
    g.numberOfTouchesRequired = 2;
    g.numberOfTapsRequired    = 2;
    g.cancelsTouchesInView = NO;
    [w addGestureRecognizer:g];

    installed = YES;
    GMFBump(@"diag.gestureInstalled");
    GMFLogEvent(@"boot", @"gesture", nil, nil, -1);
}
