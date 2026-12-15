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
@end
static BOOL ITNativeScale;
static BOOL ITUsesGridImageCover;
static BOOL ITInfoBaseReady;
static ITIconImageInfo ITInfoBase;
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
    if (!ITInfoBaseReady) {
        ITInfoBase = cur;
        ITInfoBaseReady = YES;
    }
    ITIconImageInfo target = ITInfoBase;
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
    if (x != (NSUInteger)grid.x || y != (NSUInteger)grid.y) ITConfigure(c);
    else ITScaleGridConfig(c);
    return layout;
}
%end
%end
@interface SBIconView : UIView
- (NSString *)location;
@end
static const CGFloat ITPreviewInset = 0.10;
static _Thread_local NSInteger ITInZoomCalculation;
static _Thread_local BOOL ITReadingMiniFrame;
static BOOL ITDesktopPreview(UIView *wrapper);
static char ITSource, ITRendered, ITUpdating;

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
static UIImage *ITPreview(UIImage *source) {
    CGImageRef bitmap = source.CGImage;
    if (!bitmap || source.imageOrientation != UIImageOrientationUp) return source;
    size_t w = CGImageGetWidth(bitmap), h = CGImageGetHeight(bitmap);
    BOOL metrics = [source respondsToSelector:@selector(numberOfColumns)] && [source respondsToSelector:@selector(numberOfRows)];
    NSUInteger cols = metrics ? [source numberOfColumns] : (NSUInteger)grid.x;
    NSUInteger rows = metrics ? [source numberOfRows] : (NSUInteger)grid.y;
    if (!cols || !rows || cols > 16 || rows > 16) { cols = (NSUInteger)grid.x; rows = (NSUInteger)grid.y; }
    if (w < cols || h < rows || w > 1024 || h > 1024) return source;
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
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:source.size format:format];
    const CGFloat inset = ITPreviewInset, span = 1 - 2 * inset;
    __block BOOL valid = YES;
    UIImage *output = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationHigh);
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
                cell = CGRectMake(cx + (src.origin.x - cx)*span, cy + (src.origin.y - cy)*span,
                                  src.size.width*span, src.size.height*span);
            } else {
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
static char ITShadowOpacityKey, ITShadowRadiusKey, ITShadowPathKey;
// 文件夹内缩放后，图标视图外层的整块圆角阴影（其它布局插件/阴影选项挂上的）
// 不会随内容缩小，会在小图标外形成一圈大底板。文件夹内临时关闭，离开后恢复。
static void ITFolderChrome(SBIconView *view, BOOL inside) {
    CALayer *layer = view.layer;
    NSNumber *saved = objc_getAssociatedObject(view, &ITShadowOpacityKey);
    if (inside && ITScale != 1.0) {
        if (!saved) {
            void *path = layer.shadowPath ? (void *)CFRetain(layer.shadowPath) : NULL;
            objc_setAssociatedObject(view, &ITShadowOpacityKey, @(layer.shadowOpacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &ITShadowRadiusKey, @(layer.shadowRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &ITShadowPathKey, [NSValue valueWithPointer:path], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        layer.shadowOpacity = 0;
        layer.shadowPath = nil;
        [CATransaction commit];
    } else if (saved) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        layer.shadowOpacity = saved.floatValue;
        layer.shadowRadius = ((NSNumber *)objc_getAssociatedObject(view, &ITShadowRadiusKey)).floatValue;
        CGPathRef path = (CGPathRef)[(NSValue *)objc_getAssociatedObject(view, &ITShadowPathKey) pointerValue];
        layer.shadowPath = path;
        [CATransaction commit];
        objc_setAssociatedObject(view, &ITShadowOpacityKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &ITShadowRadiusKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &ITShadowPathKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (path) CFRelease(path);
    }
}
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
static void ITApplySublayerScale(SBIconView *view) {
    CALayer *layer = view.layer;
    NSValue *last = objc_getAssociatedObject(view, &ITContentApplied);
    CATransform3D current = layer.sublayerTransform;
    if (last && CATransform3DEqualToTransform(current, last.CATransform3DValue)) return;
    CATransform3D target = CATransform3DScale(current, ITScale, ITScale, 1);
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
// SystemBox（com.wkk.systembox）的「图标阴影」会用 SBIconView.shadowLayer 把一个独立
// CALayer 插到图标视图最底层。阴影素材是中间镂空成圆角方框、四周带模糊投影的透明图：
// 系统按素材原始比例绘制（bounds = 素材点尺寸 * iconImageFrame宽/60），但素材镂空框
// 比 60pt 图标略宽（Systemxicon 镂空约占素材 52%，Systemxicon2 约 75%），直接画出来
// 会在图标边缘留下 1~3pt 的缝，看起来像一圈没贴住的边。这里扫描素材的镂空内边界，
// 再按当前阴影层实际 bounds/position 反算几何，把镂空框精确对齐图标实际显示框
// （iconImageFrame）；不改 SystemBox 的开关和参数，离开文件夹后恢复原状。
typedef struct { CGFloat left, top, right, bottom; } ITShadowHole;
static char ITSharedShadowAppliedKey, ITSharedShadowBaseKey, ITSharedShadowHoleKey, ITSharedShadowSrcKey, ITSharedShadowPendingKey;
static BOOL ITShadowHoleForLayer(CALayer *shadow, ITShadowHole *out) {
    id contents = shadow.contents;
    if (!contents) return NO;
    if (CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) return NO;
    NSValue *cached = objc_getAssociatedObject(shadow, &ITSharedShadowHoleKey);
    if (cached && objc_getAssociatedObject(shadow, &ITSharedShadowSrcKey) == contents) {
        [cached getValue:out];
        return YES;
    }
    CGImageRef image = (__bridge CGImageRef)contents;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (w < 8 || h < 8 || w > 2048 || h > 2048) return NO;
    uint8_t *pixels = calloc(w * h, 4);
    if (!pixels) return NO;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) { free(pixels); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    CGContextRelease(ctx);
    uint8_t *alpha = malloc(w * h);
    BOOL ok = alpha != NULL;
    if (ok) for (size_t i = 0; i < w * h; i++) alpha[i] = pixels[i * 4 + 3];
    free(pixels);
    if (!ok) return NO;
    const uint8_t threshold = 16;
    size_t cx = w / 2, cy = h / 2;
    size_t l = cx, r = cx, t = cy, b = cy;
    ok = alpha[cy * w + cx] < threshold;
    if (ok) {
        while (l > 0 && alpha[cy * w + l - 1] < threshold) l--;
        while (r + 1 < w && alpha[cy * w + r + 1] < threshold) r++;
        while (t > 0 && alpha[(t - 1) * w + cx] < threshold) t--;
        while (b + 1 < h && alpha[(b + 1) * w + cx] < threshold) b++;
        ok = (r > l + 2) && (b > t + 2);
    }
    free(alpha);
    if (!ok) return NO;
    ITShadowHole hole;
    hole.left = (CGFloat)l / (CGFloat)w;
    hole.right = (CGFloat)(r + 1) / (CGFloat)w;
    hole.top = (CGFloat)t / (CGFloat)h;
    hole.bottom = (CGFloat)(b + 1) / (CGFloat)h;
    if (hole.right - hole.left > 0.95 || hole.bottom - hole.top > 0.95) return NO;
    NSValue *val = [NSValue valueWithBytes:&hole objCType:@encode(ITShadowHole)];
    objc_setAssociatedObject(shadow, &ITSharedShadowHoleKey, val, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(shadow, &ITSharedShadowSrcKey, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    *out = hole;
    return YES;
}
static void ITAlignSharedShadow(SBIconView *view, CALayer *shadow) {
    SEL frameSel = NSSelectorFromString(@"iconImageFrame");
    if (![view respondsToSelector:frameSel]) return;
    CGRect icon = ((CGRect (*)(id, SEL))objc_msgSend)(view, frameSel);
    if (icon.size.width <= 1 || icon.size.height <= 1) return;
    ITShadowHole hole;
    if (!ITShadowHoleForLayer(shadow, &hole)) return;
    CGRect bounds = shadow.bounds;
    if (bounds.size.width <= 1 || bounds.size.height <= 1) return;
    CGFloat holeW = (hole.right - hole.left) * bounds.size.width;
    CGFloat holeH = (hole.bottom - hole.top) * bounds.size.height;
    if (holeW <= 1 || holeH <= 1) return;
    CGPoint holeCenter = CGPointMake(bounds.origin.x + (hole.left + hole.right) * 0.5 * bounds.size.width,
                                     bounds.origin.y + (hole.top + hole.bottom) * 0.5 * bounds.size.height);
    CGFloat sx = icon.size.width / holeW;
    CGFloat sy = icon.size.height / holeH;
    CGPoint anchor = shadow.anchorPoint;
    CGPoint pos = shadow.position;
    CGFloat tx = CGRectGetMidX(icon) - pos.x - sx * (holeCenter.x - anchor.x * bounds.size.width);
    CGFloat ty = CGRectGetMidY(icon) - pos.y - sy * (holeCenter.y - anchor.y * bounds.size.height);
    CATransform3D target = CATransform3DIdentity;
    target.m11 = sx;
    target.m22 = sy;
    target.m41 = tx;
    target.m42 = ty;
    if (CATransform3DEqualToTransform(shadow.transform, target)) return;
    if (!objc_getAssociatedObject(shadow, &ITSharedShadowAppliedKey)) {
        objc_setAssociatedObject(shadow, &ITSharedShadowBaseKey, [NSValue valueWithCATransform3D:shadow.transform], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(shadow, &ITSharedShadowAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    shadow.transform = target;
    [CATransaction commit];
}
static void ITScaleSharedShadow(SBIconView *view, BOOL inside) {
    if (!ITNativeScale) return;
    SEL sel = NSSelectorFromString(@"shadowLayer");
    if (![view respondsToSelector:sel]) return;
    id obj = ((id (*)(id, SEL))objc_msgSend)(view, sel);
    if (![obj isKindOfClass:CALayer.class]) return;
    CALayer *shadow = (CALayer *)obj;
    if (!inside) {
        if (!objc_getAssociatedObject(shadow, &ITSharedShadowAppliedKey)) return;
        NSValue *base = objc_getAssociatedObject(shadow, &ITSharedShadowBaseKey);
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        shadow.transform = base ? base.CATransform3DValue : CATransform3DIdentity;
        [CATransaction commit];
        objc_setAssociatedObject(shadow, &ITSharedShadowAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(shadow, &ITSharedShadowBaseKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    ITAlignSharedShadow(view, shadow);
    // SystemBox 和 IconTool 都会在图标布局时更新阴影层，钩子装载顺序不固定：
    // 每次布局后排一次主队列复核，覆盖 SystemBox 在本轮最后才写入的 bounds/position。
    if (!objc_getAssociatedObject(shadow, &ITSharedShadowPendingKey)) {
        objc_setAssociatedObject(shadow, &ITSharedShadowPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak SBIconView *weakView = view;
        __weak CALayer *weakShadow = shadow;
        dispatch_async(dispatch_get_main_queue(), ^{
            SBIconView *strongView = weakView;
            CALayer *strongShadow = weakShadow;
            if (strongShadow) objc_setAssociatedObject(strongShadow, &ITSharedShadowPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (strongView.window && strongShadow && strongView.layer == strongShadow.superlayer && ITInFolder(strongView)) {
                ITAlignSharedShadow(strongView, strongShadow);
            }
        });
    }
}
static void ITScaleContents(SBIconView *view, BOOL inside) {
    ITFolderChrome(view, inside);
    ITScaleSharedShadow(view, inside);
    if (ITNativeScale) return;
    if (!inside) {
        ITRemoveLayerScale(view);
        ITRemoveSublayerScale(view);
        return;
    }
    if (ITZoomFresh(view)) {
        ITRemoveLayerScale(view);
        ITApplySublayerScale(view);
    } else {
        ITRemoveSublayerScale(view);
        ITApplyLayerScale(view);
    }
}
// 动画代理视图未必带 Folder 位置。仅在内部文件夹过渡期间标记，结束后按真实位置恢复。
static BOOL ITNeedsScale(SBIconView *view) {
    return ITZoomFresh(view) || ITInFolder(view);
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
    %orig;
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
%hook SBIconView
- (void)didMoveToSuperview {
    %orig;
    if (self.superview) ITScaleContents(self, ITNeedsScale(self));
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) ITScaleContents(self, ITNeedsScale(self));
}
- (void)layoutSubviews {
    %orig;
    // 等系统完成分页布局，已应用相同比例时 ITScaleContents 直接返回。
    ITScaleContents(self, ITNeedsScale(self));
}
%end

@interface _SBIconGridWrapperView : UIImageView @end
static void ITApplyPreview(UIImageView *wrapper, BOOL onDesktop, UIImage *current, UIImage *last, UIImage *source);
static void ITUpdatePreview(UIImageView *wrapper) {
    if (objc_getAssociatedObject(wrapper, &ITUpdating)) return;
    UIImage *current = wrapper.image;
    if (!current && !objc_getAssociatedObject(wrapper, &ITRendered)) return;
    UIImage *last = objc_getAssociatedObject(wrapper, &ITRendered);
    UIImage *source = last && current == last ? objc_getAssociatedObject(wrapper, &ITSource) : current;
    BOOL onDesktop = ITDesktopPreview(wrapper);
    ITApplyPreview(wrapper, onDesktop, current, last, source);
}
static BOOL ITDesktopPreview(UIView *wrapper) {
    BOOL onDesktop = NO;
    for (UIView *v = wrapper.superview; v; v = v.superview) {
        if ([v isKindOfClass:ITIconClass]) {
            SBIconView *host = (SBIconView *)v;
            NSString *loc = [host respondsToSelector:@selector(location)] ? host.location : nil;
            onDesktop = [loc isEqual:@"SBIconLocationRoot"] || [loc isEqual:@"SBIconLocationRootWithWidgets"] || [loc isEqual:@"Root"];
        }
        if ([v isKindOfClass:ITDockList] || [v isKindOfClass:ITFloatingDock]) { onDesktop = NO; break; }
        if ([v isKindOfClass:ITRootList]) { onDesktop = YES; break; }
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
}
// 仅改动画查询的中心坐标，不改变缩略图尺寸；嵌套查询只计算一次。
@interface SBFolderIconImageView : UIView @end
static CGRect ITLanding(UIView *view, CGRect frame) {
    CGRect bounds = view.bounds;
    if (!ITDesktopPreview(view) || CGRectIsEmpty(frame) || !CGRectContainsPoint(bounds, CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)))) return frame;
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
%group ITMiniVisible
%hook SBFolderIconImageView
- (CGRect)visibleImageRelativeFrameForMiniIconAtIndex:(NSUInteger)index {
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
// iOS 26 图标玻璃分组会在每个图标后面单独铺一个原尺寸磨砂底板，不随图标视图 transform 缩放。
// 文件夹展开状态关闭分组底板，避免缩小后的图标外圈残留大边框。
@interface SBIconListView : UIView
- (BOOL)usesGlassGroup;
- (void)setUsesGlassGroup:(BOOL)flag;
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
// 不再缩放/圆角裁切封面网格容器：容器含多页布局，缩放会让可见页偏左上（4×4 空右列、5×5 裁角）。
// 封面留白统一由 ITPreview 在缩略图中处理，保证和关闭动画落点使用同一套 span。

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
        if ((prefs[@"folderX"] || prefs[@"folderY"]) && [provider instancesRespondToSelector:@selector(layoutForIconLocation:)]) {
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
        if (grid.percent != 100) {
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
            if (NSClassFromString(@"_SBIconGridWrapperView")) {
                %init(ITMiniGrid);
            }
        }
        // 图标大小为 100% 时其余缩放钩子不启用，但文件夹内 SystemBox 阴影仍需对齐图标；
        // ungrouped 的 SBIconView 布局钩子在 100% 时只命中阴影对齐（ITFolderChrome 会跳过）。
        %init;
    }
}
