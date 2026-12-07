//
//  GMFMathFix.m
//  GeminiMathFix
//
//  注入层主体：把 iosMath 的解析咽喉（MTMathListBuilder / MTMathUILabel）
//  和文本层（UILabel / UITextView 的 attributedText）接管，
//  用 GMFTexRepair 的四级阶梯把「解析失败 → 吐原始 TeX」这条路径掐掉。
//
//  为什么挂这三个点：
//  1. +[MTMathListBuilder buildFromString:(error:)] —— iosMath 唯一入口，
//     任何公式（行内 attachment / 显示块图片）最终都要过这里。
//  2. -[MTMathUILabel setLatex:] —— Google 的 ROBIOSMathUILabelWrapper 走这里，
//     提前修好，Google 自己的错误回调就不会被触发（避免它把源码塞回文本）。
//  3. -[UILabel/UITextView setAttributedText:] —— 兜底：万一 Google 在解析前
//     就放弃了（把 TeX 当普通文本），这里把残留的 TeX 抠出来重画成图片。
//

#import "GMFShared.h"
#import "GMFTexRepair.h"

#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>

#if __has_include(<math.h>)
#include <math.h>
#else
extern double ceil(double);
#endif
#if __has_include(<stdlib.h>)
#include <stdlib.h>
#else
extern void free(void *);
extern void *malloc(unsigned long);
#endif
#if __has_include(<string.h>)
#include <string.h>
#else
extern char *strstr(const char *, const char *);
#endif

NSString *const GMFMarkerAttribute = @"io.github.geminiweb.gmf.processed";

/* ------------------------------------------------------------------ */
#pragma mark - 原始 IMP

typedef id (*GMFBuildFn)(id, SEL, NSString *);
typedef id (*GMFBuildErrFn)(id, SEL, NSString *, NSError **);
typedef void (*GMFSetLatexFn)(id, SEL, NSString *);
typedef UIFont *(*GMFFontFn)(id, SEL, NSString *, CGFloat);
typedef void (*GMFSetAttrFn)(id, SEL, NSAttributedString *);
typedef void (*GMFSetTextFn)(id, SEL, NSString *);

static GMFBuildFn     gOrigBuild     = NULL;
static GMFBuildErrFn  gOrigBuildErr  = NULL;
static GMFSetLatexFn  gOrigSetLatex  = NULL;
static GMFFontFn      gOrigFontName  = NULL;
static GMFSetAttrFn   gOrigSetAttrLabel = NULL;
static GMFSetAttrFn   gOrigSetAttrText  = NULL;
static GMFSetAttrFn   gOrigSetAttrStorage = NULL;
static GMFSetTextFn   gOrigSetTextLabel = NULL;
static GMFSetTextFn   gOrigSetTextText  = NULL;

static BOOL gHookBuilder = NO, gHookBuilderErr = NO, gHookLabel = NO;
static BOOL gHookFont = NO, gHookAttrLabel = NO, gHookAttrText = NO;
static BOOL gHookAttrStorage = NO, gHookTextLabel = NO, gHookTextText = NO;

/* ------------------------------------------------------------------ */
#pragma mark - 解析探针 + 重写缓存

static BOOL GMFParseOK(NSString *tex) {
    if (!tex.length) return NO;
    if (!gOrigBuild) return NO;
    Class builder = NSClassFromString(@"MTMathListBuilder");
    if (!builder) return NO;
    return gOrigBuild((id)builder, @selector(buildFromString:), tex) != nil;
}

/* 零参数命令探测表：只放「不需要参数」的命令，
   有参数的命令（frac/sqrt/mathbf…）不能这么测，会被误判。 */
static const char *kGMFProbeCmds[] = {
    "qquad", "quad", "iiint", "iint", "oint", "int", "sum", "prod", "coprod",
    "nabla", "partial", "infty", "aleph", "hbar", "ell", "wp", "Re", "Im",
    "neq", "ne", "le", "leq", "ge", "geq", "approx", "equiv", "sim", "simeq",
    "propto", "ll", "gg", "prec", "succ", "lt", "gt",
    "cdot", "cdots", "ldots", "vdots", "ddots", "dots", "pm", "mp", "times",
    "div", "ast", "star", "circ", "bullet", "oplus", "otimes", "perp", "parallel",
    "leftrightarrow", "Leftrightarrow", "Longleftrightarrow", "longrightarrow",
    "Longrightarrow", "rightarrow", "leftarrow", "Rightarrow", "Leftarrow",
    "mapsto", "to", "uparrow", "downarrow", "updownarrow", "iff", "implies",
    "alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta",
    "theta", "vartheta", "iota", "kappa", "lambda", "mu", "nu", "xi", "pi",
    "varpi", "rho", "sigma", "tau", "upsilon", "phi", "varphi", "chi", "psi", "omega",
    "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Upsilon",
    "Phi", "Psi", "Omega",
    "forall", "exists", "nexists", "in", "notin", "subset", "subseteq",
    "supset", "supseteq", "cup", "cap", "emptyset", "varnothing",
    "angle", "triangle", "land", "lor", "neg", "lnot",
    "langle", "rangle", "lvert", "rvert", "lVert", "rVert", "vert", "Vert",
    "backslash", "prime", "surd", "top", "bot",
    "sin", "cos", "tan", "cot", "sec", "log", "ln", "lg", "exp",
    "lim", "max", "min", "det", "gcd", "sup", "inf",
    "oiint", "oiiint",
    NULL
};

