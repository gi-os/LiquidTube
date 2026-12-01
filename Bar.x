#import "LiquidTube.h"

// The tab bar, part one of the Home tab list: a system-style Liquid Glass bar in place of YouTube's own
// (a rail where YouTube's bar is vertical, in the strip beside the Duo's status bar; a labeled bar where
// it runs along the bottom), Subscriptions as a tab of its own, and Create out.
//
// YouTube's bar stays where it is and keeps doing the work: YTPivotBarView lays its YTPivotBarItemViews
// out, and ours is a view inside it, over them, drawn from what they are (-itemViews: -pivotIdentifier,
// -selected, the avatar in -navigationButtonImageView) and tapping them (-doTap). So it shows, hides and
// moves with YouTube's bar (fullscreen, the Shorts player), and a tab YouTube adds shows up in it. Only on
// the Duo's poses; an ordinary iPhone held upright keeps YouTube's bar. Class and method names are from
// 21.46.3's metadata (the build log's dump_classes); sizes are LiquidBird's sidebar's until measured.

static const CGFloat LTBDuoWindow = 600;   // wider than any iPhone held upright: the Duo unfolded
static const CGFloat LTBGlassWidth = 52;   // the rail
static const CGFloat LTBRow = 48;
static const CGFloat LTBPad = 4;
static const CGFloat LTBBarHeight = 58;    // the bottom bar
static const CGFloat LTBTabWidth = 84;

static const void *kLTBBar = &kLTBBar;
static const void *kLTBHidden = &kLTBHidden;
static const void *kLTBSyncQueued = &kLTBSyncQueued;

// The strip down the trailing edge the Duo's status bar runs in (a safe area on that side only), or 0.
static CGFloat LTBSideStrip(UIWindow *w) {
    if (!w) return 0;
    UIEdgeInsets safe = w.safeAreaInsets;
    return (safe.right >= 40 && safe.left < 20) ? safe.right : 0;
}

static BOOL LTBIsDuoPose(UIWindow *w) {
    return w && (w.bounds.size.width >= LTBDuoWindow || LTBSideStrip(w) > 0);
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

// MARK: - What a tab is called and drawn with

static NSString *LTBTabTitle(NSString *identifier, NSString *fallback) {
    NSDictionary<NSString *, NSString *> *titles = @{ @"FEwhat_to_watch": @"Home", @"FEsubscriptions": @"Subscriptions",
                                                      @"FElibrary": @"You", @"FEshorts": @"Shorts", @"FEuploads": @"Create" };
    return titles[identifier] ?: (fallback.length ? fallback : @"");
}

static UIImage *LTBTabSymbol(NSString *identifier, BOOL selected) {
    NSDictionary<NSString *, NSString *> *symbols = @{ @"FEwhat_to_watch": @"house", @"FEsubscriptions": @"play.square.stack",
                                                       @"FElibrary": @"person.crop.circle", @"FEshorts": @"bolt",
                                                       @"FEuploads": @"plus.circle" };
    NSString *name = symbols[identifier];
    if (!name) return nil;
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    UIImage *image = selected ? [UIImage systemImageNamed:[name stringByAppendingString:@".fill"] withConfiguration:c] : nil;
    return image ?: [UIImage systemImageNamed:name withConfiguration:c];
}

// MARK: - The bar

@interface LTBTab : NSObject
@property (nonatomic, copy) NSString *identifier, *title;
@property (nonatomic, strong) UIImage *image;   // the tab's own picture (the account's avatar), if it has one
@property (nonatomic) BOOL selected;
@property (nonatomic, weak) UIView *itemView;   // YouTube's YTPivotBarItemView
@end

@implementation LTBTab
@end

@interface LTBBar : UIView
@property (nonatomic) BOOL vertical;
@property (nonatomic, readonly) CGSize fittingSize;
- (void)setTabs:(NSArray<LTBTab *> *)tabs;
@end

@implementation LTBBar {
    UIVisualEffectView *_glass;
    UIView *_lozenge;
    NSMutableArray<UIButton *> *_buttons;
    NSArray<LTBTab *> *_tabs;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _buttons = [NSMutableArray array];
        _glass = LTBGlassView();
        [self addSubview:_glass];
        // The selected tab sits on a lighter lozenge inside the glass, as in the system's tab bar.
        _lozenge = [[UIView alloc] initWithFrame:CGRectZero];
        _lozenge.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.12];
        _lozenge.layer.cornerCurve = kCACornerCurveContinuous;
        _lozenge.userInteractionEnabled = NO;
        [_glass.contentView addSubview:_lozenge];
    }
    return self;
}

