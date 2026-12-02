#import "LiquidTube.h"

// The watch page's actions (like, dislike, share and the rest) in the strip beside the Duo's status bar,
// where the tabs sit on the other pages: the first of the Watch screen list.
//
// Measured unfolded on its side (951x669): the page is YTWatchViewController's YTWatchSingleItemView, the
// player 563x317 at its top left, the video's details in a YTAsyncCollectionView under it, the related
// list in a column on the right that runs on under the strip, and YouTube's tab bar slid off the right
// edge, so the strip is empty. The actions are Texture views in the details' second cell:
// id.video.non_scrollable_action_bar, 205x48, holding id.video.like.button, id.video.dislike.button,
// id.video.share.button and two id.elements.button.
//
// Ours is a glass rail in the strip, one button per action in YouTube's order, each tapping YouTube's own
// (so the count, the animation and the sign-in prompt are YouTube's). YouTube's row goes clear while ours
// stands in for it. Only with the strip, and only while that row is on screen: scrolled away, or in
// fullscreen, ours goes too. How a tap got through, and what each button calls itself, go in the log.

static const CGFloat LTBWatchGlassWidth = 52;
static const CGFloat LTBWatchRow = 48;
static const CGFloat LTBWatchPad = 4;
static const CGFloat LTBWatchStripInset = 8;     // the rails sit 8pt left of the strip's centre, as YouTube's bar does

static NSString *const LTBActionBarID = @"id.video.non_scrollable_action_bar";

static const void *kLTBWatchRail = &kLTBWatchRail;
static const void *kLTBWatchTimer = &kLTBWatchTimer;
static const void *kLTBWatchCleared = &kLTBWatchCleared;

static UIView *LTBWatchFind(UIView *v, NSString *identifier, NSInteger depth) {
    if (!v || depth > 40 || v.hidden) return nil;
    if ([v.accessibilityIdentifier isEqualToString:identifier]) return v;
    for (UIView *s in v.subviews) {
        UIView *found = LTBWatchFind(s, identifier, depth + 1);
        if (found) return found;
    }
    return nil;
}

// The Texture node behind a view, which is where its label and its tap are.
static id LTBNodeOf(UIView *v) {
    SEL sel = NSSelectorFromString(@"asyncdisplaykit_node");
    return LTBReturns(v, sel) == '@' ? ((id (*)(id, SEL))objc_msgSend)(v, sel) : nil;
}

static NSString *LTBActionLabel(UIView *v) {
    NSString *label = v.accessibilityLabel;
    if (!label.length) {
        id node = LTBNodeOf(v);
        label = LTBObj(node, @"accessibilityLabel");
    }
    if (![label isKindOfClass:NSString.class]) return @"";
    return label;
}

// The buttons of the row: the deepest views carrying an identifier, left to right.
static void LTBCollectActions(UIView *v, NSMutableArray<UIView *> *out, NSInteger depth) {
    if (depth > 8) return;
    for (UIView *s in v.subviews) {
        if (s.hidden || CGRectIsEmpty(s.bounds)) continue;
        if (s.accessibilityIdentifier.length) [out addObject:s];
        else LTBCollectActions(s, out, depth + 1);
    }
}

static NSString *LTBActionSymbol(UIView *action, NSString *label) {
    NSString *identifier = action.accessibilityIdentifier ?: @"";
    if ([identifier isEqualToString:@"id.video.like.button"]) return @"hand.thumbsup";
    if ([identifier isEqualToString:@"id.video.dislike.button"]) return @"hand.thumbsdown";
    if ([identifier isEqualToString:@"id.video.share.button"]) return @"arrowshape.turn.up.right";
    NSDictionary<NSString *, NSString *> *byWord = @{ @"save": @"bookmark", @"download": @"arrow.down.to.line", @"clip": @"scissors",
                                                      @"remix": @"wand.and.stars", @"thanks": @"heart", @"ask": @"sparkles",
                                                      @"report": @"flag", @"more": @"ellipsis" };
    NSString *lower = label.lowercaseString;
    for (NSString *word in byWord) if ([lower rangeOfString:word].location != NSNotFound) return byWord[word];
    return @"ellipsis";
}