/// 渲染后有没有实际像素 —— 解析成功不等于字形画得出来
static BOOL GMFImageHasInk(UIImage *img) {
    if (!img) return NO;
    CGImageRef cg = img.CGImage;
    if (!cg) return NO;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w == 0 || h == 0) return NO;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;

    CGContextClearRect(ctx, CGRectMake(0, 0, w, h));
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    unsigned char *data = (unsigned char *)CGBitmapContextGetData(ctx);
    BOOL has = NO;
    if (data) {
        for (size_t i = 3; i < w * h * 4; i += 4) {
            if (data[i] > 8) { has = YES; break; }
        }
    }
    CGContextRelease(ctx);
    return has;
}

/// 用 iosMath 真渲染一遍，检查 Unicode 字符是否出字形。
/// 注意：不能直接 setValue:@"latex" —— 那会走 swizzle 的 setLatex: →
/// GMFRepair → 本函数所在的 dispatch_once，同线程重入死锁。
/// 所以这里用 builder 的原始 IMP 建 mathList，再直接塞给 label。
static BOOL GMFMathGlyphVisible(NSString *tex) {
    if (!gOrigBuild) return NO;
    Class builderCls = NSClassFromString(@"MTMathListBuilder");
    Class labelCls = NSClassFromString(@"MTMathUILabel");
    if (!builderCls || !labelCls) return NO;

    id list = nil;
    UIView *label = nil;
    @try {
        list = gOrigBuild((id)builderCls, @selector(buildFromString:), tex);
        if (!list) return NO;
        label = [[labelCls alloc] initWithFrame:CGRectZero];
        [label setValue:list forKey:@"mathList"];
        [label setValue:@(24.0) forKey:@"fontSize"];
    } @catch (NSException *e) {
        return NO;
    }

    @try {
        CGSize size = [label intrinsicContentSize];
        if (size.width < 2 || size.height < 2) {
            size = [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        }
        if (size.width < 2 || size.height < 2) return NO;
        if (size.width > 600 || size.height > 600) return NO;

        label.frame = CGRectMake(0, 0, ceil(size.width), ceil(size.height));
        [label layoutIfNeeded];

        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        fmt.scale = 1.0;
        UIGraphicsImageRenderer *r =
            [[UIGraphicsImageRenderer alloc] initWithSize:label.bounds.size format:fmt];
        UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [label.layer renderInContext:ctx.CGContext];
        }];
        return GMFImageHasInk(img);
    } @catch (NSException *e) {
        return NO;
    }
}

static void GMFProbeMathSupport(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gmf_reset_command_support();
        gmf_reset_features();

        /* 1) 零参数命令：a\cmd b 能解析就算支持 */
        NSMutableArray *badCmds = [NSMutableArray array];
        for (int i = 0; kGMFProbeCmds[i]; i++) {
            NSString *probe = [NSString stringWithFormat:@"a\\%s b", kGMFProbeCmds[i]];
            BOOL ok = GMFParseOK(probe);
            gmf_set_command_support(kGMFProbeCmds[i], ok ? 1 : 0);
            if (!ok) [badCmds addObject:[NSString stringWithUTF8String:kGMFProbeCmds[i]]];
        }

        /* 2) 环境与带参命令：直接拿最小样例试 */
        struct { const char *key; const char *tex; } feats[] = {
            {"array",         "\\begin{array}{c}1\\end{array}"},
            {"matrix",        "\\begin{matrix}1\\end{matrix}"},
            {"cases",         "\\begin{cases}1\\end{cases}"},
            {"aligned",       "\\begin{aligned}1\\end{aligned}"},
            {"gathered",      "\\begin{gathered}1\\end{gathered}"},
            {"null-delim",    "\\left\\{1\\right."},
            {"dfrac",         "\\dfrac{1}{2}"},
            {"tfrac",         "\\tfrac{1}{2}"},
            {"text",          "\\text{a}"},
            {"operatorname",  "\\operatorname{a}"},
            {"overset",       "\\overset{1}{2}"},
            {"underset",      "\\underset{1}{2}"},
            {"substack",      "\\substack{1\\\\2}"},
            {"xrightarrow",   "\\xrightarrow{1}"},
            {"sqrt",          "\\sqrt{2}"},
            {"binom",         "\\binom{1}{2}"},
            {"mathbf",        "\\mathbf{a}"},
            {"mathrm",        "\\mathrm{a}"},
            {"overline",      "\\overline{a}"},
            {"widehat",       "\\widehat{a}"},
            {"vec",           "\\vec{a}"},
            {"boxed",         "\\boxed{a}"},
            /* 多重积分：字体里 U+222C/222D/222F/2230 都有字形，直接出 Unicode 最准 */
            {"unicode-iint",   "\u222C"},
            {"unicode-iiint",  "\u222D"},
            {"unicode-oiint",  "\u222F"},
            {"unicode-oiiint", "\u2230"},
            {"negspace",       "a\\!b"},
            {NULL, NULL}
        };
        NSMutableArray *badFeats = [NSMutableArray array];
        for (int i = 0; feats[i].key; i++) {
            NSString *tex = [NSString stringWithUTF8String:feats[i].tex];
            BOOL isUnicode = (strstr(feats[i].key, "unicode-") != NULL);
            BOOL ok = isUnicode ? GMFMathGlyphVisible(tex) : GMFParseOK(tex);
            gmf_set_feature(feats[i].key, ok ? 1 : 0);
            if (!ok) [badFeats addObject:[NSString stringWithUTF8String:feats[i].key]];
        }

        GMFBump(@"probe.done");
        GMFLogEvent(@"probe", @"unsupportedCmds",
                    [badCmds componentsJoinedByString:@" "], nil, (int)badCmds.count);
        GMFLogEvent(@"probe", @"unsupportedFeats",
                    [badFeats componentsJoinedByString:@" "], nil, (int)badFeats.count);
    });
}

