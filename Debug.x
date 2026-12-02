#import "LiquidTube.h"
#if __has_include("DumpURL.h")
#import "DumpURL.h"   // written by scripts/build.sh only for a diagnostic build (LTB_DUMP_URL); never committed
#endif

// Working on LiquidTube without FLEX: the window's view and view-controller hierarchies as text. Classes,
// frames, hidden/alpha, accessibility identifiers, and the first 40 characters of the label of each
// control or accessibility element, inside cells too (that's where the feed's shelves and the watch
// page's buttons are), so a dump holds snippets of what was on screen: video titles, channel names. It
// stays in the app's own Documents until scripts/pull_dumps.sh copies it to the Mac over USB, or a
// four-finger long press copies it to the pasteboard. It also carries what LiquidTube has hidden so far
// (Shorts.x) and its log lines.

static NSMutableArray<NSArray *> *LTBLogLines(void) {
    static NSMutableArray *lines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lines = [NSMutableArray array]; });
    return lines;
}

void LTBLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSMutableArray *lines = LTBLogLines();
    [lines addObject:@[@(CFAbsoluteTimeGetCurrent()), line]];
    if (lines.count > 120) [lines removeObjectAtIndex:0];
}

// Safe mode. A layout fix written from dumps can still be wrong in a way that only shows as a crash, and a
// sideloaded build that dies at launch can't be opened to switch anything off. So each launch leaves a
// marker (this build's number and how many launches running have left one) and takes it away once the app
// has been up for twelve seconds. Finding it there at launch means the last one died first: the second time
// running, this build's unproven fixes stay off (LTBOn) until another build is installed.
BOOL LTBSafeMode(void) {
    static BOOL safe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *build = [NSString stringWithFormat:@"%@", [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]];
        NSURL *folder = [[fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject
                         URLByAppendingPathComponent:@"LiquidTube" isDirectory:YES];
        NSURL *marker = [folder URLByAppendingPathComponent:@"launching"];
        NSInteger died = 0;
        NSArray<NSString *> *was = [[NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:nil]
                                    componentsSeparatedByString:@" "];
        if (was.count == 2 && [was[0] isEqualToString:build]) died = was[1].integerValue;
        if ([[defaults stringForKey:@"liquidtube_safe_build"] isEqualToString:build]) {
            safe = YES;
        } else if (died >= 2) {
            safe = YES;
            [defaults setObject:build forKey:@"liquidtube_safe_build"];
        }
        [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSString stringWithFormat:@"%@ %ld", build, (long)died + 1] writeToURL:marker atomically:YES
                                                                         encoding:NSUTF8StringEncoding error:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [fm removeItemAtURL:marker error:nil];
        });
        LTBLog(@"safe mode %@ (build %@, launches that died early before this one: %ld)", safe ? @"ON" : @"off", build, (long)died);
    });
    return safe;
}

static NSString *LTBPad(NSInteger depth) {
    return [@"" stringByPaddingToLength:(NSUInteger)depth * 2 withString:@" " startingAtIndex:0];
}

static void LTBDumpView(UIView *v, NSInteger depth, NSMutableString *out, NSInteger *lines) {
    if (*lines >= 4000) return;
    (*lines)++;
    [out appendFormat:@"%@%@ %@", LTBPad(depth), NSStringFromClass(v.class), NSStringFromCGRect(v.frame)];
    if (v.hidden) [out appendString:@" hidden"];
    if (v.alpha < 0.99) [out appendFormat:@" a=%.2f", v.alpha];
    if (v.accessibilityIdentifier.length) [out appendFormat:@" id=%@", v.accessibilityIdentifier];
    if ([v isKindOfClass:UIScrollView.class]) {
        UIScrollView *sv = (UIScrollView *)v;
        [out appendFormat:@" offset=%@ inset=%@", NSStringFromCGPoint(sv.contentOffset),
                          NSStringFromUIEdgeInsets(sv.adjustedContentInset)];
    }
    if ([v.nextResponder isKindOfClass:UIViewController.class])
        [out appendFormat:@" safe=%@", NSStringFromUIEdgeInsets(v.safeAreaInsets)];
    BOOL cell = [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class];
    if (!cell && ([v isKindOfClass:UIControl.class] || v.isAccessibilityElement) && v.accessibilityLabel.length)
        [out appendFormat:@" label=%@", [v.accessibilityLabel substringToIndex:MIN(v.accessibilityLabel.length, (NSUInteger)40)]];
    [out appendString:@"\n"];
    // Cells are gone into as well: the feed's shelves and the watch page's actions live inside them.
    if (depth >= 60) return;
    for (UIView *s in v.subviews) LTBDumpView(s, depth + 1, out, lines);
}

