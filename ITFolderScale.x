#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "ITGrid.h"
static ITGrid grid;
static NSMutableDictionary *status;
static void ITMark(NSString *key) {
    @synchronized(status) {
        if (!status || status[key]) return;
        status[key] = @YES;
        [status writeToFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.grid.debug.plist" atomically:YES];
    }
}
@interface SBIconListGridLayoutConfiguration : NSObject
@property(nonatomic) NSUInteger numberOfPortraitColumns, numberOfPortraitRows, numberOfLandscapeColumns, numberOfLandscapeRows;
@end
static void ITConfigure(SBIconListGridLayoutConfiguration *c) {
    if (![c respondsToSelector:@selector(setNumberOfPortraitColumns:)] || ![c respondsToSelector:@selector(setNumberOfPortraitRows:)]) return;
    c.numberOfPortraitColumns = grid.x;
    c.numberOfPortraitRows = grid.y;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeColumns:)]) c.numberOfLandscapeColumns = grid.x;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeRows:)]) c.numberOfLandscapeRows = grid.y;
    ITMark(@"folderConfigured");
}
%group ITGridOptions
%hook SBHDefaultIconListLayoutProvider
- (void)configureFloatyFolderConfiguration:(id)c forScreenType:(NSUInteger)t layoutOptions:(NSUInteger)o {
    %orig;
    ITConfigure(c);
}
%end
%end
%group ITGridBasic
%hook SBHDefaultIconListLayoutProvider
- (void)configureFloatyFolderConfiguration:(id)c forScreenType:(NSUInteger)t {
    %orig;
    ITConfigure(c);
}
%end
%end
@interface ITLayoutAPI : NSObject
- (SBIconListGridLayoutConfiguration *)layoutConfiguration;
- (instancetype)initWithLayoutConfiguration:(id)config;
@end
static BOOL ITFolderLocation(id loc) {
    return [loc isEqual:@"SBIconLocationFolder"] || [loc isEqual:@"SBIconLocationFloatyFolder"] || [loc isEqual:@"Folder"] || [loc isEqual:@"FloatyFolder"];
}
static char ITReplacement, ITOriginal;
%group ITFolderLayout
%hook SBHDefaultIconListLayoutProvider
- (id)layoutForIconLocation:(id)location {
    ITLayoutAPI *layout = %orig;
    if (!ITFolderLocation(location) || ![layout respondsToSelector:@selector(layoutConfiguration)]) return layout;
    SBIconListGridLayoutConfiguration *c = [layout layoutConfiguration];
    if (![c respondsToSelector:@selector(numberOfPortraitColumns)] || ![c respondsToSelector:@selector(numberOfPortraitRows)]) return layout;
    NSUInteger x = c.numberOfPortraitColumns, y = c.numberOfPortraitRows;
    if (x == (NSUInteger)grid.x && y == (NSUInteger)grid.y) { ITMark(@"gridMatched"); return layout; }
    ITMark([NSString stringWithFormat:@"provider_%lux%lu", (unsigned long)x, (unsigned long)y]);
    if (![layout isMemberOfClass:NSClassFromString(@"SBIconListGridLayout")] || ![layout respondsToSelector:@selector(initWithLayoutConfiguration:)] || ![c respondsToSelector:@selector(copyWithZone:)]) return layout;
    @synchronized(layout) {
        id cached = objc_getAssociatedObject(layout, &ITReplacement);
        if (cached && objc_getAssociatedObject(layout, &ITOriginal) == c) return cached;
        SBIconListGridLayoutConfiguration *copy = [c copy];
        if (!copy || copy == c) return layout;
        ITConfigure(copy);
        ITLayoutAPI *replacement = [(ITLayoutAPI *)[[layout class] alloc] initWithLayoutConfiguration:copy];
        SBIconListGridLayoutConfiguration *actual = replacement.layoutConfiguration;
        if (actual.numberOfPortraitColumns != (NSUInteger)grid.x || actual.numberOfPortraitRows != (NSUInteger)grid.y) return layout;
        objc_setAssociatedObject(layout, &ITOriginal, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(layout, &ITReplacement, replacement, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ITMark(@"folderLayoutReplaced");
        return replacement;
    }
}
%end
%end
@interface SBIconView : UIView
- (NSString *)location;
- (id)icon;
@end
static CGFloat ITScale;
static char ITBase, ITApplied;

static BOOL ITInFolder(SBIconView *v) {
    NSString *loc = [v respondsToSelector:@selector(location)] ? [v location] : nil;
    if (ITFolderLocation(loc)) return YES;
    for (UIView *p = v.superview; p; p = p.superview) {
        if ([p isKindOfClass:NSClassFromString(@"SBDockIconListView")] || [p isKindOfClass:NSClassFromString(@"SBRootIconListView")]) return NO;
        if ([p isKindOfClass:NSClassFromString(@"SBFolderIconListView")] || [p isKindOfClass:NSClassFromString(@"SBFloatyFolderView")]) return YES;
    }
    return NO;
}

%hook SBIconView
- (void)layoutSubviews {
    %orig;
    BOOL inside = ITInFolder(self);
    NSString *loc = [self respondsToSelector:@selector(location)] ? [self location] : nil;
    BOOL root = [loc isEqual:@"SBIconLocationRoot"] || [loc isEqual:@"SBIconLocationRootWithWidgets"] || [loc isEqual:@"Root"];
    BOOL dock = [loc isKindOfClass:NSString.class] && [loc containsString:@"Dock"];
    for (UIView *p = self.superview; p; p = p.superview) {
        if ([p isKindOfClass:NSClassFromString(@"SBDockIconListView")] || [p isKindOfClass:NSClassFromString(@"SBFloatingDockView")]) dock = YES;
        if ([p isKindOfClass:NSClassFromString(@"SBRootIconListView")]) root = YES;
    }
    BOOL cover = root && !inside && [self respondsToSelector:@selector(icon)] && [[self icon] isKindOfClass:NSClassFromString(@"SBFolderIcon")];
    if (inside && [loc isKindOfClass:NSString.class]) ITMark([@"inside_" stringByAppendingString:loc]);
    // 整个图标视图统一变换，避免单独缩小图片后留下原尺寸的底框。
    UIView *image = self;
    NSValue *previous = objc_getAssociatedObject(image, &ITApplied);
    CGAffineTransform base = image.transform;
    BOOL ours = previous && CGAffineTransformEqualToTransform(base, previous.CGAffineTransformValue);
    if (ours) base = [objc_getAssociatedObject(image, &ITBase) CGAffineTransformValue];
    if (dock || (!inside && !cover) || ITScale == 1.0) {
        if (ours) image.transform = base;
        if (previous) {
            objc_setAssociatedObject(image, &ITApplied, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(image, &ITBase, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (ours) return;
    CGAffineTransform scaled = CGAffineTransformScale(base, ITScale, ITScale);
    objc_setAssociatedObject(image, &ITBase, [NSValue valueWithCGAffineTransform:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(image, &ITApplied, [NSValue valueWithCGAffineTransform:scaled], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    image.transform = scaled;
    ITMark(cover ? @"coverScaled" : @"wholeIconScaled");
}
%end

%ctor {
    @autoreleasepool {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.plist"];
        grid = ITReadGrid(prefs);
        status = [@{@"time":NSDate.date,@"columns":@(grid.x),@"rows":@(grid.y),@"percent":@(grid.percent)} mutableCopy];
        ITMark(@"loaded");
        Class provider = NSClassFromString(@"SBHDefaultIconListLayoutProvider");
        if (prefs[@"folderX"] || prefs[@"folderY"] || prefs[@"folderPageSize"]) {
            if ([provider instancesRespondToSelector:@selector(configureFloatyFolderConfiguration:forScreenType:layoutOptions:)]) {
                %init(ITGridOptions);
                ITMark(@"optionsAvailable");
            }
            if ([provider instancesRespondToSelector:@selector(configureFloatyFolderConfiguration:forScreenType:)]) {
                %init(ITGridBasic);
                ITMark(@"basicAvailable");
            }
        }
        ITScale = grid.percent / 100.0;
        if ((prefs[@"folderX"] || prefs[@"folderY"]) && [provider instancesRespondToSelector:@selector(layoutForIconLocation:)]) {
            %init(ITFolderLayout);
            ITMark(@"layoutProviderAvailable");
        }
        if (grid.percent != 100 || prefs[@"folderX"] || prefs[@"folderY"]) {
            %init;
        }
    }
}
