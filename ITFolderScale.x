#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@interface SBIconView : UIView
- (UIView *)iconImageView;
@end
static CGFloat ITScale;
static char ITBase, ITApplied;

static BOOL ITInFolder(UIView *v) {
    for (UIView *p = v.superview; p; p = p.superview) {
        if ([p isKindOfClass:NSClassFromString(@"SBDockIconListView")] || [p isKindOfClass:NSClassFromString(@"SBRootIconListView")]) return NO;
        if ([p isKindOfClass:NSClassFromString(@"SBFolderIconListView")] || [p isKindOfClass:NSClassFromString(@"SBFloatyFolderView")]) return YES;
    }
    return NO;
}

%hook SBIconView
- (void)layoutSubviews {
    %orig;
    if (![self respondsToSelector:@selector(iconImageView)]) return;
    UIView *image = [self iconImageView];
    if (![image isKindOfClass:UIView.class]) return;
    NSValue *previous = objc_getAssociatedObject(image, &ITApplied);
    CGAffineTransform base = image.transform;
    BOOL ours = previous && CGAffineTransformEqualToTransform(base, previous.CGAffineTransformValue);
    if (ours) base = [objc_getAssociatedObject(image, &ITBase) CGAffineTransformValue];
    if (!ITInFolder(self)) {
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
}
%end

%ctor {
    @autoreleasepool {
        id value = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.plist"][@"folderIconPercent"];
        NSInteger percent = [value isKindOfClass:NSNumber.class] ? [value integerValue] : 100;
        if (percent >= 60 && percent <= 130 && percent != 100) {
            ITScale = percent / 100.0;
            %init;
        }
    }
}
