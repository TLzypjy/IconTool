#import "IconToolPrefsRootListController.h"
#import "ITPrefsManager.h"
#import "ITFolderDetailVC.h"
#import "ITIconStateManager.h"
#import "ITSnapshots.h"
#import <Preferences/PSTableCell.h>
#import <Preferences/PSSpecifier.h>
#import "../ITGrid.h"

@interface ITGridTitleCell : PSTableCell @end
@implementation ITGridTitleCell
- (void)layoutSubviews {
    [super layoutSubviews];
    self.textLabel.frame = CGRectInset(self.contentView.bounds, 12, 0);
    self.textLabel.textAlignment = NSTextAlignmentCenter;
}
@end

@interface ITGridSliderCell : PSTableCell
@property(nonatomic,strong) UISlider *gridSlider;
@property(nonatomic,strong) UILabel *gridValue;
@property(nonatomic,copy) NSString *gridKey;
@end
@implementation ITGridSliderCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuse specifier:(PSSpecifier *)spec {
    if ((self = [super initWithStyle:style reuseIdentifier:reuse specifier:spec])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _gridSlider = [UISlider new];
        // 透明边距保留滑块的操作空间，白色圆点直径为 13 pt。
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30,30)];
        UIImage *thumb = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextSetShadowWithColor(ctx.CGContext, CGSizeMake(0,1), 3, [UIColor colorWithWhite:0 alpha:0.28].CGColor);
            [UIColor.whiteColor setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.5,8.5,13,13)] fill];
        }];
        [_gridSlider setThumbImage:thumb forState:UIControlStateNormal];
        [_gridSlider setThumbImage:thumb forState:UIControlStateHighlighted];
        _gridValue = [UILabel new];
        _gridValue.textAlignment = NSTextAlignmentRight;
        _gridValue.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
        _gridValue.textColor = UIColor.systemBlueColor;
        [self.contentView addSubview:_gridSlider];
        [self.contentView addSubview:_gridValue];
        [_gridSlider addTarget:self action:@selector(gridChanged:) forControlEvents:UIControlEventValueChanged];
        [self refreshCellContentsWithSpecifier:spec];
    }
    return self;
}
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)spec {
    [super refreshCellContentsWithSpecifier:spec];
    if (!_gridSlider) return;
    self.gridKey = [spec propertyForKey:@"gridKey"];
    BOOL scale = [_gridKey isEqual:@"folderIconPercent"];
    ITGrid g = ITReadGrid([ITPrefsManager readPrefs]);
    _gridSlider.minimumValue = scale ? 0.5 : 1;
    _gridSlider.maximumValue = scale ? 1.5 : 8;
    _gridSlider.value = scale ? g.percent/100.0 : ([_gridKey isEqual:@"folderX"] ? g.x : g.y);
    self.textLabel.text = spec.name;
    _gridSlider.accessibilityLabel = scale ? @"文件夹图标大小" : ([_gridKey isEqual:@"folderX"] ? @"文件夹图标列数" : @"文件夹图标行数");
    [self showGridValue];
}
- (void)showGridValue {
    BOOL scale = [_gridKey isEqual:@"folderIconPercent"];
    _gridValue.text = scale ? [NSString stringWithFormat:@"%.2f×",_gridSlider.value] : [NSString stringWithFormat:@"%.0f",_gridSlider.value];
    _gridSlider.accessibilityValue = _gridValue.text;
}
- (void)gridChanged:(UISlider *)sender {
    if (!_gridKey.length) return;
    BOOL scale = [_gridKey isEqual:@"folderIconPercent"];
    NSInteger val = scale ? lroundf(sender.value*20)*5 : lroundf(sender.value);
    sender.value = scale ? val/100.0 : val;
    [self showGridValue];
    NSMutableDictionary *p = [ITPrefsManager readPrefs];
    if ([p[_gridKey] isEqual:@(val)]) return;
    p[_gridKey] = @(val);
    ITGrid grid = ITReadGrid(p);
    p[@"folderX"] = @(grid.x); p[@"folderY"] = @(grid.y);
    p[@"folderPageSize"] = @(grid.x*grid.y);
    if (!p[@"folders"]) p[@"folders"] = @[];
    [ITPrefsManager writePrefs:p];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    CGFloat left = 48;
    self.textLabel.font = [UIFont systemFontOfSize:14];
    self.textLabel.adjustsFontSizeToFitWidth = YES;
    self.textLabel.frame = CGRectMake(14,0,MAX(0,left-19),h);
    _gridSlider.frame = CGRectMake(left,0,MAX(0,w-left-58),h);
    _gridValue.frame = CGRectMake(w-59,0,46,h);
}
@end