// YouTube's own tap on one of its actions: what VoiceOver's double tap does, on the node or the view, and
// failing that the node's touch-up-inside (ASControlNodeEventTouchUpInside, 1 << 4).
static void LTBActivate(UIView *action) {
    id node = LTBNodeOf(action);
    NSString *how = @"nothing took it";
    if ([node respondsToSelector:@selector(accessibilityActivate)] && [node accessibilityActivate]) how = @"node activate";
    else if ([action accessibilityActivate]) how = @"view activate";
    else {
        SEL send = NSSelectorFromString(@"sendActionsForControlEvents:withEvent:");
        if ([node respondsToSelector:send]) {
            ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(node, send, (NSUInteger)1 << 4, nil);
            how = @"node touch-up";
        }
    }
    LTBLog(@"watch: tap on %@ (%@): %@", action.accessibilityIdentifier, NSStringFromClass([node class]), how);
}

@interface LTBWatchRail : UIView
- (void)setActions:(NSArray<UIView *> *)actions;
@end

@implementation LTBWatchRail {
    UIVisualEffectView *_glass;
    NSMutableArray<UIButton *> *_buttons;
    NSHashTable<UIView *> *_targets;
    NSArray<NSString *> *_shown;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        UIVisualEffect *effect;
        if (@available(iOS 26, *)) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
            glass.interactive = YES;
            effect = glass;
        } else {
            effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
        }
        _glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        _glass.layer.cornerCurve = kCACornerCurveContinuous;
        _glass.clipsToBounds = YES;
        [self addSubview:_glass];
        _buttons = [NSMutableArray array];
    }
    return self;
}

