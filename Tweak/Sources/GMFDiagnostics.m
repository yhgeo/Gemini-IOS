//
//  GMFDiagnostics.m
//  GeminiMathFix
//
//  诊断层。设计目标：一次导出就把「为什么没渲染」定位到具体环节，
//  不用连 Xcode、不用看 console。
//
//  导出内容：
//   - 环境：App 版本、iOS 版本、机型、屏幕、是否深色
//   - hook：每个挂点是否装上、目标类是否存在
//   - 计数器：解析失败 / 修复成功 / 图片抢救 / 字体缺失
//   - 事件：最近 300 条（原始 TeX → 修复后 TeX → 生效阶梯）
//   - 类转储：名字含 Latex / Math 的类，全部方法名 + 类型编码
//   - 视图树：key window 前 200 个节点的类名与尺寸
//
//  触发：双指三击 / 三指双击任意界面 → 写 Documents/gmf-diag-<ts>.json → 分享面板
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
#endif

/* ------------------------------------------------------------------ */
#pragma mark - 存储

static NSMutableDictionary *gCounters = nil;
static NSMutableArray      *gEvents   = nil;
static NSMutableDictionary *gClassDump = nil;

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
    @synchronized (gCounters) {
        return [gCounters copy] ?: @{};
    }
}

NSArray *GMFEventSnapshot(void) {
    GMFEnsureStorage();
    @synchronized (gEvents) {
        return [gEvents copy] ?: @[];
    }
}

/* ------------------------------------------------------------------ */
#pragma mark - 类转储

static NSDictionary *GMFDumpClass(Class cls) {
    if (!cls) return nil;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"super"] = NSStringFromClass(class_getSuperclass(cls)) ?: @"";

    NSMutableArray *im = [NSMutableArray array];
    unsigned int n = 0;
    Method *ms = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n && i < 120; i++) {
        [im addObject:[NSString stringWithFormat:@"%s %s",
                       sel_getName(method_getName(ms[i])),
                       method_getTypeEncoding(ms[i]) ?: ""]];
    }
    if (ms) free(ms);
    d[@"instance"] = im;

    NSMutableArray *cm = [NSMutableArray array];
    Method *cms = class_copyMethodList(object_getClass(cls), &n);
    for (unsigned int i = 0; i < n && i < 60; i++) {
        [cm addObject:[NSString stringWithFormat:@"%s %s",
                       sel_getName(method_getName(cms[i])),
                       method_getTypeEncoding(cms[i]) ?: ""]];
    }
    if (cms) free(cms);
    d[@"class"] = cm;

    return d;
}

static NSDictionary *GMFMathClassDump(void) {
    if (gClassDump) return gClassDump;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];

    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return @{};
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return @{};
    count = objc_getClassList(classes, count);

    NSArray *needles = @[@"Latex", @"Math", @"Katex", @"KaTeX", @"Markdown", @"Paragraph"];
    for (int i = 0; i < count; i++) {
        const char *nm = class_getName(classes[i]);
        if (!nm) continue;
        NSString *name = [NSString stringWithUTF8String:nm];
        if (!name) continue;
        BOOL hit = NO;
        for (NSString *k in needles) {
            if ([name containsString:k]) { hit = YES; break; }
        }
        if (!hit) continue;
        if (out.count >= 80) break;
        NSDictionary *d = GMFDumpClass(classes[i]);
        if (d) out[name] = d;
    }
    free(classes);
    gClassDump = out;
    return out;
}

/* ------------------------------------------------------------------ */
#pragma mark - 视图树

static void GMFWalkView(UIView *v, int depth, NSMutableArray *out) {
    if (!v || out.count >= 200 || depth > 10) return;
    NSString *cls = NSStringFromClass([v class]) ?: @"?";
    CGRect f = v.frame;
    [out addObject:[NSString stringWithFormat:@"%@%@ {%0.f,%0.f %0.fx%0.f} %@",
                    [@"" stringByPaddingToLength:(NSUInteger)(depth * 2) withString:@" " startingAtIndex:0],
                    cls, f.origin.x, f.origin.y, f.size.width, f.size.height,
                    v.hidden ? @"hidden" : @""]];
    for (UIView *s in v.subviews) GMFWalkView(s, depth + 1, out);
}

