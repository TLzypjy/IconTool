#import "ITFolderDetailVC.h"
#import "ITPrefsManager.h"
#import <objc/runtime.h>

@interface ITFolderDetailVC ()
@property (nonatomic, assign) NSUInteger folderIndex;
@property (nonatomic, strong) NSString *folderName;
@property (nonatomic, strong) NSMutableArray<NSString *> *selected;   // bundleID,有序
@property (nonatomic, strong) NSArray<NSString *> *allBundleIDs;      // 全部已安装应用
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *nameMap;
@end

@implementation ITFolderDetailVC

- (instancetype)initWithFolderIndex:(NSUInteger)index name:(NSString *)name {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _folderIndex = index;
        _folderName = name;
        _selected = [[ITPrefsManager appsInFolderAtIndex:index] mutableCopy];
        [self loadInstalledApps];
    }
    return self;
}

#pragma mark - 枚举已安装应用(运行时调用,避免私有头依赖)

- (void)loadInstalledApps {
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    Class workspaceClass = objc_getClass("LSApplicationWorkspace");
    id workspace = [workspaceClass performSelector:@selector(defaultWorkspace)];
    NSArray *apps = [workspace performSelector:@selector(allApplications)];

    for (id app in apps) {
        NSString *bid = [app performSelector:@selector(applicationIdentifier)];
        NSString *nm = [app performSelector:@selector(localizedName)];
        if (bid.length) {
            [names setObject:(nm.length ? nm : bid) forKey:bid];
        }
    }
    self.nameMap = names;
    self.allBundleIDs = [[names allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [names[a] compare:names[b] options:NSCaseInsensitiveSearch];
    }];
}

- (NSArray *)availableApps {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *bid in self.allBundleIDs) {
        if (![self.selected containsObject:bid]) {
            [result addObject:bid];
        }
    }
    return result;
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.folderName;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"排序" style:UIBarButtonItemStylePlain
        target:self action:@selector(toggleEdit:)];
    [self.tableView setEditing:YES animated:NO];
}

- (void)toggleEdit:(id)sender {
    BOOL editing = !self.tableView.editing;
    [self.tableView setEditing:editing animated:YES];
    self.navigationItem.rightBarButtonItem.title = editing ? @"完成" : @"排序";
}

- (void)persist {
    [ITPrefsManager setApps:self.selected inFolderAtIndex:self.folderIndex];
}

#pragma mark - 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return self.selected.count;
    if (section == 1) return [self availableApps].count;
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"已加入(拖动排序 / 左滑移除)";
    if (section == 1) return @"可添加的应用";
    return @"";
}

- (NSString *)displayNameFor:(NSString *)bid {
    return self.nameMap[bid] ?: bid;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"ITFolderCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
    }

    if (indexPath.section == 0) {
        NSString *bid = self.selected[indexPath.row];
        cell.textLabel.text = [self displayNameFor:bid];
        cell.textLabel.textColor = [UIColor labelColor];
        cell.showsReorderControl = YES;
    } else if (indexPath.section == 1) {
        NSString *bid = [self availableApps][indexPath.row];
        cell.textLabel.text = [self displayNameFor:bid];
        cell.textLabel.textColor = [UIColor labelColor];
    } else {
        cell.textLabel.text = @"重命名文件夹";
        cell.textLabel.textColor = [UIColor systemBlueColor];
    }
    return cell;
}

#pragma mark - 编辑:只允许第 0 段拖动 / 删除

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return (indexPath.section == 0) ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0;
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)source toProposedIndexPath:(NSIndexPath *)proposed {
    if (proposed.section != 0) {
        return [NSIndexPath indexPathForRow:MAX((NSInteger)self.selected.count - 1, 0) inSection:0];
    }
    return proposed;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)source toIndexPath:(NSIndexPath *)destination {
    if (source.section != 0 || destination.section != 0) return;
    NSString *bid = self.selected[source.row];
    [self.selected removeObjectAtIndex:source.row];
    [self.selected insertObject:bid atIndex:destination.row];
    [self persist];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 0) {
        [self.selected removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
        [tableView insertRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:[self availableApps].count - 1 inSection:1]]
                         withRowAnimation:UITableViewRowAnimationAutomatic];
        [self persist];
    }
}

#pragma mark - 点击:添加应用 / 重命名

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == 1) {
        NSString *bid = [self availableApps][indexPath.row];
        [self.selected addObject:bid];
        [self persist];
        [tableView reloadData];
    } else if (indexPath.section == 2) {
        [self showRenameAlert];
    }
}

- (void)showRenameAlert {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名文件夹"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = self.folderName;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *newName = alert.textFields.firstObject.text;
        if (newName.length) {
            [ITPrefsManager renameFolderAtIndex:weakSelf.folderIndex to:newName];
            weakSelf.folderName = newName;
            weakSelf.title = newName;
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
