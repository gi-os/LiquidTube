#import "LiquidTube.h"

// The Home page's section tabs (Home, Subs, Music, Live, More) beside the logo instead of in a row of
// their own, from the Home tab list. Measured on the Duo unfolded: YTHeaderView is 867x58 with the logo
// (id.youtube.logo, 129x48) at its left, and the tabs are a YTHomeTabTitlesView in a 48pt
// YTSubheaderContainerView under it, which YTHeaderContentComboView is handed through
// -enableSubheaderBarWithView:. Here that view goes into the header, right of the logo, and the page is
// never told it has a subheader: so its own inset, blur and scroll-away sums come out for one row, with
// nothing to keep in step. Only where the Duo's side strip is (Bar.x has moved the header's buttons out of
// the row there), only for the page with the logo, and only for the section tabs; any other subheader (a
// channel's tabs, search filters) is left to YouTube. What it decided goes in the log.

static const void *kLTBMergedTabs = &kLTBMergedTabs;   // on a YTHeaderView: the section tabs it now carries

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

static void LTBLayoutMergedTabs(UIView *header) {
    UIView *merged = objc_getAssociatedObject(header, kLTBMergedTabs);
    if (!merged || merged.superview != header) return;
    UIView *logo = LTBHeaderFind(header, @"id.youtube.logo", 0);
    merged.hidden = logo == nil;   // the header showing something else (a title, a search field)
    if (!logo) return;
    CGRect logoFrame = [logo convertRect:logo.bounds toView:header];
    CGFloat x = CGRectGetMaxX(logoFrame) + 4;
    CGFloat right = header.bounds.size.width - 8;
    // Where the header's own buttons are still drawn (no strip in this pose), the tabs stop short of them.
    UIView *buttons = LTBHeaderFind(header, @"id.right_navigation_button.view", 0);
    if (buttons) right = MIN(right, [buttons convertRect:buttons.bounds toView:header].origin.x - 8);
    CGFloat height = MIN((CGFloat)48, header.bounds.size.height);
    CGRect frame = CGRectIntegral(CGRectMake(x, CGRectGetMidY(logoFrame) - height / 2, MAX(right - x, 0), height));
    if (!CGRectEqualToRect(merged.frame, frame)) {
        merged.frame = frame;
        LTBLog(@"header: section tabs at %@ in %@", NSStringFromCGRect(frame), NSStringFromCGRect(header.bounds));
    }
    if (header.subviews.lastObject != merged) [header bringSubviewToFront:merged];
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
        objc_setAssociatedObject(header, kLTBMergedTabs, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [header addSubview:view];
        LTBLayoutMergedTabs(header);
        LTBLog(@"header: section tabs moved beside the logo");
        return;   // the page has no subheader row now
    }
    LTBLog(@"header: subheader %@ left to YouTube (tabs %d, strip %d, header %d, logo %d)",
           NSStringFromClass([view class]), isTabs, strip, header != nil, logo);
    %orig;
}

- (void)disableSubheaderBar {
    UIView *header = LTBHeaderIn((UIView *)self);
    UIView *merged = header ? objc_getAssociatedObject(header, kLTBMergedTabs) : nil;
    if (merged) {
        if (merged.superview == header) [merged removeFromSuperview];
        objc_setAssociatedObject(header, kLTBMergedTabs, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
}
%end

%hook YTHeaderView
- (void)layoutSubviews {
    %orig;
    LTBLayoutMergedTabs((UIView *)self);
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyMergeTabs: @YES }];
    if (objc_getClass("YTHeaderContentComboView") && objc_getClass("YTHeaderView")) %init(HeaderTabs);
}