static NSCache *GMFCache(void) {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [[NSCache alloc] init];
        c.countLimit = 600;
    });
    return c;
}

/// 返回可解析的 TeX；原串就能解析时原样返回；全都救不回来返回 nil。
/// outStage 回传生效的阶梯（-1 表示无需修复）。
static NSString *GMFRepair(NSString *tex, int *outStage) {
    if (outStage) *outStage = -1;
    if (!tex.length) return nil;
    GMFProbeMathSupport();

    id cached = [GMFCache() objectForKey:tex];
    if (cached) {
        if ([cached isKindOfClass:[NSNull class]]) return nil;
        return (NSString *)cached;
    }

    if (GMFParseOK(tex)) {
        [GMFCache() setObject:tex forKey:tex];
        return tex;
    }

    for (int st = 0; st < GMF_STAGE_COUNT; st++) {
        char *c = gmf_repair(tex.UTF8String, st);
        if (!c) continue;
        NSString *s = [NSString stringWithUTF8String:c];
        free(c);
        if (!s.length || [s isEqualToString:tex]) continue;
        if (GMFParseOK(s)) {
            [GMFCache() setObject:s forKey:tex];
            if (outStage) *outStage = st;
            return s;
        }
    }

    [GMFCache() setObject:[NSNull null] forKey:tex];
    return nil;
}

/* ------------------------------------------------------------------ */
#pragma mark - Hook 1：MTMathListBuilder

static id gmf_buildFromString(id self, SEL _cmd, NSString *str) {
    id r = gOrigBuild ? gOrigBuild(self, _cmd, str) : nil;
    if (r || !str.length) return r;

    GMFBump(@"builder.fail");
    int stage = -1;
    NSString *fixed = GMFRepair(str, &stage);
    if (fixed && ![fixed isEqualToString:str]) {
        id r2 = gOrigBuild(self, _cmd, fixed);
        if (r2) {
            GMFBump(@"builder.repaired");
            GMFLogEvent(@"repair", @"builder", str, fixed, stage);
            return r2;
        }
    }
    GMFLogEvent(@"fail", @"builder", str, nil, -1);
    return r;
}

static id gmf_buildFromStringError(id self, SEL _cmd, NSString *str, NSError **err) {
    NSError *firstErr = nil;
    id r = nil;
    if (gOrigBuildErr) {
        r = err ? gOrigBuildErr(self, _cmd, str, err)
                : gOrigBuildErr(self, _cmd, str, &firstErr);
    }
    if (r || !str.length) return r;

    GMFBump(@"builder.fail");
    NSString *errText = nil;
    @try {
        NSError *e0 = err ? *err : firstErr;
        if (e0) errText = [NSString stringWithFormat:@"ERR: %@", e0.localizedDescription];
    } @catch (NSException *e) {}
    int stage = -1;
    NSString *fixed = GMFRepair(str, &stage);
    if (fixed && ![fixed isEqualToString:str]) {
        NSError *e2 = nil;
        id r2 = gOrigBuildErr(self, _cmd, fixed, &e2);
        if (r2) {
            GMFBump(@"builder.repaired");
            GMFLogEvent(@"repair", @"builderError", str, fixed, stage);
            if (err) *err = nil;
            return r2;
        }
    }
    GMFLogEvent(@"fail", @"builderError", str, errText, -1);
    return r;
}

