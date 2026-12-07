//
//  syntax-check 用的极简 stub（不参与构建，只在本机跑 clang -fsyntax-only）
//  目的：在没有 iOS SDK 的机器上抓语法 / 选择器 / 返回类型错误。
//
//  gcc/clang -fsyntax-only -x objective-c -I Tweak/Tests/stubs \
//      -include Tweak/Tests/stubs/stub.h Tweak/Sources/*.m
//

#ifndef GMF_STUB_H
#define GMF_STUB_H

#include <stddef.h>
#include <stdint.h>

@class NSString, NSArray, NSMutableArray, NSDictionary, NSMutableDictionary, NSNumber,
       NSData, NSError, NSTextCheckingResult, NSAttributedString, NSMutableAttributedString,
       NSValue, NSRegularExpression, NSCache, NSURL, NSBundle, NSFileManager, NSDate,
       NSException, NSNull, NSUserDefaults, UIImage, UIView, UIWindow, UIViewController,
       UILabel, UITextView, UIColor, UIFont, UIScreen, CALayer, UIDevice, UIApplication,
       UIGestureRecognizer, UIGraphicsImageRendererFormat, UIGraphicsImageRenderer,
       UIGraphicsImageRendererContext, NSTextAttachment, UITraitCollection,
       UIActivityViewController, UINavigationController, UITabBarController,
       UIPopoverPresentationController, UIAlertController, UIAlertAction, UIPasteboard, NSTimer;

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO  ((BOOL)0)
#define nil ((id)0)

typedef double CGFloat;
typedef long NSInteger;
typedef unsigned long NSUInteger;

typedef struct { CGFloat x, y; } CGPoint;
typedef struct { CGFloat width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
typedef struct { CGFloat a, b, c, d, tx, ty; } CGAffineTransform;

static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGRect r = {{x, y}, {w, h}}; return r;
}
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s = {w, h}; return s; }
static inline CGSize CGSizeApplyAffineTransform(CGSize s, CGAffineTransform t) { return s; }
extern const CGRect CGRectZero;
extern const CGSize CGSizeZero;

typedef double NSTimeInterval;

typedef struct { NSUInteger location, length; } NSRange;
static inline NSRange NSMakeRange(NSUInteger l, NSUInteger n) { NSRange r = {l, n}; return r; }
static inline NSUInteger NSMaxRange(NSRange r) { return r.location + r.length; }
#define NSNotFound ((NSInteger)0x7fffffffffffffffL)
#define CGFLOAT_MAX 1.7976931348623157e+308
#ifndef MIN
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#endif
#ifndef MAX
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#endif

typedef NSInteger NSComparisonResult;
enum { NSOrderedAscending = -1, NSOrderedSame = 0, NSOrderedDescending = 1 };
typedef NSUInteger NSMatchingFlags;
typedef NSUInteger NSStringCompareOptions;

typedef struct { unsigned long state; } dispatch_once_t;
typedef struct dispatch_queue_s *dispatch_queue_t;
typedef uint64_t dispatch_time_t;
#define DISPATCH_TIME_NOW 0ull
#define NSEC_PER_SEC 1000000000ull

dispatch_queue_t dispatch_get_main_queue(void);
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);
void dispatch_after(dispatch_time_t when, dispatch_queue_t q, void (^block)(void));
void dispatch_async(dispatch_queue_t q, void (^block)(void));
dispatch_queue_t dispatch_get_global_queue(long identifier, unsigned long flags);
void dispatch_once(dispatch_once_t *predicate, void (^block)(void));

typedef const void *CFTypeRef;
typedef struct CGImage *CGImageRef;
typedef struct CGColorSpace *CGColorSpaceRef;
typedef struct CGContext *CGContextRef;
typedef unsigned int CGBitmapInfo;
enum { kCGImageAlphaPremultipliedLast = 8 };
CGImageRef UIImageCGImage(id img);
size_t CGImageGetWidth(CGImageRef img);
size_t CGImageGetHeight(CGImageRef img);
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
void CGColorSpaceRelease(CGColorSpaceRef cs);
CGContextRef CGBitmapContextCreate(void *data, size_t w, size_t h, size_t bits, size_t bytesPerRow,
                                   CGColorSpaceRef cs, CGBitmapInfo info);
