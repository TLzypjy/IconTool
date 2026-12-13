#import "ITIconStateManager.h"
#import "ITPrefsManager.h"
#import <spawn.h>

extern char **environ;

// 桌面布局:先改文件,再用 killall -9 让 SpringBoard 来不及把内存状态写回。
// 用备份做全量重建,天然幂等;app 条目直接复用真机原始条目,不猜格式。

static NSString *const kIconStateName = @"IconState.plist";
static NSString *const kBackupName   = @"IconState.icontool-backup.plist";
static NSString *const kDiagPath     = @"/var/mobile/Library/Preferences/com.ishii.icontool.iconstate.debug.plist";

@implementation ITIconStateManager

#pragma mark - 路径

+ (NSString *)springBoardDir {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = @[ @"/var/mobile/Library/SpringBoard",
                       @"/private/var/mobile/Library/SpringBoard" ];
    for (NSString *d in dirs) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:d isDirectory:&isDir] && isDir) return d;
    }
    return dirs[0];
}

+ (NSString *)iconStatePath {
    return [[self springBoardDir] stringByAppendingPathComponent:kIconStateName];
}

+ (NSString *)backupPath {
    return [[self springBoardDir] stringByAppendingPathComponent:kBackupName];
}

#pragma mark - 深可变拷贝(经 plist 序列化,保证所有层可变)

+ (NSMutableDictionary *)deepMutable:(NSDictionary *)dict {
    if (!dict) return nil;
    NSError *err = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0 error:&err];
    if (!data) return [dict mutableCopy];
    return [NSPropertyListSerialization propertyListWithData:data
                                                    options:NSPropertyListMutableContainers
                                                     format:NULL error:&err];
}

#pragma mark - 条目解析

+ (NSString *)bundleIDOfEntry:(id)entry {
    if ([entry isKindOfClass:[NSString class]]) return entry;
    if ([entry isKindOfClass:[NSDictionary class]]) {
        NSString *b = [entry objectForKey:@"bundleIdentifier"] ?: [entry objectForKey:@"displayIdentifier"];
        if ([b isKindOfClass:[NSString class]]) return b;
    }
    return nil;
}

+ (BOOL)isFolderEntry:(id)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) return NO;
    id lt = [entry objectForKey:@"listType"];
    if ([lt isKindOfClass:[NSString class]] && [lt isEqualToString:@"folder"]) return YES;
    return ([entry objectForKey:@"iconList"] != nil || [entry objectForKey:@"iconLists"] != nil);
}

// 递归建立 bid -> 原始条目映射(含文件夹内部),供组装文件夹时复用真机原始结构。
+ (void)collectEntryMap:(id)node into:(NSMutableDictionary *)map {
    if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) [self collectEntryMap:item into:map];
    } else if ([node isKindOfClass:[NSDictionary class]]) {
        NSString *bid = [self bundleIDOfEntry:node];
        if (bid && ![self isFolderEntry:node] && ![map objectForKey:bid]) {
            [map setObject:node forKey:bid];
        }
        for (id val in ((NSDictionary *)node).allValues) {
            if ([val isKindOfClass:[NSArray class]] || [val isKindOfClass:[NSDictionary class]]) {
                [self collectEntryMap:val into:map];
            }
        }
    }
}

// 只从顶层页面移除 bid(不动原生文件夹内部结构)。
+ (NSUInteger)removeTopLevelBids:(NSSet *)bids fromPages:(NSMutableArray *)pages {
    NSUInteger removed = 0;
    for (NSMutableArray *page in pages) {
        if (![page isKindOfClass:[NSMutableArray class]]) continue;
        NSMutableIndexSet *idx = [NSMutableIndexSet indexSet];
        for (NSUInteger i = 0; i < page.count; i++) {
            NSString *b = [self bundleIDOfEntry:page[i]];
            if (b && [bids containsObject:b]) {
                [idx addIndex:i];
                removed++;
            }
        }
        [page removeObjectsAtIndexes:idx];
    }
    return removed;
}

#pragma mark - 文件夹条目构造

+ (NSDictionary *)folderTemplateInState:(NSDictionary *)state {
    NSArray *pages = [state objectForKey:@"iconLists"];
    if (![pages isKindOfClass:[NSArray class]]) return nil;
    for (NSArray *page in pages) {
        if (![page isKindOfClass:[NSArray class]]) continue;
        for (id entry in page) {
            if ([self isFolderEntry:entry]) return entry;
        }
    }
    return nil;
}