/* ------------------------------------------------------------------ */
#pragma mark - Hook 2：MTMathUILabel

static void gmf_setLatex(id self, SEL _cmd, NSString *tex) {
    int stage = -1;
    NSString *fixed = GMFRepair(tex, &stage);
    if (fixed && ![fixed isEqualToString:tex]) {
        GMFBump(@"label.repaired");
        GMFLogEvent(@"repair", @"label", tex, fixed, stage);
        tex = fixed;
    }
    if (gOrigSetLatex) gOrigSetLatex(self, _cmd, tex);
}

/* ------------------------------------------------------------------ */
#pragma mark - Hook 3：字体回退

static UIFont *gmf_fontWithName(id self, SEL _cmd, NSString *name, CGFloat size) {
    UIFont *f = gOrigFontName ? gOrigFontName(self, _cmd, name, size) : nil;
    if (f) return f;

    if (name.length && [[name lowercaseString] containsString:@"latinmodern"]) {
        NSArray *alts = @[@"LatinModernMath-Regular", @"Latin Modern Math", @"LatinModernMath"];
        for (NSString *alt in alts) {
            UIFont *g = gOrigFontName(self, _cmd, alt, size);
            if (g) { GMFBump(@"font.alias"); return g; }
        }
        GMFBump(@"font.miss");
        GMFLogEvent(@"font", @"alias", name, nil, -1);
    }
    return nil;
}

/* ------------------------------------------------------------------ */
#pragma mark - 渲染成图片

@protocol GMFMathLabel <NSObject>
- (void)setLatex:(NSString *)latex;
- (CGSize)intrinsicContentSize;
@end

static UIImage *GMFImageForTeX(NSString *tex, CGFloat fontSize, UIColor *color,
                               CGFloat maxWidth, BOOL display) {
    Class labelCls = NSClassFromString(@"MTMathUILabel");
    if (!labelCls) return nil;

    UIView *label = nil;
    @try {
        label = [[labelCls alloc] initWithFrame:CGRectZero];
        [label setValue:tex forKey:@"latex"];          /* 走 swizzle 后的 setLatex:，顺带再修一次 */
    } @catch (NSException *e) {
        GMFLogEvent(@"image", @"kvc.latex", tex, e.reason, -1);
        return nil;
    }
    @try { [label setValue:@(fontSize) forKey:@"fontSize"]; } @catch (NSException *e) {}
    @try { if (color) [label setValue:color forKey:@"textColor"]; } @catch (NSException *e) {}
    @try { [label setValue:@(display ? 1 : 0) forKey:@"labelMode"]; } @catch (NSException *e) {}

    CGSize size = [(id<GMFMathLabel>)label intrinsicContentSize];
    if (size.width <= 1 || size.height <= 1) {
        size = [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    }
    if (size.width <= 1 || size.height <= 1) {
        GMFBump(@"image.zero");
        return nil;
    }

    /* 内存护栏：渲染尺寸按「点」限死，超宽就等比缩字号再量一次。
       不这么做的话 6000pt × 3x = 18000px 宽，一张图 400MB，直接 jetsam 被杀。 */
    const CGFloat kMaxPointWidth = 1200.0;
    if (size.width > kMaxPointWidth) {
        CGFloat factor = kMaxPointWidth / size.width;
        CGFloat fs2 = MAX(fontSize * factor, 8.0);
        @try { [label setValue:@(fs2) forKey:@"fontSize"]; } @catch (NSException *e) {}
        size = [(id<GMFMathLabel>)label intrinsicContentSize];
        if (size.width <= 1 || size.height <= 1) {
            size = [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        }
        if (size.width <= 1 || size.height <= 1) {
            GMFBump(@"image.zero");
            return nil;
        }
    }

    label.frame = CGRectMake(0, 0, ceil(size.width), ceil(size.height));
    [label setNeedsLayout];
    [label layoutIfNeeded];

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = MIN([UIScreen mainScreen].scale, 2.0);   /* 3x 下同样宽度要多 2.25 倍内存 */
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:label.bounds.size format:fmt];

    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [label.layer renderInContext:ctx.CGContext];
    }];
    if (!img) return nil;

    if (maxWidth > 1 && img.size.width > maxWidth) {
        CGFloat scale = maxWidth / img.size.width;
        CGSize s = CGSizeMake(maxWidth, ceil(img.size.height * scale));
        UIGraphicsImageRenderer *r2 = [[UIGraphicsImageRenderer alloc] initWithSize:s format:fmt];
        img = [r2 imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [img drawInRect:CGRectMake(0, 0, s.width, s.height)];
        }];
    }
    return img;
}

static NSAttributedString *GMFAttachment(UIImage *img, UIFont *font) {
    NSTextAttachment *att = [[NSTextAttachment alloc] init];
    att.image = img;
    CGFloat descender = font ? font.descender : -4.0;
    att.bounds = CGRectMake(0, descender, img.size.width, img.size.height);
    return [NSAttributedString attributedStringWithAttachment:att];
}

