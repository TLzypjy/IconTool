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

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *base = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        [self insertFolderSpecifiersInto:base];
        _specifiers = base;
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
    [self reloadSpecifiers];
}

#pragma mark - 创建 / 打开

- (void)createFolder:(PSSpecifier *)specifier {
    NSArray *folders = [ITPrefsManager folders];
    NSString *name = [NSString stringWithFormat:@"文件夹%lu", (unsigned long)(folders.count + 1)];
    [ITPrefsManager addFolderNamed:name];
    [self it_refreshFolderRows];
}

- (void)openFolder:(PSSpecifier *)specifier {
    NSUInteger index = [[specifier propertyForKey:@"folderIndex"] unsignedIntegerValue];
    NSString *name = [specifier propertyForKey:@"folderName"] ?: @"文件夹";
    ITFolderDetailVC *detail = [[ITFolderDetailVC alloc] initWithFolderIndex:index name:name];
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
