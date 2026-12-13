#import "IconToolPrefsRootListController.h"
#import "ITPrefsManager.h"
#import "ITFolderDetailVC.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <spawn.h>

extern char **environ;

@implementation IconToolPrefsRootListController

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

    // 定位"创建文件夹"行,文件夹行插到它上面(即列表最前)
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
        // PSButtonCell = 设置里蓝色字样式; 用系统标准 action 分发才能响应点击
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

// 注意: 不要重写系统私有方法 -reload。
// PSListController 的 -reloadSpecifiers 内部会调用 [self reload];
// 若此处重写并回调 reloadSpecifiers, 会形成无限递归 -> 栈溢出闪退。
// 自建方法名 + 直接刷 tableView, 完全绕开系统刷新链。
- (void)it_refreshFolderRows {
    _specifiers = nil;
    [self.tableView reloadData];
}

#pragma mark - 创建文件夹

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

// 只有动态插入的文件夹行带 folderIndex 属性,其它行不参与左滑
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

    // strong 捕获 self: Preferences 在弹窗 dismiss 期间可能重建 root controller,
    // 用 __weak 会拿到僵尸对象,给它发消息直接 unrecognized selector 闪退。
    UIContextualAction *renameAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                title:@"重命名"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  [self renameFolderAtIndex:index];
                                                  completion(YES);
                                              }];
    renameAction.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];

    UIContextualAction *deleteAction =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                                                  [self deleteFolderAtIndex:index];
                                                  completion(YES);
                                              }];

    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[deleteAction, renameAction]];
    config.performsFirstActionWithFullSwipe = NO;  // 禁止全滑误删,必须点按钮
    return config;
}

- (void)deleteFolderAtIndex:(NSUInteger)index {
    [ITPrefsManager removeFolderAtIndex:index];
    [self it_refreshFolderRows];
}

- (void)renameFolderAtIndex:(NSUInteger)index {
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
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = alert.textFields.firstObject.text;
        if (newName.length) {
            [ITPrefsManager renameFolderAtIndex:index to:newName];
            [self it_refreshFolderRows];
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

- (void)respringAction:(PSSpecifier *)specifier {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid;
    posix_spawn(&pid, "/var/jb/usr/bin/killall", NULL, NULL, (char *const *)argv, environ);
}

@end