/* ------------------------------------------------------------------ */
#pragma mark - Hook 4：文本层抢救

static NSRegularExpression *gRxDD, *gRxBracket, *gRxDollar, *gRxEnv, *gRxEnvBare;

static void GMFSalvagePrepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *e = nil;
        gRxDD      = [NSRegularExpression regularExpressionWithPattern:@"\\$\\$([\\s\\S]+?)\\$\\$" options:0 error:&e];
        gRxBracket = [NSRegularExpression regularExpressionWithPattern:@"\\\\\\[([\\s\\S]+?)\\\\\\]" options:0 error:&e];
        gRxDollar  = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\\\$])\\$([^$\\n]{2,400}?)\\$" options:0 error:&e];
        gRxEnv     = [NSRegularExpression regularExpressionWithPattern:@"\\\\begin\\{(\\w+\\*?)\\}[\\s\\S]*?\\\\end\\{\\1\\}" options:0 error:&e];
        /* 上游 markdown 吃掉块首反斜杠的形态：begin{cases}…\end{cases} */
        gRxEnvBare = [NSRegularExpression regularExpressionWithPattern:
                      @"\\\\?begin\\{(cases|array|matrix|pmatrix|bmatrix|vmatrix|Vmatrix|aligned|gathered|split)\\}[\\s\\S]*?\\\\?end\\{\\1\\}"
                                                             options:0 error:&e];
    });
}

static BOOL GMFHasCJK(NSString *s) {
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0x4E00 && c <= 0x9FFF) return YES;
    }
    return NO;
}

static NSAttributedString *GMFSalvageText(NSAttributedString *attr, NSString *src) {
    if (GMFSafeMode()) return nil;                 /* 安全模式：不碰 salvage */
    if (!attr || attr.length < 4) return nil;
    if (![NSThread isMainThread]) return nil;      /* UIKit 只在主线程碰 */
    if ([attr attribute:GMFMarkerAttribute atIndex:0 effectiveRange:NULL]) return nil;

    NSString *plain = attr.string;
    if (plain.length > 8000) return nil;
    if ([plain rangeOfString:@"\\"].location == NSNotFound) return nil;

    GMFSalvagePrepare();

    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    void (^collect)(NSRegularExpression *) = ^(NSRegularExpression *rx) {
        if (!rx) return;
        [rx enumerateMatchesInString:plain options:0 range:NSMakeRange(0, plain.length)
                          usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
            if (m.range.length > 0) [ranges addObject:[NSValue valueWithRange:m.range]];
        }];
    };
    collect(gRxDD);
    collect(gRxBracket);
    collect(gRxEnv);
    collect(gRxEnvBare);
    if (ranges.count == 0) collect(gRxDollar);

    /* 裸 TeX 兜底：整段就是一条公式（没有 $ / \[ 定界符）。
       markdown 把块首反斜杠吃掉后，形态是 left(… 或 begin{cases}…，
       这种块本身不带中文，所以用「无 CJK」当护栏，避免把正文当公式重画。 */
    if (ranges.count == 0) {
        NSString *trimmed = [plain stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        BOOL bare = [trimmed hasPrefix:@"left("] || [trimmed hasPrefix:@"\\left"] ||
                    [trimmed hasPrefix:@"begin{"] || [trimmed hasPrefix:@"\\begin{"] ||
                    [trimmed hasPrefix:@"frac"] || [trimmed hasPrefix:@"\\frac"] ||
                    [trimmed hasPrefix:@"sqrt"] || [trimmed hasPrefix:@"\\sqrt"];
        if (!bare && [trimmed containsString:@"begin{"]) bare = YES;
        if (bare && !GMFHasCJK(trimmed) && trimmed.length <= 3000) {
            [ranges addObject:[NSValue valueWithRange:NSMakeRange(0, plain.length)]];
        }
    }
    if (ranges.count == 0) return nil;

    [ranges sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        NSUInteger la = a.rangeValue.location, lb = b.rangeValue.location;
        if (la == lb) return NSOrderedSame;
        return la > lb ? NSOrderedAscending : NSOrderedDescending;   /* 从后往前替换 */
    }];

    CGFloat maxWidth = [UIScreen mainScreen].bounds.size.width - 36.0;
    NSMutableAttributedString *out = [attr mutableCopy];
    NSUInteger replaced = 0;
    NSUInteger prevLower = NSNotFound;

    for (NSValue *v in ranges) {
        NSRange r = v.rangeValue;
        if (r.location == NSNotFound || NSMaxRange(r) > out.length) continue;
        if (prevLower != NSNotFound && NSMaxRange(r) > prevLower) continue;  /* 重叠跳过 */

        NSString *tex = [out.string substringWithRange:r];
        if (tex.length < 3) continue;

        int stage = -1;
        NSString *fixed = GMFRepair(tex, &stage);
        if (!fixed || !GMFParseOK(fixed)) continue;

        UIFont *font = [out attribute:NSFontAttributeName atIndex:r.location effectiveRange:NULL];
        UIColor *color = [out attribute:NSForegroundColorAttributeName atIndex:r.location effectiveRange:NULL];
        BOOL display = (r.length > 40) || [tex containsString:@"\\begin{"];

        UIImage *img = GMFImageForTeX(fixed, font ? font.pointSize : 17.0, color, maxWidth, display);
        if (!img) continue;

        NSAttributedString *rep = GMFAttachment(img, font);
        [out replaceCharactersInRange:r withAttributedString:rep];
        prevLower = r.location;
        replaced++;
        GMFLogEvent(@"salvage", src, tex, fixed, stage);
    }

    if (!replaced) return nil;
    GMFBump(@"salvage.replaced");
    [out addAttribute:GMFMarkerAttribute value:@1 range:NSMakeRange(0, out.length)];
    return out;
}

