#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#import "ITGrid.h"
static ITGrid grid;
static NSMutableDictionary *status;
static void ITMark(NSString *key) {
    @synchronized(status) {
        if (!status || status[key]) return;
        status[key] = @YES;
        static BOOL pending;
        if (pending) return;
        pending = YES;
        static dispatch_queue_t queue;
        if (!queue) queue = dispatch_queue_create("com.ishii.icontool.grid.log", DISPATCH_QUEUE_SERIAL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), queue, ^{
            NSDictionary *snapshot;
            @synchronized(status) { snapshot = [status copy]; pending = NO; }
            [snapshot writeToFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.grid.debug.plist" atomically:YES];
        });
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
static _Thread_local BOOL ITBuildingFolder;
%group ITBuildGrid
%hook SBHDefaultIconListLayoutProvider
- (id)makeLayoutForIconLocation:(id)location {
    BOOL previous = ITBuildingFolder;
    ITBuildingFolder = ITFolderLocation(location);
    @try { return %orig; }
    @finally { ITBuildingFolder = previous; }
}
%end
%hook SBIconListGridLayout
- (instancetype)initWithLayoutConfiguration:(id)configuration {
    if (ITBuildingFolder) {
        ITConfigure(configuration);
        ITMark(@"gridAtInit");
    }
    return %orig;
}
%end
%end
static char ITChecked;
%group ITFolderLayout
%hook SBHDefaultIconListLayoutProvider
- (id)layoutForIconLocation:(id)location {
    ITLayoutAPI *layout = %orig;
    if (!ITFolderLocation(location) || ![layout respondsToSelector:@selector(layoutConfiguration)]) return layout;
    if (objc_getAssociatedObject(layout, &ITChecked)) return layout;
    SBIconListGridLayoutConfiguration *c = [layout layoutConfiguration];
    if (![c respondsToSelector:@selector(numberOfPortraitColumns)] || ![c respondsToSelector:@selector(numberOfPortraitRows)]) return layout;
    objc_setAssociatedObject(layout, &ITChecked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger x = c.numberOfPortraitColumns, y = c.numberOfPortraitRows;
    if (x == (NSUInteger)grid.x && y == (NSUInteger)grid.y) { ITMark(@"gridMatched"); return layout; }
    ITMark([NSString stringWithFormat:@"provider_%lux%lu", (unsigned long)x, (unsigned long)y]);
    ITMark(NSStringFromClass([layout class]));
    ITConfigure(c);
    SBIconListGridLayoutConfiguration *actual = [layout layoutConfiguration];
    if (actual.numberOfPortraitColumns == (NSUInteger)grid.x && actual.numberOfPortraitRows == (NSUInteger)grid.y) ITMark(@"gridReadbackMatched");
    else ITMark(@"gridReadbackMismatch");
    return layout;
}
%end
%end
@interface SBIconView : UIView
- (NSString *)location;
- (id)icon;
@end
static CGFloat ITScale;
static const CGFloat ITPreviewInset = 0.10;
static _Thread_local BOOL ITInZoomCalculation;
static _Thread_local BOOL ITReadingMiniFrame;
static BOOL ITDesktopPreview(UIView *wrapper);
static char ITSource, ITRendered, ITUpdating;

static BOOL ITInFolder(SBIconView *v) {
    NSString *loc = [v respondsToSelector:@selector(location)] ? [v location] : nil;
    if (ITFolderLocation(loc)) return YES;
    for (UIView *p = v.superview; p; p = p.superview) {
        if ([p isKindOfClass:NSClassFromString(@"SBDockIconListView")] || [p isKindOfClass:NSClassFromString(@"SBRootIconListView")]) return NO;
        if ([p isKindOfClass:NSClassFromString(@"SBFolderIconListView")] || [p isKindOfClass:NSClassFromString(@"SBFloatyFolderView")]) return YES;
    }
    return NO;
}

// 保留系统预览图的画布和格心，绝不缩放整个 wrapper。
static UIImage *ITPreview(UIImage *source) {
    CGImageRef bitmap = source.CGImage;
    if (!bitmap || source.imageOrientation != UIImageOrientationUp) return source;
    size_t w = CGImageGetWidth(bitmap), h = CGImageGetHeight(bitmap);
    if (w < (size_t)grid.x || h < (size_t)grid.y || w > 1024 || h > 1024) return source;
    CGFloat s = source.scale;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = s; format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:source.size format:format];
    __block BOOL valid = YES;
    UIImage *output = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationHigh);
        for (NSInteger y = 0; y < grid.y; y++) for (NSInteger x = 0; x < grid.x; x++) {
            CGFloat l = round((CGFloat)w*x/grid.x), r = round((CGFloat)w*(x+1)/grid.x);
            CGFloat t = round((CGFloat)h*y/grid.y), b = round((CGFloat)h*(y+1)/grid.y);
            CGImageRef part = CGImageCreateWithImageInRect(bitmap, CGRectMake(l,t,r-l,b-t));
            if (!part) { valid = NO; return; }
            // 源图仍按完整网格切分，只将目标格心向内收，避免二次缩小小图标。
            const CGFloat inset = ITPreviewInset, span = 1 - 2 * inset;
            CGFloat cw = w * span / (s * grid.x), ch = h * span / (s * grid.y);
            CGRect cell = CGRectMake(w * inset / s + x*cw, h * inset / s + y*ch, cw, ch);
            CGFloat factor = MIN(ITScale / span, 1.0);
            CGRect dest = CGRectInset(cell,cw*(1-factor)/2,ch*(1-factor)/2);
            CGContextSaveGState(ctx.CGContext);
            CGContextClipToRect(ctx.CGContext, cell);
            [[UIImage imageWithCGImage:part scale:s orientation:UIImageOrientationUp] drawInRect:dest];
            CGContextRestoreGState(ctx.CGContext);
            CGImageRelease(part);
        }
    }];
    return valid && output ? output : source;
}
// 系统用外层 transform 做展开动画，内部图层单独应用用户比例。
static char ITContentBase, ITContentApplied;
static void ITScaleContents(SBIconView *view, BOOL inside) {
    NSValue *last = objc_getAssociatedObject(view, &ITContentApplied);
    if (!inside && !last) return;
    CALayer *layer = view.layer;
    CATransform3D current = layer.sublayerTransform;
    BOOL ours = last && CATransform3DEqualToTransform(current, last.CATransform3DValue);
    if (inside && ours) return;
    CATransform3D target = current;
    if (inside) {
        target = CATransform3DScale(current, ITScale, ITScale, 1);
        objc_setAssociatedObject(view, &ITContentBase, [NSValue valueWithCATransform3D:current], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &ITContentApplied, [NSValue valueWithCATransform3D:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        if (ours) target = [objc_getAssociatedObject(view, &ITContentBase) CATransform3DValue];
        objc_setAssociatedObject(view, &ITContentBase, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &ITContentApplied, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!ours) return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = target;
    [CATransaction commit];
    if (inside) ITMark(@"folderContentScaled");
}
// 动画代理视图未必带 Folder 位置。仅在内部文件夹过渡期间标记，结束后按真实位置恢复。
static char ITZoomOwner, ITZoomViews;
static BOOL ITNeedsScale(SBIconView *view) {
    return objc_getAssociatedObject(view, &ITZoomOwner) != nil || ITInFolder(view);
}
%group ITInnerZoom
%hook _SBInnerFolderIconZoomAnimator
- (void)_calculateZoomedOffset:(CGPoint *)offset scale:(CGPoint *)scale forIcon:(id)icon withView:(id)view {
    if ([view isKindOfClass:NSClassFromString(@"SBIconView")] && ![icon isKindOfClass:NSClassFromString(@"SBFolderIcon")]) {
        NSHashTable *views = objc_getAssociatedObject(self, &ITZoomViews);
        if (!views) {
            views = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(self, &ITZoomViews, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [views addObject:view];
        objc_setAssociatedObject(view, &ITZoomOwner, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ITScaleContents(view, YES);
        ITMark(@"zoomViewScaled");
    } else ITMark(@"zoomViewOther");
    BOOL prior = ITInZoomCalculation;
    ITInZoomCalculation = YES;
    @try { %orig; } @finally { ITInZoomCalculation = prior; }
}
- (void)_cleanupAnimation {
    NSHashTable *views = objc_getAssociatedObject(self, &ITZoomViews);
    %orig;
    for (SBIconView *view in views.allObjects) {
        if (objc_getAssociatedObject(view, &ITZoomOwner) != views) continue;
        objc_setAssociatedObject(view, &ITZoomOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // 临时图标可能仍在最后一帧，等待其重新挂载或设置位置时再复原。
        if (ITInFolder(view)) ITScaleContents(view, YES);
        else if (view.window && [view respondsToSelector:@selector(location)] && [view.location isKindOfClass:NSString.class] && ([view.location containsString:@"Root"] || [view.location containsString:@"Dock"])) ITScaleContents(view, NO);
    }
    objc_setAssociatedObject(self, &ITZoomViews, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ITMark(@"zoomFinished");
}
%end
%end
%group ITLocationScale
%hook SBIconView
- (void)setLocation:(NSString *)location {
    %orig;
    if (location) ITScaleContents(self, ITFolderLocation(location) || objc_getAssociatedObject(self, &ITZoomOwner) != nil);
}
%end
%end
%hook SBIconView
- (void)didMoveToSuperview {
    %orig;
    if (self.superview) ITScaleContents(self, ITNeedsScale(self));
}
- (void)layoutSubviews {
    ITScaleContents(self, ITNeedsScale(self));
    %orig;
}
%end

@interface _SBIconGridWrapperView : UIImageView @end
static void ITApplyPreview(UIImageView *wrapper, BOOL onDesktop, UIImage *current, UIImage *last, UIImage *source);
static void ITUpdatePreview(UIImageView *wrapper) {
    if (objc_getAssociatedObject(wrapper, &ITUpdating)) return;
    UIImage *current = wrapper.image;
    UIImage *last = objc_getAssociatedObject(wrapper, &ITRendered);
    UIImage *source = last && current == last ? objc_getAssociatedObject(wrapper, &ITSource) : current;
    BOOL onDesktop = ITDesktopPreview(wrapper);
    ITApplyPreview(wrapper, onDesktop, current, last, source);
}
static BOOL ITDesktopPreview(UIView *wrapper) {
    BOOL onDesktop = NO;
    for (UIView *v = wrapper.superview; v; v = v.superview) {
        if ([v isKindOfClass:NSClassFromString(@"SBIconView")]) {
            SBIconView *host = (SBIconView *)v;
            NSString *loc = [host respondsToSelector:@selector(location)] ? host.location : nil;
            onDesktop = [loc isEqual:@"SBIconLocationRoot"] || [loc isEqual:@"SBIconLocationRootWithWidgets"] || [loc isEqual:@"Root"];
        }
        if ([v isKindOfClass:NSClassFromString(@"SBDockIconListView")] || [v isKindOfClass:NSClassFromString(@"SBFloatingDockView")]) { onDesktop = NO; break; }
        if ([v isKindOfClass:NSClassFromString(@"SBRootIconListView")]) { onDesktop = YES; break; }
    }
    return onDesktop;
}
static void ITApplyPreview(UIImageView *wrapper, BOOL onDesktop, UIImage *current, UIImage *last, UIImage *source) {
    if (onDesktop && last && last == current) return;
    if (!onDesktop && !last) return;
    UIImage *next = source;
    if (onDesktop && source) {
        next = last && source == objc_getAssociatedObject(wrapper, &ITSource) ? last : ITPreview(source);
    }
    objc_setAssociatedObject(wrapper, &ITSource, onDesktop ? source : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(wrapper, &ITRendered, onDesktop ? next : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (next == current) return;
    objc_setAssociatedObject(wrapper, &ITUpdating, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView performWithoutAnimation:^{ wrapper.image = next; }];
    objc_setAssociatedObject(wrapper, &ITUpdating, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (onDesktop) ITMark(@"previewCellsScaled");
}
// 仅改动画查询的中心坐标，不改变缩略图尺寸；嵌套查询只计算一次。
@interface SBFolderIconImageView : UIView @end
static CGRect ITLanding(UIView *view, CGRect frame) {
    CGRect bounds = view.bounds;
    if (!ITDesktopPreview(view) || CGRectIsEmpty(frame) || !CGRectContainsPoint(bounds, CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)))) return frame;
    ITMark(@"previewLandingAdjusted");
    return CGRectOffset(frame, 2*ITPreviewInset*(CGRectGetMidX(bounds)-CGRectGetMidX(frame)), 2*ITPreviewInset*(CGRectGetMidY(bounds)-CGRectGetMidY(frame)));
}
%group ITMiniFrame
%hook SBFolderIconImageView
- (CGRect)frameForMiniIconAtIndex:(NSUInteger)index {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect frame = %orig; return ITLanding(self, frame); }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
%group ITMiniPath
%hook SBFolderIconImageView
- (CGRect)frameForMiniIconAtIndexPath:(id)path {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect frame = %orig; return ITLanding(self, frame); }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
%group ITMiniGrid
%hook _SBIconGridWrapperView
- (void)setImage:(UIImage *)image {
    %orig;
    ITUpdatePreview(self);
}
- (void)layoutSubviews {
    %orig;
    ITUpdatePreview(self);
}
%end
%end

#import "prefs/ITSnapshots.h"
static dispatch_source_t ITBackupTimer;
static void ITStartBackupTimer(void) {
    dispatch_queue_t queue = dispatch_queue_create("com.ishii.icontool.backup", DISPATCH_QUEUE_SERIAL);
    ITBackupTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    if (!ITBackupTimer) return;
    dispatch_async(queue, ^{
        ITSnapshots *store = [[ITSnapshots alloc] initWithLayout:@"/var/mobile/Library/SpringBoard/IconState.plist" preferences:@"/var/mobile/Library/Preferences/com.ishii.icontool.plist" directory:@"/var/mobile/Library/IconTool/Backups"];
        void (^schedule)(NSTimeInterval) = ^(NSTimeInterval delay) {
            int64_t ns = (int64_t)(MIN(72*3600, ceil(delay)) * NSEC_PER_SEC);
            dispatch_source_set_timer(ITBackupTimer, dispatch_walltime(NULL, ns), DISPATCH_TIME_FOREVER, 10ULL*NSEC_PER_SEC);
        };
        dispatch_source_set_event_handler(ITBackupTimer, ^{
            @autoreleasepool {
                NSString *error = [store updateAutomaticAt:NSDate.date];
                if (error) NSLog(@"[IconTool] %@",error);
                NSTimeInterval remaining = error ? 0 : [store automaticDelayAt:NSDate.date];
                schedule(remaining > 0 ? remaining : 72*3600);
            }
        });
        schedule(MAX(60, [store automaticDelayAt:NSDate.date]));
        dispatch_resume(ITBackupTimer);
    });
}
%ctor {
    @autoreleasepool {
        ITStartBackupTimer();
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
            if ([provider instancesRespondToSelector:@selector(makeLayoutForIconLocation:)] && [NSClassFromString(@"SBIconListGridLayout") instancesRespondToSelector:@selector(initWithLayoutConfiguration:)]) {
                %init(ITBuildGrid);
                ITMark(@"gridBuilderAvailable");
            }
            %init(ITFolderLayout);
            ITMark(@"layoutProviderAvailable");
        }
        if (grid.percent != 100) {
            Class animator = NSClassFromString(@"_SBInnerFolderIconZoomAnimator");
            if ([animator instancesRespondToSelector:@selector(_calculateZoomedOffset:scale:forIcon:withView:)] && [animator instancesRespondToSelector:@selector(_cleanupAnimation)]) {
                %init(ITInnerZoom);
                ITMark(@"innerZoomAvailable");
            }
            if ([NSClassFromString(@"SBIconView") instancesRespondToSelector:@selector(setLocation:)]) {
                %init(ITLocationScale);
            }
            if (NSClassFromString(@"_SBIconGridWrapperView")) {
                Class cover = NSClassFromString(@"SBFolderIconImageView");
                if ([cover instancesRespondToSelector:@selector(frameForMiniIconAtIndex:)]) {
                    %init(ITMiniFrame);
                }
                if ([cover instancesRespondToSelector:@selector(frameForMiniIconAtIndexPath:)]) {
                    %init(ITMiniPath);
                }
                %init(ITMiniGrid);
                ITMark(@"miniGridAvailable");
            }
            %init;
        }
    }
}