+ (NSMutableDictionary *)makeFolderNamed:(NSString *)name
                                   bids:(NSArray *)bids
                              entryMap:(NSDictionary *)entryMap
                               template:(NSDictionary *)template
                          appEntriesAreDict:(BOOL)appDict {
    // 不复用 template 字典本身:真机原生文件夹可能带私有的名字/标识键,
    // 复用会让 SpringBoard 读到旧名字(例如"实用工具")。只借它判断列表键形式。
    // FBSimulatorControl 证明文件夹条目只需 listType/displayName/iconLists 三个键。
    NSMutableDictionary *folder = [NSMutableDictionary dictionary];

    // 文件夹里的 app 条目:直接复用真机原始条目,保证结构与渲染完全一致。
    NSMutableArray *entries = [NSMutableArray array];
    for (NSString *bid in bids) {
        id original = [entryMap objectForKey:bid];
        if (original) {
            [entries addObject:original];
        } else if (appDict) {
            // 真机条目表里找不到(理论上不会),按字典结构兜底。
            [entries addObject:@{
                @"bundleIdentifier": bid,
                @"displayIdentifier": bid,
                @"displayName": [[bid componentsSeparatedByString:@"."] lastObject] ?: bid
            }];
        } else {
            [entries addObject:bid];
        }
    }

    // listType 值:优先照抄真机模板(有的版本是数字),否则用 "folder"。
    id listType = @"folder";
    id templateListType = [template objectForKey:@"listType"];
    if (templateListType) listType = templateListType;
    [folder setObject:listType forKey:@"listType"];

    // 名字写全所有SpringBoard可能读取的键,值一律为设置面板里的名字。
    [folder setObject:name forKey:@"displayName"];
    [folder setObject:name forKey:@"name"];
    [folder setObject:name forKey:@"folderName"];
    [folder setObject:name forKey:@"title"];

    // 列表键:iconList / iconLists 同时写,兼容真机不同版本。
    [folder setObject:entries forKey:@"iconList"];
    [folder setObject:@[entries] forKey:@"iconLists"];
    return folder;
}

#pragma mark - 主流程

+ (BOOL)ensureBackup {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *src = [self iconStatePath];
    NSString *bak = [self backupPath];
    if (![fm fileExistsAtPath:src]) return NO;
    if ([fm fileExistsAtPath:bak]) return YES;
    return [fm copyItemAtPath:src toPath:bak error:nil];
}

+ (BOOL)restoreBackup {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *src = [self backupPath];
    NSString *dst = [self iconStatePath];
    if (![fm fileExistsAtPath:src]) return NO;
    // 先删目标再拷,避免 copyItemAtPath 因已存在失败。
    [fm removeItemAtPath:dst error:nil];
    return [fm copyItemAtPath:src toPath:dst error:nil];
}

+ (NSDictionary *)lastSyncInfo {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kDiagPath];
    return d ?: @{};
}