/* 重入保护：salvage 里会创建 MTMathUILabel 并渲染，任何一层回调进来都直接放过。
   注意：标志位必须覆盖「调用原实现」那一段，否则原实现内部再回调 setText: 会二次抢救。 */
static BOOL gSalvageActive = NO;

/// 抢救成功后，把单行标签放开，避免图片被行高裁掉
static void GMFRelaxLabel(id self) {
    @try {
        if (![self isKindOfClass:[UILabel class]]) return;
        UILabel *lab = (UILabel *)self;
        if (lab.numberOfLines == 1) {
            lab.numberOfLines = 0;
            [lab invalidateIntrinsicContentSize];
            [lab setNeedsLayout];
        }
    } @catch (NSException *e) {}
}

static BOOL GMFWorthTrying(NSString *text) {
    if (text.length <= 8) return NO;
    if ([text rangeOfString:@"\\"].location == NSNotFound) return NO;
    return YES;
}

static void gmf_setAttributedText_Label(id self, SEL _cmd, NSAttributedString *s) {
    if (gSalvageActive || ![NSThread isMainThread]) {
        if (gOrigSetAttrLabel) gOrigSetAttrLabel(self, _cmd, s);
        return;
    }
    NSAttributedString *out = nil;
    gSalvageActive = YES;
    @try { out = GMFSalvageText(s, @"UILabel"); }
    @catch (NSException *e) { out = nil; }
    if (out) {
        if (gOrigSetAttrLabel) gOrigSetAttrLabel(self, _cmd, out);
        gSalvageActive = NO;
        GMFRelaxLabel(self);
        return;
    }
    gSalvageActive = NO;
    if (gOrigSetAttrLabel) gOrigSetAttrLabel(self, _cmd, s);
}

static void gmf_setAttributedText_TextView(id self, SEL _cmd, NSAttributedString *s) {
    if (gSalvageActive || ![NSThread isMainThread]) {
        if (gOrigSetAttrText) gOrigSetAttrText(self, _cmd, s);
        return;
    }
    NSAttributedString *out = nil;
    gSalvageActive = YES;
    @try { out = GMFSalvageText(s, @"UITextView"); }
    @catch (NSException *e) { out = nil; }
    if (gOrigSetAttrText) gOrigSetAttrText(self, _cmd, out ?: s);
    gSalvageActive = NO;
}

/* 纯文本入口：Gemini 把「没被识别成公式块」的原始 TeX 当普通文本塞进 label，
   走的是 setText: 而不是 setAttributedText:，这条路径必须单独接 */
static void gmf_setText_Label(id self, SEL _cmd, NSString *text) {
    if (gSalvageActive || ![NSThread isMainThread] || !GMFWorthTrying(text)) {
        if (gOrigSetTextLabel) gOrigSetTextLabel(self, _cmd, text);
        return;
    }

    gSalvageActive = YES;
    BOOL replaced = NO;
    @try {
        UILabel *lab = (UILabel *)self;
        UIFont *font = lab.font ?: [UIFont systemFontOfSize:17.0];
        UIColor *color = lab.textColor ?: [UIColor labelColor];
        NSDictionary *attrs = @{ NSFontAttributeName: font,
                                 NSForegroundColorAttributeName: color };
        NSAttributedString *attr = [[NSAttributedString alloc] initWithString:text attributes:attrs];
        NSAttributedString *out = GMFSalvageText(attr, @"UILabel.text");
        if (out) {
            if (gOrigSetAttrLabel) gOrigSetAttrLabel(self, @selector(setAttributedText:), out);
            replaced = YES;
        }
    } @catch (NSException *e) {
        replaced = NO;
    }
    gSalvageActive = NO;

    if (replaced) {
        GMFBump(@"salvage.settext");
        GMFRelaxLabel(self);
        return;
    }
    if (gOrigSetTextLabel) gOrigSetTextLabel(self, _cmd, text);
}