static void LTBDumpViewController(UIViewController *vc, NSInteger depth, NSMutableString *out) {
    UIView *v = vc.viewIfLoaded;
    [out appendFormat:@"%@%@ view=%@ %@ additionalSafe=%@\n", LTBPad(depth), NSStringFromClass(vc.class),
                      v ? NSStringFromClass(v.class) : @"-", v ? NSStringFromCGRect(v.frame) : @"",
                      NSStringFromUIEdgeInsets(vc.additionalSafeAreaInsets)];
    for (UIViewController *c in vc.childViewControllers) LTBDumpViewController(c, depth + 1, out);
    UIViewController *p = vc.presentedViewController;
    if (p && p.presentingViewController == vc) {
        [out appendFormat:@"%@presents (style %ld):\n", LTBPad(depth + 1), (long)p.modalPresentationStyle];
        LTBDumpViewController(p, depth + 2, out);
    }
}

// The views that decide the Duo layout, with frames in window coordinates (the main dump's frames are
// relative to each superview, and it can run out of lines before reaching the tab bar).
static void LTBFindLayoutViews(UIView *v, UIWindow *w, NSMutableString *out, NSInteger *n) {
    if (*n >= 300) return;
    NSString *name = NSStringFromClass(v.class);
    for (NSString *s in @[@"PivotBar", @"TabBar", @"NavigationBar", @"HeaderView", @"ChipCloud", @"PlayerView", @"WatchView", @"EngagementPanel", @"Glass"]) {
        if ([name rangeOfString:s].location == NSNotFound) continue;
        (*n)++;
        [out appendFormat:@"%@ %@%@%@ in %@\n", name, NSStringFromCGRect([v convertRect:v.bounds toView:w]),
                          v.hidden ? @" hidden" : @"", v.alpha < 0.99 ? [NSString stringWithFormat:@" a=%.2f", v.alpha] : @"",
                          NSStringFromClass(v.superview.class)];
        break;
    }
    for (UIView *s in v.subviews) LTBFindLayoutViews(s, w, out, n);
}

static NSString *LTBDumpText(UIWindow *w) {
    UIWindowScene *scene = w.windowScene;
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"LiquidTube layout dump, iOS %@, idiom %ld, scale %.0f, build %@\n", UIDevice.currentDevice.systemVersion,
                      (long)UIDevice.currentDevice.userInterfaceIdiom, w.traitCollection.displayScale,
                      NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"]];
    [out appendFormat:@"screen %@ orientation %ld designCompat %@\n", NSStringFromCGRect(scene.screen.bounds),
                      (long)scene.interfaceOrientation, NSBundle.mainBundle.infoDictionary[@"UIDesignRequiresCompatibility"]];
    [out appendFormat:@"window %@ safeArea %@ sizeClass h%ld v%ld\n", NSStringFromCGRect(w.bounds),
                      NSStringFromUIEdgeInsets(w.safeAreaInsets), (long)w.traitCollection.horizontalSizeClass,
                      (long)w.traitCollection.verticalSizeClass];
    [out appendFormat:@"statusBar %@%@\n", NSStringFromCGRect(scene.statusBarManager.statusBarFrame),
                      scene.statusBarManager.isStatusBarHidden ? @" hidden" : @""];
    [out appendFormat:@"filters: %@\n\n", LTBFilterSummary()];
    [out appendString:@"== LiquidTube's log (seconds before this copy)\n"];
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    for (NSArray *entry in LTBLogLines())
        [out appendFormat:@"%7.2f  %@\n", now - [entry.firstObject doubleValue], entry.lastObject];
    [out appendString:@"\n== layout views (window coordinates)\n"];
    NSInteger found = 0;
    LTBFindLayoutViews(w, w, out, &found);
    [out appendString:@"\n== view controllers\n"];
    if (w.rootViewController) LTBDumpViewController(w.rootViewController, 0, out);
    [out appendString:@"\n== views\n"];
    NSInteger lines = 0;
    LTBDumpView(w, 0, out, &lines);
    return out;
}

