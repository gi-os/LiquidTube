#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// LiquidTube's switches, in the standard defaults. On unless turned off with a defaults write (there is
// no settings screen yet). Read once at launch.
#define LTBKeyShorts  @"liquidtube_hide_shorts"   // the Shorts tab, Shorts shelves and cells, starting up in Shorts
#define LTBKeyBar     @"liquidtube_glass_bar"     // Bar.x: the glass rail, toolbar and search in the Duo's strip
#define LTBKeyMergeTabs @"liquidtube_merge_tabs"  // Header.x: the section tabs beside the logo
#define LTBKeyWatchActions @"liquidtube_watch_actions"  // Watch.x: the watch page's actions in the strip
#define LTBKeyDumpFiles @"liquidtube_dump_files" // Debug.x writes each layout dump into Documents/LiquidTube/dumps

BOOL LTBOn(NSString *key);                                       // Shorts.x
BOOL LTBSafeMode(void);                                          // Debug.x: this build died at launch twice running
void LTBLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);     // Debug.x: shown in the layout copy
NSString *LTBFilterSummary(void);                                // Shorts.x: what's been hidden so far

// Messages to YouTube's objects through the runtime, so a selector a new version drops, or one that turns
// out to return something else, is a no-op instead of a crash: each checks the method's return type.
// -respondsToSelector: comes first because YouTube's protobuf models (YTI*, GPBMessage) add their field
// accessors lazily, in +resolveInstanceMethod:, and class_getInstanceMethod alone doesn't trigger that.
static inline char LTBReturns(id target, SEL sel) {
    if (!target || ![target respondsToSelector:sel]) return 0;
    Method m = class_getInstanceMethod(object_getClass(target), sel);
    if (!m) return 0;
    const char *t = method_getTypeEncoding(m);
    while (t && (*t == 'r' || *t == 'n' || *t == 'N' || *t == 'o' || *t == 'O' || *t == 'R' || *t == 'V')) t++;
    return t ? *t : 0;
}

static inline id LTBObj(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    return LTBReturns(target, sel) == '@' ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

static inline BOOL LTBBool(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    char r = LTBReturns(target, sel);
    return (r == 'B' || r == 'c' || r == 'C') ? ((BOOL (*)(id, SEL))objc_msgSend)(target, sel) : NO;
}

static inline long long LTBInt(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    switch (LTBReturns(target, sel)) {
        case 'q': case 'Q': return ((long long (*)(id, SEL))objc_msgSend)(target, sel);
        case 'i': case 'I': case 'l': case 'L': return ((int (*)(id, SEL))objc_msgSend)(target, sel);
        default: return 0;
    }
}