void *CGBitmapContextGetData(CGContextRef ctx);
void CGContextClearRect(CGContextRef ctx, CGRect r);
void CGContextDrawImage(CGContextRef ctx, CGRect r, CGImageRef img);
void CGContextRelease(CGContextRef ctx);
typedef struct CGDataProvider *CGDataProviderRef;
typedef struct CGFont *CGFontRef;
CGDataProviderRef CGDataProviderCreateWithData(void *info, const void *data, size_t size, void (*release)(void *, const void *, size_t));
void CGDataProviderRelease(CGDataProviderRef p);
CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef p);
void CGFontRelease(CGFontRef f);
typedef const struct __CFURL *CFURLRef;
typedef const struct __CFString *CFStringRef;
typedef struct __CFError *CFErrorRef;
typedef unsigned char Boolean;
typedef unsigned short unichar;
void CFRelease(CFTypeRef cf);

extern void NSLog(id fmt, ...);

/* ---------------- Foundation ---------------- */

@protocol NSFastEnumeration
@end

@protocol NSObject
- (BOOL)isKindOfClass:(Class)c;
- (BOOL)respondsToSelector:(SEL)s;
- (Class)class;
@end

@interface NSObject <NSObject>
+ (instancetype)alloc;
- (void)setValue:(id)v forKey:(NSString *)k;
- (id)valueForKey:(NSString *)k;
+ (Class)class;
- (Class)class;
- (instancetype)init;
- (BOOL)isKindOfClass:(Class)c;
- (BOOL)respondsToSelector:(SEL)s;
- (id)copy;
- (id)mutableCopy;
- (NSString *)description;
@end

@interface NSString : NSObject
@property (readonly) NSUInteger length;
@property (readonly) NSInteger integerValue;
@property (readonly) const char *UTF8String;
+ (instancetype)stringWithUTF8String:(const char *)s;
+ (instancetype)stringWithFormat:(NSString *)fmt, ...;
- (NSString *)substringWithRange:(NSRange)r;
- (NSString *)substringToIndex:(NSUInteger)i;
- (NSString *)stringByAppendingString:(NSString *)s;
- (NSString *)stringByAppendingPathComponent:(NSString *)s;
- (NSString *)lastPathComponent;
- (NSArray *)componentsSeparatedByString:(NSString *)s;
- (BOOL)isEqualToString:(NSString *)s;
- (NSString *)stringByAppendingPathExtension:(NSString *)s;
- (BOOL)containsString:(NSString *)s;
- (BOOL)hasPrefix:(NSString *)s;
+ (instancetype)stringWithContentsOfFile:(NSString *)p encoding:(NSUInteger)e error:(NSError **)err;
- (unichar)characterAtIndex:(NSUInteger)i;
- (NSString *)stringByTrimmingCharactersInSet:(id)set;
- (NSData *)dataUsingEncoding:(NSUInteger)enc;
- (const char *)fileSystemRepresentation;
- (BOOL)hasSuffix:(NSString *)s;
- (BOOL)isEqualToString:(NSString *)s;
- (NSString *)lowercaseString;
- (NSString *)uppercaseString;
- (NSRange)rangeOfString:(NSString *)s;
- (NSString *)stringByPaddingToLength:(NSUInteger)n withString:(NSString *)p startingAtIndex:(NSUInteger)i;
- (BOOL)writeToFile:(NSString *)p atomically:(BOOL)a encoding:(NSUInteger)enc error:(NSError **)e;
- (NSArray *)componentsSeparatedByString:(NSString *)s;
@end

@interface NSMutableString : NSString
@end

@interface NSNumber : NSObject
+ (NSNumber *)numberWithInt:(int)v;
+ (NSNumber *)numberWithLong:(long)v;
+ (NSNumber *)numberWithLongLong:(long long)v;
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)v;
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)v;
+ (NSNumber *)numberWithFloat:(float)v;
+ (NSNumber *)numberWithInteger:(NSInteger)v;
+ (NSNumber *)numberWithDouble:(double)v;
+ (NSNumber *)numberWithBool:(BOOL)v;
@property (readonly) NSInteger integerValue;
@property (readonly) NSString *stringValue;
@property (readonly) NSUInteger unsignedIntegerValue;
@property (readonly) BOOL boolValue;
@property (readonly) double doubleValue;
@end

