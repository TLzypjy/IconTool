#import "ITFolderDetailVC.h"
#import "ITPrefsManager.h"
#import "ITIconStateManager.h"
#import <objc/runtime.h>

// 图标私有 API(iPhone format=10)
@interface UIImage (ITPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(NSInteger)format scale:(double)scale;
@end

@interface ITFolderDetailVC ()
@property (nonatomic, copy) NSString *folderID;      // 稳定 ID:所有读写都靠它定位
@property (nonatomic, strong) NSString *folderName;
@property (nonatomic, strong) NSMutableArray<NSString *> *selected;   // bundleID,有序
@property (nonatomic, strong) NSArray<NSString *> *allBundleIDs;      // 全部已安装应用(bundleID)
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *nameMap;   // bid -> 显示名
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *iconCache;  // bid -> 图标
@property (nonatomic, strong) NSSet<NSString *> *otherFolderBids;   // 其它文件夹已加入的 bid(本文件夹不可再选)
@property (nonatomic, strong) UISearchBar *searchBar;
@end

@implementation ITFolderDetailVC

- (instancetype)initWithFolderID:(NSString *)folderID name:(NSString *)name {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _folderID = [folderID copy];
        _folderName = name;
        _selected = [[ITPrefsManager appsInFolderWithID:folderID] mutableCopy];
        // 其它文件夹已占用的应用,本界面不再显示(一个应用只能进一个文件夹)
        _otherFolderBids = [ITPrefsManager bundleIDsInOtherFoldersExceptID:folderID];
        _iconCache = [NSMutableDictionary dictionary];
        [self loadInstalledApps];
    }
    return self;
}

#pragma mark - 桌面图标清单(iconState) — 唯一权威数据源

// bundleID 判据: 含 "." 且不含空格(排除 displayName/listType 这类字符串)
- (BOOL)looksLikeBundleID:(NSString *)s {
    if (![s isKindOfClass:[NSString class]] || !s.length) return NO;
    if ([s rangeOfString:@" "].location != NSNotFound) return NO;
    return [s rangeOfString:@"."].location != NSNotFound;
}

// 通用递归: 遍历 iconState 所有层级,收集形如 bundleID 的字符串。
// iconState 结构随版本变化(iconLists/buttonBar/list/expectedIconLists 等),不依赖具体键名。
- (void)collectBundleIDsFrom:(id)node into:(NSMutableSet *)set {
    if ([node isKindOfClass:[NSString class]]) {
        if ([self looksLikeBundleID:node]) [set addObject:node];
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) [self collectBundleIDsFrom:item into:set];
    } else if ([node isKindOfClass:[NSDictionary class]]) {
        for (id val in ((NSDictionary *)node).allValues) {
            [self collectBundleIDsFrom:val into:set];
        }
    }
}

// 读桌面图标清单。大小写不敏感扫描目录,兼容 IconState/iconState 各种写法。读不到返回 nil。
- (NSSet *)homeScreenBundleIDs {
    NSFileManager *fm = [NSFileManager defaultManager];
    // 每个候选: @{@"path":路径, @"state":字典}。手机主屏 App 数量远多于车机/手表,取最多的即主屏。
    NSMutableArray *candidates = [NSMutableArray array];
    NSArray *exclude = @[@"cardisplay", @"carplay", @"watch", @"bridge"];  // 非主屏变体

    // 1) SpringBoard 目录下所有含 iconstate 的 plist,排除车机/手表变体
    NSArray *dirs = @[
        @"/var/mobile/Library/SpringBoard",
        @"/private/var/mobile/Library/SpringBoard"
    ];
    for (NSString *dir in dirs) {
        NSArray *files = [fm contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *file in files) {
            NSString *lower = [file lowercaseString];
            if (![lower isEqualToString:@"iconstate.plist"]) continue;
            BOOL skip = NO;
            for (NSString *e in exclude) {
                if ([lower rangeOfString:e].location != NSNotFound) { skip = YES; break; }
            }
            if (skip) continue;
            NSString *full = [dir stringByAppendingPathComponent:file];
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:full];
            if (d) [candidates addObject:@{ @"path": full, @"state": d }];
        }
    }

    if (candidates.count) {
        NSMutableSet *live = [NSMutableSet set];
        [self collectBundleIDsFrom:candidates.firstObject[@"state"] into:live];
        return live;
    }
    // 2) com.apple.springboard.plist 里的 iconState 键(键名忽略大小写)
    NSDictionary *sb = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.apple.springboard.plist"];
    for (NSString *key in sb) {
        if ([[key lowercaseString] isEqualToString:@"iconstate"] &&
            [sb[key] isKindOfClass:[NSDictionary class]]) {
            [candidates addObject:@{ @"path": key, @"state": sb[key] }];
        }
    }

    // 3) 解析所有候选,取 bundleID 最多的(主屏)
    NSSet *best = nil;
    NSString *bestPath = nil;
    NSMutableArray *candidateLog = [NSMutableArray array];
    for (NSDictionary *c in candidates) {
        NSMutableSet *s = [NSMutableSet set];
        [self collectBundleIDsFrom:c[@"state"] into:s];
        [candidateLog addObject:@{ @"path": c[@"path"], @"count": @(s.count) }];
        if (!best || s.count > best.count) { best = s; bestPath = c[@"path"]; }
    }

    // 诊断: 路径 + 每个候选数量 + 最终 bundleID
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    [diag setObject:(bestPath ?: @"unknown") forKey:@"foundPath"];
    [diag setObject:@(best.count) forKey:@"bundleCount"];
    [diag setObject:candidateLog forKey:@"candidates"];
    [diag setObject:(best.count ? [[best allObjects] sortedArrayUsingSelector:@selector(compare:)] : @[]) forKey:@"bundleIDs"];
    [diag writeToFile:@"/var/mobile/Library/Preferences/com.ishii.icontool.debug.plist" atomically:YES];

    return best.count ? best : nil;
}

