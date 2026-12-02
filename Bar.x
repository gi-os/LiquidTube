#import "LiquidTube.h"

// The strip beside the Duo's status bar, from the Home tab list: a system-style Liquid Glass tab rail in
// place of YouTube's own floating bar, with Subscriptions as a tab of its own and no Shorts or Create; the
// header's buttons (messages, notifications) as a glass toolbar under the status bar; and search as a
// round button under the rail.
//
// Measured (dumps of 21.46.3 on the Duo, 1 Dec 2026): the strip is the window's right safe area, 84pt,
// folded (466x678) and unfolded on its side (951x669). YouTube's bar there is YTFloatingPivotBarView, the
// view of YTPivotBarViewController: 52x208, 8pt left of the strip's centre, its foot on the bottom safe
// area (34pt), holding a blur, a 44pt selection lozenge and one 52pt YTPivotBarItemView per tab (Home,
// Shorts, Create, You). It slides off the right edge while a video is open. The header's buttons are
// YTQTMButtons in YTRightNavigationButtons (search: id.ui.navigation.search.button); the section tabs under
// the logo are YTTabButtons (Subs: id.ui.tab.ATTRIBUTE_FILTER_TYPE_BROWSE_FEED_SUBSCRIPTIONS.button).
//
// Ours is one view inside YouTube's bar, over it, so it shows, hides and slides with it. Everything in it
// is drawn from YouTube's own controls and taps them: nothing navigates by itself. YouTube's subviews go
// clear but still lay out. Only where the bar is vertical (the strip); other poses keep YouTube's bar.

static const CGFloat LTBGlassWidth = 52;      // YouTube's bar's width, and the system rail's
static const CGFloat LTBRow = 48;
static const CGFloat LTBPad = 4;
static const CGFloat LTBCircle = 44;          // search
static const CGFloat LTBGap = 8;
static const CGFloat LTBToolRow = 44;
static const CGFloat LTBBottomHeight = 56;    // the labeled bar along the bottom, upright
static const CGFloat LTBBottomTab = 84;
static const CGFloat LTBBottomCircle = 48;
// Where the toolbar starts, under the status bar's column in the strip. Unfolded the column is the clock
// and Wi-Fi; on the cover screen the camera sits above them and pushes them down, and at 150 the toolbar ran
// into the Wi-Fi. Both are read off the reference design's frames (135 and 186), not off the device: the
// status bar reports itself as a 2pt line there.
static const CGFloat LTBStatusBottomUnfolded = 138;
static const CGFloat LTBStatusBottomFolded = 188;
static const CGFloat LTBDuoWindow = 600;      // wider than the cover screen: unfolded

static NSString *const LTBSubsTabID = @"id.ui.tab.ATTRIBUTE_FILTER_TYPE_BROWSE_FEED_SUBSCRIPTIONS.button";
static NSString *const LTBHomeTabID = @"id.ui.tab.FEwhat_to_watch.button";
static NSString *const LTBSearchID = @"id.ui.navigation.search.button";

static const void *kLTBBar = &kLTBBar;
static const void *kLTBHidden = &kLTBHidden;
static const void *kLTBSyncQueued = &kLTBSyncQueued;
static const void *kLTBMoved = &kLTBMoved;

static __weak UIView *sBar;   // YouTube's bar, the one in the window
static NSHashTable<UIView *> *sMovedButtons;   // header button rows whose drawing moved into our toolbar

static CGFloat LTBSideStrip(UIWindow *w) {
    if (!w) return 0;
    UIEdgeInsets safe = w.safeAreaInsets;
    return (safe.right >= 40 && safe.left < 20) ? safe.right : 0;
}

static UIVisualEffectView *LTBGlassView(void) {
    UIVisualEffect *effect;
    if (@available(iOS 26, *)) {
        UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        glass.interactive = YES;
        effect = glass;
    } else {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:effect];
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    return v;
}

// MARK: - Finding YouTube's controls

static void LTBCollect(UIView *v, Class cls, NSMutableArray<UIView *> *out, NSInteger depth) {
    if (!v || depth > 40) return;
    if ([v isKindOfClass:cls]) { [out addObject:v]; return; }
    for (UIView *s in v.subviews) LTBCollect(s, cls, out, depth + 1);
}