/* ------------------------------------------------------------------ */
#pragma mark - 顶层控制器

static UIWindow *GMFKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow) return w;
    }
    return app.windows.firstObject;
}

static UIViewController *GMFTopViewController(void) {
    UIViewController *vc = GMFKeyWindow().rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = [(UINavigationController *)vc topViewController];
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = [(UITabBarController *)vc selectedViewController];
    }
    return vc;
}

/* ------------------------------------------------------------------ */
#pragma mark - 导出

static NSDictionary *GMFBuildReport(void) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];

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
    r[@"hooks"] = GMFHookStatus();
    r[@"counters"] = GMFCounterSnapshot();
    r[@"events"] = GMFEventSnapshot();
    r[@"fontProbe"] = @{
        @"LatinModernMath-Regular": @([UIFont fontWithName:@"LatinModernMath-Regular" size:12] != nil),
        @"LatinModernMath": @([UIFont fontWithName:@"LatinModernMath" size:12] != nil),
        @"Latin Modern Math": @([UIFont fontWithName:@"Latin Modern Math" size:12] != nil),
    };

    NSMutableDictionary *classes = [NSMutableDictionary dictionary];
    for (NSString *n in @[@"MTMathListBuilder", @"MTMathUILabel", @"MTMathListDisplay",
                          @"ROBChatCellLatexView", @"ROBParagraphParser", @"ROBMathFontLoader",
                          @"ROBIOSMathUILabelWrapperImpl", @"ROBChatLatexBlockCell"]) {
        NSDictionary *d = GMFDumpClass(NSClassFromString(n));
        if (d) classes[n] = d;
    }
    r[@"classes"] = classes;
    r[@"mathClassDump"] = GMFMathClassDump();

    NSMutableArray *tree = [NSMutableArray array];
    GMFWalkView(GMFKeyWindow(), 0, tree);
    r[@"viewTree"] = tree;

    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    for (NSString *k in [[NSUserDefaults standardUserDefaults] dictionaryRepresentation]) {
        if ([k hasPrefix:@"GMF"]) prefs[k] = [[NSUserDefaults standardUserDefaults] objectForKey:k];
    }
    r[@"prefs"] = prefs;

    return r;
}

void GMFPresentDiagnostics(void) {
    GMFBump(@"diag.open");

    NSDictionary *report = GMFBuildReport();
    NSError *err = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:report
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!json) {
        NSLog(@"[GMF] diag json failed: %@", err);
        return;
    }

    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (!docs) docs = NSTemporaryDirectory();
    NSString *name = [NSString stringWithFormat:@"gmf-diag-%ld.json",
                      (long)[[NSDate date] timeIntervalSince1970]];
    NSString *path = [docs stringByAppendingPathComponent:name];
    [json writeToFile:path atomically:YES];

    NSLog(@"[GMF] diag written: %@", path);

    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *vc = GMFTopViewController();
        if (!vc) { NSLog(@"[GMF] no top VC for share sheet"); return; }

        UIActivityViewController *sheet =
            [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                              applicationActivities:nil];
        if (sheet.popoverPresentationController) {
            sheet.popoverPresentationController.sourceView = vc.view;
            sheet.popoverPresentationController.sourceRect =
                CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1);
        }
        [vc presentViewController:sheet animated:YES completion:nil];
    });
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

    UITapGestureRecognizer *two = [[UITapGestureRecognizer alloc] initWithTarget:gProxy
                                                                        action:@selector(onDiagGesture:)];
    two.numberOfTouchesRequired = 2;
    two.numberOfTapsRequired = 3;
    two.cancelsTouchesInView = NO;
    [w addGestureRecognizer:two];

    UITapGestureRecognizer *three = [[UITapGestureRecognizer alloc] initWithTarget:gProxy
                                                                          action:@selector(onDiagGesture:)];
    three.numberOfTouchesRequired = 3;
    three.numberOfTapsRequired = 2;
    three.cancelsTouchesInView = NO;
    [w addGestureRecognizer:three];

    installed = YES;
    GMFBump(@"diag.gestureInstalled");
    GMFLogEvent(@"boot", @"gesture", nil, nil, -1);
}