- (CGSize)fittingSize {
    NSUInteger n = MAX(_tabs.count, (NSUInteger)1);
    return self.vertical ? CGSizeMake(LTBGlassWidth, n * LTBRow + 2 * LTBPad)
                         : CGSizeMake(n * LTBTabWidth + 2 * LTBPad, LTBBarHeight);
}

- (void)setTabs:(NSArray<LTBTab *> *)tabs {
    _tabs = [tabs copy];
    while (_buttons.count > tabs.count) { [_buttons.lastObject removeFromSuperview]; [_buttons removeLastObject]; }
    while (_buttons.count < tabs.count) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:b];
        [_buttons addObject:b];
    }
    for (NSUInteger i = 0; i < tabs.count; i++) {
        LTBTab *tab = tabs[i];
        UIButton *b = _buttons[i];
        b.tag = (NSInteger)i;
        UIColor *colour = tab.selected ? UIColor.labelColor : UIColor.secondaryLabelColor;
        UIImage *image = tab.image ? [tab.image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]
                                   : [LTBTabSymbol(tab.identifier, tab.selected) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
        c.image = image;
        c.imagePlacement = NSDirectionalRectEdgeTop;
        c.imagePadding = 3;
        c.contentInsets = NSDirectionalEdgeInsetsZero;
        c.baseForegroundColor = colour;
        c.background.backgroundColor = UIColor.clearColor;
        if (!self.vertical && tab.title.length) {
            UIFont *font = [UIFont systemFontOfSize:10 weight:tab.selected ? UIFontWeightSemibold : UIFontWeightMedium];
            c.attributedTitle = [[NSAttributedString alloc] initWithString:tab.title
                                                                attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: colour }];
            c.titleLineBreakMode = NSLineBreakByTruncatingTail;
        }
        b.configuration = c;
        b.tintColor = colour;
        b.accessibilityLabel = tab.title;
        b.accessibilityTraits = UIAccessibilityTraitButton | (tab.selected ? UIAccessibilityTraitSelected : 0);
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
    CGFloat w = self.bounds.size.width - 2 * LTBPad, h = self.bounds.size.height - 2 * LTBPad;
    for (NSUInteger i = 0; i < n; i++) {
        CGRect f = self.vertical ? CGRectMake(LTBPad, LTBPad + i * (h / n), w, h / n)
                                 : CGRectMake(LTBPad + i * (w / n), LTBPad, w / n, h);
        _buttons[i].frame = f;
        if (i < _tabs.count && _tabs[i].selected) {
            _lozenge.hidden = NO;
            _lozenge.frame = f;
            _lozenge.layer.cornerRadius = MIN(f.size.width, f.size.height) / 2;
        }
    }
}

- (void)tapped:(UIButton *)b {
    if (b.tag < 0 || (NSUInteger)b.tag >= _tabs.count) return;
    UIView *item = _tabs[(NSUInteger)b.tag].itemView;
    // YouTube's own tap on that tab: it selects it, pops to the top on a second tap, and logs it.
    for (NSString *name in @[@"doTap", @"didTapButton"]) {
        SEL sel = NSSelectorFromString(name);
        if (LTBReturns(item, sel) != 'v') continue;
        ((void (*)(id, SEL))objc_msgSend)(item, sel);
        return;
    }
    [item accessibilityActivate];
}
@end

// MARK: - Over YouTube's bar