static void gmf_setText_TextView(id self, SEL _cmd, NSString *text) {
    if (gSalvageActive || ![NSThread isMainThread] || !GMFWorthTrying(text)) {
        if (gOrigSetTextText) gOrigSetTextText(self, _cmd, text);
        return;
    }

    gSalvageActive = YES;
    BOOL replaced = NO;
    @try {
        UITextView *tv = (UITextView *)self;
        UIFont *font = tv.font ?: [UIFont systemFontOfSize:17.0];
        UIColor *color = tv.textColor ?: [UIColor labelColor];
        NSDictionary *attrs = @{ NSFontAttributeName: font,
                                 NSForegroundColorAttributeName: color };
        NSAttributedString *attr = [[NSAttributedString alloc] initWithString:text attributes:attrs];
        NSAttributedString *out = GMFSalvageText(attr, @"UITextView.text");
        if (out) {
            if (gOrigSetAttrText) gOrigSetAttrText(self, @selector(setAttributedText:), out);
            replaced = YES;
        }
    } @catch (NSException *e) {
        replaced = NO;
    }
    gSalvageActive = NO;

    if (replaced) {
        GMFBump(@"salvage.settext");
        return;
    }
    if (gOrigSetTextText) gOrigSetTextText(self, _cmd, text);
}

/* TextKit 路径（ASTextKitComponentsTextView 这类）直接往 textStorage 塞内容。
   这条最容易在布局中间被回调，所以只在「整串就是一条 TeX」时才动。 */
static void gmf_setAttributedString_Storage(id self, SEL _cmd, NSAttributedString *s) {
    if (gSalvageActive || ![NSThread isMainThread] || s.length < 8) {
        if (gOrigSetAttrStorage) gOrigSetAttrStorage(self, _cmd, s);
        return;
    }

    NSAttributedString *out = nil;
    gSalvageActive = YES;
    @try {
        NSString *plain = s.string;
        BOOL looks = [plain hasPrefix:@"\\"] || [plain hasPrefix:@"begin{"] ||
                     ([plain containsString:@"\\begin{"] && plain.length < 4000);
        if (looks) out = GMFSalvageText(s, @"NSTextStorage");
    } @catch (NSException *e) {
        out = nil;
    }
    if (gOrigSetAttrStorage) gOrigSetAttrStorage(self, _cmd, out ?: s);
    gSalvageActive = NO;
}

/* ------------------------------------------------------------------ */
#pragma mark - 内置数学字体

static void GMFRegisterBundledFont(void) {
    /* 1) 优先用编进 dylib 的字体字节（TrollFools 只注入 dylib 也能用） */
    if (gmf_font_otf && gmf_font_otf_len > 0) {
        CGDataProviderRef provider =
            CGDataProviderCreateWithData(NULL, gmf_font_otf, gmf_font_otf_len, NULL);
        if (provider) {
            CGFontRef font = CGFontCreateWithDataProvider(provider);
            CGDataProviderRelease(provider);
            if (font) {
                CFErrorRef err = NULL;
                Boolean ok = CTFontManagerRegisterGraphicsFont(font, &err);
                if (ok) {
                    GMFBump(@"font.embedded");
                    /* 成功时字体对象归 CoreText 持有，不能 release */
                } else {
                    GMFBump(@"font.embedFailed");
                    if (err) CFRelease(err);
                    CFRelease(font);
                }
            } else {
                GMFBump(@"font.cgFontFail");
            }
        } else {
            GMFBump(@"font.providerFail");
        }
    } else {
        GMFBump(@"font.noBlob");
    }

    /* 2) 兜底：Frameworks/ 下如果放了 .otf 也注册一次（两条路都走，幂等） */
    NSString *base = [[NSBundle mainBundle] bundlePath];
    NSArray *cands = @[
        [base stringByAppendingPathComponent:@"Frameworks/latinmodern-math.otf"],
        [base stringByAppendingPathComponent:@"latinmodern-math.otf"]
    ];
    for (NSString *p in cands) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:p]) continue;
        CFURLRef url = (__bridge CFURLRef)[NSURL fileURLWithPath:p];
        CFErrorRef err = NULL;
        Boolean ok = CTFontManagerRegisterFontsForURL(url, kCTFontManagerScopeProcess, &err);
        GMFBump(ok ? @"font.fileRegistered" : @"font.fileRegisterFailed");
        if (err) CFRelease(err);
        break;
    }

    UIFont *probe = [UIFont fontWithName:@"LatinModernMath-Regular" size:12];
    GMFBump(probe ? @"font.available" : @"font.unavailable");
    if (!probe) GMFLogEvent(@"font", @"unavailable", @"LatinModernMath-Regular", nil, -1);
}

/* ------------------------------------------------------------------ */
#pragma mark - 安装

static void GMFSwizzleInstance(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    if (!cls || !sel) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
}

