#import "ITPrefsManager.h"
#import "ITIconStateManager.h"

// 设置面板与 SpringBoard tweak 共享的偏好文件;rootless 下用户数据目录仍是 /var/mobile
static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.ishii.icontool.plist";

@implementation ITPrefsManager

+ (NSString *)prefsPath {
    return kPrefsPath;
}

// 读盘时顺手做一次迁移/补全:
// 1) 老数据没有 id → 补一个 UUID(一次性,之后永远稳定);
// 2) 保证 name / apps 键存在,避免面板各处 nil 判断。
+ (NSMutableDictionary *)readPrefs {
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    NSMutableDictionary *prefs = disk ? [disk mutableCopy] : [NSMutableDictionary dictionary];

    id raw = [prefs objectForKey:@"folders"];
    NSArray *folders = [raw isKindOfClass:[NSArray class]] ? raw : @[];

    NSMutableArray *migrated = [NSMutableArray array];
    BOOL changed = NO;
    for (id f in folders) {
        if (![f isKindOfClass:[NSDictionary class]]) { changed = YES; continue; }
        NSMutableDictionary *mf = [f mutableCopy];
        NSString *fid = [mf objectForKey:@"id"];
        if (![fid isKindOfClass:[NSString class]] || fid.length == 0) {
            [mf setObject:[[NSUUID UUID] UUIDString] forKey:@"id"];
            changed = YES;
        }
        if (![[mf objectForKey:@"name"] isKindOfClass:[NSString class]]) {
            [mf setObject:@"未命名" forKey:@"name"];
            changed = YES;
        }
        if (![[mf objectForKey:@"apps"] isKindOfClass:[NSArray class]]) {
            [mf setObject:@[] forKey:@"apps"];
            changed = YES;
        }
        [migrated addObject:mf];
    }
    [prefs setObject:migrated forKey:@"folders"];
    if (changed) {
        // 直接落盘,不再递归走 readPrefs。
        [self writePrefs:prefs];
    }
    return prefs;
}

+ (void)writePrefs:(NSDictionary *)prefs {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [kPrefsPath stringByDeletingLastPathComponent];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    [prefs writeToFile:kPrefsPath atomically:YES];
}

+ (NSArray *)folders {
    return [[self readPrefs] objectForKey:@"folders"] ?: @[];
}

+ (void)setFolders:(NSArray *)folders {
    NSMutableDictionary *prefs = [self readPrefs];
    // 记住尚未应用的删除操作；只在用户点应用时一次性写桌面。
    NSMutableSet *managed = [NSMutableSet setWithArray:prefs[@"managedIDs"] ?: @[]];
    NSMutableOrderedSet *pending = [NSMutableOrderedSet orderedSetWithArray:prefs[@"pendingRemovals"] ?: @[]];
    NSMutableSet *keep = [NSMutableSet set];
    for (NSDictionary *folder in folders) if ([folder[@"id"] isKindOfClass:NSString.class]) [keep addObject:folder[@"id"]];
    for (NSDictionary *folder in prefs[@"folders"]) {
        NSString *fid = folder[@"id"];
        if (![fid isKindOfClass:NSString.class] || !fid.length) continue;
        [managed addObject:fid];
        if (![keep containsObject:fid]) [pending addObject:fid];
    }
    prefs[@"managedIDs"] = managed.allObjects;
    if (pending.count) prefs[@"pendingRemovals"] = pending.array;
    [prefs setObject:folders forKey:@"folders"];
    [self writePrefs:prefs];
}

+ (void)addFolderNamed:(NSString *)name {
    NSMutableArray *folders = [[self folders] mutableCopy];
    [folders addObject:@{ @"id": [[NSUUID UUID] UUIDString],
                          @"name": name,
                          @"apps": @[] }];
    [self setFolders:folders];
}

#pragma mark - ID 定位

+ (NSInteger)indexOfFolderWithID:(NSString *)fid {
    if (![fid isKindOfClass:[NSString class]] || fid.length == 0) return NSIntegerMax;
    NSArray *folders = [self folders];
    for (NSUInteger i = 0; i < folders.count; i++) {
        NSDictionary *f = folders[i];
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        if ([[f objectForKey:@"id"] isEqual:fid]) return (NSInteger)i;
    }
    return NSIntegerMax;
}