static void LTBRestoreBar(UIView *bar) {
    LTBBar *mine = objc_getAssociatedObject(bar, kLTBBar);
    NSHashTable<UIView *> *hidden = objc_getAssociatedObject(bar, kLTBHidden);
    if (!mine && !hidden.count) return;
    [mine removeFromSuperview];
    for (UIView *v in hidden) v.alpha = 1;
    objc_setAssociatedObject(bar, kLTBBar, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, kLTBHidden, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LTBSyncBar(UIView *bar) {
    UIWindow *w = bar.window;
    if (!w) return;
    NSArray *itemViews = LTBObj(bar, @"itemViews");
    if (!LTBOn(LTBKeyBar) || !LTBIsDuoPose(w) || ![itemViews isKindOfClass:NSArray.class]) { LTBRestoreBar(bar); return; }

    // The tabs YouTube is showing, in its order, and where they sit in its bar.
    NSMutableArray<LTBTab *> *tabs = [NSMutableArray array];
    CGRect anchor = CGRectNull;
    for (UIView *item in itemViews) {
        if (![item isKindOfClass:UIView.class] || item.hidden || !item.superview || CGRectIsEmpty(item.bounds)) continue;
        NSString *identifier = LTBObj(item, @"pivotIdentifier");
        if (![identifier isKindOfClass:NSString.class] || !identifier.length) continue;
        LTBTab *tab = [LTBTab new];
        tab.identifier = identifier;
        tab.title = LTBTabTitle(identifier, item.accessibilityLabel);
        tab.selected = LTBBool(item, @"selected");
        tab.itemView = item;
        if (!LTBTabSymbol(identifier, NO) || [identifier isEqualToString:@"FElibrary"]) {
            UIImageView *picture = LTBObj(item, @"navigationButtonImageView");
            if ([picture isKindOfClass:UIImageView.class] && picture.image) {
                // The avatar as YouTube drew it; any other unknown tab's glyph, tinted like ours.
                tab.image = [identifier isEqualToString:@"FElibrary"] ? picture.image : nil;
                if (!tab.image && !LTBTabSymbol(identifier, NO))
                    tab.image = [picture.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            }
        }
        [tabs addObject:tab];
        anchor = CGRectUnion(anchor, [item convertRect:item.bounds toView:bar]);
    }
    if (!tabs.count || CGRectIsNull(anchor)) { LTBRestoreBar(bar); return; }

    LTBBar *mine = objc_getAssociatedObject(bar, kLTBBar);
    if (!mine) {
        mine = [[LTBBar alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(bar, kLTBBar, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    mine.vertical = LTBBool(bar, @"isVertical") || anchor.size.height > anchor.size.width * 1.5;
    // YouTube's own light or dark (its page style: 1 is dark), which needn't be the system's.
    mine.overrideUserInterfaceStyle = LTBInt(bar, @"pageStyle") == 1 ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    [mine setTabs:tabs];

    // Everything YouTube draws in its bar goes clear (it's still laid out, and still what's tapped through
    // ours); ours sits on top, centred where its tabs were, the rail's foot where its last tab's was.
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
    if (mine.superview != bar) [bar addSubview:mine];
    else if (bar.subviews.lastObject != mine) [bar bringSubviewToFront:mine];

    CGSize size = mine.fittingSize;
    CGRect frame;
    if (mine.vertical) {
        frame = CGRectMake(CGRectGetMidX(anchor) - size.width / 2, CGRectGetMaxY(anchor) + LTBPad - size.height, size.width, size.height);
    } else {
        size.width = MIN(size.width, bar.bounds.size.width - 16);
        frame = CGRectMake(CGRectGetMidX(anchor) - size.width / 2, CGRectGetMidY(anchor) - size.height / 2, size.width, size.height);
    }
    frame = CGRectIntegral(frame);
    if (!CGRectEqualToRect(mine.frame, frame)) {
        mine.frame = frame;
        LTBLog(@"bar: %@ %lu tabs at %@ in %@ (YouTube's tabs %@, strip %.0f)", mine.vertical ? @"rail" : @"bottom",
               (unsigned long)tabs.count, NSStringFromCGRect(frame), NSStringFromCGRect(bar.bounds),
               NSStringFromCGRect(anchor), LTBSideStrip(w));
    }
}

// Selection changes one item at a time and several at once; one sync after they've all changed.
static void LTBQueueSync(UIView *bar) {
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

%group Bar
%hook YTPivotBarView
- (void)layoutSubviews {
    %orig;
    LTBSyncBar((UIView *)self);
}

- (void)didMoveToWindow {
    %orig;
    LTBQueueSync((UIView *)self);
}

// YouTube's floating bar takes touches only on its own pill; ours may reach a little past it.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    LTBBar *mine = objc_getAssociatedObject(self, kLTBBar);
    if (mine.superview == (UIView *)self && CGRectContainsPoint(mine.frame, point)) return YES;
    return %orig;
}
%end
%end

%group BarItems
%hook YTPivotBarItemView
- (void)setSelected:(BOOL)selected {
    %orig;
    Class barClass = objc_getClass("YTPivotBarView");
    UIView *v = ((UIView *)self).superview;
    while (v && !(barClass && [v isKindOfClass:barClass])) v = v.superview;
    LTBQueueSync(v);
}
%end
%end

// MARK: - Which tabs there are

// The bar's model again (see Shorts.x, which takes Shorts out of it in YTPivotBarView): the view
// controller gets it first. Create goes (an icon-only item, FEuploads). Subscriptions comes in after Home
// where the layout has left it out, as on the Duo, which gets a "Subs" chip in the header instead: a copy
// of the Home item pointed at the subscriptions feed, since the item has too many parts to build from
// nothing. Nothing is added unless every part took.
static NSString *LTBPivotIdentifier(id supported, BOOL *iconOnly) {
    NSString *identifier = LTBObj(LTBObj(supported, @"pivotBarItemRenderer"), @"pivotIdentifier");
    if ([identifier isKindOfClass:NSString.class] && identifier.length) { if (iconOnly) *iconOnly = NO; return identifier; }
    identifier = LTBObj(LTBObj(supported, @"pivotBarIconOnlyItemRenderer"), @"pivotIdentifier");
    if (iconOnly) *iconOnly = YES;
    return [identifier isKindOfClass:NSString.class] ? identifier : nil;
}

static BOOL LTBSet(id target, NSString *setter, id value) {
    SEL sel = NSSelectorFromString(setter);
    if (!target || !value || ![target respondsToSelector:sel]) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, value);
    return YES;
}

static void LTBEditTabs(id renderer) {
    NSMutableArray *items = LTBObj(renderer, @"itemsArray");
    if (![items isKindOfClass:NSMutableArray.class] || !items.count) return;
    NSInteger home = -1;
    BOOL hasSubscriptions = NO;
    for (NSInteger i = (NSInteger)items.count - 1; i >= 0; i--) {
        BOOL iconOnly = NO;
        NSString *identifier = LTBPivotIdentifier(items[(NSUInteger)i], &iconOnly);
        if ([identifier isEqualToString:@"FEuploads"]) {
            [items removeObjectAtIndex:(NSUInteger)i];
            if (home > i) home--;
            LTBLog(@"tabs: Create removed");
        } else if ([identifier isEqualToString:@"FEsubscriptions"]) {
            hasSubscriptions = YES;
        } else if ([identifier isEqualToString:@"FEwhat_to_watch"] && !iconOnly) {
            home = i;
        }
    }
    if (hasSubscriptions || home < 0) return;

    id copy = [items[(NSUInteger)home] copy];
    id item = LTBObj(copy, @"pivotBarItemRenderer");
    id browse = LTBObj(LTBObj(item, @"navigationEndpoint"), @"browseEndpoint");
    NSString *was = LTBObj(browse, @"browseId");
    if (![was isKindOfClass:NSString.class] || ![was isEqualToString:@"FEwhat_to_watch"]) {
        LTBLog(@"tabs: Subscriptions not added, Home's endpoint isn't a browse of FEwhat_to_watch (%@)", was);
        return;
    }
    if (!LTBSet(item, @"setPivotIdentifier:", @"FEsubscriptions") || !LTBSet(browse, @"setBrowseId:", @"FEsubscriptions")) {
        LTBLog(@"tabs: Subscriptions not added, the item's setters are gone");
        return;
    }
    NSArray *runs = LTBObj(LTBObj(item, @"title"), @"runsArray");
    if ([runs isKindOfClass:NSArray.class] && runs.count) LTBSet(runs.firstObject, @"setText:", @"Subscriptions");
    [items insertObject:copy atIndex:(NSUInteger)home + 1];
    LTBLog(@"tabs: Subscriptions added after Home (%lu tabs)", (unsigned long)items.count);
}

%group Tabs
%hook YTPivotBarViewController
- (void)setRenderer:(id)renderer {
    if (LTBOn(LTBKeyTabs)) LTBEditTabs(renderer);
    %orig;
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyBar: @YES, LTBKeyTabs: @YES }];
    if (objc_getClass("YTPivotBarView")) %init(Bar);
    if (objc_getClass("YTPivotBarItemView")) %init(BarItems);
    if (objc_getClass("YTPivotBarViewController")) %init(Tabs);
}