+ (BOOL)syncFoldersToIconState {
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *path = [self iconStatePath];
    NSString *bak  = [self backupPath];
    [diag setObject:path forKey:@"iconStatePath"];

    if (![fm fileExistsAtPath:path]) {
        [diag setObject:@"NO_ICONSTATE" forKey:@"error"];
        [diag writeToFile:kDiagPath atomically:YES];
        return NO;
    }
    if (![self ensureBackup]) {
        [diag setObject:@"BACKUP_FAILED" forKey:@"error"];
        [diag writeToFile:kDiagPath atomically:YES];
        return NO;
    }

    // 从备份重建,保证幂等(不会重复插入文件夹)。
    NSDictionary *orig = [NSDictionary dictionaryWithContentsOfFile:bak];
    NSMutableDictionary *state = [self deepMutable:orig];
    NSMutableArray *pages = [state objectForKey:@"iconLists"];
    if (![pages isKindOfClass:[NSMutableArray class]]) {
        [diag setObject:@"NO_ICONLISTS" forKey:@"error"];
        [diag writeToFile:kDiagPath atomically:YES];
        return NO;
    }
    for (NSUInteger i = 0; i < pages.count; i++) {
        if (![[pages objectAtIndex:i] isKindOfClass:[NSMutableArray class]]) {
            [pages replaceObjectAtIndex:i withObject:[NSMutableArray array]];
        }
    }

    // 真机 app 条目是字符串还是字典?探测一个样本。
    // folderTemplate 只作为"结构与键名"参考;app 条目本身仍复用各自原始对象。
    NSDictionary *folderTemplate = [self folderTemplateInState:orig];
    BOOL appDict = YES; // iOS 15+/16 默认字典结构
    BOOL foundSample = NO;
    for (NSArray *page in orig[@"iconLists"]) {
        if (![page isKindOfClass:[NSArray class]]) continue;
        for (id entry in page) {
            if ([self bundleIDOfEntry:entry] && ![self isFolderEntry:entry]) {
                appDict = [entry isKindOfClass:[NSDictionary class]];
                foundSample = YES;
                break;
            }
        }
        if (foundSample) break;
    }

    // 原始 bid -> 条目映射(供组装文件夹复用原始结构)。
    NSMutableDictionary *entryMap = [NSMutableDictionary dictionary];
    [self collectEntryMap:orig into:entryMap];

    // 面板数据:所有被选中的 app。
    NSArray *folders = [ITPrefsManager folders];
    NSMutableSet *allSelected = [NSMutableSet set];
    for (NSDictionary *f in folders) {
        NSArray *apps = [f objectForKey:@"apps"];
        if ([apps isKindOfClass:[NSArray class]]) [allSelected addObjectsFromArray:apps];
    }

    NSUInteger removed = [self removeTopLevelBids:allSelected fromPages:pages];

    // 文件夹放第一页末尾。
    NSMutableArray *firstPage = [pages objectAtIndex:0];
    NSUInteger inserted = 0;
    NSMutableArray *writtenFolders = [NSMutableArray array];   // 诊断:实际写入的文件夹结构
    for (NSDictionary *f in folders) {
        NSString *name = [f objectForKey:@"name"] ?: @"未命名";
        NSArray *apps = [f objectForKey:@"apps"] ?: @[];
        NSDictionary *folder = [self makeFolderNamed:name
                                                bids:apps
                                           entryMap:entryMap
                                            template:folderTemplate
                                   appEntriesAreDict:appDict];
        [firstPage addObject:folder];
        inserted++;
        // 诊断只记键名和名字,不记整棵 app 树(太大)。
        NSMutableDictionary *sum = [NSMutableDictionary dictionary];
        [sum setObject:name forKey:@"requestedName"];
        [sum setObject:[folder objectForKey:@"displayName"] ?: @"" forKey:@"displayName"];
        [sum setObject:[folder objectForKey:@"name"] ?: @"" forKey:@"name"];
        [sum setObject:[[folder allKeys] sortedArrayUsingSelector:@selector(compare:)] forKey:@"keys"];
        [sum setObject:@(apps.count) forKey:@"appCount"];
        [writtenFolders addObject:sum];
    }

    // 按原格式写回(binary plist)。
    NSError *err = nil;
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:state
                                                             format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:&err];
    BOOL ok = NO;
    if (out) ok = [out writeToFile:path atomically:YES];

    [diag setObject:@(ok) forKey:@"success"];
    [diag setObject:writtenFolders forKey:@"writtenFolders"];
    [diag setObject:(folderTemplate ? [folderTemplate allKeys] : @[]) forKey:@"nativeTemplateKeys"];
    [diag setObject:@(folders.count) forKey:@"folderCount"];
    [diag setObject:@(inserted) forKey:@"inserted"];
    [diag setObject:@(removed) forKey:@"removedFromHome"];
    [diag setObject:@(allSelected.count) forKey:@"selectedApps"];
    [diag setObject:@(appDict) forKey:@"appEntriesAreDict"];
    [diag setObject:(folderTemplate ? @"YES" : @"NO") forKey:@"usedNativeFolderTemplate"];
    [diag setObject:[NSDate date] forKey:@"time"];
    if (!ok && err) [diag setObject:err.localizedDescription forKey:@"writeError"];
    [diag writeToFile:kDiagPath atomically:YES];

    return ok;
}

+ (NSDictionary *)applyToHomeScreen {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    BOOL ok = [self syncFoldersToIconState];
    [result setObject:@(ok) forKey:@"sync"];
    [result addEntriesFromDictionary:[self lastSyncInfo]];

    if (ok) {
        // SIGKILL:SpringBoard 来不及把内存状态写回文件覆盖我们的修改。
        const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
        pid_t pid;
        posix_spawn(&pid, "/var/jb/usr/bin/killall", NULL, NULL, (char *const *)argv, environ);
        [result setObject:@(YES) forKey:@"respringSent"];
    } else {
        [result setObject:@(NO) forKey:@"respringSent"];
    }
    [result writeToFile:kDiagPath atomically:YES];
    return result;
}

@end
