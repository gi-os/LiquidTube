#import "LiquidTube.h"

// No Shorts. Four places, each its own group so a class YouTube renames or drops turns that one off
// instead of crashing at launch (%ctor inits a group only if objc_getClass finds its class):
//   1. the Shorts tab, taken out of the tab bar's model before the bar is built;
//   2. Shorts shelves and Shorts cells in feeds (Home, Subscriptions, search, under a video), whose
//      element data is withheld so nothing is drawn;
//   3. the cells those shelves sat in, removed from the list so they don't leave a gap;
//   4. starting up in the Shorts player because that's where the app was left.
// The hook points are the ones the public YouTube tweaks use (YTNoShorts, YouTube Plus); the code is ours.
// Not covered yet: the Shorts chip in search, the Shorts tab on a channel page, and a Short opened from a
// link or notification, which still plays in the Shorts player. Those need the class dump first.

static BOOL sHideShorts = YES;
static NSUInteger sTabs, sElements, sCells, sResumes;

BOOL LTBOn(NSString *key) {
    return [key isEqualToString:LTBKeyShorts] ? sHideShorts : [NSUserDefaults.standardUserDefaults boolForKey:key];
}

NSString *LTBFilterSummary(void) {
    return [NSString stringWithFormat:@"shorts %@: tabs %lu, elements %lu, cells %lu, resumes %lu",
            sHideShorts ? @"hidden" : @"shown", (unsigned long)sTabs, (unsigned long)sElements,
            (unsigned long)sCells, (unsigned long)sResumes];
}

// MARK: - 1. The Shorts tab

// The tab bar is built from a YTIPivotBarRenderer: itemsArray of YTIPivotBarSupportedRenderers, each
// holding a pivotBarItemRenderer whose pivotIdentifier names the tab (FEwhat_to_watch, FEshorts,
// FEsubscriptions, FElibrary). Dropping the Shorts item here leaves the bar to lay out the rest itself.
static void LTBDropShortsTab(id renderer) {
    NSMutableArray *items = LTBObj(renderer, @"itemsArray");
    if (![items isKindOfClass:NSMutableArray.class]) {
        LTBLog(@"pivot bar: %@ has no itemsArray (%@)", NSStringFromClass([renderer class]), NSStringFromClass([items class]));
        return;
    }
    NSMutableArray<NSString *> *seen = [NSMutableArray array];
    for (NSInteger i = (NSInteger)items.count - 1; i >= 0; i--) {
        id supported = items[(NSUInteger)i];
        NSString *identifier = LTBObj(LTBObj(supported, @"pivotBarItemRenderer"), @"pivotIdentifier");
        if (![identifier isKindOfClass:NSString.class] || !identifier.length) {
            NSString *iconOnly = LTBObj(LTBObj(supported, @"pivotBarIconOnlyItemRenderer"), @"pivotIdentifier");
            [seen insertObject:[NSString stringWithFormat:@"(icon %@)", [iconOnly isKindOfClass:NSString.class] && iconOnly.length ? iconOnly : @"?"] atIndex:0];
            continue;
        }
        [seen insertObject:identifier atIndex:0];
        if (![identifier isEqualToString:@"FEshorts"]) continue;
        [items removeObjectAtIndex:(NSUInteger)i];
        sTabs++;
    }
    LTBLog(@"pivot bar items: %@ (shorts removed so far: %lu)", [seen componentsJoinedByString:@", "], (unsigned long)sTabs);
}

%group ShortsTab
%hook YTPivotBarView
- (void)setRenderer:(id)renderer {
    if (sHideShorts) LTBDropShortsTab(renderer);
    %orig;
}
%end
%end

// MARK: - 2. Shorts shelves and cells

// Feeds are lists of YTIElementRenderer (server-driven "elements"). Its description names the template it
// draws; the Shorts ones are shorts_shelf.eml (a shelf), shorts_video_cell.eml (one Short in a grid or in
// search) and the "Shorts" shelf header. Watch history keeps its Shorts: it's a record, not a feed.
// What the feed's elements call themselves goes in the log too, so a renamed template shows up in the
// layout copy: the first few of any kind, and anything with "short" in it (60 characters of each, no more).
static void LTBNoteElement(NSString *d) {
    static NSMutableSet<NSString *> *noted;
    static NSUInteger any, shorts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ noted = [NSMutableSet set]; });
    NSString *head = [d substringToIndex:MIN(d.length, (NSUInteger)60)];
    BOOL mentionsShorts = [d rangeOfString:@"short" options:NSCaseInsensitiveSearch].location != NSNotFound;
    @synchronized (noted) {
        if ([noted containsObject:head]) return;
        if (mentionsShorts ? shorts >= 24 : any >= 12) return;
        if (mentionsShorts) shorts++; else any++;
        [noted addObject:head];
    }
    LTBLog(@"element%@: %@", mentionsShorts ? @" (shorts)" : @"", head);
}