// Dumps as files too: Documents/LiquidTube/dumps/<launch>/NNN-reason.txt in the app's own container,
// which a Mac reads over USB (scripts/pull_dumps.sh): no pasting, no tunnel. One folder per launch, named
// by when it started, the five newest kept (iOS relaunches the app whenever it likes, and a walk through
// the screens was lost when each launch emptied the lot); at most 120 dumps a launch. Off with
// `liquidtube_dump_files` set to NO.
static NSURL *LTBDumpDirectory(void) {
    static NSURL *directory;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *documents = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
        NSURL *root = [[documents URLByAppendingPathComponent:@"LiquidTube" isDirectory:YES]
                       URLByAppendingPathComponent:@"dumps" isDirectory:YES];
        if (!root) return;
        NSMutableArray<NSString *> *launches = [NSMutableArray array];
        for (NSString *name in [fm contentsOfDirectoryAtPath:root.path error:nil] ?: @[]) {
            BOOL isDirectory = NO;
            NSString *path = [root.path stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory) [launches addObject:name];
            else [fm removeItemAtPath:path error:nil];   // loose files from before there were folders
        }
        [launches sortUsingSelector:@selector(compare:)];
        while (launches.count > 4) {
            [fm removeItemAtPath:[root.path stringByAppendingPathComponent:launches.firstObject] error:nil];
            [launches removeObjectAtIndex:0];
        }
        NSDateFormatter *stamp = [NSDateFormatter new];
        stamp.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        stamp.dateFormat = @"yyyyMMdd-HHmmss";
        NSURL *d = [root URLByAppendingPathComponent:[stamp stringFromDate:NSDate.date] isDirectory:YES];
        if ([fm createDirectoryAtURL:d withIntermediateDirectories:YES attributes:nil error:nil]) directory = d;
    });
    return directory;
}

static void LTBWriteDump(NSString *reason, NSString *text) {
    static NSUInteger written;
    if (!text.length || written >= 120 || !LTBOn(LTBKeyDumpFiles)) return;
    NSURL *directory = LTBDumpDirectory();
    if (!directory) return;
    NSString *name = [NSString stringWithFormat:@"%03lu-%@.txt", (unsigned long)written++, reason];
    [text writeToURL:[directory URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

@interface LTBDumper : NSObject
+ (instancetype)shared;
- (void)pressed:(UILongPressGestureRecognizer *)g;
@end

@implementation LTBDumper
+ (instancetype)shared {
    static LTBDumper *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [LTBDumper new]; });
    return d;
}

- (void)pressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIWindow *w = (UIWindow *)g.view;
    NSString *out = LTBDumpText(w);
    UIPasteboard.generalPasteboard.string = out;
    LTBWriteDump(@"manual", out);

    UIViewController *top = w.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Layout copied"
                                                               message:@"Paste it to Claude."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:a animated:YES completion:nil];
}
@end

static const void *kLTBDumpGesture = &kLTBDumpGesture;