@interface NSNull : NSObject
+ (NSNull *)null;
@end

@interface NSArray<T> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
+ (instancetype)arrayWithObjects:(const id [])objects count:(NSUInteger)cnt;
- (T)objectAtIndex:(NSUInteger)i;
- (T)objectAtIndexedSubscript:(NSUInteger)i;
- (T)firstObject;
- (NSArray *)subarrayWithRange:(NSRange)r;
- (NSUInteger)countByEnumeratingWithState:(void *)s objects:(id __unsafe_unretained [])b count:(NSUInteger)l;
- (NSString *)componentsJoinedByString:(NSString *)sep;
@end

@interface NSMutableArray<T> : NSArray<T>
+ (instancetype)array;
+ (instancetype)arrayWithCapacity:(NSUInteger)n;
- (void)addObject:(T)o;
- (void)removeObjectAtIndex:(NSUInteger)i;
- (void)sortUsingComparator:(NSComparisonResult (^)(T a, T b))cmp;
@end

@interface NSDictionary<K, V> : NSObject <NSFastEnumeration>
@property (readonly) NSUInteger count;
+ (instancetype)dictionaryWithObjects:(const id [])o forKeys:(const id [])k count:(NSUInteger)c;
- (V)objectForKey:(K)k;
- (V)objectForKeyedSubscript:(K)k;
- (NSArray *)allKeys;
- (NSUInteger)countByEnumeratingWithState:(void *)s objects:(id __unsafe_unretained [])b count:(NSUInteger)l;
- (BOOL)isEqualToDictionary:(NSDictionary *)d;
@end

@interface NSMutableDictionary<K, V> : NSDictionary<K, V>
+ (instancetype)dictionary;
+ (instancetype)dictionaryWithDictionary:(NSDictionary *)d;
- (void)addEntriesFromDictionary:(NSDictionary *)d;
- (void)setObject:(V)o forKey:(K)k;
- (void)setObject:(V)o forKeyedSubscript:(K)k;
@end

@interface NSDate : NSObject
+ (instancetype)date;
- (NSTimeInterval)timeIntervalSince1970;
@end

@interface NSError : NSObject
@property (readonly) NSString *localizedDescription;
@end

@interface NSValue : NSObject
+ (NSValue *)valueWithRange:(NSRange)r;
@property (readonly) NSRange rangeValue;
@end

@interface NSURL : NSObject
+ (instancetype)fileURLWithPath:(NSString *)p;
@end

@interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
@property (readonly) NSString *bundlePath;
@property (readonly) NSString *bundleIdentifier;
- (id)objectForInfoDictionaryKey:(NSString *)k;
@end

@interface NSFileManager : NSObject
+ (NSFileManager *)defaultManager;
- (BOOL)fileExistsAtPath:(NSString *)p;
- (BOOL)createFileAtPath:(NSString *)p contents:(NSData *)d attributes:(id)a;
- (BOOL)removeItemAtPath:(NSString *)p error:(NSError **)e;
- (BOOL)copyItemAtPath:(NSString *)a toPath:(NSString *)b error:(NSError **)e;
@end

@interface NSThread : NSObject
+ (BOOL)isMainThread;
@end

@interface NSCharacterSet : NSObject
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet;
@end

@interface NSFileHandle : NSObject
+ (instancetype)fileHandleForWritingAtPath:(NSString *)p;
- (unsigned long long)seekToEndOfFile;
- (void)writeData:(NSData *)d;
- (void)closeFile;
@end

@interface NSCache<KeyType, ObjectType> : NSObject
@property NSUInteger countLimit;
- (ObjectType)objectForKey:(KeyType)k;
- (void)setObject:(ObjectType)o forKey:(KeyType)k;
@end

@interface NSRegularExpression : NSObject
+ (instancetype)regularExpressionWithPattern:(NSString *)p options:(NSUInteger)o error:(NSError **)e;
- (void)enumerateMatchesInString:(NSString *)s options:(NSUInteger)o range:(NSRange)r
                      usingBlock:(void (^)(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop))b;
@end

@interface NSTextCheckingResult : NSObject
@property (readonly) NSRange range;
@end

@interface NSJSONSerialization : NSObject
+ (NSData *)dataWithJSONObject:(id)o options:(NSUInteger)opt error:(NSError **)e;
+ (BOOL)isValidJSONObject:(id)o;
@end