#pragma mark - 枚举应用 + 名称(iOS 16 用 localizedNameForContext:)

// 名字是否有效: widget/扩展没有本地化名,名字会等于 bundleID 或是 "com" 这种首段 → 排除
- (BOOL)isValidAppName:(NSString *)nm bundleID:(NSString *)bid {
    if (nm.length < 2) return NO;
    if ([nm isEqualToString:bid]) return NO;
    NSString *first = [[bid componentsSeparatedByString:@"."] firstObject];
    if (nm.length <= 4 && [nm caseInsensitiveCompare:first] == NSOrderedSame) return NO;
    return YES;
}

- (void)loadInstalledApps {
    // 1) 建 bid -> 显示名(从所有已安装 App 里取名字)
    NSMutableDictionary *allNames = [NSMutableDictionary dictionary];
    Class workspaceClass = objc_getClass("LSApplicationWorkspace");
    id workspace = [workspaceClass performSelector:@selector(defaultWorkspace)];
    NSArray *apps = [workspace performSelector:@selector(allInstalledApplications)];

    SEL nameSel = @selector(localizedNameForContext:);
    BOOL hasContextName = [objc_getClass("LSApplicationProxy") instancesRespondToSelector:nameSel];

    for (id app in apps) {
        NSString *bid = [app performSelector:@selector(applicationIdentifier)];
        if (!bid.length) bid = [app performSelector:@selector(bundleIdentifier)];
        if (!bid.length) continue;

        NSString *nm = nil;
        if (hasContextName) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            nm = [app performSelector:nameSel withObject:nil];
#pragma clang diagnostic pop
        }
        if (!nm.length && [app respondsToSelector:@selector(localizedName)]) {
            nm = [app performSelector:@selector(localizedName)];
        }
        [allNames setObject:(nm.length ? nm : bid) forKey:bid];
    }

    // 2) 只保留桌面上真实存在的 App(iconState 白名单)
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    NSSet *homeBids = [self homeScreenBundleIDs];
    if (homeBids) {
        for (NSString *bid in homeBids) {
            if ([bid hasPrefix:@"com.apple.webclip"]) continue;  // 网页剪辑无真图标
            NSString *nm = [allNames objectForKey:bid];
            // 名字无效(=bundleID 或 "com" 首段)的是 widget/扩展,不是可加入文件夹的 App
            if (![self isValidAppName:nm bundleID:bid]) continue;
            [names setObject:nm forKey:bid];
        }
    } else {
        // 回退: 读不到 iconState 时用占位图判据(老逻辑)
        for (NSString *bid in allNames) {
            if ([self isPlaceholderApp:bid]) continue;
            [names setObject:[allNames objectForKey:bid] forKey:bid];
        }
    }

    self.nameMap = names;
    self.allBundleIDs = [[names allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [names[a] compare:names[b] options:NSCaseInsensitiveSearch];
    }];
    // 名称枚举不完整时保留原成员，禁止打开详情即写回。
}

// 实时计算底部显示列表: 未加入的 + 搜索过滤
- (NSArray *)visibleApps {
    NSArray *pool = [self availableApps];
    NSString *q = self.searchBar.text;
    if (q.length == 0) return pool;
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *bid in pool) {
        NSString *nm = [self displayNameFor:bid];
        if ([nm rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [bid rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [result addObject:bid];
        }
    }
    return result;
}

- (UIImage *)iconForBundleID:(NSString *)bid {
    UIImage *cached = [self.iconCache objectForKey:bid];
    if (cached) return cached;
    UIImage *img = [UIImage _applicationIconImageForBundleIdentifier:bid format:10 scale:[UIScreen mainScreen].scale];
    if (img) {
        // 缩小到 32pt,按屏幕 scale 渲染保持清晰
        CGSize target = CGSizeMake(32, 32);
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.scale = [UIScreen mainScreen].scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt];
        UIImage *small = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [img drawInRect:CGRectMake(0, 0, target.width, target.height)];
        }];
        [self.iconCache setObject:small forKey:bid];
        img = small;
    }
    return img;
}

