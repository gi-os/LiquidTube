#import "LiquidTube.h"

// The Home page's section tabs (Home, Subs, Music, Live, More) beside the logo instead of in a row of
// their own, from the Home tab list. Measured on the Duo unfolded: YTHeaderView is 867x58 with the logo
// (id.youtube.logo, 129x48) at its left, and the tabs are a YTHomeTabTitlesView in a 48pt
// YTSubheaderContainerView under it, which YTHeaderContentComboView is handed through
// -enableSubheaderBarWithView:. Here the page is never told it has a subheader, so its own inset, blur and
// scroll-away sums come out for one row, and the tabs are laid over the header's row, right of the logo.
//
// They stay a subview of the page's own view (YTHeaderContentComboView), as YouTube's container would
// have been, and are only positioned over the header: the tabs have a view controller, which YouTube adds
// as this page's child, and UIKit throws if its view sits inside another view controller's view. Putting
// them inside YTHeaderView, which is YTHeaderViewController's, crashed every launch of builds 300011 and
// 300012 that way.
//
// Only where the Duo's side strip is (Bar.x has moved the header's buttons out of the row there), only for
// the page with the logo, and only for the section tabs; any other subheader (a channel's tabs, search
// filters) is left to YouTube. What it decided goes in the log.

static const void *kLTBMergedTabs = &kLTBMergedTabs;   // on a YTHeaderContentComboView: the section tabs laid over its header

static UIView *LTBHeaderFind(UIView *v, NSString *identifier, NSInteger depth) {
    if (!v || depth > 20 || v.hidden || v.alpha < 0.01) return nil;
    if ([v.accessibilityIdentifier isEqualToString:identifier]) return v;
    for (UIView *s in v.subviews) {
        UIView *found = LTBHeaderFind(s, identifier, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIView *LTBHeaderIn(UIView *combo) {
    Class cls = objc_getClass("YTHeaderView");
    if (!cls) return nil;
    for (UIView *s in combo.subviews) if ([s isKindOfClass:cls]) return s;
    return nil;
}

static BOOL LTBHasSideStrip(UIView *v) {
    UIWindow *w = v.window;
    if (!w) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) if (candidate.isKeyWindow || !w) w = candidate;
        }
    }
    UIEdgeInsets safe = w.safeAreaInsets;
    return w && safe.right >= 40 && safe.left < 20;
}

// A stop for runaway layout. Build 300013 froze at launch: this ran from the page's layout and brought the
// tabs to the front each time, which asked for another layout, which YouTube answered by bringing its own
// header to the front, for ever. Nothing here changes the order of subviews any more (the tabs are drawn
// over the header by z position and reached through -hitTest:), and if it is ever called more than 300
// times in a second it stops for good and says so.
static BOOL LTBMergeRanAway(void) {
    static CFAbsoluteTime windowStart;
    static NSUInteger calls;
    static BOOL stopped;
    if (stopped) return YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - windowStart > 1) { windowStart = now; calls = 0; }
    if (++calls > 300) {
        stopped = YES;
        LTBLog(@"header: stopped laying the section tabs out, called %lu times in a second", (unsigned long)calls);
    }
    return stopped;
}

