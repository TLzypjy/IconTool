#import "IconToolPrefsRootListController.h"
#import "ITPrefsManager.h"
#import "ITFolderDetailVC.h"
#import "ITIconStateManager.h"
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
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(it_refreshFolderRows) name:kITFoldersDidChange object:nil];
    [nc addObserver:self selector:@selector(it_requestRename:) name:kITRequestRename object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// 指纹:文件夹数据一变就变,用于判断缓存是否过期。
- (NSString *)it_foldersFingerprint {
    NSArray *folders = [ITPrefsManager folders];
    NSMutableString *fp = [NSMutableString string];
    for (NSDictionary *f in folders) {
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        [fp appendFormat:@"%@:%@|", [f objectForKey:@"name"] ?: @"", [[f objectForKey:@"apps"] description] ?: @""];
    }
    return fp;
}

// 照常写入 ivar _specifiers(Preferences 的 tableView 数据源直接读它,不能全用关联对象),
// 但用 folders 指纹判断数据是否变化:一变就重建,保证新文件夹行真正插进去。
// 只写非 nil 的 base 数组(历史崩溃是 _specifiers=nil + block 捕获 self 造成,写 base 安全)。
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
    if (folders.count == 0) return;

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
        NSString *name = [folder objectForKey:@"name"] ?: @"未命名";
        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:Nil
                                                             cell:PSButtonCell
                                                             edit:Nil];
        spec->action = @selector(openFolder:);
        // 文件夹行标记:点击/左滑时按"在表格中的实际位置"定位真实 index,
        // 不依赖 folderIndex 缓存值(reloadSpecifiers 后会与数据错位)。
        [spec setProperty:@YES forKey:@"itFolderRow"];
        [spec setProperty:@(idx) forKey:@"folderIndex"];
        [spec setProperty:name forKey:@"folderName"];
        [specs insertObject:spec atIndex:(anchor + idx)];
    }
}