+ (NSDictionary *)folderWithID:(NSString *)fid {
    NSInteger idx = [self indexOfFolderWithID:fid];
    if (idx == NSIntegerMax) return nil;
    return [self folders][(NSUInteger)idx];
}

+ (NSArray *)appsInFolderWithID:(NSString *)fid {
    NSDictionary *f = [self folderWithID:fid];
    NSArray *apps = [f objectForKey:@"apps"];
    return [apps isKindOfClass:[NSArray class]] ? [apps copy] : @[];
}

+ (void)setApps:(NSArray *)apps inFolderWithID:(NSString *)fid {
    NSInteger idx = [self indexOfFolderWithID:fid];
    if (idx == NSIntegerMax) return;
    [self setApps:apps inFolderAtIndex:(NSUInteger)idx];
}

+ (BOOL)removeFolderWithID:(NSString *)fid {
    NSInteger idx = [self indexOfFolderWithID:fid];
    if (idx == NSIntegerMax) return NO;
    [self removeFolderAtIndex:(NSUInteger)idx];
    return YES;
}

+ (BOOL)renameFolderWithID:(NSString *)fid to:(NSString *)name {
    NSInteger idx = [self indexOfFolderWithID:fid];
    if (idx == NSIntegerMax || name.length == 0) return NO;
    [self renameFolderAtIndex:(NSUInteger)idx to:name];
    return YES;
}

#pragma mark - index 版接口(内部仍按数组顺序,调用方应先经 ID 定位)

+ (void)removeFolderAtIndex:(NSUInteger)index {
    NSMutableArray *folders = [[self folders] mutableCopy];
    if (index < folders.count) {
        [folders removeObjectAtIndex:index];
        [self setFolders:folders];
    }
}

+ (void)renameFolderAtIndex:(NSUInteger)index to:(NSString *)name {
    NSMutableArray *folders = [[self folders] mutableCopy];
    if (index < folders.count) {
        NSMutableDictionary *folder = [folders[index] mutableCopy];
        [folder setObject:name forKey:@"name"];
        [folders replaceObjectAtIndex:index withObject:folder];
        [self setFolders:folders];
    }
}

+ (NSArray *)appsInFolderAtIndex:(NSUInteger)index {
    NSArray *folders = [self folders];
    if (index < folders.count) {
        return [[folders[index] objectForKey:@"apps"] ?: @[] copy];
    }
    return @[];
}

+ (void)setApps:(NSArray *)apps inFolderAtIndex:(NSUInteger)index {
    NSMutableArray *folders = [[self folders] mutableCopy];
    if (index < folders.count) {
        NSMutableDictionary *folder = [folders[index] mutableCopy];
        [folder setObject:apps forKey:@"apps"];
        [folders replaceObjectAtIndex:index withObject:folder];
        [self setFolders:folders];
    }
}

#pragma mark - 互斥过滤

+ (NSSet *)bundleIDsInOtherFoldersExceptID:(NSString *)fid {
    NSMutableSet *result = [NSMutableSet set];
    NSArray *folders = [self folders];
    for (NSDictionary *folder in folders) {
        if (![folder isKindOfClass:[NSDictionary class]]) continue;
        if (fid && [[folder objectForKey:@"id"] isEqual:fid]) continue;
        NSArray *apps = [folder objectForKey:@"apps"];
        if ([apps isKindOfClass:[NSArray class]]) [result addObjectsFromArray:apps];
    }
    return result;
}

+ (NSSet *)bundleIDsInOtherFoldersExceptIndex:(NSUInteger)index {
    NSString *fid = nil;
    NSArray *folders = [self folders];
    if (index < folders.count) fid = [folders[index] objectForKey:@"id"];
    return [self bundleIDsInOtherFoldersExceptID:fid];
}

#pragma mark - 写入记录

+ (NSArray *)writtenFolderNames {
    id v = [[self readPrefs] objectForKey:@"writtenNames"];
    if ([v isKindOfClass:[NSArray class]]) return v;
    return @[];
}

+ (void)setWrittenFolderNames:(NSArray *)names {
    NSMutableDictionary *prefs = [self readPrefs];
    [prefs setObject:(names ?: @[]) forKey:@"writtenNames"];
    [self writePrefs:prefs];   // 不走 setFolders:避免再次触发桌面同步造成递归
}

@end