static ITSnapshots *ITStore(void) {
    return [[ITSnapshots alloc] initWithLayout:@"/var/mobile/Library/SpringBoard/IconState.plist" preferences:ITPrefsManager.prefsPath directory:@"/var/mobile/Library/IconTool/Backups"];
}
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <spawn.h>

extern char **environ;

// 左滑 handler block 执行时 self 可能已失效(Preferences 会在 action 存活期间重建 root controller)。
// 所有 UIContextualAction / UIAlertAction 的 handler 一律不捕获 self:
// 数据改动走 ITPrefsManager 类方法,UI 刷新与弹窗通过通知交回活的 controller。
static NSString *const kITFoldersDidChange = @"com.ishii.icontool.foldersDidChange";
static NSString *const kITRequestRename   = @"com.ishii.icontool.requestRename";
static NSString *const kITNavDiag         = @"/var/mobile/Library/Preferences/com.ishii.icontool.nav.debug.plist";

// 指纹标记(关联对象):记录当前 _specifiers 对应的 folders 数据版本。
// ivar _specifiers 必须照常写入(Preferences 的 tableView 数据源直接读它,
// 全用关联对象会导致面板空白);但用指纹判断数据变化时强制重建。
static char kITSpecFingerprintKey;

@implementation IconToolPrefsRootListController

- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(it_foreground:) name:UIApplicationDidBecomeActiveNotification object:nil];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(it_refreshFolderRows) name:kITFoldersDidChange object:nil];
    [nc addObserver:self selector:@selector(it_requestRename:) name:kITRequestRename object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// 指纹:文件夹数据一变就变,用于判断缓存是否过期(含 id,改名也生效)。
- (NSString *)it_foldersFingerprint {
    NSArray *folders = [ITPrefsManager folders];
    NSMutableString *fp = [NSMutableString string];
    for (NSDictionary *f in folders) {
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        [fp appendFormat:@"%@#%@:%@|",
                        [f objectForKey:@"id"] ?: @"",
                        [f objectForKey:@"name"] ?: @"",
                        [[f objectForKey:@"apps"] description] ?: @""];
    }
    return fp;
}

// 照常写入 ivar _specifiers(Preferences 的 tableView 数据源直接读它,不能全用关联对象),
// 但用 folders 指纹判断数据是否变化:一变就重建,保证新文件夹行真正插进去。
- (NSArray *)specifiers {
    NSString *fp = [self it_foldersFingerprint];
    NSString *cachedFP = objc_getAssociatedObject(self, &kITSpecFingerprintKey);
    if (!_specifiers || ![cachedFP isEqualToString:fp]) {
        NSMutableArray *base = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        [self insertFolderSpecifiersInto:base];
        _specifiers = base;
        objc_setAssociatedObject(self, &kITSpecFingerprintKey, fp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return _specifiers;
}

#pragma mark - 动态文件夹行

- (void)insertFolderSpecifiersInto:(NSMutableArray *)specs {
    NSArray *folders = [ITPrefsManager folders];
    for (PSSpecifier *s in [specs copy]) if ([s propertyForKey:@"itSnapshot"]) [specs removeObjectIdenticalTo:s];
    NSUInteger pos = 0;
    for (PSSpecifier *s in [specs copy]) {
        pos++;
        if (![s.name isEqual:@"备份当前布局"]) continue;
        for (NSDictionary *row in ITStore().items) {
            NSString *date = [NSDateFormatter localizedStringFromDate:row[@"date"] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
            NSString *title = [NSString stringWithFormat:@"%@  ·  %@", row[@"name"], date];
            PSSpecifier *item = [PSSpecifier preferenceSpecifierNamed:title target:self set:NULL get:NULL detail:Nil cell:PSButtonCell edit:Nil];
            item->action = @selector(it_restoreSnapshot:);
            [item setProperty:row forKey:@"itSnapshot"];
            [specs insertObject:item atIndex:pos++];
        }
        break;
    }

    // 有些 Preferences 版本会把上一次的数组缓存着返回;先把残留的文件夹行清掉,
    // 否则插入位置会整体偏移,行和 specifier 对不上(点文件夹4 进了文件夹3)。
    NSMutableIndexSet *stale = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < specs.count; i++) {
        PSSpecifier *s = specs[i];
        if ([s isKindOfClass:[PSSpecifier class]] && [s propertyForKey:@"itFolderRow"] != nil) {
            [stale addIndex:i];
        }
    }
    [specs removeObjectsAtIndexes:stale];

    NSUInteger anchor = NSNotFound;
    for (NSUInteger i = 0; i < specs.count; i++) {
        PSSpecifier *s = specs[i];
        if ([[s name] isEqualToString:@"创建文件夹"]) {
            anchor = i;
            break;
        }
    }
    if (anchor == NSNotFound) anchor = 1;

    for (NSUInteger idx = 0; idx < folders.count; idx++) {
        NSDictionary *folder = folders[idx];
        if (![folder isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [folder objectForKey:@"name"] ?: @"未命名";
        NSString *fid  = [folder objectForKey:@"id"];
        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:Nil
                                                             cell:PSButtonCell
                                                             edit:Nil];
        spec->action = @selector(openFolder:);
        // 文件夹行只带稳定 ID,不带位置/index —— 位置在重建后会错位,ID 永远对。
        [spec setProperty:@YES forKey:@"itFolderRow"];
        [spec setProperty:(fid ?: @"") forKey:@"folderID"];
        [spec setProperty:name forKey:@"folderName"];
        [specs insertObject:spec atIndex:(anchor + idx)];
    }
}

// 严禁用 _specifiers = nil 直接写私有 ivar:
// Theos 头里 PSListController 的 ivar 偏移与真机 iOS 16 布局不一致,
// 直接写会破坏 self 对象内存(isa/method cache),后续 [self tableView] 抛
// doesNotRecognizeSelector —— 这正是左滑删除/重命名闪退、点文件夹闪退的根因。
// 也不要用 [tableView reloadData]:它只重画单元格不重建行→specifier 映射,
// 会让点"创建文件夹"实际触发文件夹行的 openFolder:。
- (void)it_refreshFolderRows {
    NSMutableArray *base = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
    [self insertFolderSpecifiersInto:base];
    if (base.count) {
        _specifiers = base;
        objc_setAssociatedObject(self, &kITSpecFingerprintKey,
                                 [self it_foldersFingerprint], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [self reloadSpecifiers];
}

- (void)it_foreground:(NSNotification *)note {
    if (self.isViewLoaded && self.view.window && self.navigationController.topViewController == self && !self.presentedViewController) [self it_pull:0];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self it_pull:0];
}

- (BOOL)it_pull:(NSInteger)mode {
    NSString *error = [ITIconStateManager pullDesktop:mode];
    if (!error) {
        if (![[self it_foldersFingerprint] isEqual:objc_getAssociatedObject(self, &kITSpecFingerprintKey)]) [self it_refreshFolderRows];
        return YES;
    }
    if (self.presentedViewController) return NO;
    if (![error isEqual:@"CONFLICT"]) { [self it_snapshotResult:error]; return NO; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"桌面与插件配置不同" message:@"首次同步或两边都有修改。请选择整份文件夹配置以哪边为准。选择插件后仍需点「应用」才会写入桌面。" preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) owner = self;
    [a addAction:[UIAlertAction actionWithTitle:@"以桌面为准" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [owner it_pull:2]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"保留插件配置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [owner it_pull:1]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
    return NO;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"应用" style:UIBarButtonItemStylePlain target:self action:@selector(respringAction:)];
    // 从选应用子界面返回时数据可能已变(加了应用/在别处创建了文件夹)。
    NSString *fp = [self it_foldersFingerprint];
    NSString *cachedFP = objc_getAssociatedObject(self, &kITSpecFingerprintKey);
    if (![cachedFP isEqualToString:fp]) {
        [self it_refreshFolderRows];
    }
}

#pragma mark - 单元格文字颜色

// PSButtonCell 会把标题染成 tintColor(系统蓝),导致"备份/恢复/应用"这些本该是黑字
// 的动作行也变蓝。这里按行类型分别上色:文件夹行蓝、其它动作行用 labelColor。
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    SEL sel = @selector(tableView:willDisplayCell:forRowAtIndexPath:);
    if ([[PSListController class] instancesRespondToSelector:sel]) {
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    }
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if (indexPath.section == 0 && indexPath.row == 0 && tableView.tableFooterView.tag != 783041) {
        __weak typeof(self) owner = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [owner it_installFooter:tableView]; });
    }
    BOOL snapshot = [spec propertyForKey:@"itSnapshot"] != nil;
    UILabel *label = cell.textLabel;
    label.font = [UIFont preferredFontForTextStyle:snapshot ? UIFontTextStyleSubheadline : UIFontTextStyleBody];
    if (snapshot) {
        label.textColor = UIColor.secondaryLabelColor;
        return;
    }
    if ([[spec propertyForKey:@"itFolderRow"] boolValue]) {
        cell.textLabel.textColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    } else if (cell.textLabel.text.length) {
        cell.textLabel.textColor = [UIColor labelColor];
    }
}

static NSString *const ITRepoURL = @"https://tlzypjy.github.io/jb-repo/";

- (void)it_installFooter:(UITableView *)table {
    if (table.tableFooterView.tag == 783041 || table.bounds.size.width <= 0) return;
    CGFloat width = table.bounds.size.width;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0,0,width,112)];
    footer.tag = 783041;
    footer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    NSArray *lines = @[@"作者：TL", @"版本号：0.7.0"];
    for (NSUInteger i = 0; i < lines.count; i++) {
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0,8 + i*25,width,22)];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        label.textAlignment = NSTextAlignmentCenter;
        label.text = lines[i];
        label.font = [UIFont systemFontOfSize:i ? 12 : 13 weight:i ? UIFontWeightRegular : UIFontWeightMedium];
        label.textColor = UIColor.secondaryLabelColor;
        [footer addSubview:label];
    }
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(12,47,width-24,44);
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    button.titleLabel.font = [UIFont systemFontOfSize:12];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    [button setTitle:[@"越狱源：" stringByAppendingString:ITRepoURL] forState:UIControlStateNormal];
    [button setTitleColor:UIColor.systemBlueColor forState:UIControlStateNormal];
    [button addTarget:self action:@selector(it_addSource:) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:button];
    table.tableFooterView = footer;
}