static void LTBAttachDumpGesture(UIWindow *w) {
    if (!w || objc_getAssociatedObject(w, kLTBDumpGesture)) return;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:[LTBDumper shared]
                                                                                    action:@selector(pressed:)];
    g.numberOfTouchesRequired = 4;   // not 3: the Duo reserves 3-finger gestures for system copy/paste
    g.minimumPressDuration = 1.0;
    g.cancelsTouchesInView = NO;
    [w addGestureRecognizer:g];
    objc_setAssociatedObject(w, kLTBDumpGesture, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Every window of every connected scene, and the key one (or the first foreground one's first window).
static UIWindow *LTBEachWindow(void (^body)(UIWindow *)) {
    UIWindow *key = nil, *first = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *win in ((UIWindowScene *)sc).windows) {
            if (body) body(win);
            if (win.isKeyWindow) key = win;
            if (!first && sc.activationState == UISceneActivationStateForegroundActive) first = win;
        }
    }
    return key ?: first;
}

#ifdef LTB_DUMP_URL
#import <Network/Network.h>

// Diagnostic builds only: the dump also goes to Giovanni's Mac mini (scripts/dump_receiver.sh), at most 60
// a launch. Sent over Network.framework, not NSURLSession (kept from LiquidTok, where the app's own
// network stack swallowed the reports).
static void LTBPost(NSString *reason, NSData *body) {
    static dispatch_queue_t queue;
    static NSURL *url;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("liquidtube.dump", DISPATCH_QUEUE_SERIAL);
        url = [NSURL URLWithString:@LTB_DUMP_URL];
    });
    if (!url.host.length || !body) return;
    NSMutableData *request = [[[NSString stringWithFormat:@"POST %@ HTTP/1.1\r\nHost: %@\r\nContent-Type: text/plain; charset=utf-8\r\n"
                                                          @"X-LT-Reason: %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                                url.path, url.host, reason, (unsigned long)body.length]
                               dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [request appendData:body];
    nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DEFAULT_CONFIGURATION,
                                                             NW_PARAMETERS_DEFAULT_CONFIGURATION);
    __block nw_connection_t connection = nw_connection_create(nw_endpoint_create_host(url.host.UTF8String, "443"), params);
    nw_connection_set_queue(connection, queue);
    // The handler holds the connection until it's cancelled, then lets go.
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_ready) {
            dispatch_data_t data = dispatch_data_create(request.bytes, request.length, queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
            nw_connection_send(connection, data, NW_CONNECTION_FINAL_MESSAGE_CONTEXT, true, ^(nw_error_t sendError) {
                nw_connection_receive(connection, 1, 4096, ^(dispatch_data_t content, nw_content_context_t context,
                                                             bool complete, nw_error_t receiveError) {
                    nw_connection_cancel(connection);
                });
            });
        } else if (state == nw_connection_state_failed) {
            nw_connection_cancel(connection);
        } else if (state == nw_connection_state_cancelled) {
            connection = nil;
        }
    });
    nw_connection_start(connection);
}

#endif

// What's on screen as one line: the window's size and size classes, then the view controllers whose views
// are in the window, four levels down, and anything presented. When it changes, the screen changed.
static void LTBShapeOf(UIViewController *vc, int depth, NSMutableString *shape) {
    if (!vc || depth > 4) return;
    [shape appendFormat:@">%@", NSStringFromClass(vc.class)];
    NSUInteger listed = 0;
    for (UIViewController *child in vc.childViewControllers) {
        if (!child.viewIfLoaded.window) continue;
        if (listed++ >= 12) break;
        [shape appendString:@"("];
        LTBShapeOf(child, depth + 1, shape);
        [shape appendString:@")"];
    }
    UIViewController *presented = vc.presentedViewController;
    if (presented && presented.presentingViewController == vc) {
        [shape appendString:@"^"];
        LTBShapeOf(presented, depth + 1, shape);
    }
}

