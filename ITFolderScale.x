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
@interface SBIconView : UIView
- (UIView *)_iconImageView;
- (NSString *)location;
- (UIView *)iconImageView;
@end
static CGFloat ITScale;
static char ITBase, ITApplied;

static BOOL ITInFolder(SBIconView *v) {
    NSString *loc = [v respondsToSelector:@selector(location)] ? [v location] : nil;
    if ([loc isEqual:@"SBIconLocationFolder"] || [loc isEqual:@"SBIconLocationFloatyFolder"]) return YES;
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
    if (inside) ITMark(@"folderSeen");
    UIView *image = [self respondsToSelector:@selector(_iconImageView)] ? [self _iconImageView] : nil;
    if (!image && [self respondsToSelector:@selector(iconImageView)]) image = [self iconImageView];
    if (!image) for (UIView *child in self.subviews) if ([child isKindOfClass:NSClassFromString(@"SBIconImageView")]) { image = child; break; }
    if (![image isKindOfClass:UIView.class]) return;
    NSValue *previous = objc_getAssociatedObject(image, &ITApplied);
    CGAffineTransform base = image.transform;
    BOOL ours = previous && CGAffineTransformEqualToTransform(base, previous.CGAffineTransformValue);
    if (ours) base = [objc_getAssociatedObject(image, &ITBase) CGAffineTransformValue];
    if (!inside) {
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
    ITMark(@"imageScaled");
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
        if (grid.percent != 100) {
            ITScale = grid.percent / 100.0;
            %init;
        }
    }
}