- (void)it_addSource:(UIButton *)sender {
    NSString *repo = ITRepoURL;
    UIPasteboard.generalPasteboard.string = repo;
    NSURL *url = [NSURL URLWithString:[@"sileo://source/" stringByAppendingString:repo]];
    __weak typeof(self) owner = self;
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL opened) {
        if (opened) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"源地址已复制" message:@"未能打开 Sileo，请在 Sileo 的来源页面粘贴地址添加。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [owner presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)it_folderStyle:(PSSpecifier *)sender {
    NSDictionary *prefs = [ITPrefsManager readPrefs];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"文件夹布局与图标大小" message:@"第一栏：每页图标数（1–36）\n3×3 填 9，4×4 填 16\n5×5 填 25，6×6 填 36\n请匹配现有布局插件的行列数。\n\n第二栏：文件夹内图标大小（60–130%）\n100 为原大小。保存后点右上角「应用」。" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){
        f.keyboardType = UIKeyboardTypeNumberPad;
        f.accessibilityLabel = f.placeholder = @"每页图标数量";
        f.text = [prefs[@"folderPageSize"] ?: @9 stringValue];
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){
        f.keyboardType = UIKeyboardTypeNumberPad;
        f.accessibilityLabel = f.placeholder = @"图标大小百分比";
        f.text = [prefs[@"folderIconPercent"] ?: @100 stringValue];
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    UITextField *size = a.textFields.firstObject, *scale = a.textFields.lastObject;
    __weak typeof(self) owner = self;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSInteger n = size.text.integerValue, pct = scale.text.integerValue;
        NSString *error = nil;
        if (n < 1 || n > 36 || pct < 60 || pct > 130 || ![size.text isEqual:@(n).stringValue] || ![scale.text isEqual:@(pct).stringValue]) {
            error = @"每页请输入 1–36 的整数，大小请输入 60–130 的整数，不带百分号。";
        } else {
            NSMutableDictionary *updated = [ITPrefsManager readPrefs];
            if (!updated[@"folders"]) updated[@"folders"] = @[];
            updated[@"folderPageSize"] = @(n);
            updated[@"folderIconPercent"] = @(pct);
            [ITPrefsManager writePrefs:updated];
            NSDictionary *saved = [ITPrefsManager readPrefs];
            if (![saved[@"folderPageSize"] isEqual:@(n)] || ![saved[@"folderIconPercent"] isEqual:@(pct)]) error = @"设置保存失败。";
        }
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"文件夹布局" message:error preferredStyle:UIAlertControllerStyleAlert];
            [notice addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [owner presentViewController:notice animated:YES completion:nil];
        });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)it_scatter:(PSSpecifier *)sender {
    NSDictionary *plan = [ITIconStateManager scatterPlan];
    BOOL ready = [plan[@"count"] unsignedIntegerValue] > 0;
    NSString *msg = plan ? @"桌面没有可打散的文件夹。" : @"无法识别当前桌面布局，未做修改。";
    if (ready) msg = [NSString stringWithFormat:@"将解散桌面上的 %@ 个文件夹，把 %@ 个图标按原文件夹分类依次排到桌面，满页自动续页。Dock 不变。\n\n确认后会先备份，再清空插件文件夹配置及草稿并重启桌面。不会卸载应用。", plan[@"count"],plan[@"total"]];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"一键打散" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:(ready ? @"取消" : @"知道了") style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) owner = self;
    if (ready) [a addAction:[UIAlertAction actionWithTitle:@"确认打散" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        NSString *err = [ITStore() save:[@"打散前自动备份 · " stringByAppendingString:[NSUUID.UUID.UUIDString substringToIndex:8]]];
        if (!err) err = [ITIconStateManager commitScatter:plan];
        if (!err && ![ITIconStateManager restartDesktop]) err = @"已打散，请手动重启桌面。";
        dispatch_async(dispatch_get_main_queue(), ^{ [owner it_snapshotResult:err]; });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)it_organize:(PSSpecifier *)sender {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"一键整理" message:@"输入分类数量（2–12），先预览再整理。Dock 和小组件不参与分类。" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){ f.keyboardType = UIKeyboardTypeNumberPad; f.text = @"6"; f.clearButtonMode = UITextFieldViewModeAlways; }];
    __weak typeof(self) owner = self;
    UITextField *field = a.textFields.firstObject;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"预览" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSInteger count = field.text.integerValue;
        BOOL valid = count >= 2 && count <= 12 && [field.text isEqual:@(count).stringValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!valid) { [owner it_snapshotResult:@"请输入 2 到 12 之间的整数。"] ; return; }
            [owner it_previewGroups:count];
        });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)it_previewGroups:(NSUInteger)count {
    NSMutableDictionary *labels = [NSMutableDictionary dictionary];
    Class workspace = NSClassFromString(@"LSApplicationWorkspace");
    id ws = [workspace performSelector:@selector(defaultWorkspace)];
    for (id app in [ws performSelector:@selector(allInstalledApplications)]) {
        NSString *bid = [app performSelector:@selector(applicationIdentifier)];
        NSString *name = [app respondsToSelector:@selector(localizedNameForContext:)] ? [app performSelector:@selector(localizedNameForContext:) withObject:nil] : nil;
        if (!name.length && [app respondsToSelector:@selector(localizedName)]) name = [app performSelector:@selector(localizedName)];
        if (bid.length && name.length) labels[bid] = name;
    }
    NSDictionary *plan = [ITIconStateManager organizationPlan:count labels:labels];
    if (!plan) { [self it_snapshotResult:@"桌面读取失败或应用数少于分类数。"] ; return; }
    NSMutableString *msg = [NSMutableString stringWithFormat:@"共 %@ 个应用\n",plan[@"total"]];
    for (NSDictionary *row in plan[@"groups"]) [msg appendFormat:@"\n%@ · %lu 个", row[@"name"], (unsigned long)[row[@"apps"] count]];
    [msg appendString:@"\n\n将按当前桌面重新分组，包括已有文件夹内的应用，并替换插件里的文件夹配置和草稿。Dock 保持不变。整理前自动备份，完成后重启桌面。"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"整理预览" message:msg preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) owner = self;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"备份并整理" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *err = [ITStore() save:[@"整理前自动备份 · " stringByAppendingString:[NSUUID.UUID.UUIDString substringToIndex:8]]];
        if (!err) err = [ITIconStateManager commitPlan:plan];
        if (!err && ![ITIconStateManager restartDesktop]) err = @"已整理，请手动重启桌面。";
        dispatch_async(dispatch_get_main_queue(), ^{ [owner it_snapshotResult:err]; });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - 创建 / 打开

- (void)createFolder:(PSSpecifier *)specifier {
    NSArray *folders = [ITPrefsManager folders];
    // 名字必须唯一:按名字定位(点击/桌面对应)全靠它,重名会指到错文件夹。
    NSUInteger n = folders.count + 1;
    NSString *name = [NSString stringWithFormat:@"文件夹%lu", (unsigned long)n];
    while (YES) {
        BOOL used = NO;
        for (NSDictionary *f in folders) {
            if ([[f objectForKey:@"name"] isEqualToString:name]) { used = YES; break; }
        }
        if (!used) break;
        n++;
        name = [NSString stringWithFormat:@"文件夹%lu", (unsigned long)n];
    }
    [ITPrefsManager addFolderNamed:name];
    [self it_refreshFolderRows];

    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    [diag setObject:@"createFolder" forKey:@"event"];
    [diag setObject:name forKey:@"newName"];
    [diag setObject:[ITPrefsManager folders] forKey:@"foldersNow"];
    [diag writeToFile:kITNavDiag atomically:YES];
}

// 按名字打开:名字是屏幕上真正显示的文字,所以"点哪个进哪个"。
- (BOOL)it_openFolderNamed:(NSString *)name identifier:(NSString *)key {
    if (!name.length) return NO;
    NSArray *folders = [ITPrefsManager folders];
    for (NSUInteger i = 0; i < folders.count; i++) {
        NSDictionary *f = folders[i];
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        NSString *n = [f objectForKey:@"name"];
        if (![n isEqualToString:name] || ![f[@"id"] isEqual:key]) continue;
        NSString *fid = [f objectForKey:@"id"];

        NSMutableDictionary *diag = [NSMutableDictionary dictionary];
        [diag setObject:@"openFolderNamed" forKey:@"event"];
        [diag setObject:name forKey:@"clickedName"];
        [diag setObject:(fid ?: @"") forKey:@"resolvedID"];
        [diag setObject:@(i) forKey:@"resolvedIndex"];
        [diag setObject:@([ITPrefsManager appsInFolderWithID:fid].count) forKey:@"appCount"];
        [diag setObject:[ITPrefsManager folders] forKey:@"foldersNow"];
        [diag setObject:[NSDate date] forKey:@"time"];
        [diag writeToFile:kITNavDiag atomically:YES];

        ITFolderDetailVC *detail = [[ITFolderDetailVC alloc] initWithFolderID:fid name:n];
        [self.navigationController pushViewController:detail animated:YES];
        return YES;
    }
    return NO;
}

// 点击由这里统一接管:取"被点的那一格实际显示的文字"去定位文件夹。
// 绝不用 [self specifierAtIndexPath:] 的结果做判据 —— 框架的行→specifier 映射
// 在动态插行后会错位(点文件夹4 实际拿到文件夹3 的 specifier,应用就存进了文件夹3)。
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    NSString *shown = cell.textLabel.text;

    if (indexPath.section != 0 || ![[self specifierAtIndexPath:indexPath] propertyForKey:@"itFolderRow"]) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }
    NSString *key = [[self specifierAtIndexPath:indexPath] propertyForKey:@"folderID"];
    if ([self it_openFolderNamed:shown identifier:key]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        return;   // 已自行处理,不能再交给 super,否则会按错的 specifier 二次跳转
    }

    // 屏幕上文字对不上文件夹(例如 cell 还没配置好)时,退回 specifier 上的名字。
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if (spec && [spec propertyForKey:@"itFolderRow"] != nil) {
        NSString *fallback = [spec propertyForKey:@"folderName"];
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        if (!shown.length) [self it_openFolderNamed:fallback identifier:key];
        else [self it_refreshFolderRows];
        return;
    }

    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