static BOOL LTBIsShortsElement(id element) {
    NSString *d = [element description];
    if (![d isKindOfClass:NSString.class] || !d.length) return NO;
    LTBNoteElement(d);
    if ([d rangeOfString:@"history*"].location != NSNotFound) return NO;
    return [d rangeOfString:@"shorts_shelf.eml"].location != NSNotFound ||
           [d rangeOfString:@"shorts_video_cell.eml"].location != NSNotFound ||
           [d rangeOfString:@"6Shorts"].location != NSNotFound;
}

%group ShortsElements
%hook YTIElementRenderer
- (NSData *)elementData {
    if (sHideShorts && LTBIsShortsElement(self)) {
        sElements++;
        return nil;
    }
    return %orig;
}
%end
%end

// MARK: - 3. The cells they sat in

// A feed's collection view (Texture's ASCollectionView under YouTube's subclass). A Shorts shelf's cell
// is an _ASCollectionViewCell whose node carries one of these identifiers, or the older YTReelShelfCell.
// Deleting through the collection view updates Texture's data controller too, so the list stays in step.
static BOOL LTBIsShortsCell(UICollectionViewCell *cell) {
    if (!cell) return NO;
    Class reelShelf = objc_getClass("YTReelShelfCell");
    if (reelShelf && [cell isKindOfClass:reelShelf]) return YES;
    Class asCell = objc_getClass("_ASCollectionViewCell");
    if (!asCell || ![cell isKindOfClass:asCell]) return NO;
    id node = LTBObj(cell, @"node");
    NSString *identifier = LTBObj(node, @"accessibilityIdentifier");
    if (![identifier isKindOfClass:NSString.class]) return NO;
    return [identifier isEqualToString:@"eml.shorts-shelf"] || [identifier isEqualToString:@"eml.shorts-grid"];
}

%group ShortsCells
%hook YTAsyncCollectionView
- (UICollectionViewCell *)cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = %orig;
    if (sHideShorts && indexPath && LTBIsShortsCell(cell)) {
        sCells++;
        [(UICollectionView *)self deleteItemsAtIndexPaths:@[indexPath]];
    }
    return cell;
}
%end
%end

// MARK: - 4. Starting up in Shorts

// YTShortsStartupCoordinatorImpl in 21.46; YTShortsStartupCoordinator before the rename.
%group ShortsStartup
%hook YTShortsStartupCoordinatorImpl
- (id)evaluateResumeToShorts {
    if (!sHideShorts) return %orig;
    sResumes++;
    return nil;
}
%end
%end

%group ShortsStartupOlder
%hook YTShortsStartupCoordinator
- (id)evaluateResumeToShorts {
    if (!sHideShorts) return %orig;
    sResumes++;
    return nil;
}
%end
%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ LTBKeyShorts: @YES, LTBKeyDumpFiles: @YES }];
    sHideShorts = [NSUserDefaults.standardUserDefaults boolForKey:LTBKeyShorts];

    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    if (objc_getClass("YTPivotBarView")) { %init(ShortsTab); } else [missing addObject:@"YTPivotBarView"];
    if (objc_getClass("YTIElementRenderer")) { %init(ShortsElements); } else [missing addObject:@"YTIElementRenderer"];
    if (objc_getClass("YTAsyncCollectionView")) { %init(ShortsCells); } else [missing addObject:@"YTAsyncCollectionView"];
    if (objc_getClass("YTShortsStartupCoordinatorImpl")) { %init(ShortsStartup); }
    else if (objc_getClass("YTShortsStartupCoordinator")) { %init(ShortsStartupOlder); }
    else [missing addObject:@"YTShortsStartupCoordinatorImpl"];
    LTBLog(@"shorts hooks: %@", missing.count ? [@"missing " stringByAppendingString:[missing componentsJoinedByString:@", "]] : @"all found");
}