- (void)setActions:(NSArray<UIView *> *)actions {
    _targets = [NSHashTable weakObjectsHashTable];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    while (_buttons.count > actions.count) { [_buttons.lastObject removeFromSuperview]; [_buttons removeLastObject]; }
    while (_buttons.count < actions.count) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:b];
        [_buttons addObject:b];
    }
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium];
    for (NSUInteger i = 0; i < actions.count; i++) {
        UIView *action = actions[i];
        [_targets addObject:action];
        NSString *label = LTBActionLabel(action);
        NSString *symbol = LTBActionSymbol(action, label);
        BOOL on = (action.accessibilityTraits & UIAccessibilityTraitSelected) != 0 || LTBBool(LTBNodeOf(action), @"isSelected");
        UIImage *image = on ? [UIImage systemImageNamed:[symbol stringByAppendingString:@".fill"] withConfiguration:c] : nil;
        image = image ?: [UIImage systemImageNamed:symbol withConfiguration:c];
        UIButton *b = _buttons[i];
        b.tag = (NSInteger)i;
        [b setImage:[image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
        b.tintColor = UIColor.labelColor;
        b.accessibilityLabel = label.length ? label : action.accessibilityIdentifier;
        objc_setAssociatedObject(b, kLTBWatchRail, action, OBJC_ASSOCIATION_ASSIGN);
        [names addObject:[NSString stringWithFormat:@"%@ \"%@\"%@", action.accessibilityIdentifier,
                          [label substringToIndex:MIN(label.length, (NSUInteger)24)], on ? @" on" : @""]];
    }
    if (![names isEqualToArray:_shown]) {
        _shown = [names copy];
        LTBLog(@"watch: actions %@", [names componentsJoinedByString:@", "]);
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _glass.frame = self.bounds;
    _glass.layer.cornerRadius = self.bounds.size.width / 2;
    NSUInteger n = _buttons.count;
    if (!n) return;
    CGFloat w = self.bounds.size.width - 2 * LTBWatchPad, h = (self.bounds.size.height - 2 * LTBWatchPad) / n;
    for (NSUInteger i = 0; i < n; i++) _buttons[i].frame = CGRectMake(LTBWatchPad, LTBWatchPad + i * h, w, h);
}

- (void)tapped:(UIButton *)b {
    UIView *action = nil;
    for (UIView *candidate in _targets) if (candidate == objc_getAssociatedObject(b, kLTBWatchRail)) action = candidate;
    if (action.window) LTBActivate(action);
}
@end

// The stop for runaway layout (see Header.x): more than 300 syncs in a second and the row is YouTube's again.
static BOOL LTBWatchRanAway(void) {
    static CFAbsoluteTime windowStart;
    static NSUInteger calls;
    static BOOL stopped;
    if (stopped) return YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - windowStart > 1) { windowStart = now; calls = 0; }
    if (++calls > 300) {
        stopped = YES;
        LTBLog(@"watch: stopped, synced %lu times in a second", (unsigned long)calls);
    }
    return stopped;
}

static void LTBSyncWatch(UIView *page) {
    UIWindow *w = page.window;
    LTBWatchRail *rail = objc_getAssociatedObject(page, kLTBWatchRail);
    UIView *cleared = objc_getAssociatedObject(page, kLTBWatchCleared);
    UIEdgeInsets safe = w.safeAreaInsets;
    CGFloat strip = (w && safe.right >= 40 && safe.left < 20) ? safe.right : 0;
    UIView *bar = (w && strip > 0 && LTBOn(LTBKeyWatchActions) && !LTBWatchRanAway()) ? LTBWatchFind(page, LTBActionBarID, 0) : nil;
    NSMutableArray<UIView *> *actions = [NSMutableArray array];
    if (bar.window) LTBCollectActions(bar, actions, 0);
    if (!actions.count) {
        // No strip, the row scrolled away, or fullscreen: YouTube's own row again, ours away.
        if (cleared) { cleared.alpha = 1; objc_setAssociatedObject(page, kLTBWatchCleared, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        rail.hidden = YES;
        return;
    }
    [actions sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = [a convertRect:a.bounds toView:bar].origin.x, bx = [b convertRect:b.bounds toView:bar].origin.x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    if (!rail) {
        rail = [[LTBWatchRail alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(page, kLTBWatchRail, rail, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (rail.superview != page) {
        [page addSubview:rail];
        rail.layer.zPosition = 10;   // over the page; never re-ordered from a layout pass (see Header.x)
    }
    rail.hidden = NO;
    [rail setActions:actions];
    if (cleared != bar) {
        cleared.alpha = 1;
        objc_setAssociatedObject(page, kLTBWatchCleared, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (bar.alpha != 0) bar.alpha = 0;

    // In the strip, on the tab rail's line and with its foot: 8pt left of the strip's centre, down to the
    // bottom safe area.
    CGRect bounds = [w convertRect:w.bounds toView:page];
    CGFloat height = actions.count * LTBWatchRow + 2 * LTBWatchPad;
    CGFloat mid = CGRectGetMaxX(bounds) - strip / 2 - LTBWatchStripInset;
    CGRect frame = CGRectIntegral(CGRectMake(mid - LTBWatchGlassWidth / 2, CGRectGetMaxY(bounds) - MAX(safe.bottom, 16) - height,
                                             LTBWatchGlassWidth, height));
    if (!CGRectEqualToRect(rail.frame, frame)) {
        rail.frame = frame;
        LTBLog(@"watch: rail %@ (%lu actions), YouTube's row %@", NSStringFromCGRect(frame), (unsigned long)actions.count,
               NSStringFromCGRect([bar convertRect:bar.bounds toView:page]));
    }
}

%group WatchActions
%hook YTWatchSingleItemView
- (void)layoutSubviews {
    %orig;
    LTBSyncWatch((UIView *)self);
}

// The details load, scroll and re-lay themselves out without the page laying out: while it's on screen,
// twice a second is enough to keep up.
- (void)didMoveToWindow {
    %orig;
    UIView *page = (UIView *)self;
    NSTimer *timer = objc_getAssociatedObject(page, kLTBWatchTimer);
    if (!page.window) {
        [timer invalidate];
        objc_setAssociatedObject(page, kLTBWatchTimer, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (timer) return;
    __weak UIView *weakPage = page;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        UIView *strong = weakPage;
        if (strong.window) LTBSyncWatch(strong); else [t invalidate];
    }];
    objc_setAssociatedObject(page, kLTBWatchTimer, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyWatchActions: @YES }];
    if (objc_getClass("YTWatchSingleItemView")) %init(WatchActions);
}