// PSButtonCell 的 action 仍保留(某些路径会走它),但只作为名字兜底,不做位置推算。
- (void)openFolder:(PSSpecifier *)specifier {
    NSString *name = [specifier propertyForKey:@"folderName"] ?: [specifier name];
    [self it_openFolderNamed:name identifier:[specifier propertyForKey:@"folderID"]];
}

#pragma mark - 文件夹行左滑: 删除 / 重命名

// 该行是不是文件夹行:以"这一格显示的文字"为准(与点击判据一致)。
- (NSString *)it_folderNameAtRow:(NSIndexPath *)indexPath inTableView:(UITableView *)tableView {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    NSString *shown = cell.textLabel.text;
    if (shown.length) {
        for (NSDictionary *f in [ITPrefsManager folders]) {
            if ([[f objectForKey:@"name"] isEqualToString:shown]) return shown;
        }
    }
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if (spec && [spec propertyForKey:@"itFolderRow"] != nil) {
        return [spec propertyForKey:@"folderName"];
    }
    return nil;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 0) return [[self specifierAtIndexPath:indexPath] propertyForKey:@"itSnapshot"] != nil;
    return ([self it_folderNameAtRow:indexPath inTableView:tableView] != nil);
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 0) {
        NSDictionary *row = [[self specifierAtIndexPath:indexPath] propertyForKey:@"itSnapshot"];
        if (!row) return nil;
        __weak typeof(self) weakSelf = self;
        UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"重命名" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf it_nameSnapshot:row]; });
        }];
        edit.backgroundColor = UIColor.systemBlueColor;
        UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"删除" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf it_confirmSnapshot:row deleting:YES]; });
        }];
        UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[del,edit]];
        config.performsFirstActionWithFullSwipe = NO;
        return config;
    }
    // 同样按显示文字定位,避免"滑文件夹4、删掉文件夹3"。
    NSString *name = [self it_folderNameAtRow:indexPath inTableView:tableView];
    NSString *fid = [[self specifierAtIndexPath:indexPath] propertyForKey:@"folderID"];
    if (![[ITPrefsManager folderWithID:fid][@"name"] isEqual:name]) return nil;
    if (fid.length == 0) return nil;

    // handler 只捕获 fid 字符串(值),不捕获 self。
    NSString *folderID = [fid copy];
    UIContextualAction *renameAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                title:@"重命名"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  dispatch_async(dispatch_get_main_queue(), ^{
                                                      [[NSNotificationCenter defaultCenter] postNotificationName:kITRequestRename object:folderID];
                                                  });
                                                  completion(YES);
                                              }];
    renameAction.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];

    UIContextualAction *deleteAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  [ITPrefsManager removeFolderWithID:folderID];
                                                  dispatch_async(dispatch_get_main_queue(), ^{
                                                      [[NSNotificationCenter defaultCenter] postNotificationName:kITFoldersDidChange object:nil];
                                                  });
                                                  completion(YES);
                                              }];

    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[deleteAction, renameAction]];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}