// 严禁用 _specifiers = nil 直接写私有 ivar:
// Theos 头里 PSListController 的 ivar 偏移与真机 iOS 16 布局不一致,
// 直接写会破坏 self 对象内存(isa/method cache),后续 [self tableView] 抛
// doesNotRecognizeSelector —— 这正是左滑删除/重命名闪退、点文件夹闪退的根因。
// 用系统公开方法 reloadSpecifiers 让它自己正确重建 specifiers 与 tableView。
// 注意: 不要重写系统私有 -reload,否则与 reloadSpecifiers 形成递归。
- (void)it_refreshFolderRows {
    // 直接重建并写回 _specifiers(非 nil 数组,安全),再让 tableView 自己 reload。
    // 绝不用 [self reloadSpecifiers] —— Preferences 框架的实现可能直接读 _specifiers ivar,
    // 不经过我们重写的 specifiers getter,导致指纹检测不触发、新文件夹行永远插不进去。
    // 这就是"创建文件夹2后面板仍只显示文件夹1"的根因。
    NSMutableArray *base = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
    [self insertFolderSpecifiersInto:base];
    if (base.count) {
        _specifiers = base;
        objc_setAssociatedObject(self, &kITSpecFingerprintKey,
                                 [self it_foldersFingerprint], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [self.tableView reloadData];

    // 诊断:重建后每个文件夹行的名字/位置/缓存index,与真实 folders 对比
    NSMutableArray *rows = [NSMutableArray array];
    NSUInteger pos = 0;
    for (PSSpecifier *s in base) {
        if ([s propertyForKey:@"itFolderRow"] == nil) continue;
        [rows addObject:@{ @"pos": @(pos),
                           @"name": [s propertyForKey:@"folderName"] ?: @"",
                           @"cachedIndex": [s propertyForKey:@"folderIndex"] ?: @(-1) }];
        pos++;
    }
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    [diag setObject:@"refresh" forKey:@"event"];
    [diag setObject:rows forKey:@"folderRows"];
    [diag setObject:[ITPrefsManager folders] forKey:@"foldersNow"];
    [diag writeToFile:kITNavDiag atomically:YES];
}

// 用文件夹行在当前 specifiers 数组中的实际位置定位真实 index。
// 绝不用 specifier 上缓存的 folderIndex —— reloadSpecifiers 重建后它会与
// ITPrefsManager 的 folders 数组错位(点文件夹2拿到0→存进文件夹1)。
// 文件夹行由 insertFolderSpecifiersInto: 连续插入,第 N 个文件夹行就是 folders[N]。
- (NSUInteger)it_folderIndexForSpecifier:(PSSpecifier *)target {
    NSArray *specs = [self specifiers];   // 触发重建,确保是最新数组
    NSUInteger folderPos = 0;
    NSUInteger nameMatch = NSNotFound;
    NSString *targetName = [target propertyForKey:@"folderName"];
    for (PSSpecifier *s in specs) {
        if (![s isKindOfClass:[PSSpecifier class]]) continue;
        if ([s propertyForKey:@"itFolderRow"] == nil) continue;
        if (s == target) return folderPos;   // 指针命中,最准
        NSString *sn = [s propertyForKey:@"folderName"];
        if (targetName && [sn isEqualToString:targetName] && nameMatch == NSNotFound) {
            nameMatch = folderPos;           // 对象被重建时按名字在当前数组里找位置
        }
        folderPos++;
    }
    return nameMatch;
}

#pragma mark - 创建 / 打开

- (void)createFolder:(PSSpecifier *)specifier {
    NSArray *folders = [ITPrefsManager folders];
    NSString *name = [NSString stringWithFormat:@"文件夹%lu", (unsigned long)(folders.count + 1)];
    [ITPrefsManager addFolderNamed:name];
    [self it_refreshFolderRows];

    // 诊断:记录创建后的真实文件夹列表
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    [diag setObject:@"createFolder" forKey:@"event"];
    [diag setObject:name forKey:@"newName"];
    [diag setObject:[ITPrefsManager folders] forKey:@"foldersNow"];
    [diag writeToFile:kITNavDiag atomically:YES];
}

- (void)openFolder:(PSSpecifier *)specifier {
    NSString *name = [specifier propertyForKey:@"folderName"] ?: @"文件夹";
    NSArray *folders = [ITPrefsManager folders];

    // 主判据:文件夹行在表格中的实际位置。这是唯一不会因 reload 错位的值。
    NSUInteger index = [self it_folderIndexForSpecifier:specifier];
    // 兜底:名字精确匹配(仅当位置没定位到)。绝不退回缓存的 folderIndex —— 那正是错位根源。
    if (index == NSNotFound) {
        for (NSUInteger i = 0; i < folders.count; i++) {
            NSDictionary *f = folders[i];
            if (![f isKindOfClass:[NSDictionary class]]) continue;
            NSString *n = [f objectForKey:@"name"] ?: @"";
            if ([n isEqualToString:name]) { index = i; break; }
        }
    }
    if (index >= folders.count) return;  // 越界保护(含 NSNotFound)

    NSString *realName = [[folders[index] objectForKey:@"name"] ?: name copy];

    // 诊断:记录点击的名字、位置定位到的 index、真实文件夹列表
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    [diag setObject:@"openFolder" forKey:@"event"];
    [diag setObject:name forKey:@"clickedName"];
    [diag setObject:@(index) forKey:@"resolvedIndex"];
    [diag setObject:[[specifier propertyForKey:@"folderIndex"] ?: @(-1) description] forKey:@"specifierIndex"];
    [diag setObject:folders forKey:@"foldersNow"];
    [diag setObject:[NSDate date] forKey:@"time"];
    [diag writeToFile:kITNavDiag atomically:YES];

    ITFolderDetailVC *detail = [[ITFolderDetailVC alloc] initWithFolderIndex:index name:realName];
    [self.navigationController pushViewController:detail animated:YES];
}

#pragma mark - 文件夹行左滑: 删除 / 重命名

- (BOOL)isFolderSpecifierAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    return (spec && [spec propertyForKey:@"itFolderRow"] != nil);
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self isFolderSpecifierAtIndexPath:indexPath];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if (!spec || [spec propertyForKey:@"itFolderRow"] == nil) return nil;
    // 在 self 活着时用位置算出真实 index,handler 里只捕获标量(修缓存错位 + 不捕获 self)。
    NSUInteger index = [self it_folderIndexForSpecifier:spec];
    if (index == NSNotFound) return nil;

    // 只捕获标量 index(值拷贝),绝不捕获 self。
    UIContextualAction *renameAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                title:@"重命名"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  NSNumber *box = [NSNumber numberWithUnsignedInteger:index];
                                                  dispatch_async(dispatch_get_main_queue(), ^{
                                                      [[NSNotificationCenter defaultCenter] postNotificationName:kITRequestRename object:box];
                                                  });
                                                  completion(YES);
                                              }];
    renameAction.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];

    UIContextualAction *deleteAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  [ITPrefsManager removeFolderAtIndex:index];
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
    NSUInteger index = [[note object] unsignedIntegerValue];
    NSArray *folders = [ITPrefsManager folders];
    if (index >= folders.count) return;
    NSString *old = [folders[index] objectForKey:@"name"] ?: @"";

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名文件夹"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = old;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    // 确认 handler 只捕获 alert 和标量 index,不捕获 self;刷新走通知。
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = alert.textFields.firstObject.text;
        if (newName.length) {
            [ITPrefsManager renameFolderAtIndex:index to:newName];
            [[NSNotificationCenter defaultCenter] postNotificationName:kITFoldersDidChange object:nil];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 占位(其余功能)

- (void)placeholderAction:(PSSpecifier *)specifier {
    NSString *name = specifier.name ?: @"该功能";
    NSString *msg = [NSString stringWithFormat:@"「%@」将在后续阶段接入。", name];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"IconTool"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)backupNow:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"备份布局"
                                                                   message:@"阶段二接入 iconState 导出逻辑。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// 应用到桌面:先把数据真正写入 IconState.plist,再 SIGKILL SpringBoard。
- (void)respringAction:(PSSpecifier *)specifier {
    NSDictionary *info = [ITIconStateManager applyToHomeScreen];

    BOOL synced = [[info objectForKey:@"sync"] boolValue];
    NSString *title = synced ? @"已应用到桌面" : @"写入失败";
    NSString *msg = synced
        ? @"文件夹与选中的应用已写入桌面布局,\nSpringBoard 正在重启。"
        : [NSString stringWithFormat:@"IconState 写入失败,桌面未改动。\n诊断: %@", info];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// 应急:从首次同步前的备份恢复原始桌面布局。
- (void)restoreLayoutAction:(PSSpecifier *)specifier {
    BOOL ok = [ITIconStateManager restoreBackup];
    NSString *title = ok ? @"已恢复原始布局" : @"恢复失败";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:ok ? @"请在弹出的提示中 Respring 生效。" : @"未找到备份文件。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