@interface NSData : NSObject
+ (instancetype)data;
@property (readonly) NSUInteger length;
- (BOOL)writeToFile:(NSString *)p atomically:(BOOL)a;
@end

@interface NSUserDefaults : NSObject
+ (NSUserDefaults *)standardUserDefaults;
- (NSDictionary *)dictionaryRepresentation;
- (id)objectForKey:(NSString *)k;
@end

enum { NSJSONWritingPrettyPrinted = 1 };
enum { NSUTF8StringEncoding = 4 };
enum { NSDocumentDirectory = 9, NSUserDomainMask = 1 };

extern NSArray *NSSearchPathForDirectoriesInDomains(NSUInteger dir, NSUInteger dom, BOOL expand);
extern NSString *NSTemporaryDirectory(void);

/* ---------------- UIKit / CoreText ---------------- */

@interface CALayer : NSObject
- (void)renderInContext:(void *)ctx;
@end

@interface UIColor : NSObject
+ (UIColor *)labelColor;
@end

@interface UIFont : NSObject
+ (UIFont *)fontWithName:(NSString *)n size:(CGFloat)s;
+ (UIFont *)systemFontOfSize:(CGFloat)s;
@property (readonly) CGFloat pointSize;
@property (readonly) CGFloat descender;
@end

@interface UIScreen : NSObject
+ (UIScreen *)mainScreen;
@property (readonly) CGRect bounds;
@property (readonly) CGFloat scale;
@end

@interface UITraitCollection : NSObject
+ (UITraitCollection *)currentTraitCollection;
@property (readonly) NSInteger userInterfaceStyle;
@end
enum { UIUserInterfaceStyleUnspecified = 0, UIUserInterfaceStyleLight = 1, UIUserInterfaceStyleDark = 2 };

@interface UIView : NSObject
- (instancetype)initWithFrame:(CGRect)f;
@property CGRect frame;
@property CGRect bounds;
@property (readonly) CALayer *layer;
@property (readonly) NSArray *subviews;
@property BOOL hidden;
@property BOOL opaque;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (CGSize)sizeThatFits:(CGSize)s;
- (CGSize)intrinsicContentSize;
- (void)addGestureRecognizer:(id)g;
- (void)drawInRect:(CGRect)r;
@end

@interface UILabel : UIView
@property (copy) NSString *text;
@property (copy) NSAttributedString *attributedText;
@property (strong) UIFont *font;
@property (strong) UIColor *textColor;
@property NSInteger numberOfLines;
- (void)invalidateIntrinsicContentSize;
@end

@interface UITextView : UIView
@property (copy) NSAttributedString *attributedText;
@property (copy) NSString *text;
@property (strong) UIFont *font;
@property (strong) UIColor *textColor;
@end

@interface UIWindow : UIView
@property (readonly) BOOL isKeyWindow;
@property (strong) UIViewController *rootViewController;
@end

@interface UIViewController : NSObject
@property (readonly) UIView *view;
@property (readonly) UIViewController *presentedViewController;
- (void)presentViewController:(UIViewController *)vc animated:(BOOL)a completion:(void (^)(void))c;
@end

@interface UINavigationController : UIViewController
@property (readonly) UIViewController *topViewController;
@end

@interface UITabBarController : UIViewController
@property (readonly) UIViewController *selectedViewController;
@end

@interface UIActivityViewController : UIViewController
- (instancetype)initWithActivityItems:(NSArray *)items applicationActivities:(NSArray *)acts;
@property (readonly) UIPopoverPresentationController *popoverPresentationController;
@end

enum { UIAlertControllerStyleActionSheet = 0, UIAlertControllerStyleAlert = 1 };
enum { UIAlertActionStyleDefault = 0, UIAlertActionStyleCancel = 1, UIAlertActionStyleDestructive = 2 };

@interface UIAlertController : UIViewController
+ (instancetype)alertControllerWithTitle:(NSString *)t message:(NSString *)m preferredStyle:(NSInteger)s;
- (void)addAction:(id)a;
@end

@interface UIAlertAction : NSObject
+ (instancetype)actionWithTitle:(NSString *)t style:(NSInteger)s handler:(void (^)(id))h;
@end

@interface UIPasteboard : NSObject
+ (UIPasteboard *)generalPasteboard;
@property (copy) NSString *string;
@end