// 重命名请求由通知转回 controller 自身执行,保证 self 是活的 controller。
- (void)it_requestRename:(NSNotification *)note {
    NSString *folderID = [note object];
    NSDictionary *folder = [ITPrefsManager folderWithID:folderID];
    if (!folder) return;
    NSString *old = [folder objectForKey:@"name"] ?: @"";

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名文件夹"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = old;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    // 确认 handler 只捕获 alert 和 fid,不捕获 self;刷新走通知。
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = alert.textFields.firstObject.text;
        if (newName.length) {
            [ITPrefsManager renameFolderWithID:folderID to:newName];
            [[NSNotificationCenter defaultCenter] postNotificationName:kITFoldersDidChange object:nil];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 备份 / 应用

- (void)backupNow:(PSSpecifier *)specifier {
    [self it_nameSnapshot:nil];
}

- (void)it_snapshotResult:(NSString *)error {
    [self it_refreshFolderRows];
    if (!error) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"备份与恢复" message:error preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)it_nameSnapshot:(NSDictionary *)row {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:row ? @"重命名配置" : @"备份当前布局" message:row ? nil : @"保存当前桌面和插件设置。如有未应用的修改，两者可能不同。" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field) {
        NSDateFormatter *fmt = [NSDateFormatter new];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        field.text = row[@"name"] ?: [@"桌面 " stringByAppendingString:[fmt stringFromDate:NSDate.date]];
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) owner = self;
    __weak UITextField *field = a.textFields.firstObject;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = field.text;
        NSString *err = row ? [ITStore() rename:row[@"id"] name:name] : [ITStore() save:name];
        dispatch_async(dispatch_get_main_queue(), ^{ [owner it_snapshotResult:err]; });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)it_restoreSnapshot:(PSSpecifier *)spec {
    NSDictionary *row = [spec propertyForKey:@"itSnapshot"];
    if (row) [self it_confirmSnapshot:row deleting:NO];
}

- (void)it_confirmSnapshot:(NSDictionary *)row deleting:(BOOL)deleting {
    NSString *message = deleting ? @"只删除这份备份，不影响当前桌面。删除后不可撤销。" : @"将先自动备份当前状态，再恢复桌面和插件设置并重启桌面。";
    if (!row) message = @"将先自动备份当前状态，再恢复初始布局并重启桌面。初始布局不含插件设置。";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:row[@"name"] ?: @"恢复初始布局" message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) owner = self;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:deleting ? @"删除" : @"恢复并重启桌面" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSString *err = nil;
        if (deleting) err = [ITStore() remove:row[@"id"]];
        else if (row) err = [ITStore() restore:row[@"id"]];
        else {
            err = [ITStore() save:[@"恢复前自动备份 · " stringByAppendingString:[NSUUID.UUID.UUIDString substringToIndex:6]]];
            if (!err && ![ITIconStateManager restoreBackup]) err = @"旧备份不存在或写入失败。";
        }
        if (!deleting && !err) {
            char *argv[] = {"killall", "-9", "SpringBoard", NULL};
            pid_t pid;
            if (posix_spawn(&pid, "/var/jb/usr/bin/killall", NULL, NULL, argv, environ)) err = @"已恢复，请手动重启桌面。";
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [owner it_snapshotResult:err]; });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// 应用到桌面:先把数据真正写入 IconState.plist,再 SIGKILL SpringBoard。
- (void)respringAction:(UIBarButtonItem *)sender {
    if (![self it_pull:0]) return;
    NSDictionary *info = [ITIconStateManager applyToHomeScreen];

    BOOL synced = [[info objectForKey:@"sync"] boolValue];
    NSString *title = synced ? @"已应用到桌面" : @"写入失败";

    // 空文件夹在 iOS 桌面上不渲染 —— 明确提示,避免"建了却没出现"的误判。
    NSMutableArray *empty = [NSMutableArray array];
    for (NSDictionary *f in [ITPrefsManager folders]) {
        NSArray *apps = [f objectForKey:@"apps"];
        if (![apps isKindOfClass:[NSArray class]] || apps.count == 0) {
            [empty addObject:[f objectForKey:@"name"] ?: @"未命名"];
        }
    }

    NSString *msg;
    if (!synced) {
        msg = [NSString stringWithFormat:@"IconState 写入失败,桌面未改动。\n诊断: %@", info];
    } else if (empty.count) {
        msg = [NSString stringWithFormat:@"已写入桌面布局,SpringBoard 正在重启。\n\n注意:空文件夹(%@)不会显示在桌面,先给它们加入应用才会出现。",
                                         [empty componentsJoinedByString:@"、"]];
    } else {
        msg = @"文件夹与选中的应用已写入桌面布局,\nSpringBoard 正在重启。";
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// 应急:从首次同步前的备份恢复原始桌面布局。
- (void)restoreLayoutAction:(PSSpecifier *)specifier {
    [self it_confirmSnapshot:nil deleting:NO];
}

@end