// 系统占位网格图标(灰色格子)—非桌面 XPC service 的图标全是同一张。
// 拿已知 service 的图标当基准,凡与它一致的就是占位图,不是真桌面 App。
- (BOOL)isPlaceholderApp:(NSString *)bid {
    UIImage *placeholder = [self iconForBundleID:@"com.apple.AAUIViewService"];
    UIImage *current = [self iconForBundleID:bid];
    if (!current) return YES;                       // 连图标都没有 → 一律过滤
    NSData *ph = placeholder ? UIImagePNGRepresentation(placeholder) : nil;
    NSData *cur = UIImagePNGRepresentation(current);
    return ph && cur && [ph isEqualToData:cur];
}

// 底部"所有应用":排除本文件夹已加入的 + 其它文件夹已占用的,只留真正未加入的应用
- (NSArray *)availableApps {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *bid in self.allBundleIDs) {
        if ([self.selected containsObject:bid]) continue;
        if ([self.otherFolderBids containsObject:bid]) continue;
        [result addObject:bid];
    }
    return result;
}

- (NSString *)displayNameFor:(NSString *)bid {
    return [self.nameMap objectForKey:bid] ?: bid;
}

#pragma mark - 搜索过滤

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self.tableView reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.folderName;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(it_resumeDetail:) name:UIApplicationDidBecomeActiveNotification object:nil];

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    self.searchBar.placeholder = @"搜索应用";
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"编辑" style:UIBarButtonItemStylePlain
        target:self action:@selector(toggleEdit:)];
    // 默认不显示删除/排序标志,点"编辑"才进入编辑态(红删除 + 排序把手),再点"完成"退出
    [self.tableView setEditing:NO animated:NO];
}

- (void)it_resumeDetail:(NSNotification *)note {
    if (!self.view.window || self.navigationController.topViewController != self) return;
    NSString *err = [ITIconStateManager pullDesktop:0];
    NSDictionary *folder = [ITPrefsManager folderWithID:self.folderID];
    if (err || !folder) { [self.navigationController popViewControllerAnimated:YES]; return; }
    self.title = self.folderName = folder[@"name"];
    self.selected = [folder[@"apps"] mutableCopy];
    self.otherFolderBids = [ITPrefsManager bundleIDsInOtherFoldersExceptID:self.folderID];
    [self loadInstalledApps];
    [self.tableView reloadData];
}

- (void)toggleEdit:(id)sender {
    BOOL editing = !self.tableView.editing;
    [self.tableView setEditing:editing animated:YES];
    self.navigationItem.rightBarButtonItem.title = editing ? @"完成" : @"编辑";
}

- (void)persist {
    // 按 ID 写入:即使文件夹顺序变了、或在别处新建/删除了文件夹,也不会写错目标。
    if (!self.folderID.length) return;
    [ITPrefsManager setApps:self.selected inFolderWithID:self.folderID];
}

#pragma mark - 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (section == 0) ? self.selected.count : [self visibleApps].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"已加入(拖动排序 / 左滑移除)";
    return @"所有应用(点击加入文件夹)";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"ITFolderCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    }

    NSString *bid;
    BOOL isSelectedSection = (indexPath.section == 0);
    if (isSelectedSection) {
        bid = self.selected[indexPath.row];
    } else {
        bid = [self visibleApps][indexPath.row];
    }

    cell.textLabel.text = [self displayNameFor:bid];
    cell.detailTextLabel.text = bid;
    cell.imageView.image = [self iconForBundleID:bid];
    cell.showsReorderControl = isSelectedSection;
    cell.accessoryView = nil;

    return cell;
}

#pragma mark - 编辑: 只允许第 0 段拖动 / 删除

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
        // 不能用 deleteRows 单行动画: 删除后该 App 会回到可用池,
        // 底部 section 行数 +1 却没声明 insert,系统校验行数不一致直接抛异常闪退。
        // 两段联动,直接 reloadData 最稳。
        [self persist];
        [self.tableView reloadData];
    }
}

#pragma mark - 点击行: 切换加入状态

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    // 已加入段点击不处理: 移除只能通过"编辑"模式下的红色删除按钮,
    // 避免误触把已加入的 App 直接删掉。
    if (indexPath.section == 0) return;
    NSString *bid = [self visibleApps][indexPath.row];
    if (!bid.length || [self.selected containsObject:bid]) return;
    [self.selected addObject:bid];
    [self persist];
    [self.tableView reloadData];
}

@end
