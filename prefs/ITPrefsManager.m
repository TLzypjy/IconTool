#import "ITPrefsManager.h"
#import "ITIconStateManager.h"

// 设置面板与 SpringBoard tweak 共享的偏好文件;rootless 下用户数据目录仍是 /var/mobile
static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.ishii.icontool.plist";

@implementation ITPrefsManager

+ (NSString *)prefsPath {
    return kPrefsPath;
}

+ (NSMutableDictionary *)readPrefs {
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    NSMutableDictionary *prefs = disk ? [disk mutableCopy] : [NSMutableDictionary dictionary];
    if (![prefs objectForKey:@"folders"]) {
        [prefs setObject:@[] forKey:@"folders"];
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
    [prefs setObject:folders forKey:@"folders"];
    [self writePrefs:prefs];
    // 数据已落盘,立即同步到 SpringBoard 桌面布局(只写文件;respring 由界面控制)。
    [ITIconStateManager syncFoldersToIconState];
}

+ (void)addFolderNamed:(NSString *)name {
    NSMutableArray *folders = [[self folders] mutableCopy];
    [folders addObject:@{ @"name": name, @"apps": @[] }];
    [self setFolders:folders];
}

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

+ (NSSet *)bundleIDsInOtherFoldersExceptIndex:(NSUInteger)index {
    NSMutableSet *result = [NSMutableSet set];
    NSArray *folders = [self folders];
    for (NSUInteger i = 0; i < folders.count; i++) {
        if (i == index) continue;
        NSDictionary *folder = folders[i];
        if (![folder isKindOfClass:[NSDictionary class]]) continue;
        NSArray *apps = [folder objectForKey:@"apps"];
        if ([apps isKindOfClass:[NSArray class]]) {
            [result addObjectsFromArray:apps];
        }
    }
    return result;
}

@end