// The first view with this accessibility identifier, topmost first, skipping what's hidden. A view we made
// clear ourselves (kLTBMoved) still counts: it's only its drawing that moved.
static UIView *LTBFindID(UIView *v, NSString *identifier, NSInteger depth) {
    if (!v || depth > 45 || v.hidden) return nil;
    if (v.alpha < 0.01 && !objc_getAssociatedObject(v, kLTBMoved)) return nil;
    if ([v.accessibilityIdentifier isEqualToString:identifier]) return v;
    for (UIView *s in v.subviews.reverseObjectEnumerator) {
        UIView *found = LTBFindID(s, identifier, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void LTBTap(UIView *v) {
    if ([v isKindOfClass:UIControl.class]) [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
    else [v accessibilityActivate];
}

static BOOL LTBIsSelected(UIView *v) {
    if (!v) return NO;
    if ([v isKindOfClass:UIControl.class] && ((UIControl *)v).selected) return YES;
    return (v.accessibilityTraits & UIAccessibilityTraitSelected) != 0;
}

static UIImage *LTBImageIn(UIView *v) {
    for (UIView *s in v.subviews)
        if ([s isKindOfClass:UIImageView.class] && !s.hidden && ((UIImageView *)s).image) return ((UIImageView *)s).image;
    return nil;
}

// The header buttons of the page on top: the topmost YTRightNavigationButtons in the window.
static UIView *LTBTopRightButtons(UIView *v, Class cls, NSInteger depth) {
    if (!v || !cls || depth > 45 || v.hidden) return nil;
    if ([v isKindOfClass:cls]) return v.window ? v : nil;
    for (UIView *s in v.subviews.reverseObjectEnumerator) {
        UIView *found = LTBTopRightButtons(s, cls, depth + 1);
        if (found) return found;
    }
    return nil;
}

// MARK: - A glass pill of buttons, one above the other

@interface LTBItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) BOOL selected, original;     // original: the picture as it is (an avatar), not tinted
@property (nonatomic, copy) void (^action)(void);
@end

@implementation LTBItem
@end

static LTBItem *LTBMakeItem(NSString *title, UIImage *image, BOOL selected, void (^action)(void)) {
    LTBItem *item = [LTBItem new];
    item.title = title;
    item.image = image;
    item.selected = selected;
    item.action = action;
    return item;
}

static UIImage *LTBSymbol(NSString *name, BOOL selected, CGFloat size) {
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium];
    UIImage *image = selected ? [UIImage systemImageNamed:[name stringByAppendingString:@".fill"] withConfiguration:c] : nil;
    return image ?: [UIImage systemImageNamed:name withConfiguration:c];
}

@interface LTBPill : UIView
@property (nonatomic) CGFloat row;
@property (nonatomic) BOOL showsSelection;
@property (nonatomic) BOOL horizontal;   // side by side, each with its name under it
- (void)setItems:(NSArray<LTBItem *> *)items;
- (CGFloat)fittingHeight;
- (CGFloat)fittingWidth;
@end

@implementation LTBPill {
    UIVisualEffectView *_glass;
    UIView *_lozenge;
    NSMutableArray<UIButton *> *_buttons;
    NSArray<LTBItem *> *_items;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _row = LTBRow;
        _buttons = [NSMutableArray array];
        _glass = LTBGlassView();
        [self addSubview:_glass];
        // The selected tab sits on a lighter lozenge inside the glass, as in the system's tab bar.
        _lozenge = [[UIView alloc] initWithFrame:CGRectZero];
        _lozenge.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.12];
        _lozenge.layer.cornerCurve = kCACornerCurveContinuous;
        _lozenge.userInteractionEnabled = NO;
        _lozenge.hidden = YES;
        [_glass.contentView addSubview:_lozenge];
    }
    return self;
}

- (CGFloat)fittingHeight {
    if (_items.count == 1 && self.row <= LTBCircle) return LTBCircle;   // a lone button is a circle
    return _items.count * self.row + 2 * LTBPad;
}

- (CGFloat)fittingWidth {
    return _items.count * LTBBottomTab + 2 * LTBPad;
}