static void LTBLayoutMergedTabs(UIView *combo) {
    UIView *merged = objc_getAssociatedObject(combo, kLTBMergedTabs);
    if (!merged || merged.superview != combo || LTBMergeRanAway()) return;
    UIView *header = LTBHeaderIn(combo);
    UIView *logo = header ? LTBHeaderFind(header, @"id.youtube.logo", 0) : nil;
    // Gone with the row: while the header is scrolled away (it shrinks to a line), or shows something else.
    BOOL shown = logo && header.bounds.size.height >= 44;
    if (merged.hidden == shown) merged.hidden = !shown;
    if (!shown) return;
    CGRect logoFrame = [logo convertRect:logo.bounds toView:combo];
    CGRect headerFrame = [header convertRect:header.bounds toView:combo];
    CGFloat x = CGRectGetMaxX(logoFrame) + 4;
    CGFloat right = CGRectGetMaxX(headerFrame) - 8;
    // Where the header's own buttons are still drawn (no strip in this pose), the tabs stop short of them.
    UIView *buttons = LTBHeaderFind(header, @"id.right_navigation_button.view", 0);
    if (buttons) right = MIN(right, [buttons convertRect:buttons.bounds toView:combo].origin.x - 8);
    CGFloat height = 48;
    CGRect frame = CGRectIntegral(CGRectMake(x, CGRectGetMidY(logoFrame) - height / 2, MAX(right - x, 0), height));
    if (!CGRectEqualToRect(merged.frame, frame)) {
        merged.frame = frame;
        LTBLog(@"header: section tabs at %@, header %@", NSStringFromCGRect(frame), NSStringFromCGRect(headerFrame));
    }
}

%group HeaderTabs
%hook YTHeaderContentComboView
- (void)enableSubheaderBarWithView:(UIView *)view {
    UIView *combo = (UIView *)self;
    UIView *header = LTBHeaderIn(combo);
    // YTHomeTabTitlesView on the Home page (not a YTTabTitlesView, as it turned out); by name, so that
    // either is taken.
    BOOL isTabs = [NSStringFromClass([view class]) rangeOfString:@"TabTitlesView"].location != NSNotFound;
    BOOL strip = LTBHasSideStrip(combo);
    BOOL logo = header && LTBHeaderFind(header, @"id.youtube.logo", 0) != nil;
    if (LTBOn(LTBKeyMergeTabs) && isTabs && strip && logo) {
        objc_setAssociatedObject(combo, kLTBMergedTabs, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [combo addSubview:view];
        view.layer.zPosition = 10;   // over the header, whatever order YouTube keeps its subviews in
        LTBLayoutMergedTabs(combo);
        LTBLog(@"header: section tabs laid beside the logo");
        return;   // the page has no subheader row now
    }
    LTBLog(@"header: subheader %@ left to YouTube (tabs %d, strip %d, header %d, logo %d)",
           NSStringFromClass([view class]), isTabs, strip, header != nil, logo);
    %orig;
}

- (void)disableSubheaderBar {
    UIView *combo = (UIView *)self;
    UIView *merged = objc_getAssociatedObject(combo, kLTBMergedTabs);
    if (merged) {
        if (merged.superview == combo) [merged removeFromSuperview];
        objc_setAssociatedObject(combo, kLTBMergedTabs, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
}

- (void)layoutSubviews {
    %orig;
    LTBLayoutMergedTabs((UIView *)self);
}

// The header is above the tabs in the page's subviews, and a touch goes to whatever is on top there, not
// to what's drawn on top: so a touch on the tabs is handed to them here.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *combo = (UIView *)self;
    UIView *merged = objc_getAssociatedObject(combo, kLTBMergedTabs);
    if (merged && merged.superview == combo && !merged.hidden && CGRectContainsPoint(merged.frame, point)) {
        UIView *hit = [merged hitTest:[combo convertPoint:point toView:merged] withEvent:event];
        if (hit) return hit;
    }
    return %orig;
}
%end

// The header slides and shrinks as the feed scrolls, without the page laying out.
%hook YTHeaderView
- (void)layoutSubviews {
    %orig;
    UIView *combo = ((UIView *)self).superview;
    if (combo && objc_getAssociatedObject(combo, kLTBMergedTabs)) LTBLayoutMergedTabs(combo);
}

- (void)setFrame:(CGRect)frame {
    %orig;
    UIView *combo = ((UIView *)self).superview;
    if (combo && objc_getAssociatedObject(combo, kLTBMergedTabs)) LTBLayoutMergedTabs(combo);
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyMergeTabs: @YES }];
    if (objc_getClass("YTHeaderContentComboView") && objc_getClass("YTHeaderView")) %init(HeaderTabs);
}
