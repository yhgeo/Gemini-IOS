//
//  GMFDiagnostics.m
//  GeminiMathFix
//
//  诊断层。设计目标：一次导出就把「为什么没渲染」定位到具体环节，
//  不用连 Xcode、不用看 console。
//
//  v1.1.0 修崩溃：
//   1. objc_getClassList 第二遍返回的是「类总数」，可能大于第一次分配的容量，
//      原来直接拿返回值当循环上界 → 越界读垃圾 Class → class_getName 崩。
//      现在先 calloc 固定容量，返回数一律 clamp 到容量。
//   2. 每一段（类转储 / 视图树 / 偏好）单独 @try，单段炸不影响整份导出。
//   3. 先写 lite 文件（环境 + hook + 计数器），再做重活，保证任何情况下都有文件。
//   4. 装 NSSetUncaughtExceptionHandler，未捕获异常写 gmf-crash.log。
//
//  触发：双指双击 / 双指三击 / 三指双击任意界面
//

#import "GMFShared.h"
#import "GMFTexRepair.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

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
#pragma mark - 类枚举（v1.1.0 修越界）

static NSArray<NSString *> *GMFAllClassNames(void) {
    int cap = objc_getClassList(NULL, 0);
    if (cap <= 0) return @[];

    Class *buf = (Class *)calloc((size_t)cap, sizeof(Class));
    if (!buf) return @[];

    int got = objc_getClassList(buf, cap);
    /* 关键：返回的是「当前类总数」，可能比 cap 大（运行期还在注册类），
       绝不拿它当上界，否则越界读垃圾指针 */
    if (got > cap) got = cap;
    if (got < 0) got = 0;

    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:(NSUInteger)got];
    for (int i = 0; i < got; i++) {
        const char *nm = class_getName(buf[i]);
        if (!nm) continue;
        NSString *s = [NSString stringWithUTF8String:nm];
        if (s) [out addObject:s];
    }
    free(buf);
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

static NSDictionary *GMFMathClassDump(void) {
    if (gClassDump) return gClassDump;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];

    NSArray *needles = @[@"Latex", @"Math", @"Katex", @"KaTeX", @"Markdown", @"Paragraph"];
    NSArray<NSString *> *names = GMFAllClassNames();
    GMFBump(@"diag.classCount");

    for (NSString *name in names) {
        if (out.count >= 40) break;
        BOOL hit = NO;
        for (NSString *k in needles) {
            if ([name containsString:k]) { hit = YES; break; }
        }
        if (!hit) continue;
        NSDictionary *d = GMFSafeDumpClass(NSClassFromString(name), 60);
        if (d) out[name] = d;
    }

    gClassDump = out;
    return out;
}

/* ------------------------------------------------------------------ */
#pragma mark - 视图树

static void GMFWalkView(UIView *v, int depth, NSMutableArray *out) {
    if (!v || out.count >= 160 || depth > 8) return;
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
#pragma mark - 报告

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
            /* 只留 JSON 能表达的，NSData/NSDate 会让 NSJSONSerialization 抛异常 */
            if ([v isKindOfClass:[NSString class]] ||
                [v isKindOfClass:[NSNumber class]]) {
                prefs[k] = v;
            }
        }
    } @catch (NSException *e) {
        prefs[@"error"] = e.reason ?: @"prefs";
    }
    return prefs;
}

static NSDictionary *GMFLiteReport(void) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    [r addEntriesFromDictionary:GMFEnvSection()];
    @try { r[@"hooks"] = GMFHookStatus(); } @catch (NSException *e) { r[@"hooks"] = @{@"error": e.reason ?: @""}; }
    r[@"counters"] = GMFCounterSnapshot();
    r[@"events"] = GMFEventSnapshot();
    r[@"fontProbe"] = GMFFontSection();
    r[@"prefs"] = GMFPrefsSection();
    return r;
}

static NSDictionary *GMFHeavySections(void) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];

    @try {
        NSMutableDictionary *classes = [NSMutableDictionary dictionary];
        for (NSString *n in @[@"MTMathListBuilder", @"MTMathUILabel", @"MTMathListDisplay",
                              @"ROBChatCellLatexView", @"ROBParagraphParser", @"ROBMathFontLoader",
                              @"ROBIOSMathUILabelWrapperImpl", @"ROBChatLatexBlockCell",
                              @"MTFontManager"]) {
            NSDictionary *d = GMFSafeDumpClass(NSClassFromString(n), 120);
            if (d) classes[n] = d;
        }
        r[@"classes"] = classes;
    } @catch (NSException *e) {
        r[@"classes"] = @{@"error": e.reason ?: @""};
    }

    @try { r[@"mathClassDump"] = GMFMathClassDump(); }
    @catch (NSException *e) { r[@"mathClassDump"] = @{@"error": e.reason ?: @""}; }

    @try {
        NSMutableArray *tree = [NSMutableArray array];
        GMFWalkView(GMFKeyWindow(), 0, tree);
        r[@"viewTree"] = tree;
    } @catch (NSException *e) {
        r[@"viewTree"] = @[@"<exception>"];
    }

    return r;
}