- (void)setItems:(NSArray<LTBItem *> *)items {
    _items = [items copy];
    while (_buttons.count > items.count) { [_buttons.lastObject removeFromSuperview]; [_buttons removeLastObject]; }
    while (_buttons.count < items.count) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.imageView.contentMode = UIViewContentModeScaleAspectFit;
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:b];
        [_buttons addObject:b];
    }
    for (NSUInteger i = 0; i < items.count; i++) {
        LTBItem *item = items[i];
        UIButton *b = _buttons[i];
        b.tag = (NSInteger)i;
        UIImage *image = [item.image imageWithRenderingMode:item.original ? UIImageRenderingModeAlwaysOriginal
                                                                          : UIImageRenderingModeAlwaysTemplate];
        UIColor *colour = (item.selected || !self.showsSelection) ? UIColor.labelColor : UIColor.secondaryLabelColor;
        if (self.horizontal && item.title.length) {
            UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
            c.image = image;
            c.imagePlacement = NSDirectionalRectEdgeTop;
            c.imagePadding = 3;
            c.contentInsets = NSDirectionalEdgeInsetsZero;
            c.baseForegroundColor = colour;
            c.background.backgroundColor = UIColor.clearColor;
            UIFont *font = [UIFont systemFontOfSize:10 weight:item.selected ? UIFontWeightSemibold : UIFontWeightMedium];
            c.attributedTitle = [[NSAttributedString alloc] initWithString:item.title
                                                                attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: colour }];
            c.titleLineBreakMode = NSLineBreakByTruncatingTail;
            b.configuration = c;
        } else {
            b.configuration = nil;
            [b setImage:image forState:UIControlStateNormal];
        }
        b.tintColor = colour;
        b.accessibilityLabel = item.title;
        b.accessibilityTraits = UIAccessibilityTraitButton | (item.selected ? UIAccessibilityTraitSelected : 0);
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _glass.frame = self.bounds;
    _glass.layer.cornerRadius = MIN(self.bounds.size.width, self.bounds.size.height) / 2;
    NSUInteger n = _buttons.count;
    _lozenge.hidden = YES;
    if (!n) return;
    BOOL circle = n == 1 && fabs(self.bounds.size.width - self.bounds.size.height) < 1;
    CGFloat pad = circle ? 0 : LTBPad;
    CGFloat w = self.bounds.size.width - 2 * pad, h = self.bounds.size.height - 2 * pad;
    if (self.horizontal) w /= n; else h /= n;
    for (NSUInteger i = 0; i < n; i++) {
        CGRect f = self.horizontal ? CGRectMake(pad + i * w, pad, w, h) : CGRectMake(pad, pad + i * h, w, h);
        _buttons[i].frame = f;
        if (self.showsSelection && i < _items.count && _items[i].selected) {
            _lozenge.hidden = NO;
            _lozenge.frame = self.horizontal ? f : CGRectInset(f, 0, (h - MIN(w, h)) / 2);
            _lozenge.layer.cornerRadius = MIN(w, h) / 2;
        }
    }
}

- (void)tapped:(UIButton *)b {
    if (b.tag < 0 || (NSUInteger)b.tag >= _items.count) return;
    void (^action)(void) = _items[(NSUInteger)b.tag].action;
    if (action) action();
}
@end

// MARK: - The strip: toolbar, rail, search

@interface LTBStrip : UIView
@property (nonatomic, readonly) LTBPill *toolbar, *rail, *search;
@end

@implementation LTBStrip
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _toolbar = [[LTBPill alloc] initWithFrame:CGRectZero];
        _toolbar.row = LTBToolRow;
        _rail = [[LTBPill alloc] initWithFrame:CGRectZero];
        _rail.showsSelection = YES;
        _search = [[LTBPill alloc] initWithFrame:CGRectZero];
        _search.row = LTBCircle;
        for (UIView *v in @[_toolbar, _rail, _search]) [self addSubview:v];
    }
    return self;
}

// The toolbar sits far above YouTube's bar, outside this view's bounds: touches reach it all the same.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *v in self.subviews)
        if (!v.hidden && CGRectContainsPoint(v.frame, point)) return YES;
    return NO;
}
@end

static void LTBQueueSync(void);

