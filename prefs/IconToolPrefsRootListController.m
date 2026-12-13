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

// 我们自己的 specifier 缓存(关联对象),绝不碰 PSListController 私有 ivar _specifiers。
// 缓存带 folders 指纹:数据一变自动重建,reload 时真正插入新的文件夹行。
static char kITSpecArrayKey;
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

// 完全用关联对象缓存 specifier,不读写 PSListController 私有 ivar _specifiers。
// 之前直接写 _specifiers=nil 会写坏对象内存导致闪退,这是根本原因。
- (NSArray *)specifiers {
    NSArray *cached = objc_getAssociatedObject(self, &kITSpecArrayKey);
    NSString *cachedFP = objc_getAssociatedObject(self, &kITSpecFingerprintKey);
    NSString *fp = [self it_foldersFingerprint];
    if (!cached || ![cachedFP isEqualToString:fp]) {
        NSMutableArray *base = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        [self insertFolderSpecifiersInto:base];
        objc_setAssociatedObject(self, &kITSpecArrayKey, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, &kITSpecFingerprintKey, fp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        cached = base;
    }
    return cached;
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
    // 清掉我们自己的缓存,强制 specifiers getter 重新生成文件夹行。
    // 不写 PSListController 私有 ivar,避免再次写坏对象内存。
    objc_setAssociatedObject(self, &kITSpecArrayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kITSpecFingerprintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self reloadSpecifiers];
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

    // 以文件夹名反查真实 index 为准。specifier 上缓存的 folderIndex 可能因
    // reloadSpecifiers 重建后与当前数据错位,导致点文件夹2仍打开文件夹1。
    NSUInteger index = NSNotFound;
    for (NSUInteger i = 0; i < folders.count; i++) {
        NSDictionary *f = folders[i];
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        NSString *n = [f objectForKey:@"name"] ?: @"";
        if ([n isEqualToString:name]) { index = i; break; }
    }
    // 名字没匹配上才退回 specifier 里存的 index
    if (index == NSNotFound) {
        index = [[specifier propertyForKey:@"folderIndex"] unsignedIntegerValue];
    }
    if (index >= folders.count) return;  // 越界保护

    NSString *realName = [[folders[index] objectForKey:@"name"] ?: name copy];

    // 诊断:记录点击的名字、反查到的 index、真实文件夹列表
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
    return (spec && [spec propertyForKey:@"folderIndex"] != nil);
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self isFolderSpecifierAtIndexPath:indexPath];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if (!spec || [spec propertyForKey:@"folderIndex"] == nil) return nil;
    NSUInteger index = [[spec propertyForKey:@"folderIndex"] unsignedIntegerValue];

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