/* ------------------------------------------------------------------ */
#pragma mark - 导出

static NSString *GMFFilePath(NSString *prefix) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (!docs) docs = NSTemporaryDirectory();
    return [docs stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@-%ld.json", prefix, (long)[[NSDate date] timeIntervalSince1970]]];
}

static BOOL GMFWriteJSON(NSDictionary *report, NSString *path) {
    @try {
        if (![NSJSONSerialization isValidJSONObject:report]) {
            NSLog(@"[GMF] report 不是合法 JSON 对象，降级");
            report = @{ @"gmf": @{ @"version": @GMF_VERSION },
                        @"error": @"not-json-serializable",
                        @"counters": GMFCounterSnapshot() };
        }
        NSError *err = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:report
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:&err];
        if (!json) { NSLog(@"[GMF] json failed: %@", err); return NO; }
        return [json writeToFile:path atomically:YES];
    } @catch (NSException *e) {
        NSLog(@"[GMF] json exception: %@", e.reason);
        return NO;
    }
}

void GMFPresentDiagnostics(void) {
    if (gInDiagnostics) return;
    gInDiagnostics = YES;
    GMFBump(@"diag.open");

    NSString *litePath = GMFFilePath(@"gmf-diag-lite");
    NSString *fullPath = GMFFilePath(@"gmf-diag");

    /* 先落一份最轻的，后面炸了也有东西可看 */
    GMFWriteJSON(GMFLiteReport(), litePath);
    NSLog(@"[GMF] lite diag: %@", litePath);

    NSMutableDictionary *report = [GMFLiteReport() mutableCopy];
    if (!report) report = [NSMutableDictionary dictionary];
    NSDictionary *heavy = GMFHeavySections();
    if (heavy) [report addEntriesFromDictionary:heavy];

    BOOL wroteFull = GMFWriteJSON(report, fullPath);
    NSLog(@"[GMF] full diag: %@ (%d)", fullPath, wroteFull);

    NSString *sharePath = wroteFull ? fullPath : litePath;

    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UIViewController *vc = GMFTopViewController();
            if (!vc) { NSLog(@"[GMF] no top VC"); gInDiagnostics = NO; return; }
            if (vc.presentedViewController) {
                NSLog(@"[GMF] 已有弹窗，跳过分享面板，文件在: %@", sharePath);
                gInDiagnostics = NO;
                return;
            }
            NSURL *url = [NSURL fileURLWithPath:sharePath];
            UIActivityViewController *sheet =
                [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                  applicationActivities:nil];
            if (sheet.popoverPresentationController) {
                sheet.popoverPresentationController.sourceView = vc.view;
                sheet.popoverPresentationController.sourceRect =
                    CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1);
            }
            [vc presentViewController:sheet animated:YES completion:^{
                gInDiagnostics = NO;
            }];
        } @catch (NSException *e) {
            NSLog(@"[GMF] present exception: %@", e.reason);
            gInDiagnostics = NO;
        }
    });
}

/* ------------------------------------------------------------------ */
#pragma mark - 未捕获异常落盘

static void GMFExceptionHandler(NSException *e) {
    @try {
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (!docs) docs = NSTemporaryDirectory();
        NSString *txt = [NSString stringWithFormat:@"name: %@\nreason: %@\n\n%@",
                         e.name, e.reason,
                         [[e callStackSymbols] componentsJoinedByString:@"\n"]];
        NSString *p = [docs stringByAppendingPathComponent:@"gmf-crash.log"];
        [txt writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSLog(@"[GMF] crash log: %@", p);
    } @catch (NSException *ignored) {}
}

void GMFInstallExceptionHandler(void) {
    NSSetUncaughtExceptionHandler(&GMFExceptionHandler);
}

/* ------------------------------------------------------------------ */
#pragma mark - 手势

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

    /* 双指双击 / 双指三击 / 三指双击，任意一个命中都导出 */
    NSArray *specs = @[
        @[@2, @2],
        @[@2, @3],
        @[@3, @2],
    ];
    for (NSArray *s in specs) {
        UITapGestureRecognizer *g =
            [[UITapGestureRecognizer alloc] initWithTarget:gProxy action:@selector(onDiagGesture:)];
        g.numberOfTouchesRequired = [s[0] unsignedIntegerValue];
        g.numberOfTapsRequired    = [s[1] unsignedIntegerValue];
        g.cancelsTouchesInView = NO;
        [w addGestureRecognizer:g];
    }

    installed = YES;
    GMFBump(@"diag.gestureInstalled");
    GMFLogEvent(@"boot", @"gesture", nil, nil, -1);
}