static void LTBRestoreBar(UIView *bar) {
    LTBStrip *mine = objc_getAssociatedObject(bar, kLTBBar);
    NSHashTable<UIView *> *hidden = objc_getAssociatedObject(bar, kLTBHidden);
    if (!mine && !hidden.count) return;
    [mine removeFromSuperview];
    for (UIView *v in hidden) v.alpha = 1;
    objc_setAssociatedObject(bar, kLTBBar, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, kLTBHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The header's buttons draw themselves again: where our toolbar isn't there to stand in for them.
static void LTBRestoreHeaderButtons(void) {
    for (UIView *v in sMovedButtons.allObjects) {
        v.alpha = 1;
        objc_setAssociatedObject(v, kLTBMoved, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [sMovedButtons removeAllObjects];
}

// Subscriptions is the "Subs" section tab of the Home page: go Home first if another tab is up, then tap
// it once it's on screen (the page comes up a moment after the tab is chosen).
static void LTBOpenSubscriptions(UIView *homeItem, int attempt) {
    UIWindow *w = sBar.window;
    UIView *subs = LTBFindID(w, LTBSubsTabID, 0);
    if (subs) { LTBTap(subs); LTBQueueSync(); return; }
    if (attempt == 0 && homeItem) {
        SEL doTap = NSSelectorFromString(@"doTap");
        if (LTBReturns(homeItem, doTap) == 'v') ((void (*)(id, SEL))objc_msgSend)(homeItem, doTap);
    }
    if (attempt >= 14) { LTBLog(@"bar: the Subs section tab never appeared"); return; }
    __weak UIView *weakHome = homeItem;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LTBOpenSubscriptions(weakHome, attempt + 1);
    });
}

// The stop for runaway layout (see Header.x): more than 300 syncs in a second and the bar is left to YouTube.
static BOOL LTBBarRanAway(void) {
    static CFAbsoluteTime windowStart;
    static NSUInteger calls;
    static BOOL stopped;
    if (stopped) return YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - windowStart > 1) { windowStart = now; calls = 0; }
    if (++calls > 300) {
        stopped = YES;
        LTBLog(@"bar: stopped, synced %lu times in a second", (unsigned long)calls);
    }
    return stopped;
}

static void LTBSyncBar(UIView *bar) {
    UIWindow *w = bar.window;
    if (!w) return;
    if (LTBBarRanAway()) { LTBRestoreBar(bar); LTBRestoreHeaderButtons(); return; }
    sBar = bar;
    Class itemClass = objc_getClass("YTPivotBarItemView");
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    if (itemClass) for (UIView *s in bar.subviews) if (s != objc_getAssociatedObject(bar, kLTBBar)) LTBCollect(s, itemClass, found, 0);

    // YouTube's tabs, in its order, and where they sit in its bar.
    NSMutableDictionary<NSString *, UIView *> *byID = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    CGRect anchor = CGRectNull;
    for (UIView *item in found) {
        if (item.hidden || CGRectIsEmpty(item.bounds)) continue;
        NSString *identifier = LTBObj(item, @"pivotIdentifier");
        if (![identifier isKindOfClass:NSString.class] || !identifier.length || byID[identifier]) continue;
        byID[identifier] = item;
        [order addObject:identifier];
        anchor = CGRectUnion(anchor, [item convertRect:item.bounds toView:bar]);
    }
    BOOL vertical = !CGRectIsNull(anchor) && anchor.size.height > anchor.size.width * 1.5;
    // Two poses get ours: the strip (a rail, the toolbar above it), and the Duo unfolded and upright,
    // which has no strip and YouTube's bar along the bottom (a labeled bar; measured 669x951, YouTube's bar
    // 52pt tall and centred). Anything else keeps YouTube's.
    BOOL rail = LTBSideStrip(w) > 0 && vertical;
    BOOL bottom = !rail && !vertical && LTBSideStrip(w) <= 0 && w.bounds.size.width >= LTBDuoWindow;
    if (!LTBOn(LTBKeyBar) || !(rail || bottom) || !order.count) {
        LTBRestoreBar(bar);
        LTBRestoreHeaderButtons();
        return;
    }
    // While the bar is slid off the screen (a video is open) nothing of ours can be reached, so nothing of
    // YouTube's is taken over either.
    BOOL onScreen = CGRectIntersectsRect(w.bounds, [bar convertRect:bar.bounds toView:w]);
    if (!onScreen) LTBRestoreHeaderButtons();

    // YouTube's own light or dark, which needn't be the system's: its page style where the bar has one
    // (1 is dark), else the colour it draws its icons in.
    BOOL dark = w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (LTBReturns(bar, NSSelectorFromString(@"pageStyle"))) {
        dark = LTBInt(bar, @"pageStyle") == 1;
    } else {
        UIColor *tint = LTBObj(byID[order.firstObject], @"iconTintColorSelected");
        CGFloat white = 0, alpha = 0;
        if ([tint isKindOfClass:UIColor.class] && [tint getWhite:&white alpha:&alpha]) dark = white > 0.5;
    }

    // The rail: Home, Subscriptions (the Home page's "Subs" section, shown as a tab), then YouTube's other
    // tabs. Shorts and Create are left out of it; they're still in YouTube's bar underneath, clear.
    UIView *home = byID[@"FEwhat_to_watch"];
    BOOL homeUp = LTBBool(home, @"selected");
    UIView *subsTab = homeUp ? LTBFindID(w, LTBSubsTabID, 0) : nil;
    BOOL subsUp = homeUp && LTBIsSelected(subsTab);
    NSMutableArray<LTBItem *> *tabs = [NSMutableArray array];
    for (NSString *identifier in order) {
        UIView *item = byID[identifier];
        if ([identifier isEqualToString:@"FEuploads"]) continue;
        if ([identifier isEqualToString:@"FEshorts"] && LTBOn(LTBKeyShorts)) continue;
        __weak UIView *weakItem = item;
        void (^tapItem)(void) = ^{
            UIView *strong = weakItem;
            // YouTube's own tap on that tab: it selects it, pops to the top on a second tap, and logs it.
            SEL doTap = NSSelectorFromString(@"doTap");
            if (LTBReturns(strong, doTap) == 'v') ((void (*)(id, SEL))objc_msgSend)(strong, doTap);
            else [strong accessibilityActivate];
            LTBQueueSync();
        };
        if ([identifier isEqualToString:@"FEwhat_to_watch"]) {
            [tabs addObject:LTBMakeItem(@"Home", LTBSymbol(@"house", homeUp && !subsUp, 19), homeUp && !subsUp, ^{
                // From the Subs section, Home is its neighbour in the same row; otherwise it's the tab.
                UIView *homeTab = LTBIsSelected(LTBFindID(sBar.window, LTBSubsTabID, 0)) ? LTBFindID(sBar.window, LTBHomeTabID, 0) : nil;
                if (homeTab) { LTBTap(homeTab); LTBQueueSync(); } else tapItem();
            })];
            [tabs addObject:LTBMakeItem(@"Subscriptions", LTBSymbol(@"play.square.stack", subsUp, 19), subsUp, ^{
                LTBOpenSubscriptions(weakItem, 0);
            })];
        } else if ([identifier isEqualToString:@"FElibrary"]) {
            UIImageView *picture = LTBObj(item, @"navigationButtonImageView");
            BOOL up = LTBBool(item, @"selected");
            UIImage *avatar = [picture isKindOfClass:UIImageView.class] ? picture.image : nil;
            LTBItem *you = LTBMakeItem(@"You", avatar ?: LTBSymbol(@"person.crop.circle", up, 21), up, tapItem);
            you.original = avatar != nil;
            [tabs addObject:you];
        } else {
            UIImageView *picture = LTBObj(item, @"navigationButtonImageView");
            UIImage *glyph = [picture isKindOfClass:UIImageView.class] ? picture.image : nil;
            [tabs addObject:LTBMakeItem(item.accessibilityLabel ?: identifier, glyph ?: LTBSymbol(@"circle", NO, 19),
                                        LTBBool(item, @"selected"), tapItem)];
        }
    }

    // The header's buttons, whatever the page on top has: search becomes the round button beside the bar,
    // and in the strip the rest become the toolbar (upright they stay in the header's row, as the list has
    // it). What moves goes clear where it was; it stays there, and is what's tapped. Each sync starts from
    // YouTube's own, since the pose may have changed which of them move.
    LTBRestoreHeaderButtons();
    NSMutableArray<LTBItem *> *tools = [NSMutableArray array];
    LTBItem *search = nil;
    UIView *buttons = onScreen ? LTBTopRightButtons(w, objc_getClass("YTRightNavigationButtons"), 0) : nil;
    if (buttons) {
        NSMutableArray<UIView *> *controls = [NSMutableArray array];
        for (UIView *s in buttons.subviews)
            if ([s isKindOfClass:UIControl.class] && !s.hidden && !CGRectIsEmpty(s.bounds)) [controls addObject:s];
        [controls sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : (a.frame.origin.x > b.frame.origin.x ? NSOrderedDescending : NSOrderedSame);
        }];
        for (UIView *control in controls) {
            UIImage *glyph = LTBImageIn(control);
            if (!glyph) continue;
            __weak UIView *weakControl = control;
            LTBItem *tool = LTBMakeItem(control.accessibilityLabel, glyph, NO, ^{ LTBTap(weakControl); });
            BOOL isSearch = [control.accessibilityIdentifier isEqualToString:LTBSearchID];
            if (isSearch) search = tool; else if (rail) [tools addObject:tool];
            if (isSearch && bottom) {
                control.alpha = 0;
                objc_setAssociatedObject(control, kLTBMoved, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (!sMovedButtons) sMovedButtons = [NSHashTable weakObjectsHashTable];
                [sMovedButtons addObject:control];
            }
        }
        if (rail && (search || tools.count)) {
            buttons.alpha = 0;
            objc_setAssociatedObject(buttons, kLTBMoved, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!sMovedButtons) sMovedButtons = [NSHashTable weakObjectsHashTable];
            [sMovedButtons addObject:buttons];
        }
    }
    if (search) search.image = LTBSymbol(@"magnifyingglass", NO, 18);

    LTBStrip *mine = objc_getAssociatedObject(bar, kLTBBar);
    if (!mine) {
        mine = [[LTBStrip alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(bar, kLTBBar, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    mine.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    mine.rail.horizontal = bottom;
    [mine.rail setItems:tabs];
    [mine.toolbar setItems:tools];
    [mine.search setItems:search ? @[search] : @[]];
    mine.toolbar.hidden = tools.count == 0;
    mine.search.hidden = search == nil;

    // Everything YouTube draws in its bar goes clear; ours sits on top of it.
    NSHashTable<UIView *> *hidden = objc_getAssociatedObject(bar, kLTBHidden);
    if (!hidden) {
        hidden = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(bar, kLTBHidden, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *v in bar.subviews) {
        if (v == mine) continue;
        if (v.alpha != 0) v.alpha = 0;
        [hidden addObject:v];
    }
    // Added once and never re-ordered from here (see Header.x): YouTube's subviews are clear, so they
    // neither show through nor take touches, whatever order they're in.
    if (mine.superview != bar) {
        [bar addSubview:mine];
        mine.layer.zPosition = 10;
    }
    if (!CGRectEqualToRect(mine.frame, bar.bounds)) mine.frame = bar.bounds;

    CGRect searchFrame, railFrame, toolFrame = CGRectZero;
    if (rail) {
        // Packed from the foot of YouTube's bar up: search, then the rail. The toolbar hangs under the status
        // bar's clock and Wi-Fi, wherever that leaves it relative to the bar.
        CGFloat mid = CGRectGetMidX(anchor), foot = CGRectGetMaxY(anchor);
        searchFrame = CGRectMake(mid - LTBCircle / 2, foot - LTBCircle, LTBCircle, LTBCircle);
        CGFloat railHeight = mine.rail.fittingHeight;
        CGFloat railFoot = search ? CGRectGetMinY(searchFrame) - LTBGap : foot;
        railFrame = CGRectMake(mid - LTBGlassWidth / 2, railFoot - railHeight, LTBGlassWidth, railHeight);
        CGFloat statusLine = w.bounds.size.width >= LTBDuoWindow ? LTBStatusBottomUnfolded : LTBStatusBottomFolded;
        CGFloat statusBottom = [w convertPoint:CGPointMake(0, statusLine) toView:mine].y;
        CGFloat toolHeight = mine.toolbar.fittingHeight;
        toolFrame = CGRectMake(mid - LTBGlassWidth / 2, MIN(statusBottom, CGRectGetMinY(railFrame) - LTBGap - toolHeight),
                               LTBGlassWidth, toolHeight);
    } else {
        // Side by side on YouTube's bar's line: the labeled bar, then search, the pair centred where its
        // tabs were.
        CGFloat midX = CGRectGetMidX(anchor), midY = CGRectGetMidY(anchor);
        CGFloat railWidth = mine.rail.fittingWidth;
        CGFloat total = railWidth + (search ? LTBGap + LTBBottomCircle : 0);
        CGFloat left = midX - total / 2;
        railFrame = CGRectMake(left, midY - LTBBottomHeight / 2, railWidth, LTBBottomHeight);
        searchFrame = CGRectMake(left + railWidth + LTBGap, midY - LTBBottomCircle / 2, LTBBottomCircle, LTBBottomCircle);
    }
    railFrame = CGRectIntegral(railFrame);
    BOOL moved = !CGRectEqualToRect(mine.rail.frame, railFrame);
    mine.search.frame = searchFrame;
    mine.rail.frame = railFrame;
    if (rail) mine.toolbar.frame = toolFrame;
    if (moved) LTBLog(@"bar: %@ %@ (%lu tabs) toolbar %@ (%lu) search %@ in YouTube's bar %@, its tabs %@",
                      rail ? @"rail" : @"bottom", NSStringFromCGRect(railFrame), (unsigned long)tabs.count, NSStringFromCGRect(toolFrame),
                      (unsigned long)tools.count, search ? @"yes" : @"no", NSStringFromCGRect(bar.frame), [order componentsJoinedByString:@","]);
}

// Selection, the header's buttons and the section tabs change one at a time and several at once; one sync
// after they've all changed.
static void LTBQueueSync(void) {
    UIView *bar = sBar;
    if (!bar || objc_getAssociatedObject(bar, kLTBSyncQueued)) return;
    objc_setAssociatedObject(bar, kLTBSyncQueued, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *b = weakBar;
        if (!b) return;
        objc_setAssociatedObject(b, kLTBSyncQueued, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LTBSyncBar(b);
    });
}

static BOOL LTBPointInOurs(UIView *bar, CGPoint point) {
    LTBStrip *mine = objc_getAssociatedObject(bar, kLTBBar);
    return mine.superview == bar && [mine pointInside:[bar convertPoint:point toView:mine] withEvent:nil];
}

// The bar on the Duo.
%group FloatingBar
%hook YTFloatingPivotBarView
- (void)layoutSubviews {
    %orig;
    LTBSyncBar((UIView *)self);
}

- (void)didMoveToWindow {
    %orig;
    sBar = (UIView *)self;
    LTBQueueSync();
}

// Sliding off for a video and back moves the bar without laying it out again.
- (void)setFrame:(CGRect)frame {
    BOOL moved = !CGPointEqualToPoint(((UIView *)self).frame.origin, frame.origin);
    %orig;
    if (moved) LTBQueueSync();
}

- (void)setCenter:(CGPoint)center {
    BOOL moved = !CGPointEqualToPoint(((UIView *)self).center, center);
    %orig;
    if (moved) LTBQueueSync();
}

// With ours installed, a touch is the bar's only where ours is: the toolbar above its bounds included, the
// room Shorts and Create left not.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (objc_getAssociatedObject(self, kLTBBar)) return LTBPointInOurs((UIView *)self, point);
    return %orig;
}
%end
%end

%group BarItems
%hook YTPivotBarItemView
- (void)setSelected:(BOOL)selected {
    %orig;
    LTBQueueSync();
}
%end
%end

%group HeaderButtons
%hook YTRightNavigationButtons
- (void)layoutSubviews {
    %orig;
    // A page's buttons come back opaque when it rebuilds them; the sync clears them again.
    LTBQueueSync();
}

- (void)didMoveToWindow {
    %orig;
    LTBQueueSync();
}
%end
%end

%group SectionTabs
%hook YTTabButton
- (void)setSelected:(BOOL)selected {
    %orig;
    LTBQueueSync();
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyBar: @YES }];
    if (objc_getClass("YTFloatingPivotBarView")) %init(FloatingBar);
    if (objc_getClass("YTPivotBarItemView")) %init(BarItems);
    if (objc_getClass("YTRightNavigationButtons")) %init(HeaderButtons);
    if (objc_getClass("YTTabButton")) %init(SectionTabs);
}