// The first view of a class, near the top of the tree (the header and the bars are; cells aren't gone into).
static UIView *LTBFirstView(UIView *v, Class cls, NSInteger depth) {
    if (!v || depth > 14) return nil;
    if ([v isKindOfClass:cls]) return v;
    if ([v isKindOfClass:UICollectionViewCell.class] || [v isKindOfClass:UITableViewCell.class]) return nil;
    for (UIView *sub in v.subviews) {
        UIView *found = LTBFirstView(sub, cls, depth + 1);
        if (found) return found;
    }
    return nil;
}

static NSString *LTBShape(UIWindow *w) {
    NSMutableString *shape = [NSMutableString stringWithFormat:@"%@ h%ld v%ld ", NSStringFromCGRect(w.bounds),
                              (long)w.traitCollection.horizontalSizeClass, (long)w.traitCollection.verticalSizeClass];
    LTBShapeOf(w.rootViewController, 0, shape);
    // The header and the bar slide away as the feed scrolls and back at its top, with no screen changing:
    // where they are (to the nearest 24pt) is part of the shape, so both states get a dump.
    for (NSString *name in @[@"YTHeaderView", @"YTFloatingPivotBarView", @"YTPivotBarView", @"YTPlayerView"]) {
        Class cls = objc_getClass(name.UTF8String);
        UIView *v = cls ? LTBFirstView(w, cls, 0) : nil;
        if (!v) continue;
        CGRect f = [v convertRect:v.bounds toView:w];
        [shape appendFormat:@" %@@%ld,%ld,%ldx%ld", name, lround(f.origin.x / 24), lround(f.origin.y / 24),
                            lround(f.size.width / 24), lround(f.size.height / 24)];
    }
    return shape;
}

// The dump, whenever the window's shape or the screen on top changes (launch, fold/unfold, rotation,
// another tab, a video opened): to a file every time, and on a diagnostic build to the Mac mini too. At
// most one every 4s. Started from the tweak's constructor and app activation as well as -becomeKeyWindow,
// in case the app's window never reaches it.
static void LTBStartAutoDump(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#ifdef LTB_DUMP_URL
        NSDictionary *info = NSBundle.mainBundle.infoDictionary;
        LTBPost(@"hello", [[NSString stringWithFormat:@"hello: LiquidTube diagnostic build %@, iOS %@, designCompat %@\n",
                            info[@"CFBundleVersion"], UIDevice.currentDevice.systemVersion,
                            info[@"UIDesignRequiresCompatibility"]] dataUsingEncoding:NSUTF8StringEncoding]);
#endif
        static NSString *last;
        static int dumped;
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                                  (uint64_t)(4 * NSEC_PER_SEC), (uint64_t)NSEC_PER_SEC);
        dispatch_source_set_event_handler(t, ^{
            if (dumped >= 120 || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            UIWindow *w = LTBEachWindow(^(UIWindow *win) { LTBAttachDumpGesture(win); });
            if (!w) return;
            NSString *shape = LTBShape(w);
            if ([shape isEqualToString:last]) return;
            NSString *reason = last ? @"change" : @"launch";
            last = shape;
            dumped++;
            NSString *text = [NSString stringWithFormat:@"shape %@\n%@", shape, LTBDumpText(w)];
            LTBWriteDump(reason, text);
#ifdef LTB_DUMP_URL
            if (dumped <= 60) LTBPost(reason, [text dataUsingEncoding:NSUTF8StringEncoding]);
#endif
        });
        dispatch_resume(t);
        objc_setAssociatedObject(UIApplication.sharedApplication, &once, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

%hook UIWindow
- (void)becomeKeyWindow {
    %orig;
    LTBAttachDumpGesture(self);
}
%end

%ctor {
    %init;
    // Also attach from app activation, in case the app's window never reaches -becomeKeyWindow.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        LTBEachWindow(^(UIWindow *win) { LTBAttachDumpGesture(win); });
        LTBStartAutoDump();
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ LTBStartAutoDump(); });
}