@interface NSTimer : NSObject
+ (NSTimer *)scheduledTimerWithTimeInterval:(double)ti repeats:(BOOL)r block:(void (^)(NSTimer *t))b;
@end

@interface UIPopoverPresentationController : NSObject
@property (strong) UIView *sourceView;
@property CGRect sourceRect;
@end

@interface UIDevice : NSObject
+ (UIDevice *)currentDevice;
@property (readonly) NSString *systemVersion;
@property (readonly) NSString *model;
@property (readonly) NSString *name;
@end

@interface UIApplication : NSObject
+ (UIApplication *)sharedApplication;
@property (readonly) NSArray *windows;
@end

@interface UIGestureRecognizer : NSObject
- (instancetype)initWithTarget:(id)t action:(SEL)a;
@property BOOL cancelsTouchesInView;
@end

@interface UITapGestureRecognizer : UIGestureRecognizer
@property NSUInteger numberOfTapsRequired;
@property NSUInteger numberOfTouchesRequired;
@end

@interface UIGraphicsImageRendererFormat : NSObject
+ (instancetype)defaultFormat;
@property BOOL opaque;
@property CGFloat scale;
@end

@interface UIGraphicsImageRendererContext : NSObject
@property (readonly) void *CGContext;
@end

@interface UIGraphicsImageRenderer : NSObject
- (instancetype)initWithSize:(CGSize)s format:(UIGraphicsImageRendererFormat *)f;
- (UIImage *)imageWithActions:(void (^)(UIGraphicsImageRendererContext *ctx))a;
@end

@interface UIImage : NSObject
@property (readonly) CGSize size;
@property (readonly) CGImageRef CGImage;
- (void)drawInRect:(CGRect)r;
@end

@interface NSTextAttachment : NSObject
@property (strong) UIImage *image;
@property CGRect bounds;
@end

@interface NSAttributedString : NSObject
- (instancetype)initWithString:(NSString *)s;
- (instancetype)initWithString:(NSString *)s attributes:(NSDictionary *)a;
+ (instancetype)attributedStringWithAttachment:(NSTextAttachment *)a;
@property (readonly) NSString *string;
@property (readonly) NSUInteger length;
- (id)attribute:(NSString *)name atIndex:(NSUInteger)i effectiveRange:(NSRange *)r;
@end

@interface NSMutableAttributedString : NSAttributedString
- (void)replaceCharactersInRange:(NSRange)r withAttributedString:(NSAttributedString *)s;
- (void)addAttribute:(NSString *)name value:(id)v range:(NSRange)r;
@end

@interface NSException : NSObject
@property (readonly) NSString *reason;
@property (readonly) NSString *name;
@property (readonly) NSArray *callStackSymbols;
@end

typedef void NSUncaughtExceptionHandler(NSException *e);
extern void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *h);
extern NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void);

extern NSString *const NSFontAttributeName;
extern NSString *const NSForegroundColorAttributeName;

extern Boolean CTFontManagerRegisterFontsForURL(CFURLRef url, NSInteger scope, CFErrorRef *err);
extern Boolean CTFontManagerRegisterGraphicsFont(CGFontRef font, CFErrorRef *err);
enum { kCTFontManagerScopeNone = 0, kCTFontManagerScopeProcess = 1 };

/* ---------------- objc/runtime ---------------- */

typedef struct objc_method *Method;
typedef struct objc_class *Class;
typedef id (*IMP)(id, SEL, ...);

Class NSClassFromString(NSString *name);
NSString *NSStringFromClass(Class c);
NSString *NSStringFromSelector(SEL s);
NSString *NSStringFromCGRect(CGRect r);
SEL NSSelectorFromString(NSString *s);
const char *sel_getName(SEL s);
Class object_getClass(id o);
Class class_getSuperclass(Class c);
Method class_getInstanceMethod(Class c, SEL s);
Method class_getClassMethod(Class c, SEL s);
IMP method_getImplementation(Method m);
IMP method_setImplementation(Method m, IMP imp);
SEL method_getName(Method m);
const char *method_getTypeEncoding(Method m);
Method *class_copyMethodList(Class c, unsigned int *outCount);
int objc_getClassList(Class *buffer, int count);
const char *class_getName(Class c);

#endif /* GMF_STUB_H */