static void GMFSwizzleClass(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    if (!cls || !sel) return;
    Method m = class_getClassMethod(cls, sel);
    if (!m) return;
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
}

static void GMFInstallHooks(void) {
    /* 1) iosMath 解析入口 */
    Class builder = NSClassFromString(@"MTMathListBuilder");
    if (builder) {
        GMFSwizzleClass(builder, @selector(buildFromString:), (IMP)gmf_buildFromString, (IMP *)&gOrigBuild);
        gHookBuilder = (gOrigBuild != NULL);

        SEL se = NSSelectorFromString(@"buildFromString:error:");
        GMFSwizzleClass(builder, se, (IMP)gmf_buildFromStringError, (IMP *)&gOrigBuildErr);
        gHookBuilderErr = (gOrigBuildErr != NULL);
    }

    /* 2) 标签入口 */
    Class label = NSClassFromString(@"MTMathUILabel");
    if (label) {
        GMFSwizzleInstance(label, NSSelectorFromString(@"setLatex:"), (IMP)gmf_setLatex, (IMP *)&gOrigSetLatex);
        gHookLabel = (gOrigSetLatex != NULL);
    }

    /* 3) 字体回退 */
    GMFSwizzleClass([UIFont class], @selector(fontWithName:size:), (IMP)gmf_fontWithName, (IMP *)&gOrigFontName);
    gHookFont = (gOrigFontName != NULL);

    if (GMFSafeMode()) {
        GMFBump(@"hooks.safeModeSkipSalvage");
        GMFLogEvent(@"boot", @"safeMode", nil, nil, -1);
        return;                                    /* 只保留 builder / label / 字体三个低风险挂点 */
    }

    /* 4) 文本层兜底 */
    GMFSwizzleInstance([UILabel class], @selector(setAttributedText:),
                       (IMP)gmf_setAttributedText_Label, (IMP *)&gOrigSetAttrLabel);
    gHookAttrLabel = (gOrigSetAttrLabel != NULL);

    GMFSwizzleInstance([UITextView class], @selector(setAttributedText:),
                       (IMP)gmf_setAttributedText_TextView, (IMP *)&gOrigSetAttrText);
    gHookAttrText = (gOrigSetAttrText != NULL);

    /* 5) 纯文本入口（Gemini 把未识别成公式块的原始 TeX 当普通文本塞进 label） */
    GMFSwizzleInstance([UILabel class], @selector(setText:),
                       (IMP)gmf_setText_Label, (IMP *)&gOrigSetTextLabel);
    gHookTextLabel = (gOrigSetTextLabel != NULL);

    GMFSwizzleInstance([UITextView class], @selector(setText:),
                       (IMP)gmf_setText_TextView, (IMP *)&gOrigSetTextText);
    gHookTextText = (gOrigSetTextText != NULL);

    /* 6) TextKit 的 textStorage 路径 */
    Class storage = NSClassFromString(@"NSTextStorage");
    if (storage) {
        GMFSwizzleInstance(storage, @selector(setAttributedString:),
                           (IMP)gmf_setAttributedString_Storage, (IMP *)&gOrigSetAttrStorage);
        gHookAttrStorage = (gOrigSetAttrStorage != NULL);
    }

    GMFLogEvent(@"boot", @"hooks", nil, nil, -1);
}

NSDictionary *GMFHookStatus(void) {
    return @{
        @"MTMathListBuilder.buildFromString:"      : @(gHookBuilder),
        @"MTMathListBuilder.buildFromString:error:": @(gHookBuilderErr),
        @"MTMathUILabel.setLatex:"                 : @(gHookLabel),
        @"UIFont.fontWithName:size:"               : @(gHookFont),
        @"UILabel.setAttributedText:"              : @(gHookAttrLabel),
        @"UITextView.setAttributedText:"           : @(gHookAttrText),
        @"UILabel.setText:"                        : @(gHookTextLabel),
        @"UITextView.setText:"                     : @(gHookTextText),
        @"NSTextStorage.setAttributedString:"      : @(gHookAttrStorage),
        @"class.MTMathListBuilder"                 : @(NSClassFromString(@"MTMathListBuilder") != nil),
        @"class.MTMathUILabel"                     : @(NSClassFromString(@"MTMathUILabel") != nil),
        @"class.ROBChatCellLatexView"              : @(NSClassFromString(@"ROBChatCellLatexView") != nil),
        @"class.ROBParagraphParser"                : @(NSClassFromString(@"ROBParagraphParser") != nil),
        @"class.ROBMathFontLoader"                 : @(NSClassFromString(@"ROBMathFontLoader") != nil),
    };
}

__attribute__((constructor))
static void GMFConstructor(void) {
    @autoreleasepool {
        GMFInstallExceptionHandler();
        GMFBootCheck();
        GMFRegisterBundledFont();
        GMFInstallHooks();
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        GMFInstallDiagnosticGestures();
    });
    GMFStartAutoReport();
}
