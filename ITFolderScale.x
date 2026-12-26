#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

#import "ITGrid.h"
static ITGrid grid;
static Class ITDockList, ITRootList, ITFolderList, ITFloatyFolder, ITFloatingDock, ITIconClass, ITFolderClass;
static CGFloat ITScale;
typedef struct { CGSize size; CGFloat scale; CGFloat cornerRadius; } ITIconImageInfo;
@interface SBIconListGridLayoutConfiguration : NSObject
@property(nonatomic) NSUInteger numberOfPortraitColumns, numberOfPortraitRows, numberOfLandscapeColumns, numberOfLandscapeRows;
- (ITIconImageInfo)iconImageInfo;
- (void)setIconImageInfo:(ITIconImageInfo)info;
- (void)setNumberOfPortraitColumns:(NSUInteger)value;
- (void)setNumberOfPortraitRows:(NSUInteger)value;
- (void)setNumberOfLandscapeColumns:(NSUInteger)value;
- (void)setNumberOfLandscapeRows:(NSUInteger)value;
@end
static BOOL ITNativeScale;
static BOOL ITUsesGridImageCover;
static BOOL ITFolderInfoBaseReady;
static ITIconImageInfo ITFolderInfoBase;
static BOOL ITInfoEqual(ITIconImageInfo a, ITIconImageInfo b) {
    return fabs(a.size.width-b.size.width) < 0.001 && fabs(a.size.height-b.size.height) < 0.001 &&
           fabs(a.scale-b.scale) < 0.001 && fabs(a.cornerRadius-b.cornerRadius) < 0.001;
}
// 直接改系统布局配置里的图标图像尺寸：展开后的图标由 SpringBoard 原生布局缩小，
// 任何附加在图标位上的底板/装饰、标签位置和开合动画都会一起按真实尺寸走。
// 系统/插件会复制配置对象，复制品拿不到关联对象；用首次见到的未缩放值作基准，
// 无论配置被调用多少次、复制多少份，都只缩到 base * ITScale，避免重复缩小。
static void ITScaleGridConfig(SBIconListGridLayoutConfiguration *c) {
    if (!ITNativeScale || ITScale == 1.0 || !c) return;
    if (![c respondsToSelector:@selector(setIconImageInfo:)] || ![c respondsToSelector:@selector(iconImageInfo)]) return;
    ITIconImageInfo cur = [c iconImageInfo];
    if (cur.size.width <= 1 || cur.size.height <= 1) return;
    if (!ITFolderInfoBaseReady) {
        ITFolderInfoBase = cur;
        ITFolderInfoBaseReady = YES;
    }
    ITIconImageInfo target = ITFolderInfoBase;
    target.size.width *= ITScale;
    target.size.height *= ITScale;
    target.cornerRadius *= ITScale;
    if (ITInfoEqual(cur, target)) return;
    [c setIconImageInfo:target];
}
static void ITConfigure(SBIconListGridLayoutConfiguration *c) {
    if (![c respondsToSelector:@selector(setNumberOfPortraitColumns:)] || ![c respondsToSelector:@selector(setNumberOfPortraitRows:)]) return;
    c.numberOfPortraitColumns = grid.x;
    c.numberOfPortraitRows = grid.y;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeColumns:)]) c.numberOfLandscapeColumns = grid.x;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeRows:)]) c.numberOfLandscapeRows = grid.y;
    ITScaleGridConfig(c);
}
%group ITGridOptions
%hook SBHDefaultIconListLayoutProvider
- (void)configureFloatyFolderConfiguration:(id)c forScreenType:(NSUInteger)t layoutOptions:(NSUInteger)o {
    %orig;
    ITConfigure(c);
    ITScaleGridConfig(c);
}
%end
%end
%group ITGridBasic
%hook SBHDefaultIconListLayoutProvider
- (void)configureFloatyFolderConfiguration:(id)c forScreenType:(NSUInteger)t {
    %orig;
    ITConfigure(c);
    ITScaleGridConfig(c);
}
%end
%end
@interface ITLayoutAPI : NSObject
- (SBIconListGridLayoutConfiguration *)layoutConfiguration;
@end
static BOOL ITFolderLocation(id loc) {
    return [loc isEqual:@"SBIconLocationFolder"] || [loc isEqual:@"SBIconLocationFloatyFolder"] || [loc isEqual:@"Folder"] || [loc isEqual:@"FloatyFolder"];
}
static ITGrid ITDesktopGrid;
static BOOL ITDesktopEnabled, ITFolderEnabled;
static ITIconImageInfo ITDesktopBase;
static CGFloat ITDesktopFactor, ITDesktopEffective = 1.0;
static void ITConfigureFolderIconCover(SBIconListGridLayoutConfiguration *c) {
    if (!ITFolderEnabled || ![c respondsToSelector:@selector(setNumberOfPortraitColumns:)] ||
        ![c respondsToSelector:@selector(setNumberOfPortraitRows:)]) return;
    c.numberOfPortraitColumns = grid.x;
    c.numberOfPortraitRows = grid.y;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeColumns:)]) c.numberOfLandscapeColumns = grid.x;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeRows:)]) c.numberOfLandscapeRows = grid.y;
}
%group ITFolderIconOptionsWithOptions
%hook SBHDefaultIconListLayoutProvider
- (void)configureFolderIconConfiguration:(id)c forScreenType:(NSUInteger)t numberOfRows:(NSUInteger)r layoutOptions:(NSUInteger)o {
    %orig;
    ITConfigureFolderIconCover(c);
}
%end
%end
%group ITFolderIconOptionsBasic
%hook SBHDefaultIconListLayoutProvider
- (void)configureFolderIconConfiguration:(id)c forScreenType:(NSUInteger)t numberOfRows:(NSUInteger)r {
    %orig;
    ITConfigureFolderIconCover(c);
}
%end
%end
static BOOL ITDesktopLocation(id loc) {
    return [loc isEqual:@"SBIconLocationRoot"] || [loc isEqual:@"SBIconLocationRootWithWidgets"] ||
           [loc isEqual:@"Root"] || [loc isEqual:@"RootWithWidgets"];
}
// Separate native image metrics: never reuse the open-folder size for a home-screen icon.
static void ITConfigureDesktop(SBIconListGridLayoutConfiguration *c) {
    if (!ITDesktopEnabled || ![c respondsToSelector:@selector(setNumberOfPortraitColumns:)] ||
        ![c respondsToSelector:@selector(setNumberOfPortraitRows:)]) return;
    c.numberOfPortraitColumns = ITDesktopGrid.x;
    c.numberOfPortraitRows = ITDesktopGrid.y;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeColumns:)]) c.numberOfLandscapeColumns = ITDesktopGrid.y;
    if ([c respondsToSelector:@selector(setNumberOfLandscapeRows:)]) c.numberOfLandscapeRows = ITDesktopGrid.x;
    if (![c respondsToSelector:@selector(iconImageInfo)] || ![c respondsToSelector:@selector(setIconImageInfo:)]) return;
    ITIconImageInfo current = [c iconImageInfo];
    if (!(current.size.width > 1 && current.size.height > 1)) return;
    // 以本进程首次见到的原始桌面图标尺寸为基准；重复配置时不会逐次缩小。
    if (ITDesktopBase.size.width == 0) ITDesktopBase = current;
    ITIconImageInfo target = ITDesktopBase;
    CGFloat width = CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat fit = (width - 16.0) / ITDesktopGrid.x - 4.0;
    CGFloat factor = fit > 0 ? MIN(ITDesktopFactor, fit / ITDesktopBase.size.width) : ITDesktopFactor;
    ITDesktopEffective = factor;
    target.size.width *= factor;
    target.size.height *= factor;
    target.cornerRadius *= factor;
    if (!ITInfoEqual(current, target)) [c setIconImageInfo:target];
}
static _Thread_local BOOL ITBuildingFolder, ITBuildingRoot;
%group ITDesktopOptionsWithOptions
%hook SBHDefaultIconListLayoutProvider
- (void)configureRootFolderConfiguration:(id)c forScreenType:(NSUInteger)t layoutOptions:(NSUInteger)o {
    %orig;
    ITConfigureDesktop(c);
}
%end
%end
%group ITDesktopOptionsBasic
%hook SBHDefaultIconListLayoutProvider
- (void)configureRootFolderConfiguration:(id)c forScreenType:(NSUInteger)t {
    %orig;
    ITConfigureDesktop(c);
}
%end
%end
%group ITBuildGrid
%hook SBHDefaultIconListLayoutProvider
- (id)makeLayoutForIconLocation:(id)location {
    BOOL previous = ITBuildingFolder, previousRoot = ITBuildingRoot;
    ITBuildingFolder = ITFolderEnabled && ITFolderLocation(location);
    ITBuildingRoot = ITDesktopEnabled && ITDesktopLocation(location);
    @try { return %orig; }
    @finally { ITBuildingFolder = previous; ITBuildingRoot = previousRoot; }
}
%end
%hook SBIconListGridLayout
- (instancetype)initWithLayoutConfiguration:(id)configuration {
    if (ITBuildingFolder) ITConfigure(configuration);
    else if (ITBuildingRoot) ITConfigureDesktop(configuration);
    return %orig;
}
%end
%end
static char ITChecked;
%group ITFolderLayout
%hook SBHDefaultIconListLayoutProvider
- (id)layoutForIconLocation:(id)location {
    ITLayoutAPI *layout = %orig;
    BOOL desktop = ITDesktopEnabled && ITDesktopLocation(location);
    if ((!desktop && !(ITFolderEnabled && ITFolderLocation(location))) || ![layout respondsToSelector:@selector(layoutConfiguration)]) return layout;
    if (objc_getAssociatedObject(layout, &ITChecked)) return layout;
    SBIconListGridLayoutConfiguration *c = [layout layoutConfiguration];
    if (![c respondsToSelector:@selector(numberOfPortraitColumns)] || ![c respondsToSelector:@selector(numberOfPortraitRows)]) return layout;
    objc_setAssociatedObject(layout, &ITChecked, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (desktop) {
        ITConfigureDesktop(c);
        return layout;
    }
    NSUInteger x = c.numberOfPortraitColumns, y = c.numberOfPortraitRows;
    if (x != (NSUInteger)grid.x || y != (NSUInteger)grid.y) ITConfigure(c);
    else ITScaleGridConfig(c);
    return layout;
}
%end
%end
@interface SBIconView : UIView
- (NSString *)location;
@end
// 封面安全区留白比例(四边)。0.10 时 5×5 四角小图标仍被封面遮罩切到一点,0.14 给足余量;
// 缩略图总尺寸维持 13*ITScale=9.1pt 不变,只是把整组格子向中心收拢。
static const CGFloat ITPreviewInset = 0.20;
static _Thread_local NSInteger ITInZoomCalculation;
static _Thread_local BOOL ITReadingMiniFrame;
static char ITSource, ITRendered, ITUpdating;
static void ITDiagWriteString(NSString *s);


static BOOL ITInFolder(SBIconView *v) {
    // 预加载和复用时 location 可能滞后，以最近的实际容器为准。
    for (UIView *p = v.superview; p; p = p.superview) {
        if ([p isKindOfClass:ITFolderList] || [p isKindOfClass:ITFloatyFolder]) return YES;
        if ([p isKindOfClass:ITRootList] || [p isKindOfClass:ITDockList] || [p isKindOfClass:ITFloatingDock]) return NO;
    }
    return [v respondsToSelector:@selector(location)] && ITFolderLocation(v.location);
}

// 保留系统预览图的画布和格心，绝不缩放整个 wrapper。
// 封面图是 SBIconGridImage 时按它自己的行列切分：布局改到 5×5 以上后，
// 系统封面网格未必跟文件夹展开网格同尺寸，按展开网格切会把小图标切坏。
@interface UIImage (ITGridImageMetrics)
- (id)listLayout;
- (NSUInteger)numberOfCells;
- (NSUInteger)numberOfColumns;
- (NSUInteger)numberOfRows;
@end
static UIImage *ITPreviewSize(UIImage *source, CGSize size) {
    CGImageRef bitmap = source.CGImage;
    if (!bitmap) return source;
    if (size.width < 1 || size.height < 1) size = source.size;
    size_t w = CGImageGetWidth(bitmap), h = CGImageGetHeight(bitmap);
    BOOL metrics = [source respondsToSelector:@selector(numberOfColumns)] && [source respondsToSelector:@selector(numberOfRows)];
    NSUInteger cols = metrics ? [source numberOfColumns] : (NSUInteger)grid.x;
    NSUInteger rows = metrics ? [source numberOfRows] : (NSUInteger)grid.y;
    if (!cols || !rows || cols > 16 || rows > 16) { cols = (NSUInteger)grid.x; rows = (NSUInteger)grid.y; }
    // 密集网格（5×5/6×6）的源画布像素可能超过 1024，之前的上限会让预览直接退回原图导致外圈被裁。
    if (w < cols || h < rows || w > 4096 || h > 4096) return source;
    CGFloat s = source.scale;
    // SBIconGridImage 的原生日格坐标包含真实留白和间距；直接均分整张画布会把
    // 小图标挤到圆角外。没有该接口时退回均分。
    id layout = metrics && [source respondsToSelector:@selector(listLayout)] ? [source listLayout] : nil;
    NSUInteger cells = [source respondsToSelector:@selector(numberOfCells)] ? [source numberOfCells] : cols * rows;
    SEL rectSel = NSSelectorFromString(@"rectAtIndex:inLayout:maxCount:");
    Class gridClass = [source class];
    BOOL nativeRects = layout && [gridClass respondsToSelector:rectSel];
    CGRect (*rectFn)(id, SEL, NSUInteger, id, NSUInteger) = (void *)objc_msgSend;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = s; format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    const CGFloat inset = ITPreviewInset, span = 1 - 2 * inset;
    __block BOOL valid = YES;
    UIImage *output = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationHigh);
        // 所有格子坐标都按源画布(77pt)计算;输出画布尺寸不同时用 CTM 等比映射,
        // 这样 wrapper 实际 bounds 是 64 还是 77,内容布局比例完全一致。
        CGContextScaleCTM(ctx.CGContext, size.width / source.size.width, size.height / source.size.height);
        CGFloat cw = w * span / (s * cols), ch = h * span / (s * rows);
        for (NSInteger y = 0; y < (NSInteger)rows; y++) for (NSInteger x = 0; x < (NSInteger)cols; x++) {
            NSUInteger index = (NSUInteger)y * cols + (NSUInteger)x;
            CGRect cell = CGRectMake(w * inset / s + x*cw, h * inset / s + y*ch, cw, ch);
            CGRect src = CGRectZero;
            BOOL haveNative = nativeRects && index < cells;
            if (haveNative) {
                src = rectFn(gridClass, rectSel, index, layout, MAX(cells, (NSUInteger)1));
                if (CGRectIsEmpty(src) || CGRectIsNull(src) || src.size.width <= 0 || src.size.height <= 0 ||
                    src.origin.x < -0.5 || src.origin.y < -0.5 || CGRectGetMaxX(src) > w/s + 0.5 || CGRectGetMaxY(src) > h/s + 0.5) {
                    haveNative = NO;
                }
            }
            if (haveNative) {
                CGFloat cx = w/(2*s), cy = h/(2*s);
                CGRect mapped = CGRectMake(cx + (src.origin.x - cx)*span, cy + (src.origin.y - cy)*span,
                                           src.size.width*span, src.size.height*span);
                CGRect safe = CGRectMake(w * inset / s, h * inset / s, w * span / s, h * span / s);
                // 原生格坐标映射后必须完整落在 80% 安全区内；越界就退回等分网格，
                // 保证外圈图标不被圆角遮罩裁掉。
                if (CGRectContainsRect(CGRectInset(safe, -0.5, -0.5), mapped)) cell = mapped;
                else haveNative = NO;
            }
            if (!haveNative) {
                CGFloat l = round((CGFloat)w*x/cols), r = round((CGFloat)w*(x+1)/cols);
                CGFloat t = round((CGFloat)h*y/rows), b = round((CGFloat)h*(y+1)/rows);
                src = CGRectMake(l/s, t/s, (r-l)/s, (b-t)/s);
            }
            CGRect px = CGRectMake(round(src.origin.x*s), round(src.origin.y*s), round(src.size.width*s), round(src.size.height*s));
            px = CGRectIntersection(px, CGRectMake(0, 0, w, h));
            if (CGRectIsEmpty(px)) continue;
            CGImageRef part = CGImageCreateWithImageInRect(bitmap, px);
            if (!part) { valid = NO; return; }
            CGFloat factor = MIN(ITScale / span, 1.0);
            CGRect dest = CGRectInset(cell, cell.size.width*(1-factor)/2, cell.size.height*(1-factor)/2);
            CGContextSaveGState(ctx.CGContext);
            CGContextClipToRect(ctx.CGContext, cell);
            [[UIImage imageWithCGImage:part scale:s orientation:UIImageOrientationUp] drawInRect:dest];
            CGContextRestoreGState(ctx.CGContext);
            CGImageRelease(part);
        }
    }];
    return valid && output ? output : source;
}
// 展开动画期间系统会自己操作外层 transform，此阶段只缩放内部图层，避免互相覆盖；
// 静止在文件夹内时直接缩放整个 layer，让人工/系统图标底板与外圈一起缩小，不留透明边框。
static char ITZoomOwner, ITZoomViews, ITZoomStamp, ITZoomTimer;
static char ITContentBase, ITContentApplied, ITLayerBase, ITLayerApplied;
// 展开动画的清理回调在部分系统版本不会回调。只把标记后 0.8 秒内视为动画期，
// 超时的关联标记自动失效并清掉，否则文件夹内图标会一直走旧的子层缩放。
static BOOL ITZoomFresh(SBIconView *view) {
    if (!objc_getAssociatedObject(view, &ITZoomOwner)) return NO;
    NSNumber *stamp = objc_getAssociatedObject(view, &ITZoomStamp);
    if (stamp && CACurrentMediaTime() - stamp.doubleValue < 0.8) return YES;
    objc_setAssociatedObject(view, &ITZoomOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &ITZoomStamp, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return NO;
}
static void ITRemoveSublayerScale(SBIconView *view) {
    NSValue *last = objc_getAssociatedObject(view, &ITContentApplied);
    if (!last) return;
    CALayer *layer = view.layer;
    if (CATransform3DEqualToTransform(layer.sublayerTransform, last.CATransform3DValue)) {
        NSValue *base = objc_getAssociatedObject(view, &ITContentBase);
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        layer.sublayerTransform = base ? base.CATransform3DValue : CATransform3DIdentity;
        [CATransaction commit];
    }
    objc_setAssociatedObject(view, &ITContentBase, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &ITContentApplied, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void ITRemoveLayerScale(SBIconView *view) {
    NSValue *last = objc_getAssociatedObject(view, &ITLayerApplied);
    if (!last) return;
    CALayer *layer = view.layer;
    if (CATransform3DEqualToTransform(layer.transform, last.CATransform3DValue)) {
        NSValue *base = objc_getAssociatedObject(view, &ITLayerBase);
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        layer.transform = base ? base.CATransform3DValue : CATransform3DIdentity;
        [CATransaction commit];
    }
    objc_setAssociatedObject(view, &ITLayerBase, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &ITLayerApplied, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void ITApplySublayerScale(SBIconView *view, CGFloat factor) {
    CALayer *layer = view.layer;
    NSValue *last = objc_getAssociatedObject(view, &ITContentApplied);
    CATransform3D current = layer.sublayerTransform;
    if (last && CATransform3DEqualToTransform(current, last.CATransform3DValue)) {
        NSValue *base = objc_getAssociatedObject(view, &ITContentBase);
        if (base) current = base.CATransform3DValue;
    }
    CATransform3D target = CATransform3DScale(current, factor, factor, 1);
    if (CATransform3DEqualToTransform(layer.sublayerTransform, target)) return;
    objc_setAssociatedObject(view, &ITContentBase, [NSValue valueWithCATransform3D:current], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &ITContentApplied, [NSValue valueWithCATransform3D:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    layer.sublayerTransform = target;
    [CATransaction commit];
}
static void ITApplyLayerScale(SBIconView *view) {
    CALayer *layer = view.layer;
    NSValue *last = objc_getAssociatedObject(view, &ITLayerApplied);
    CATransform3D current = layer.transform;
    if (last && CATransform3DEqualToTransform(current, last.CATransform3DValue)) return;
    CATransform3D target = CATransform3DScale(current, ITScale, ITScale, 1);
    objc_setAssociatedObject(view, &ITLayerBase, [NSValue valueWithCATransform3D:current], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &ITLayerApplied, [NSValue valueWithCATransform3D:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    layer.transform = target;
    [CATransaction commit];
}
static void ITScaleContents(SBIconView *view, BOOL inside) {
    if (ITNativeScale || (!ITDesktopEnabled && ITScale == 1.0)) return;
    if (!inside || ITScale == 1.0) {
        ITRemoveLayerScale(view);
        if (!inside && ITDesktopEnabled && [view respondsToSelector:@selector(location)] && ITDesktopLocation(view.location)) {
            for (UIView *p = view.superview; p; p = p.superview) {
                if ([p isKindOfClass:ITDockList] || [p isKindOfClass:ITFloatingDock] || [p isKindOfClass:ITFolderList]) break;
                if ([p isKindOfClass:ITRootList]) {
                    CGFloat fit = (CGRectGetWidth(p.bounds) - 16.0) / ITDesktopGrid.x - 4.0;
                    CGFloat w = CGRectGetWidth(view.bounds);
                    if (w > 0 && w <= 90 && fit > 0) {
                        CGFloat scale = MIN(ITDesktopFactor, fit / w);
                        if (scale < 1.0) { ITApplySublayerScale(view, scale); return; }
                    }
                    break;
                }
            }
        }
        ITRemoveSublayerScale(view);
        return;
    }
    if (ITZoomFresh(view)) {
        ITRemoveLayerScale(view);
        ITApplySublayerScale(view, ITScale);
    } else {
        ITRemoveSublayerScale(view);
        ITApplyLayerScale(view);
    }
}
// 动画代理视图未必带 Folder 位置。仅在内部文件夹过渡期间标记，结束后按真实位置恢复。
static BOOL ITNeedsScale(SBIconView *view) {
    return ITZoomFresh(view) || ITInFolder(view);
}
static char ITZoomDbgKey;
static NSString *ITLayerScaleStr(SBIconView *view) {
    NSString *loc = [view respondsToSelector:@selector(location)] ? (view.location ?: @"nil") : @"?";
    return [NSString stringWithFormat:@"loc=%@ layer=%.3f sub=%.3f frame=%.1f,%.1f,%.1fx%.1f",
            loc, view.layer.transform.m11, view.layer.sublayerTransform.m11,
            view.frame.origin.x, view.frame.origin.y, view.frame.size.width, view.frame.size.height];
}
%group ITInnerZoom
%hook _SBInnerFolderIconZoomAnimator
// 动画准备和逐帧更新都可能读取封面小图标坐标；整个过程中都按预览后的落点计算，
// 否则关闭动画最后会从原尺寸突然跳到缩小后的封面缩略图。
- (void)_prepareAnimation {
    NSInteger prior = ITInZoomCalculation;
    ITInZoomCalculation = prior + 1;
    @try { %orig; } @finally { ITInZoomCalculation = prior; }
}
- (void)_setAnimationFraction:(double)fraction {
    NSInteger prior = ITInZoomCalculation;
    ITInZoomCalculation = prior + 1;
    @try { %orig; } @finally { ITInZoomCalculation = prior; }
}
- (void)_calculateZoomedOffset:(CGPoint *)offset scale:(CGPoint *)scale forIcon:(id)icon withView:(id)view {
    if ([view isKindOfClass:ITIconClass] && ![icon isKindOfClass:ITFolderClass]) {
        NSHashTable *views = objc_getAssociatedObject(self, &ITZoomViews);
        if (!views) {
            views = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(self, &ITZoomViews, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (objc_getAssociatedObject(view, &ITZoomOwner) != views) {
            [views addObject:view];
            objc_setAssociatedObject(view, &ITZoomOwner, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(view, &ITZoomStamp, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ITScaleContents(view, YES);
        if (!objc_getAssociatedObject(view, &ITZoomDbgKey)) {
            objc_setAssociatedObject(view, &ITZoomDbgKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ITDiagWriteString([NSString stringWithFormat:@"[ZOOMCALC] icon=%@ %@\n", NSStringFromClass([icon class]), ITLayerScaleStr(view)]);
        }
        if (!objc_getAssociatedObject(self, &ITZoomTimer)) {
            objc_setAssociatedObject(self, &ITZoomTimer, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSHashTable *watched = views;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.95 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                for (SBIconView *v in watched.allObjects) {
                    if (!ITZoomFresh(v) && v.window) ITScaleContents(v, ITNeedsScale(v));
                }
            });
        }
    }
    NSInteger prior = ITInZoomCalculation;
    ITInZoomCalculation = prior + 1;
    @try { %orig; } @finally { ITInZoomCalculation = prior; }
}
- (void)_cleanupAnimation {
    NSHashTable *views = objc_getAssociatedObject(self, &ITZoomViews);
    NSArray *preViews = views.allObjects;
    ITDiagWriteString([NSString stringWithFormat:@"[ZOOMCLEAN] before n=%lu %@\n",
        (unsigned long)preViews.count, preViews.count ? ITLayerScaleStr(preViews.firstObject) : @"-"]);
    %orig;
    ITDiagWriteString([NSString stringWithFormat:@"[ZOOMCLEAN] after n=%lu %@\n",
        (unsigned long)preViews.count, preViews.count ? ITLayerScaleStr(preViews.firstObject) : @"-"]);
    for (SBIconView *view in views.allObjects) {
        if (objc_getAssociatedObject(view, &ITZoomOwner) != views) continue;
        objc_setAssociatedObject(view, &ITZoomOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &ITZoomStamp, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // 临时图标可能仍在最后一帧，等待其重新挂载或设置位置时再复原。
        if (ITInFolder(view)) ITScaleContents(view, YES);
        else if (view.window && [view respondsToSelector:@selector(location)] && [view.location isKindOfClass:NSString.class] && ([view.location containsString:@"Root"] || [view.location containsString:@"Dock"])) ITScaleContents(view, NO);
    }
    objc_setAssociatedObject(self, &ITZoomViews, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end
%end
// 相邻页可能在展开动画前已挂载，翻页时不再收到图标布局回调。
static void ITRefreshLoadedIcons(UIView *parent) {
    for (UIView *child in parent.subviews) {
        if ([child isKindOfClass:ITIconClass]) {
            ITScaleContents((SBIconView *)child, YES);
        } else if (![child isKindOfClass:ITDockList] && ![child isKindOfClass:ITFloatingDock] && ![child isKindOfClass:ITRootList]) {
            ITRefreshLoadedIcons(child);
        }
    }
}
@interface SBFloatyFolderView : UIView
- (UIScrollView *)scrollView;
@end
%group ITFolderPaging
%hook SBFloatyFolderView
- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll {
    %orig;
    if (scroll && scroll == self.scrollView) ITRefreshLoadedIcons(scroll);
}
- (void)_currentPageIndexDidChange {
    %orig;
    __weak SBFloatyFolderView *folder = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SBFloatyFolderView *visible = folder;
        if (visible.window) ITRefreshLoadedIcons(visible.scrollView);
    });
}
%end
%end
%group ITLocationScale
%hook SBIconView
- (void)setLocation:(NSString *)location {
    %orig;
    if (location) ITScaleContents(self, ITNeedsScale(self));
}
%end
%end
static char ITLabelBaseKey;
static void ITUpdateDesktopLabel(SBIconView *view) {
    BOOL onRoot = NO;
    for (UIView *p = view.superview; p; p = p.superview) {
        if ([p isKindOfClass:ITDockList] || [p isKindOfClass:ITFloatingDock] || [p isKindOfClass:ITFolderList]) { onRoot = NO; break; }
        if ([p isKindOfClass:ITRootList]) { onRoot = YES; break; }
    }
    NSMutableArray *stack = [NSMutableArray arrayWithObject:view];
    while (stack.count) {
        UIView *v = [stack lastObject]; [stack removeLastObject];
        if ([v isKindOfClass:UILabel.class]) {
            NSValue *baseVal = objc_getAssociatedObject(v, &ITLabelBaseKey);
            CGAffineTransform base = baseVal ? baseVal.CGAffineTransformValue : v.transform;
            if (!baseVal) objc_setAssociatedObject(v, &ITLabelBaseKey, [NSValue valueWithCGAffineTransform:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CGAffineTransform target = onRoot && ITDesktopEnabled
                ? CGAffineTransformScale(base, ITDesktopEffective, ITDesktopEffective) : base;
            if (!CGAffineTransformEqualToTransform(v.transform, target)) {
                [CATransaction begin]; [CATransaction setDisableActions:YES];
                v.transform = target;
                [CATransaction commit];
            }
        }
        [stack addObjectsFromArray:v.subviews];
    }
}
%hook SBIconView
- (void)didMoveToSuperview {
    %orig;
    if (self.superview) { ITScaleContents(self, ITNeedsScale(self)); ITUpdateDesktopLabel(self); }
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) { ITScaleContents(self, ITNeedsScale(self)); ITUpdateDesktopLabel(self); }
}
- (void)layoutSubviews {
    %orig;
    // 等系统完成分页布局，已应用相同比例时 ITScaleContents 直接返回。
    ITScaleContents(self, ITNeedsScale(self));
    ITUpdateDesktopLabel(self);
}
%end

@interface _SBIconGridWrapperView : UIImageView @end
@interface UIImage (ITPrivateAppIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(NSInteger)format scale:(double)scale;
@end
static NSString *ITEntryBundleID(id entry) {
    if ([entry isKindOfClass:NSString.class]) return entry;
    if ([entry isKindOfClass:NSDictionary.class]) {
        id b = [entry objectForKey:@"bundleIdentifier"] ?: [entry objectForKey:@"displayIdentifier"];
        if ([b isKindOfClass:NSString.class]) return b;
    }
    return nil;
}
static NSString *ITFolderUIDFromView(UIView *wrapper) {
    for (UIView *v = wrapper.superview; v; v = v.superview) {
        if ([v isKindOfClass:ITDockList] || [v isKindOfClass:ITFloatingDock]) return nil;
        if ([v isKindOfClass:ITIconClass]) {
            id icon = nil;
            @try { icon = [v valueForKey:@"icon"]; } @catch (__unused NSException *e) {}
            NSArray *objects = @[icon ?: [NSNull null]];
            id folder = nil;
            if (icon && [icon respondsToSelector:@selector(folder)]) {
                @try { folder = ((id (*)(id, SEL))objc_msgSend)(icon, @selector(folder)); } @catch (__unused NSException *e) {}
            }
            if (folder) objects = [objects arrayByAddingObject:folder];
            NSString *displayName = nil;
            for (id obj in objects) {
                if ([obj isKindOfClass:[NSNull class]]) continue;
                for (NSString *key in @[@"uniqueIdentifier", @"folderUniqueIdentifier"]) {
                    id uid = nil;
                    @try { uid = [obj valueForKey:key]; } @catch (__unused NSException *e) {}
                    if ([uid isKindOfClass:NSString.class] && [uid length]) return uid;
                }
                if (!displayName) {
                    id name = nil;
                    @try { name = [obj valueForKey:@"displayName"]; } @catch (__unused NSException *e) {}
                    if ([name isKindOfClass:NSString.class] && [name length]) displayName = name;
                }
            }
            return displayName ? [@"n:" stringByAppendingString:displayName] : nil;
        }
    }
    return nil;
}
static NSArray *ITFolderFirstPageBIDs(NSString *uid) {
    if (!uid.length) return nil;
    BOOL byName = [uid hasPrefix:@"n:"];
    NSString *name = byName ? [uid substringFromIndex:2] : nil;
    // SBFolderIcon 的 uniqueIdentifier 形如 "folder:<UUID>"，IconState 存裸 UUID。
    NSString *bare = uid;
    if (!byName) {
        NSRange colon = [uid rangeOfString:@":"];
        if (colon.location != NSNotFound && colon.location + 1 < uid.length) bare = [uid substringFromIndex:colon.location + 1];
    }
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/SpringBoard/IconState.plist"];
    NSMutableArray *containers = [state[@"iconLists"] mutableCopy] ?: [NSMutableArray array];
    if (state[@"buttonBar"]) [containers addObject:state[@"buttonBar"]];
    for (NSArray *page in containers) {
        if (![page isKindOfClass:NSArray.class]) continue;
        for (id entry in page) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            BOOL match = byName ? [entry[@"displayName"] isEqual:name]
                                : ([entry[@"uniqueIdentifier"] isEqual:bare] || [entry[@"uniqueIdentifier"] isEqual:uid]);
            if (!match) continue;
            NSArray *lists = entry[@"iconLists"];
            if (![lists isKindOfClass:NSArray.class] || !lists.count) return nil;
            NSArray *first = lists[0];
            if (![first isKindOfClass:NSArray.class]) return nil;
            NSMutableArray *bids = [NSMutableArray array];
            for (id item in first) {
                NSString *bid = ITEntryBundleID(item);
                if (bid.length) [bids addObject:bid];
            }
            return bids;
        }
    }
    return nil;
}
static UIImage *ITCustomCover(NSString *uid, CGSize size) {
    if (!ITFolderEnabled || !uid.length || size.width < 8 || size.height < 8) return nil;
    NSArray *bids = ITFolderFirstPageBIDs(uid);
    if (!bids.count) return nil;
    NSUInteger cols = (NSUInteger)grid.x, rows = (NSUInteger)grid.y;
    NSUInteger count = MIN(bids.count, cols * rows);
    if (!count) return nil;
    CGFloat scale = [UIScreen mainScreen].scale;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = scale; format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationHigh);
        const CGFloat inset = ITPreviewInset, span = 1 - 2 * inset;
        CGFloat cw = size.width * span / cols, ch = size.height * span / rows;
        CGFloat factor = MIN(ITScale / span, 1.0);
        for (NSUInteger i = 0; i < count; i++) {
            UIImage *icon = [UIImage _applicationIconImageForBundleIdentifier:bids[i] format:10 scale:scale];
            if (!icon) continue;
            NSUInteger y = i / cols, x = i % cols;
            CGRect cell = CGRectMake(size.width * inset + x * cw, size.height * inset + y * ch, cw, ch);
            CGRect dest = CGRectInset(cell, cell.size.width * (1 - factor) / 2, cell.size.height * (1 - factor) / 2);
            CGContextSaveGState(ctx.CGContext);
            [[UIBezierPath bezierPathWithRoundedRect:dest cornerRadius:dest.size.width * 0.225] addClip];
            [icon drawInRect:dest];
            CGContextRestoreGState(ctx.CGContext);
        }
    }];
}
static void ITApplyPreview(UIImageView *wrapper, BOOL onDesktop, UIImage *current, UIImage *last, UIImage *source);
static void ITUpdatePreview(UIImageView *wrapper) {
    if (objc_getAssociatedObject(wrapper, &ITUpdating)) return;
    UIImage *current = wrapper.image;
    if (!current && !objc_getAssociatedObject(wrapper, &ITRendered)) return;
    // 预览只处理文件夹图标：应用图标的网格容器也会走到这里，切片会把应用图标变成网格。
    UIView *iconView = nil;
    for (UIView *v = wrapper.superview; v; v = v.superview) {
        if ([v isKindOfClass:ITDockList] || [v isKindOfClass:ITFloatingDock]) return;
        if ([v isKindOfClass:ITIconClass]) { iconView = v; break; }
    }
    if (!iconView) return;
    id icon = nil;
    @try { icon = [iconView valueForKey:@"icon"]; } @catch (__unused NSException *e) {}
    BOOL isFolderIcon = [icon isKindOfClass:ITFolderClass] || (icon && [icon respondsToSelector:@selector(folder)]);
    if (!isFolderIcon) {
        objc_setAssociatedObject(wrapper, &ITSource, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(wrapper, &ITRendered, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIImage *last = objc_getAssociatedObject(wrapper, &ITRendered);
    UIImage *source = last && current == last ? objc_getAssociatedObject(wrapper, &ITSource) : current;
    ITApplyPreview(wrapper, YES, current, last, source);
}
static void ITDiagLogCover(UIView *wrapper, UIImage *source, UIImage *result) {
    size_t w = 0, h = 0;
    if (source.CGImage) { w = CGImageGetWidth(source.CGImage); h = CGImageGetHeight(source.CGImage); }
    BOOL metrics = [source respondsToSelector:@selector(numberOfColumns)] && [source respondsToSelector:@selector(numberOfRows)];
    NSUInteger cols = metrics ? [source numberOfColumns] : 0, rows = metrics ? [source numberOfRows] : 0;
    NSUInteger cells = [source respondsToSelector:@selector(numberOfCells)] ? [source numberOfCells] : 0;
    id layout = [source respondsToSelector:@selector(listLayout)] ? [source listLayout] : nil;
    SEL rectSel = NSSelectorFromString(@"rectAtIndex:inLayout:maxCount:");
    BOOL native = layout && [[source class] respondsToSelector:rectSel];
    CGRect r0 = CGRectZero;
    if (native) {
        CGRect (*fn)(id, SEL, NSUInteger, id, NSUInteger) = (void *)objc_msgSend;
        r0 = fn([source class], rectSel, 0, layout, MAX(cells, (NSUInteger)1));
    }
    NSString *line = [NSString stringWithFormat:
        @"[COVER] grid=%ldx%ld scale=%.2f src=%@ srcSize=%.1fx%.1f@%.0fx px=%zux%zu cols=%lu rows=%lu cells=%lu layout=%@ native=%d r0=%@ outSame=%d wrapper=%@ frame=%@ bounds=%@ parent=%@ pframe=%@\n",
        (long)grid.x, (long)grid.y, ITScale, NSStringFromClass([source class]),
        source.size.width, source.size.height, source.scale, w, h,
        (unsigned long)cols, (unsigned long)rows, (unsigned long)cells,
        layout ? NSStringFromClass([layout class]) : @"nil", native, NSStringFromCGRect(r0),
        result == source, NSStringFromClass([wrapper class]), NSStringFromCGRect(wrapper.frame),
        NSStringFromCGRect(wrapper.bounds), NSStringFromClass(wrapper.superview.class),
        NSStringFromCGRect(wrapper.superview.frame)];
    ITDiagWriteString(line);
}
static char ITTargetKey, ITLayoutSigKey, ITCoverSigKey;
// 输出画布跟随 wrapper 的实际 bounds:系统把 wrapper 布局成 64 还是 77,都按同尺寸出图,
// 不再依赖 UIImageView 的缩放/裁剪方式;bounds 还没布局(0)时退回源图画布。
static CGSize ITPreviewTarget(UIView *wrapper, UIImage *source) {
    CGSize src = source.size, b = wrapper.bounds.size;
    if (b.width >= 8 && b.height >= 8) {
        CGFloat side = MIN(b.width, b.height);
        if (fabs(side - src.width) > 0.5 || fabs(side - src.height) > 0.5) return CGSizeMake(side, side);
    }
    return src;
}
static void ITLogCoverLayout(UIView *wrapper) {
    if (![wrapper isKindOfClass:UIImageView.class]) return;
    NSMutableString *chain = [NSMutableString string];
    Class folderCls = NSClassFromString(@"SBFolderIconImageView");
    NSInteger depth = 0;
    for (UIView *v = wrapper; v && depth < 6; v = v.superview, depth++) {
        if (chain.length) [chain appendString:@" <- "];
        [chain appendFormat:@"%@%@ b=%@ f=%@", NSStringFromClass(v.class), v.layer.masksToBounds ? @"[clip]" : @"",
            NSStringFromCGRect(v.bounds), NSStringFromCGRect(v.frame)];
        if (v.layer.cornerRadius > 0.01) [chain appendFormat:@" cr=%.1f", v.layer.cornerRadius];
        if (v.layer.mask) [chain appendFormat:@" mask=%@", NSStringFromClass([v.layer.mask class])];
        if (folderCls && [v isKindOfClass:folderCls]) break;
    }
    UIImageView *iv = (UIImageView *)wrapper;
    NSString *sig = [NSString stringWithFormat:@"cm=%ld img=%.1fx%.1f@%.0fx %@",
        (long)iv.contentMode, iv.image.size.width, iv.image.size.height, iv.image.scale, chain];
    if ([sig isEqual:objc_getAssociatedObject(wrapper, &ITLayoutSigKey)]) return;
    objc_setAssociatedObject(wrapper, &ITLayoutSigKey, sig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ITDiagWriteString([NSString stringWithFormat:@"[COVER LAYOUT] %@\n", sig]);
}
static void ITApplyPreview(UIImageView *wrapper, BOOL onDesktop, UIImage *current, UIImage *last, UIImage *source) {
    if (onDesktop && last && last == current) return;
    if (!onDesktop && !last) return;
    UIImage *next = source;
    if (onDesktop && source) {
        CGSize target = ITPreviewTarget(wrapper, source);
        NSString *uid = ITFolderUIDFromView(wrapper);
        NSString *sig = uid ? [NSString stringWithFormat:@"%@|%ldx%ld|%.2f|%.1fx%.1f",
            uid, (long)grid.x, (long)grid.y, ITScale, target.width, target.height] : nil;
        NSValue *lastTarget = objc_getAssociatedObject(wrapper, &ITTargetKey);
        BOOL fresh = !(last && source == objc_getAssociatedObject(wrapper, &ITSource) &&
                       lastTarget && CGSizeEqualToSize(lastTarget.CGSizeValue, target) &&
                       ((!sig && !objc_getAssociatedObject(wrapper, &ITCoverSigKey)) ||
                        [sig isEqual:objc_getAssociatedObject(wrapper, &ITCoverSigKey)]));
        if (fresh) {
            UIImage *custom = uid ? ITCustomCover(uid, target) : nil;
            next = custom ?: ITPreviewSize(source, target);
            ITDiagWriteString([NSString stringWithFormat:@"[COVER CUSTOM] uid=%@ grid=%ldx%ld custom=%d src=%@ target=%.1fx%.1f\n",
                uid ?: @"nil", (long)grid.x, (long)grid.y, custom != nil, NSStringFromClass([source class]), target.width, target.height]);
            ITDiagLogCover(wrapper, source, next);
            objc_setAssociatedObject(wrapper, &ITCoverSigKey, sig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else next = last;
        objc_setAssociatedObject(wrapper, &ITTargetKey, [NSValue valueWithCGSize:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(wrapper, &ITSource, onDesktop ? source : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(wrapper, &ITRendered, onDesktop ? next : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (next == current) return;
    objc_setAssociatedObject(wrapper, &ITUpdating, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [UIView performWithoutAnimation:^{ wrapper.image = next; }];
    objc_setAssociatedObject(wrapper, &ITUpdating, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
// 仅改动画查询的中心坐标，不改变缩略图尺寸；嵌套查询只计算一次。
@interface SBFolderIconImageView : UIView @end
// 开合动画期间文件夹图标可能被临时放进过渡容器，此刻 location 或根列表祖先会读不到；
// 这里只排除 Dock 文件夹，其余文件夹图标都按预览布局收拢落点。
static BOOL ITZoomLandingTarget(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:ITDockList] || [v isKindOfClass:ITFloatingDock]) return NO;
        if ([v isKindOfClass:ITIconClass]) {
            NSString *loc = [v respondsToSelector:@selector(location)] ? ((SBIconView *)v).location : nil;
            if ([loc isKindOfClass:NSString.class] && [loc containsString:@"Dock"]) return NO;
        }
    }
    return YES;
}
// The visible-image API returns offsets relative to the scaled image, not the label-bearing cell.
static UIView *ITLandingImage(UIView *v, NSUInteger depth) {
    if ([v isKindOfClass:NSClassFromString(@"SBFolderIconImageView")]) return v;
    if (!depth) return nil;
    for (UIView *child in v.subviews) {
        UIView *match = ITLandingImage(child, depth - 1);
        if (match) return match;
    }
    return nil;
}
static CGRect ITLandingInSpace(UIView *view, CGRect frame, BOOL relative) {
    if (!ITZoomLandingTarget(view) || CGRectIsEmpty(frame)) return frame;
    CGRect bounds = view.bounds;
    if ([view isKindOfClass:ITIconClass]) {
        UIView *image = ITLandingImage(view, 4);
        if (!image) return frame;
        CGRect rect = [image convertRect:image.bounds toView:view];
        if (CGRectIsEmpty(rect) || CGRectIsInfinite(rect) || !isfinite(rect.size.width) || !isfinite(rect.size.height)) return frame;
        bounds = relative ? (CGRect){CGPointZero, rect.size} : rect;
    } else if (relative) {
        bounds.origin = CGPointZero;
    }
    const CGFloat span = 1 - 2 * ITPreviewInset;
    // ITPreview 把格心收拢到 span，并把缩略图尺寸缩到 MIN(ITScale, span)；
    // 关闭落点必须使用完全相同的位置系数和尺寸，末帧才不会突然缩一下。
    const CGFloat pos = span;
    const CGFloat sizeFactor = ITUsesGridImageCover ? MIN(ITScale, span) : span;
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGPoint bc = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    CGSize size = CGSizeMake(frame.size.width * sizeFactor, frame.size.height * sizeFactor);
    center.x = bc.x + pos * (center.x - bc.x);
    center.y = bc.y + pos * (center.y - bc.y);
    return CGRectMake(center.x - size.width/2, center.y - size.height/2, size.width, size.height);
}
static double ITLastLandingLog;
static void ITLogLanding(UIView *view, NSUInteger index, CGRect orig, CGRect landed) {
    double now = CACurrentMediaTime();
    if (now - ITLastLandingLog < 0.25) return;
    ITLastLandingLog = now;
    ITDiagWriteString([NSString stringWithFormat:@"[LANDING] cls=%@ idx=%lu bounds=%@ frame=%@ orig=%@ land=%@\n",
        NSStringFromClass(view.class), (unsigned long)index, NSStringFromCGRect(view.bounds),
        NSStringFromCGRect(view.frame), NSStringFromCGRect(orig), NSStringFromCGRect(landed)]);
}
%group ITMiniFrame
%hook SBFolderIconImageView
- (CGRect)frameForMiniIconAtIndex:(NSUInteger)index {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect o = %orig; CGRect l = ITLandingInSpace(self, o, sel_isEqual(_cmd, @selector(visibleImageRelativeFrameForMiniIconAtIndex:))); ITLogLanding(self, index, o, l); return l; }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
%group ITMiniVisible
%hook SBFolderIconImageView
- (CGRect)visibleImageRelativeFrameForMiniIconAtIndex:(NSUInteger)index {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect frame = %orig; return ITLandingInSpace(self, frame, sel_isEqual(_cmd, @selector(visibleImageRelativeFrameForMiniIconAtIndex:))); }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
%group ITMiniPath
%hook SBFolderIconImageView
- (CGRect)frameForMiniIconAtIndexPath:(id)path {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect frame = %orig; return ITLandingInSpace(self, frame, sel_isEqual(_cmd, @selector(visibleImageRelativeFrameForMiniIconAtIndex:))); }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
// 动画器实际是在文件夹图标 SBIconView 上查询小图标落点（内部再转给封面视图）；
// 只挂封面视图时，部分系统版本内部不走被钩的方法，落点修正就不会生效。
%group ITMiniIconView
%hook SBIconView
- (CGRect)frameForMiniIconAtIndex:(NSUInteger)index {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect o = %orig; CGRect l = ITLandingInSpace(self, o, sel_isEqual(_cmd, @selector(visibleImageRelativeFrameForMiniIconAtIndex:))); ITLogLanding(self, index, o, l); return l; }
    @finally { ITReadingMiniFrame = NO; }
}
- (CGRect)visibleImageRelativeFrameForMiniIconAtIndex:(NSUInteger)index {
    if (!ITInZoomCalculation || ITReadingMiniFrame) return %orig;
    ITReadingMiniFrame = YES;
    @try { CGRect o = %orig; CGRect l = ITLandingInSpace(self, o, sel_isEqual(_cmd, @selector(visibleImageRelativeFrameForMiniIconAtIndex:))); ITLogLanding(self, index, o, l); return l; }
    @finally { ITReadingMiniFrame = NO; }
}
%end
%end
// iOS 26 图标玻璃分组会在每个图标后面单独铺一个原尺寸磨砂底板，不随图标视图 transform 缩放。
// 文件夹展开状态关闭分组底板，避免缩小后的图标外圈残留大边框。
@interface SBIconListView : UIView
- (BOOL)usesGlassGroup;
- (void)setUsesGlassGroup:(BOOL)flag;
- (NSArray *)icons;
@end
static BOOL ITGlassFolderList(UIView *view) {
    if ([view isKindOfClass:ITFolderList]) return YES;
    for (UIView *p = view.superview; p; p = p.superview) if ([p isKindOfClass:ITFloatyFolder]) return YES;
    return NO;
}
%group ITFolderGlass
%hook SBIconListView
- (BOOL)usesGlassGroup {
    if (ITGlassFolderList(self)) return NO;
    return %orig;
}
- (void)setUsesGlassGroup:(BOOL)flag {
    if (ITGlassFolderList(self)) flag = NO;
    %orig;
}
%end
%end
static NSString *ITIconBundleID(id icon) {
    for (NSString *selName in @[@"applicationBundleIdentifier", @"displayIdentifier", @"bundleIdentifier"]) {
        SEL sel = NSSelectorFromString(selName);
        if ([icon respondsToSelector:sel]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(icon, sel);
            if ([v isKindOfClass:NSString.class] && [v length]) return v;
        }
    }
    SEL appSel = NSSelectorFromString(@"application");
    if ([icon respondsToSelector:appSel]) {
        id app = ((id (*)(id, SEL))objc_msgSend)(icon, appSel);
        SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
        if (app && [app respondsToSelector:bidSel]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(app, bidSel);
            if ([v isKindOfClass:NSString.class] && [v length]) return v;
        }
    }
    return nil;
}
static void ITLogDockLayout(id view) {
    if (![view respondsToSelector:@selector(icons)]) return;
    NSArray *icons = ((NSArray *(*)(id, SEL))objc_msgSend)(view, @selector(icons));
    if (![icons isKindOfClass:NSArray.class]) return;
    NSMutableArray *ids = [NSMutableArray array];
    for (id icon in icons) [ids addObject:ITIconBundleID(icon) ?: NSStringFromClass([icon class])];
    static NSString *last = nil;
    NSString *sig = [ids componentsJoinedByString:@","];
    if (last && [last isEqualToString:sig]) return;
    last = sig;
    ITDiagWriteString([NSString stringWithFormat:@"[DOCK UI] count=%lu ids=%@\n", (unsigned long)icons.count, sig]);
}
%group ITDockDiag
%hook SBDockIconListView
- (void)layoutSubviews {
    %orig;
    ITLogDockLayout(self);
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
    ITLogCoverLayout(self);
}
%end
%end
// 不再缩放/圆角裁切封面网格容器：容器含多页布局，缩放会让可见页偏左上（4×4 空右列、5×5 裁角）。
// 封面留白统一由 ITPreview 在缩略图中处理，保证和关闭动画落点使用同一套 span。
// 0.7.63: 撤销 0.7.54 起对 _crossfadeScalingView 的逐帧 transform 缩放(factor 0.72~1.0)。
// 这个 factor 会在一轮开合里把这个视图改小多次: prepare 瞬间压到 72 个百分点、关闭收尾前
// 被 a=0 的尾部回调再压回 72, 而关闭末段又停在 100, 每次都是肉眼可见的跳动/抖动;
// 系统自己在 prepare 时已经把它摆成图标尺寸(base约 0.194, 64pt), 开合过程由系统自己
// 驱动即可, 不需要也不应该由我们逐帧写 transform。
// 现在只保留两件事:
//   1. prepare 时记下系统给的图标基准 transform(base), 供收尾还原用;
//   2. 关闭收尾 orig 会把 transform 复位成 1.0(330x362 全页塞进 64pt 图标 = 图标
//      突然放大/错位的那一帧), 此时还原成 base + 清理前的 anchorPoint/position,
//      让图标停在图标尺寸, 与静态封面无缝衔接。
static char ITCrossBaseKey;
// 0.7.63 诊断探针(只读): 把开合动画每个阶段的真实屏幕坐标、transform、presentationLayer 记下来。
static NSString *ITRectStr(UIView *v) {
    if (!v || !v.window) return @"nil";
    return NSStringFromCGRect([v convertRect:v.bounds toView:nil]);
}
static UIView *ITGridWrapperIn(UIView *root) {
    NSMutableArray *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *v = [stack lastObject];
        [stack removeLastObject];
        if ([NSStringFromClass(v.class) containsString:@"GridWrapper"]) return v;
        if (v.subviews.count) [stack addObjectsFromArray:v.subviews];
    }
    return nil;
}
static NSString *ITCrossSnap(UIView *host) {
    UIView *scaling = nil;
    @try { scaling = [host valueForKey:@"_crossfadeScalingView"]; } @catch (__unused NSException *e) {}
    UIView *iconView = nil;
    for (UIView *v = host.superview; v; v = v.superview) { if ([v isKindOfClass:ITIconClass]) { iconView = v; break; } }
    UIView *grid = ITGridWrapperIn(host);
    NSString *iconStr = iconView ? [NSString stringWithFormat:@"%@ win=%@ t=%.3f,%.3f c=%.1f,%.1f",
        NSStringFromClass(iconView.class), ITRectStr(iconView), iconView.transform.a, iconView.transform.d, iconView.center.x, iconView.center.y] : @"nil";
    CGPoint gCenter = grid && grid.window ? [grid convertPoint:CGPointMake(CGRectGetMidX(grid.bounds), CGRectGetMidY(grid.bounds)) toView:nil] : CGPointZero;
    NSString *gridStr = grid ? [NSString stringWithFormat:@"%@ win=%@ ctr=%.1f,%.1f h=%d al=%.2f",
        NSStringFromClass(grid.class), ITRectStr(grid), gCenter.x, gCenter.y, grid.hidden ? 1 : 0, grid.alpha] : @"nil";
    NSString *sStr = @"nil";
    if (scaling) {
        CALayer *pl = (CALayer *)scaling.layer.presentationLayer;
        sStr = [NSString stringWithFormat:@"win=%@ h=%d al=%.2f anc=%.2f,%.2f pos=%.1f,%.1f b=%@ t=%.3f,%.3f,%.3f,%.3f,%.1f,%.1f pl=[anc=%.2f,%.2f pos=%.1f,%.1f t=%.3f,%.3f,%.3f,%.3f b=%@]",
            ITRectStr(scaling), scaling.hidden ? 1 : 0, scaling.alpha,
            scaling.layer.anchorPoint.x, scaling.layer.anchorPoint.y, scaling.layer.position.x, scaling.layer.position.y,
            NSStringFromCGRect(scaling.layer.bounds),
            scaling.transform.a, scaling.transform.b, scaling.transform.c, scaling.transform.d, scaling.transform.tx, scaling.transform.ty,
            pl ? pl.anchorPoint.x : 0, pl ? pl.anchorPoint.y : 0, pl ? pl.position.x : 0, pl ? pl.position.y : 0,
            pl ? pl.transform.m11 : 0, pl ? pl.transform.m12 : 0, pl ? pl.transform.m21 : 0, pl ? pl.transform.m22 : 0,
            pl ? NSStringFromCGRect(pl.bounds) : @"nil"];
    }
    return [NSString stringWithFormat:@"t=%.3f host=%@ hostWin=%@ icon=%@ grid=%@ scaling=%@",
        CACurrentMediaTime(), NSStringFromClass(host.class), ITRectStr(host), iconStr, gridStr, sStr];
}
static void ITCaptureCrossBase(SBFolderIconImageView *host) {
    UIView *scaling = nil;
    @try { scaling = [host valueForKey:@"_crossfadeScalingView"]; } @catch (__unused NSException *e) {}
    if (![scaling isKindOfClass:UIView.class]) return;
    objc_setAssociatedObject(scaling, &ITCrossBaseKey, [NSValue valueWithCGAffineTransform:scaling.transform], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS BASE] m11=%.3f tx=%.1f ty=%.1f frame=%@\n",
        scaling.transform.a, scaling.transform.tx, scaling.transform.ty, NSStringFromCGRect(scaling.frame)]);
}
%group ITFolderCrossfade
%hook SBFolderIconImageView
- (void)prepareToCrossfadeWithFloatyFolderView:(id)folder allowFolderInteraction:(BOOL)allow {
    %orig;
    ITCaptureCrossBase(self);
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS SNAP] phase=prepare %@\n", ITCrossSnap(self)]);
}
// 0.7.63: 仅记录系统自己的 fraction 回调与那一刻的真实几何, 不修改任何属性。
- (void)setFloatyFolderCrossfadeFraction:(double)fraction {
    %orig;
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS F] frac=%.3f %@\n", fraction, ITCrossSnap(self)]);
}
// 0.7.59: 直接查 SpringBoard 图标控制器"当前是否有文件夹处于打开状态"。
// 打开动画收尾时文件夹是打开的(SBFolderController isOpen=YES), 关闭动画收尾时已关闭 → 以此区分两个方向。
static BOOL ITAnyFolderOpenNow(void) {
    Class cls = NSClassFromString(@"SBIconController");
    if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) return NO;
    id ctrl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
    if (!ctrl) return NO;
    id fc = nil;
    for (NSString *name in @[@"_openFolderController", @"openFolderController", @"openedFolderController"]) {
        SEL sel = NSSelectorFromString(name);
        if ([ctrl respondsToSelector:sel]) {
            fc = ((id (*)(id, SEL))objc_msgSend)(ctrl, sel);
            if (fc) break;
        }
    }
    if (!fc) {
        for (NSString *name in @[@"iconManager", @"_iconManager"]) {
            SEL sel = NSSelectorFromString(name);
            if ([ctrl respondsToSelector:sel]) {
                id mgr = ((id (*)(id, SEL))objc_msgSend)(ctrl, sel);
                if (mgr && [mgr respondsToSelector:NSSelectorFromString(@"openedFolderController")])
                    fc = ((id (*)(id, SEL))objc_msgSend)(mgr, NSSelectorFromString(@"openedFolderController"));
                if (fc) break;
            }
        }
    }
    if (!fc) return NO;
    if ([fc respondsToSelector:NSSelectorFromString(@"isOpen")])
        return ((BOOL (*)(id, SEL))objc_msgSend)(fc, NSSelectorFromString(@"isOpen"));
    return YES;
}
static BOOL ITEffectiveVisible(UIView *view) {
    if (!view || !view.window) return NO;
    CGFloat alpha = 1.0;
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden) return NO;
        alpha *= v.alpha;
        if (alpha <= 0.01) return NO;
        if ([v isKindOfClass:UIWindow.class]) break;
    }
    return alpha > 0.5;
}
static NSString *ITViewChain(UIView *view) {
    NSMutableArray *parts = [NSMutableArray array];
    UIView *v = view;
    for (int i = 0; i < 4 && v; i++, v = v.superview) {
        [parts addObject:[NSString stringWithFormat:@"%@(h=%d,a=%.2f)", NSStringFromClass([v class]), v.hidden ? 1 : 0, v.alpha]];
    }
    return [parts componentsJoinedByString:@"<-"];
}
- (void)cleanupAfterFloatyFolderCrossfade {
    UIView *scaling = nil;
    @try { scaling = [self valueForKey:@"_crossfadeScalingView"]; } @catch (__unused NSException *e) {}
    CGAffineTransform preT = scaling ? scaling.transform : CGAffineTransformIdentity;
    CALayer *preLayer = scaling.layer;
    CGPoint preAnchor = preLayer ? preLayer.anchorPoint : CGPointMake(0.5, 0.5);
    CGPoint prePos = preLayer ? preLayer.position : CGPointZero;
    NSString *pre = scaling ? [NSString stringWithFormat:@"m11=%.3f tx=%.1f ty=%.1f anchor=%.2f,%.2f pos=%.1f,%.1f frame=%@ alpha=%.2f hidden=%d win=%d",
        scaling.transform.a, scaling.transform.tx, scaling.transform.ty, preAnchor.x, preAnchor.y, prePos.x, prePos.y,
        NSStringFromCGRect(scaling.frame), scaling.alpha, scaling.hidden, scaling.window != nil] : @"nil";
    // 0.7.58: 分数回调分不出打开/关闭(两方向都以 0->1->0 收尾再清理)。改为看桌面文件夹图标
    // 此刻是否真的在屏幕上可见:关闭完成时图标已恢复显示;打开完成时桌面图标层已被展开视图
    // 隐藏/淡出。可见=关闭→保持清理前尺寸防闪大;不可见=打开→让系统复位 1.0 全尺寸。
    BOOL hostEffective = ITEffectiveVisible(self);
    CGFloat effAlpha = 1.0;
    for (UIView *v = self; v; v = v.superview) {
        effAlpha *= v.alpha;
        if ([v isKindOfClass:UIWindow.class]) break;
    }
    BOOL folderOpenBefore = ITAnyFolderOpenNow();
    NSString *hostState = [NSString stringWithFormat:@"folderOpen=%d hostEff=%d hostEffAlpha=%.2f hostChain=%@ scalingChain=%@",
        folderOpenBefore ? 1 : 0, hostEffective ? 1 : 0, effAlpha, ITViewChain(self), scaling ? ITViewChain(scaling) : @"nil"];
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS SNAP] phase=clean-before %@\n", ITCrossSnap(self)]);
    %orig;
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS SNAP] phase=clean-after-orig %@\n", ITCrossSnap(self)]);
    BOOL folderOpen = folderOpenBefore || ITAnyFolderOpenNow();
    // 文件夹仍打开 = 打开动画完成 → 不干预, 让系统复位 1.0(展开后的全尺寸网格);
    // 文件夹已关闭 = 关闭动画完成 → 还原成图标基准尺寸 base。
    BOOL restored = NO;
    // 0.7.63: 关闭收尾还原的目标是 prepare 时系统自己设的图标尺寸基准(baseVal),
    // 而不是清理前的 transform——已经不再逐帧改 transform, 两者正常情况下相同,
    // 取 base 可保证即使收尾回调里系统已经动过 transform, 落点仍是图标大小。
    // anchorPoint/position 用清理前的值(图标内居中 32,32), 避免系统复位后用非中心锚点缩放偏向左上。
    NSValue *baseVal = scaling ? objc_getAssociatedObject(scaling, &ITCrossBaseKey) : nil;
    CGAffineTransform baseT = baseVal ? baseVal.CGAffineTransformValue : preT;
    UIView *activeScaling = nil;
    @try { activeScaling = [self valueForKey:@"_crossfadeScalingView"]; } @catch (__unused NSException *e) {}
    if (!folderOpen && scaling && activeScaling == scaling && !scaling.hidden &&
        scaling.superview == self && scaling.window && ITZoomLandingTarget(self)) {
        CALayer *sl = scaling.layer;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        sl.anchorPoint = preAnchor;
        sl.position = prePos;
        scaling.transform = baseT;
        [CATransaction commit];
        restored = YES;
    }
    NSString *post = scaling ? [NSString stringWithFormat:@"m11=%.3f tx=%.1f ty=%.1f anchor=%.2f,%.2f pos=%.1f,%.1f frame=%@ alpha=%.2f hidden=%d win=%d",
        scaling.transform.a, scaling.transform.tx, scaling.transform.ty, scaling.layer.anchorPoint.x, scaling.layer.anchorPoint.y,
        scaling.layer.position.x, scaling.layer.position.y, NSStringFromCGRect(scaling.frame),
        scaling.alpha, scaling.hidden, scaling.window != nil] : @"nil";
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS CLEAN] folderOpen=%d restored=%d base=%.3f %@ pre=%@ post=%@\n",
        folderOpen ? 1 : 0, restored ? 1 : 0, baseT.a, hostState, pre, post]);
    ITDiagWriteString([NSString stringWithFormat:@"[CROSS SNAP] phase=clean-final %@\n", ITCrossSnap(self)]);
    __weak SBFolderIconImageView *weakHost = self;
    for (NSNumber *delay in @[@0.05, @0.20]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SBFolderIconImageView *h = weakHost;
            if (h) ITDiagWriteString([NSString stringWithFormat:@"[CROSS LATE] dt=%.2f %@\n", delay.doubleValue, ITCrossSnap(h)]);
        });
    }
    if (scaling) {
        objc_setAssociatedObject(scaling, &ITCrossBaseKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
%end
%end
#import "prefs/ITSnapshots.h"
#include <execinfo.h>
#include <dlfcn.h>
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
// SpringBoard 启动诊断:记录它实际读到的布局,与设置端写入日志对比可判断"写了被覆盖"。
static void ITDiagWriteString(NSString *s) {
    NSString *log = @"/var/mobile/Library/Preferences/com.ishii.icontool.diag.log";
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:log];
    if (h) { [h seekToEndOfFile]; [h writeData:[s dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile]; }
    else [s writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static NSString *ITDiagStateText(NSString *title, NSString *path) {
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSDictionary *st = [NSDictionary dictionaryWithContentsOfFile:path];
    NSMutableString *s = [NSMutableString stringWithFormat:@"[%@] mtime=%@ size=%@ pages=%lu",
                          title, attr[NSFileModificationDate] ?: @"?", attr[NSFileSize] ?: @"?",
                          (unsigned long)[st[@"iconLists"] count]];
    for (NSArray *page in st[@"iconLists"]) {
        for (id e in page) {
            if (![e isKindOfClass:NSDictionary.class] || !(e[@"iconLists"] || e[@"iconList"])) continue;
            NSUInteger n = 0;
            for (id l in (e[@"iconLists"] ?: e[@"iconList"])) if ([l isKindOfClass:NSArray.class]) n += [l count];
            [s appendFormat:@"\n    [folder id=%@ name=%@ apps=%lu]", e[@"uniqueIdentifier"] ?: @"?", e[@"displayName"] ?: @"?", (unsigned long)n];
        }
    }
    NSArray *dock = [st[@"buttonBar"] isKindOfClass:NSArray.class] ? st[@"buttonBar"] : nil;
    if (dock) {
        NSMutableArray *dockIDs = [NSMutableArray array];
        for (id e in dock) {
            NSString *bid = nil;
            if ([e isKindOfClass:NSString.class]) bid = e;
            else if ([e isKindOfClass:NSDictionary.class]) bid = e[@"bundleIdentifier"] ?: e[@"displayIdentifier"];
            [dockIDs addObject:bid.length ? bid : @"?"];
        }
        [s appendFormat:@"\n    [dock] %@", [dockIDs componentsJoinedByString:@", "]];
    }
    return s;
}
// 记录写 IconState 的调用方:逐帧给出镜像名+偏移,直接点名是 SpringBoard 本体还是某个插件在打回布局。
static void ITTraceWriter(NSString *tag, NSString *path, BOOL ok) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"[WRITE %@] %@ ok=%@ thread=%@\n",
                          tag, [path lastPathComponent], ok ? @"YES" : @"NO", [NSThread currentThread]];
    void *frames[64];
    int n = backtrace(frames, 64);
    for (int i = 0; i < n; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            const char *slash = strrchr(info.dli_fname, '/');
            [s appendFormat:@"    #%d %s+0x%lx\n", i, slash ? slash + 1 : info.dli_fname,
             (unsigned long)((uintptr_t)frames[i] - (uintptr_t)info.dli_fbase)];
        }
    }
    ITDiagWriteString(s);
}
%group ITStateTrace
%hook NSDictionary
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)flag {
    BOOL ok = %orig;
    if ([path containsString:@"IconState.plist"]) ITTraceWriter(@"NSDictionary", path, ok);
    return ok;
}
%end
%hook NSData
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)flag {
    BOOL ok = %orig;
    if ([path containsString:@"IconState.plist"]) ITTraceWriter(@"NSData", path, ok);
    return ok;
}
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)opts error:(NSError **)error {
    BOOL ok = %orig;
    if ([path containsString:@"IconState.plist"]) ITTraceWriter(@"NSDataOpt", path, ok);
    return ok;
}
%end
%end
// 清掉旧版插件写进 com.apple.springboard 偏好的 iconState 键(详见 ITIconStateManager)。
// 该键会被 SpringBoard 启动时当迁移源消费并按默认布局重建 Dock(第二位塞 Safari),必须在 SB 读它之前删掉。
static void ITPurgeLegacyIconStateKey(void) {
    CFStringRef app = CFSTR("com.apple.springboard");
    CFStringRef key = CFSTR("iconState");
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, app);
    if (!v) return;
    CFRelease(v);
    CFPreferencesSetAppValue(key, NULL, app);
    CFPreferencesAppSynchronize(app);
    ITDiagWriteString(@"[LEGACY CLEAN] springboard iconState key removed\n");
}
// 删掉 SpringBoard 的暂存期望布局。存在这个文件时 SB 启动会消费它并重写 IconState,
// 实测会把 Safari 塞进 Dock 第二位、末位图标挤到桌面。0.7.45 起不再写它,启动时再清一次。
static void ITPurgeDesiredIconState(void) {
    NSString *path = @"/var/mobile/Library/SpringBoard/DesiredIconState.plist";
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) return;
    NSError *err = nil;
    BOOL ok = [fm removeItemAtPath:path error:&err];
    ITDiagWriteString([NSString stringWithFormat:@"[DESIRED PURGE] SB removed=%@\n", ok ? @"YES" : @"NO"]);
}
static void ITBootDiag(void) {
    ITDiagWriteString(ITPathIdentity(@"SPRINGBOARD BOOT", (const void *)&ITDiagWriteString));
    NSString *dir = @"/var/mobile/Library/SpringBoard";
    NSString *path = [dir stringByAppendingPathComponent:@"IconState.plist"];
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"MM-dd HH:mm:ss";
    NSMutableString *s = [ITDiagStateText(@"SPRINGBOARD BOOT", path) mutableCopy];
    [s appendString:@"\n[SPRINGBOARD DIR]"];
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:file] error:nil];
        [s appendFormat:@"\n    %@ (%@ bytes, %@)", file, a[NSFileSize] ?: @"?", a[NSFileModificationDate] ?: @"?"];
    }
    // 第三源排查:com.apple.springboard.plist 里的 iconstate 类键(SB 可能从偏好恢复布局)。
    NSDictionary *sbp = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.apple.springboard.plist"];
    [s appendString:@"\n[SB PREFS FILE]"];
    for (NSString *k in sbp) {
        if (![k.lowercaseString containsString:@"iconstate"]) continue;
        NSData *d = [NSPropertyListSerialization dataWithPropertyList:sbp[k] format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        NSUInteger folders = 0;
        NSDictionary *st = ([sbp[k] isKindOfClass:NSDictionary.class] ? sbp[k] : nil);
        for (NSArray *pg in st[@"iconLists"]) for (id e in pg) if ([e isKindOfClass:NSDictionary.class] && (e[@"iconLists"] || e[@"iconList"])) folders++;
        [s appendFormat:@"\n    %@ (%@ bytes, folders=%lu)", k, d ? @(d.length) : @"?", (unsigned long)folders];
    }
    // 记录当前设置网格:页容量合法性要以它为准(tweak 应用的就是这份值)。
    ITGrid g = ITReadGrid([NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.plist"] ?: @{});
    [s appendFormat:@"\n[GRID] x=%ld y=%ld percent=%ld capacity=%ld", (long)g.x, (long)g.y, (long)g.percent, (long)(g.x * g.y)];
    [s appendString:@"\n"];
    ITDiagWriteString(s);
    // SB 启动约 2 秒后会写回内部布局覆盖外部修改;延迟再拍一次抓现行。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *t = [[ITDiagStateText(@"SPRINGBOARD +2s", path) mutableCopy] stringByAppendingString:@"\n"];
        ITDiagWriteString(t);
        ITDiagWriteString(ITPathIdentity(@"SPRINGBOARD +2s", (const void *)&ITDiagWriteString));
    });
}
%ctor {
    @autoreleasepool {
        ITBootDiag();
        ITPurgeLegacyIconStateKey();
        ITPurgeDesiredIconState();
        // 无条件挂上 IconState 写入追踪:谁打回布局,日志直接给调用栈。
        %init(ITStateTrace);
        ITStartBackupTimer();
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.plist"];
        grid = ITReadGrid(prefs);
        ITNativeScale = [NSClassFromString(@"SBIconListGridLayoutConfiguration") instancesRespondToSelector:@selector(setIconImageInfo:)];
        ITUsesGridImageCover = NSClassFromString(@"_SBIconGridWrapperView") != nil;
        Class provider = NSClassFromString(@"SBHDefaultIconListLayoutProvider");
        if (prefs[@"folderX"] || prefs[@"folderY"] || prefs[@"folderPageSize"]) {
            if ([provider instancesRespondToSelector:@selector(configureFloatyFolderConfiguration:forScreenType:layoutOptions:)]) {
                %init(ITGridOptions);
            }
            if ([provider instancesRespondToSelector:@selector(configureFloatyFolderConfiguration:forScreenType:)]) {
                %init(ITGridBasic);
            }
        }
        ITScale = grid.percent / 100.0;
        ITFolderEnabled = prefs[@"folderX"] || prefs[@"folderY"];
        if (ITFolderEnabled) {
            if ([provider instancesRespondToSelector:@selector(configureFolderIconConfiguration:forScreenType:numberOfRows:layoutOptions:)]) %init(ITFolderIconOptionsWithOptions);
            if ([provider instancesRespondToSelector:@selector(configureFolderIconConfiguration:forScreenType:numberOfRows:)]) %init(ITFolderIconOptionsBasic);
        }
        ITDesktopEnabled = ITHasDesktopGrid(prefs);
        ITDesktopGrid = ITReadDesktopGrid(prefs);
        ITDesktopFactor = ITDesktopGrid.percent / 100.0;
        if (ITDesktopEnabled) {
            BOOL hookedRootGrid = NO;
            if ([provider instancesRespondToSelector:@selector(configureRootFolderConfiguration:forScreenType:layoutOptions:)]) {
                %init(ITDesktopOptionsWithOptions);
                hookedRootGrid = YES;
            }
            if ([provider instancesRespondToSelector:@selector(configureRootFolderConfiguration:forScreenType:)]) {
                %init(ITDesktopOptionsBasic);
                hookedRootGrid = YES;
            }
            if (!hookedRootGrid) ITDesktopEnabled = NO;
        }
        if ((ITFolderEnabled || ITDesktopEnabled) && [provider instancesRespondToSelector:@selector(layoutForIconLocation:)]) {
            if ([provider instancesRespondToSelector:@selector(makeLayoutForIconLocation:)] && [NSClassFromString(@"SBIconListGridLayout") instancesRespondToSelector:@selector(initWithLayoutConfiguration:)]) {
                %init(ITBuildGrid);
            }
            %init(ITFolderLayout);
        }
        // 原生配置生效时不再叠加图层缩放；仍初始化整页/文件夹翻页校正与落点钩子。
        ITDockList = NSClassFromString(@"SBDockIconListView");
        ITRootList = NSClassFromString(@"SBRootIconListView");
        ITFolderList = NSClassFromString(@"SBFolderIconListView");
        ITFloatyFolder = NSClassFromString(@"SBFloatyFolderView");
        ITFloatingDock = NSClassFromString(@"SBFloatingDockView");
        ITIconClass = NSClassFromString(@"SBIconView");
        ITFolderClass = NSClassFromString(@"SBFolderIcon");
        // 100% 图标大小时封面仍需预览留白与开合落点校正，全部钩子无条件初始化。
        Class listBase = NSClassFromString(@"SBIconListView");
        if (listBase && [listBase instancesRespondToSelector:@selector(usesGlassGroup)] && [listBase instancesRespondToSelector:@selector(setUsesGlassGroup:)]) {
            %init(ITFolderGlass);
        }
        if (ITIconClass && [ITFloatyFolder instancesRespondToSelector:@selector(scrollView)] &&
            [ITFloatyFolder instancesRespondToSelector:@selector(scrollViewWillBeginDragging:)] &&
            [ITFloatyFolder instancesRespondToSelector:@selector(_currentPageIndexDidChange)]) {
            %init(ITFolderPaging);
        }
        Class animator = NSClassFromString(@"_SBInnerFolderIconZoomAnimator");
        if ([animator instancesRespondToSelector:@selector(_calculateZoomedOffset:scale:forIcon:withView:)] && [animator instancesRespondToSelector:@selector(_cleanupAnimation)]) {
            %init(ITInnerZoom);
        }
        if ([ITIconClass instancesRespondToSelector:@selector(setLocation:)]) {
            %init(ITLocationScale);
        }
        Class cover = NSClassFromString(@"SBFolderIconImageView");
        if (cover) {
            if ([cover instancesRespondToSelector:@selector(frameForMiniIconAtIndex:)]) {
                %init(ITMiniFrame);
            }
            if ([cover instancesRespondToSelector:@selector(visibleImageRelativeFrameForMiniIconAtIndex:)]) {
                %init(ITMiniVisible);
            }
            if ([cover instancesRespondToSelector:@selector(frameForMiniIconAtIndexPath:)]) {
                %init(ITMiniPath);
            }
        }
        if (ITIconClass && [ITIconClass instancesRespondToSelector:@selector(visibleImageRelativeFrameForMiniIconAtIndex:)]) {
            %init(ITMiniIconView);
        }
        if (NSClassFromString(@"_SBIconGridWrapperView")) {
            %init(ITMiniGrid);
        }
        if (cover && [cover instancesRespondToSelector:@selector(prepareToCrossfadeWithFloatyFolderView:allowFolderInteraction:)]) {
            %init(ITFolderCrossfade);
        }
        if (ITDockList) %init(ITDockDiag);
        ITDiagWriteString([NSString stringWithFormat:@"[COVER INIT v0.7.75] gridWrapper=%@ setImage=%d scale=%.2f grid=%ldx%ld inset=%.2f\n",
            NSClassFromString(@"_SBIconGridWrapperView"), [NSClassFromString(@"_SBIconGridWrapperView") instancesRespondToSelector:@selector(setImage:)] ? 1 : 0,
            ITScale, (long)grid.x, (long)grid.y, ITPreviewInset]);
        %init;
    }
}
