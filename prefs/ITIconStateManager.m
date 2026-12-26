#import "ITIconStateManager.h"
#import "../ITGrid.h"
#import "ITPrefsManager.h"
#import <spawn.h>
#import <stdarg.h>

extern char **environ;

// 桌面布局:先改文件,再用 killall -9 让 SpringBoard 来不及把内存状态写回。
// 用备份做全量重建,天然幂等;app 条目直接复用真机原始条目,不猜格式。

static NSString *const kIconStateName = @"IconState.plist";
static NSString *const kBackupName   = @"IconState.icontool-backup.plist";
static NSDictionary *ITLastSync;

// 持久化诊断日志:弹窗会被 SpringBoard 重启冲掉,日志文件不会。
static NSString *const kITDiagLog = @"/var/mobile/Library/Preferences/com.ishii.icontool.diag.log";
void ITDiagLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"MM-dd HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [f stringFromDate:NSDate.date], body];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:kITDiagLog];
    if (h) { [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile]; }
    else [line writeToFile:kITDiagLog atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
// 桌面布局摘要:文件时间/大小 + 每个文件夹的 id/名字/应用数。
static NSString *ITDiagStateSummary(NSString *path) {
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSDictionary *st = [NSDictionary dictionaryWithContentsOfFile:path];
    NSMutableString *s = [NSMutableString stringWithFormat:@"mtime=%@ size=%@ pages=%lu",
                          attr[NSFileModificationDate] ?: @"?", attr[NSFileSize] ?: @"?",
                          (unsigned long)[st[@"iconLists"] count]];
    for (NSArray *page in st[@"iconLists"]) {
        for (id e in page) {
            if (![e isKindOfClass:NSDictionary.class] || !(e[@"iconLists"] || e[@"iconList"])) continue;
            NSUInteger n = 0;
            for (id l in (e[@"iconLists"] ?: e[@"iconList"])) if ([l isKindOfClass:NSArray.class]) n += [l count];
            [s appendFormat:@"\n    [folder id=%@ name=%@ apps=%lu]", e[@"uniqueIdentifier"] ?: @"?", e[@"displayName"] ?: @"?", (unsigned long)n];
        }
    }
    NSArray *dock = [st[@"buttonBar"] isKindOfClass:NSArray.class] ? st[@"buttonBar"] : nil;
    if (dock) {
        NSMutableArray *dockIDs = [NSMutableArray array];
        for (id e in dock) {
            NSString *bid = nil;
            if ([e isKindOfClass:NSString.class]) bid = e;
            else if ([e isKindOfClass:NSDictionary.class]) bid = e[@"bundleIdentifier"] ?: e[@"displayIdentifier"];
            [dockIDs addObject:bid.length ? bid : @"?"];
        }
        [s appendFormat:@"\n    [dock] %@", [dockIDs componentsJoinedByString:@", "]];
    }
    return s;
}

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
    if ([node isKindOfClass:NSString.class]) {
        if (!map[node]) map[node] = node;
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)node) [self collectEntryMap:item into:map];
    } else if ([node isKindOfClass:[NSDictionary class]]) {
        NSString *bid = [self bundleIDOfEntry:node];
        if (bid && ![self isFolderEntry:node]) {
            id old = [map objectForKey:bid];
            // 字典条目优先于根页字符串条目,不能被后收集的字符串覆盖。
            if (!old || (![old isKindOfClass:NSDictionary.class] && [node isKindOfClass:NSDictionary.class]))
                [map setObject:node forKey:bid];
        }
        for (id val in ((NSDictionary *)node).allValues) {
            if ([val isKindOfClass:[NSArray class]] || [val isKindOfClass:[NSDictionary class]]) {
                [self collectEntryMap:val into:map];
            }
        }
    }
}

// 只遍历真实图标容器。先检查原位置，后对候选布局逐项计数。
+ (BOOL)visitList:(NSMutableArray *)list selected:(NSSet *)selected detach:(BOOL)detach counts:(NSCountedSet *)counts {
    if (![list isKindOfClass:NSMutableArray.class]) return NO;
    for (NSInteger i = (NSInteger)list.count - 1; i >= 0; --i) {
        id icon = list[i];
        if ([self isFolderEntry:icon]) {
            NSMutableArray *inner = icon[@"iconLists"];
            NSMutableArray *ids = icon[@"listUniqueIdentifiers"];
            if (![inner isKindOfClass:NSMutableArray.class] || icon[@"iconList"] ||
                (ids && (![ids isKindOfClass:NSMutableArray.class] || ids.count != inner.count))) return NO;
            BOOL changed = NO;
            for (NSInteger j = (NSInteger)inner.count - 1; j >= 0; --j) {
                NSMutableArray *sub = inner[j];
                if (![sub isKindOfClass:NSMutableArray.class]) return NO;
                NSUInteger before = sub.count;
                if (![self visitList:sub selected:selected detach:detach counts:counts]) return NO;
                if (before && !sub.count) {
                    [inner removeObjectAtIndex:j];
                    [ids removeObjectAtIndex:j];
                    changed = YES;
                }
            }
            if (changed && !inner.count) [list removeObjectAtIndex:i];
            continue;
        }
        if ([icon isKindOfClass:NSDictionary.class] && (icon[@"gridSize"] || icon[@"widgetIdentifier"])) continue;
        NSString *bid = [self bundleIDOfEntry:icon];
        if (bid && [selected containsObject:bid]) {
            [counts addObject:bid];
            if (detach) [list removeObjectAtIndex:i];
        }
    }
    return YES;
}

+ (NSCountedSet *)scanState:(NSDictionary *)state selected:(NSSet *)selected detach:(BOOL)detach {
    NSCountedSet *counts = [[NSCountedSet alloc] initWithCapacity:selected.count];
    for (NSMutableArray *page in state[@"iconLists"]) {
        if (![self visitList:page selected:selected detach:detach counts:counts]) return nil;
    }
    if (state[@"buttonBar"] && ![self visitList:state[@"buttonBar"] selected:selected detach:detach counts:counts]) return nil;
    return counts;
}

// 只按持久 ID 识别插件文件夹，不拆同名原生文件夹。
// 避免从含旧文件夹的备份重建时出现重名重复文件夹。
// 被拆掉的文件夹里的 app 会摊回该页顶层,不会丢图标。
+ (NSUInteger)stripFoldersWithIDs:(NSSet *)names fromPages:(NSMutableArray *)pages {
    if (names.count == 0) return 0;
    NSUInteger stripped = 0;
    for (NSMutableArray *page in pages) {
        if (![page isKindOfClass:[NSMutableArray class]]) continue;
        NSMutableIndexSet *idx = [NSMutableIndexSet indexSet];
        NSMutableArray *salvage = [NSMutableArray array];
        for (NSUInteger i = 0; i < page.count; i++) {
            id entry = page[i];
            if (![self isFolderEntry:entry]) continue;
            NSString *dn = entry[@"uniqueIdentifier"];
            if (![dn isKindOfClass:[NSString class]] || ![names containsObject:dn]) continue;

            id inner = [entry objectForKey:@"iconList"];
            if (![inner isKindOfClass:[NSArray class]]) inner = [entry objectForKey:@"iconLists"];
            if ([inner isKindOfClass:[NSArray class]]) {
                for (id item in (NSArray *)inner) {
                    if ([item isKindOfClass:[NSArray class]]) {
                        for (id sub in (NSArray *)item) {
                            if ([self bundleIDOfEntry:sub]) [salvage addObject:sub];
                        }
                    } else if ([self bundleIDOfEntry:item]) {
                        [salvage addObject:item];
                    }
                }
            }
            [idx addIndex:i];
            stripped++;
        }
        if (idx.count) {
            [page removeObjectsAtIndexes:idx];
            [page addObjectsFromArray:salvage];
        }
    }
    return stripped;
}

// 14 Pro Max 标准桌面。组件在 plist 中仅是一项，但占用多个格子。
+ (NSUInteger)occupiedSlots:(NSArray *)page {
    NSUInteger used = 0;
    for (id item in page) {
        if (![item isKindOfClass:NSDictionary.class]) { used++; continue; }
        NSString *size = item[@"gridSize"];
        if ([size isEqual:@"large"]) used += 16;
        else if ([size isEqual:@"medium"]) used += 8;
        else if ([size isEqual:@"small"]) used += 4;
        else if (size || [item[@"elementType"] isEqual:@"widget"]) return NSNotFound;
        else used++;
    }
    return used;
}

// 把文件夹逐个塞进"第一个还有空位的页"末尾:第一页有位置就进第一页,
// 否则第二页、第三页……全满才新建一页。
// 不重排已有图标 —— 用户手动摆的位置必须原样保留。
+ (void)appendFolders:(NSArray *)folderEntries
              toPages:(NSMutableArray *)pages
             capacity:(NSUInteger)capacity
              landing:(NSMutableArray *)landing {
    if (capacity < 1) capacity = 24;
    for (id folder in folderEntries) {
        NSMutableArray *target = nil;
        NSUInteger pageIndex = 0;
        for (NSUInteger i = 0; i < pages.count; i++) {
            NSMutableArray *page = pages[i];
            if (![page isKindOfClass:[NSMutableArray class]]) continue;
            if ([self occupiedSlots:page] < capacity) {
                target = page;
                pageIndex = i;
                break;
            }
        }
        if (!target) {
            target = [NSMutableArray array];
            [pages addObject:target];
            pageIndex = pages.count - 1;
        }
        [target addObject:folder];
        if (landing) [landing addObject:@(pageIndex)];
    }
}

// 只枚举真实图标位：跳过小组件（其 bundleIdentifier 指向宿主 App，不是桌面图标），
// 并下钻真实文件夹内部。可选应用清单和写入校验必须共用同一套口径。
+ (void)collectHomeIDsFromList:(NSArray *)list into:(NSMutableSet *)out {
    if (![list isKindOfClass:NSArray.class]) return;
    for (id item in list) {
        if ([self isFolderEntry:item]) {
            if ([item[@"iconLists"] isKindOfClass:NSArray.class]) for (NSArray *page in item[@"iconLists"]) [self collectHomeIDsFromList:page into:out];
            continue;
        }
        if ([item isKindOfClass:NSDictionary.class] && (item[@"gridSize"] || item[@"widgetIdentifier"] || item[@"elementType"])) continue;
        NSString *bid = [self bundleIDOfEntry:item];
        if (bid.length && [bid rangeOfString:@"."].location != NSNotFound && [bid rangeOfString:@" "].location == NSNotFound) [out addObject:bid];
    }
}

+ (NSSet *)homeScreenBundleIDs {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    NSArray *pages = state[@"iconLists"];
    if (![pages isKindOfClass:NSArray.class] || !pages.count) return nil;
    NSMutableSet *out = [NSMutableSet set];
    // 仅收集桌面页及文件夹内应用；Dock 栏(buttonBar)应用不进入可选清单。
    for (NSArray *page in pages) [self collectHomeIDsFromList:page into:out];
    return out;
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

// 0.7.48 及以前对没有原始字典条目的应用(如 Safari)只写了三键兜底字典;
// SpringBoard 加载文件夹时会丢弃这种字段不全的条目。判定出来强制用真实条目模板重建。
static BOOL ITBareThreeKeyEntry(id e) {
    if (![e isKindOfClass:NSDictionary.class]) return YES;
    for (NSString *k in (NSDictionary *)e)
        if (![k isEqualToString:@"bundleIdentifier"] && ![k isEqualToString:@"displayIdentifier"] && ![k isEqualToString:@"displayName"]) return NO;
    return YES;
}

+ (NSMutableDictionary *)makeFolderNamed:(NSString *)name
                                   bids:(NSArray *)bids
                              entryMap:(NSDictionary *)entryMap
                               template:(NSDictionary *)template
                          appEntriesAreDict:(BOOL)appDict settings:(NSDictionary *)settings {
    // 不复用 template 字典本身:真机原生文件夹可能带私有的名字/标识键,
    // 复用会让 SpringBoard 读到旧名字(例如"实用工具")。只借它判断列表键形式。
    // FBSimulatorControl 证明文件夹条目只需 listType/displayName/iconLists 三个键。
    NSMutableDictionary *folder = [NSMutableDictionary dictionary];

    // 文件夹里的 app 条目:必须复用真机字典条目。根页上的字符串条目(纯 bundle id)
    // 原样搬进文件夹会被 SpringBoard 当成无效条目丢掉。
    // 0.7.49: 缺失字典时不能只写 bundleIdentifier/displayIdentifier/displayName 三键,
    // SpringBoard 对字段不全的条目同样会丢弃(0.7.48 日志:stringFolderEntryCount=0 但 Safari
    // 仍被补回 Dock)。改为复制同一批/表里一个真实字典条目的完整字段,再替换其中的 id/名称。
    NSDictionary *sample = nil; NSString *sampleBid = nil;
    for (NSString *b in bids) {
        if ([b isEqualToString:@"com.apple.mobilesafari"]) continue;
        id e = [entryMap objectForKey:b];
        if ([e isKindOfClass:NSDictionary.class] && ![self isFolderEntry:e] && [self bundleIDOfEntry:e].length &&
            !ITBareThreeKeyEntry(e) && !e[@"gridSize"] && !e[@"widgetIdentifier"] && !e[@"elementType"]) {
            sample = e; sampleBid = [self bundleIDOfEntry:e]; break;
        }
    }
    if (!sample) {
        for (NSString *k in entryMap) {
            if ([k isEqualToString:@"com.apple.mobilesafari"]) continue;
            id e = [entryMap objectForKey:k];
            if ([e isKindOfClass:NSDictionary.class] && ![self isFolderEntry:e] && [self bundleIDOfEntry:e].length &&
                !ITBareThreeKeyEntry(e) && !e[@"gridSize"] && !e[@"widgetIdentifier"] && !e[@"elementType"]) {
                sample = e; sampleBid = [self bundleIDOfEntry:e]; break;
            }
        }
    }
    NSMutableArray *entries = [NSMutableArray array];
    for (NSString *bid in bids) {
        id original = [entryMap objectForKey:bid];
        // 0.7.53: Safari 无论原条目是什么(旧三键兜底/备份里的旧字典)都强制用真实条目模板重建。
        // 0.7.52 一键整理时 Safari 的 original 是非三键字典被直接沿用,SpringBoard 仍丢它并补回 Dock。
        BOOL forceSafari = [bid isEqualToString:@"com.apple.mobilesafari"];
        if (!forceSafari && [original isKindOfClass:NSDictionary.class] && ![self isFolderEntry:original] && !ITBareThreeKeyEntry(original)) {
            [entries addObject:original];
            continue;
        }
        NSString *display = [bid isEqualToString:@"com.apple.mobilesafari"] ? @"Safari"
            : ([[bid componentsSeparatedByString:@"."] lastObject] ?: bid);
        NSMutableDictionary *built = [NSMutableDictionary dictionary];
        if (sample) {
            for (NSString *k in sample) {
                id v = [sample objectForKey:k];
                NSString *lk = k.lowercaseString;
                if ([v isKindOfClass:NSString.class]) {
                    NSString *sv = (NSString *)v;
                    if (sampleBid && [sv isEqualToString:sampleBid]) v = bid;
                    else if ([lk containsString:@"name"]) v = display;
                    else if ([lk containsString:@"uniqueidentifier"])
                        v = [[NSUUID UUID].UUIDString lowercaseString];
                    // 其它字段(如 iconGridSizeClass)保持样本值
                }
                if (v) [built setObject:v forKey:k];
            }
        }
        // 0.7.50: 模板若来自带 gridSize/widgetIdentifier 的条目,复制出来会被 visitList
        // 当成小组件跳过 → 写入校验报 DUPLICATE_ICON_OR_INVALID_PAGE。这里强制清掉并钉死 id。
        [built removeObjectForKey:@"gridSize"];
        [built removeObjectForKey:@"widgetIdentifier"];
        [built removeObjectForKey:@"elementType"];
        if (!built.count) {
            built[@"bundleIdentifier"] = bid;
            built[@"displayIdentifier"] = bid;
            built[@"displayName"] = display;
        } else {
            built[@"bundleIdentifier"] = bid;
            if (built[@"displayIdentifier"]) built[@"displayIdentifier"] = bid;
            if (built[@"displayName"]) built[@"displayName"] = display;
        }
        [entries addObject:built];
        if ([bid isEqualToString:@"com.apple.mobilesafari"]) {
            ITDiagLog(@"SAFARI ENTRY original=%@ originalKeys=%@ sample=%@ sampleKeys=%@ built=%@",
                      original ? NSStringFromClass([original class]) : @"nil",
                      (original && [original isKindOfClass:NSDictionary.class]) ? [[[(NSDictionary *)original allKeys] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] : @"-",
                      sampleBid ?: @"nil",
                      [[sample.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] ?: @"",
                      [[built.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]);
            // 现场数据:原条目/模板/生成条目的完整内容,方便确认字段差异。
            NSString *od = original ? [NSString stringWithFormat:@"%@", original] : @"nil";
            NSString *sd = sample ? [NSString stringWithFormat:@"%@", sample] : @"nil";
            NSString *bd = [NSString stringWithFormat:@"%@", built];
            ITDiagLog(@"SAFARI RAW original=%@", od.length > 1800 ? [od substringToIndex:1800] : od);
            ITDiagLog(@"SAFARI RAW sample=%@", sd.length > 1800 ? [sd substringToIndex:1800] : sd);
            ITDiagLog(@"SAFARI RAW built=%@", bd.length > 1800 ? [bd substringToIndex:1800] : bd);
        }
    }

    // listType 值:优先照抄真机模板(有的版本是数字),否则用 "folder"。
    id listType = @"folder";
    id templateListType = [template objectForKey:@"listType"];
    if (templateListType) listType = templateListType;
    [folder setObject:listType forKey:@"listType"];

    folder[@"displayName"] = name;
    folder[@"defaultDisplayName"] = name;
    NSMutableArray *lists = [NSMutableArray array];
    NSMutableArray *listIDs = [NSMutableArray array];
    ITGrid grid = ITReadGrid(settings);
    // 统一使用已解析出的 X×Y 网格容量。folderPageSize 仅作为旧版设置迁移输入，
    // 不能在此再次覆盖：偏好文件里残留的旧值 9 会把当前 4×4 设置拆成 9/页。
    NSUInteger capacity = MAX((NSUInteger)1, (NSUInteger)(grid.x * grid.y));
    for (NSUInteger i = 0; i < entries.count; i += capacity) {
        [lists addObject:[[entries subarrayWithRange:NSMakeRange(i, MIN(capacity, entries.count - i))] mutableCopy]];
        [listIDs addObject:NSUUID.UUID.UUIDString];
    }
    folder[@"iconLists"] = lists;
    folder[@"listUniqueIdentifiers"] = listIDs;
    return folder;
}

#pragma mark - 主流程

+ (BOOL)restoreBackup {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *src = [self backupPath];
    NSString *dst = [self iconStatePath];
    if (![fm fileExistsAtPath:src]) return NO;
    NSData *data = [NSData dataWithContentsOfFile:src];
    NSDictionary *layout = [NSDictionary dictionaryWithContentsOfFile:src];
    if (![layout[@"iconLists"] isKindOfClass:NSArray.class] || ![layout[@"iconLists"] count]) return NO;
    BOOL ok = [data writeToFile:dst atomically:YES] && [[NSData dataWithContentsOfFile:dst] isEqual:data];
    if (ok) [self updateDesiredIconStateWithPages:layout[@"iconLists"] pageIDs:layout[@"listUniqueIdentifiers"]];
    return ok;
}

// DesiredIconState.plist 是 SpringBoard 的"暂存期望布局":文件存在时,SB 启动会消费它
// 并重写 IconState(用完即删)。0.7.44 的 diag 对照日志证实:有这个文件的启动
// (11:42/12:15/12:41) 1 秒内 Dock 第二位被塞进 Safari、末位图标被挤到桌面;
// 没有这个文件的启动(12:35)则完整保留我们写入的 IconState。
// 因此不再写 Desired,每次 APPLY/恢复/打散后主动删掉它,让 SB 只以 IconState 为准。
+ (BOOL)updateDesiredIconStateWithPages:(NSArray *)pages pageIDs:(NSArray *)pageIDs {
    if (![pages isKindOfClass:NSArray.class] || !pages.count) return NO;
    NSDictionary *committed = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    if (![committed[@"iconLists"] isEqual:pages]) {
        ITDiagLog(@"DESIRED PURGE skipped: committed pages changed");
        return NO;
    }
    NSString *dir = [[self iconStatePath] stringByDeletingLastPathComponent];
    NSString *desiredPath = [dir stringByAppendingPathComponent:@"DesiredIconState.plist"];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL existed = [fm fileExistsAtPath:desiredPath];
    NSError *err = nil;
    BOOL removed = !existed || [fm removeItemAtPath:desiredPath error:&err];
    ITDiagLog(@"DESIRED PURGE existed=%@ removed=%@ path=%@", existed ? @"YES" : @"NO",
              removed ? @"YES" : @"NO", desiredPath);
    return removed;
}

// 清理 com.apple.springboard 偏好里的旧版 iconState 键。
// 诊断日志证实:iOS 16 的 SpringBoard 偏好原本没有这个键,是我们 0.7.36 写进去的;
// SpringBoard 启动后会把它当旧版布局迁移源消费掉并删键,迁移时按默认布局重建 Dock
// (Safari 固定出现在第二位,末位图标被挤出)。0.7.39 之后真正的打通靠的是
// IconState.plist + DesiredIconState.plist 双文件,这个遗留键只剩副作用,必须删掉。
+ (void)purgeLegacyPrefsIconState {
    CFStringRef app = CFSTR("com.apple.springboard");
    CFStringRef key = CFSTR("iconState");
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, app);
    if (!v) {
        ITDiagLog(@"LEGACY CLEAN none");
        return;
    }
    CFRelease(v);
    CFPreferencesSetAppValue(key, NULL, app);
    CFPreferencesAppSynchronize(app);
    CFPropertyListRef after = CFPreferencesCopyAppValue(key, app);
    BOOL gone = after == NULL;
    if (after) CFRelease(after);
    ITDiagLog(@"LEGACY CLEAN removed=%@", gone ? @"YES" : @"NO");
}

+ (NSDictionary *)lastSyncInfo {
    return ITLastSync ?: @{};
}

+ (NSString *)syncPrefsPath { return [ITPrefsManager prefsPath]; }

// 只跟踪已管理的 UUID。按页展开，不按名称匹配，也不读取历史备份。
+ (NSDictionary *)desktopMap:(NSDictionary *)state managed:(NSSet *)managed {
    NSArray *pages = state[@"iconLists"];
    if (![pages isKindOfClass:NSArray.class] || !pages.count) return nil;
    NSMutableArray *containers = [pages mutableCopy];
    if (state[@"buttonBar"]) [containers addObject:state[@"buttonBar"]];
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (NSArray *page in containers) {
        if (![page isKindOfClass:NSArray.class]) return nil;
        for (id icon in page) {
            if (![self isFolderEntry:icon]) continue;
            NSString *key = icon[@"uniqueIdentifier"];
            if (![key isKindOfClass:NSString.class]) return nil;
            if (![managed containsObject:key]) continue;
            NSString *name = icon[@"displayName"] ?: icon[@"defaultDisplayName"];
            if (map[key] || ![name isKindOfClass:NSString.class] || !name.length || ![icon[@"iconLists"] isKindOfClass:NSArray.class]) return nil;
            NSMutableArray *apps = [NSMutableArray array];
            for (NSArray *list in icon[@"iconLists"]) {
                if (![list isKindOfClass:NSArray.class]) return nil;
                for (id entry in list) {
                    NSString *bid = [self bundleIDOfEntry:entry];
                    if (!bid.length || [self isFolderEntry:entry]) return nil;
                    [apps addObject:bid];
                }
            }
            map[key] = @{@"id":key,@"name":name,@"apps":apps};
        }
    }
    return map;
}

+ (NSString *)pullDesktop:(NSInteger)mode {
    NSString *path = [self syncPrefsPath];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!old && ![NSFileManager.defaultManager fileExistsAtPath:path]) return nil;
    NSArray *rows = old[@"folders"];
    if (![rows isKindOfClass:NSArray.class]) return @"插件配置读取失败";
    NSDictionary *base = old[@"desktopBaseline"];
    if (base && ![base isKindOfClass:NSDictionary.class]) return @"同步记录异常";
    NSMutableOrderedSet *keys = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary *local = [NSMutableDictionary dictionary];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || ![row[@"id"] isKindOfClass:NSString.class] || local[row[@"id"]]) return @"文件夹标识异常";
        [keys addObject:row[@"id"]]; local[row[@"id"]] = row;
    }
    if (base) [keys addObjectsFromArray:base.allKeys];
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    NSDictionary *live = [self desktopMap:state managed:keys.set];
    if (!live) return @"桌面布局暂不可读，请稍后重试";
    NSMutableArray *merged = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSArray *pendingList = [old[@"pendingRemovals"] isKindOfClass:NSArray.class] ? old[@"pendingRemovals"] : @[];
    NSSet *pendingRemovals = [NSSet setWithArray:pendingList];
    BOOL conflict = NO;
    for (NSString *key in keys) {
        NSDictionary *p = local[key], *d = live[key], *b = base[key];
        NSDictionary *pick = p;
        if (!p && [pendingRemovals containsObject:key]) {
            // 设置里已删除的文件夹：即使桌面侧内容与基线有差异也以删除为准，应用时拆除并摊回图标。
            continue;
        }
        if (!base) {
            // 旧版没有同步基线，首次差异须确认。缺失的条目可能是新建草稿。
            if (d && ![d isEqual:p]) conflict = YES;
        } else if (b && !d && [p isEqual:b]) {
            // 桌面上该文件夹消失了。正常情况是用户在桌面手动删掉;但 SB 把写入的布局
            // 打回时同样造成这个表象 —— 静默删除会把用户配置一起吃掉(0.7.37 真机复现:
            // 进设置时文件夹先显示、随后被这次同步清空)。改为冲突让用户决定去留。
            conflict = YES;
        } else if (b && p && d) {
            NSMutableDictionary *result = [p mutableCopy];
            for (NSString *field in @[@"name",@"apps"]) {
                if ([p[field] isEqual:b[field]]) result[field] = d[field];
                else if (![d[field] isEqual:b[field]] && ![p[field] isEqual:d[field]]) conflict = YES;
            }
            pick = result;
        } else if ((p || d) && ![p isEqual:d] && !(p && !b && !d) && !(d && !p && [d isEqual:b])) {
            conflict = YES;
        }
        if (mode == 1) pick = p;
        if (mode == 2) pick = d ?: ((!b && !d) ? p : nil);
        if (!pick) continue;
        for (NSString *bid in pick[@"apps"]) {
            if ([seen containsObject:bid]) conflict = YES;
            [seen addObject:bid];
        }
        [merged addObject:pick];
    }
    if (conflict && !mode) return @"CONFLICT";
    NSUInteger total = 0;
    for (NSDictionary *f in merged) total += [f[@"apps"] count];
    if (total != seen.count) return @"应用归属重复，请检查未应用的文件夹";
    if ([merged isEqual:rows] && [base isEqual:live]) return nil;
    NSMutableDictionary *next = [old mutableCopy];
    next[@"folders"] = merged; next[@"desktopBaseline"] = live;
    if (![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:old] || ![[NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]] isEqual:state]) return @"布局正在变化，请重试";
    return [next writeToFile:path atomically:YES] ? nil : @"同步记录保存失败";
}

+ (NSUInteger)rootPageCapacity {
    NSDictionary *prefs = [ITPrefsManager readPrefs];
    if (ITHasDesktopGrid(prefs)) return ITDesktopCapacity(prefs);
    NSUInteger capacity = 24;
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    for (NSArray *page in state[@"iconLists"]) {
        NSUInteger slots = [self occupiedSlots:page];
        if (slots != NSNotFound) capacity = MAX(capacity, slots);
    }
    return capacity;
}

+ (BOOL)syncFoldersToIconState {
    return [self syncExpected:nil plan:nil];
}

+ (BOOL)syncExpected:(NSDictionary *)expected plan:(NSArray *)plan {
    ITLastSync = nil;
    NSMutableDictionary *diag = [NSMutableDictionary dictionary];
    NSDictionary *settings = [ITPrefsManager readPrefs];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *path = [self iconStatePath];
    NSString *bak  = [self backupPath];
    [diag setObject:path forKey:@"iconStatePath"];

    if (![fm fileExistsAtPath:path]) {
        [diag setObject:@"NO_ICONSTATE" forKey:@"error"];
        ITLastSync = [diag copy];
        return NO;
    }
    // 仅兼容读取历史初始布局，不在同步时创建备份。

    // 基准:当前桌面布局(用户手动整理过的位置要保留,所以不能每次从备份重建)。
    // 幂等靠"先摘掉上次写的文件夹 → 再把选中的 app 收走 → 重新插入"这三步完成。
    // 干净原始状态(备份)只用于取模板/条目结构与应急恢复。
    NSDictionary *clean = [NSDictionary dictionaryWithContentsOfFile:bak];
    NSDictionary *cur = [NSDictionary dictionaryWithContentsOfFile:path];
    if (expected && ![cur isEqual:expected]) {
        diag[@"error"] = @"LAYOUT_CHANGED_BEFORE_WRITE";
        ITLastSync = [diag copy];
        return NO;
    }
    NSMutableDictionary *state = [self deepMutable:cur];
    NSMutableArray *pages = [state objectForKey:@"iconLists"];
    if (![pages isKindOfClass:[NSMutableArray class]]) {
        [diag setObject:@"NO_ICONLISTS" forKey:@"error"];
        ITLastSync = [diag copy];
        return NO;
    }
    for (NSUInteger i = 0; i < pages.count; i++) {
        if (![[pages objectAtIndex:i] isKindOfClass:[NSMutableArray class]]) {
            diag[@"error"] = @"UNKNOWN_PAGE_FORMAT";
            ITLastSync = [diag copy];
            return NO;
        }
    }
    // Root pages and open-folder pages have independent capacities. Preserve the
    // observed root-page capacity; this is a packing heuristic, not a runtime grid metric.
    NSUInteger pageCapacity = 24;
    if (ITHasDesktopGrid(settings)) pageCapacity = ITDesktopCapacity(settings);
    else for (NSArray *page in cur[@"iconLists"]) {
        NSUInteger slots = [self occupiedSlots:page];
        if (slots != NSNotFound) pageCapacity = MAX(pageCapacity, slots);
    }
    diag[@"capacitySource"] = ITHasDesktopGrid(settings) ? @"desktopGridPreference" : @"rootObservedFallback24";
    diag[@"inferredPageCapacity"] = @(pageCapacity);

    // 真机 app 条目是字符串还是字典?探测一个样本。
    // 关键:模板与格式探测必须以"当前桌面(cur)"为准。旧备份(clean)可能是历史 iOS 的
    // 字符串条目格式(appEntriesAreDict=0 即来自它);用它写出 SpringBoard 不认的条目,
    // 会被 SB 启动时判定布局无效并回滚覆盖(诊断日志已证实)。
    NSDictionary *folderTemplate = [self folderTemplateInState:cur] ?: [self folderTemplateInState:clean];
    BOOL appDict = YES; // iOS 15+/16 默认字典结构
    BOOL foundSample = NO;
    NSMutableArray *probeSources = [NSMutableArray array];
    if (cur) [probeSources addObject:cur];
    if (clean) [probeSources addObject:clean];
    for (NSDictionary *src in probeSources) {
        for (NSArray *page in src[@"iconLists"]) {
            if (![page isKindOfClass:[NSArray class]]) continue;
            for (id entry in page) {
                if ([entry isKindOfClass:NSDictionary.class] && (entry[@"gridSize"] || entry[@"widgetIdentifier"])) continue;
                if ([self bundleIDOfEntry:entry] && ![self isFolderEntry:entry]) {
                    appDict = [entry isKindOfClass:[NSDictionary class]];
                    foundSample = YES;
                    break;
                }
            }
            if (foundSample) break;
        }
        if (foundSample) break;
    }

    // 干净状态里的 bid -> 条目映射(供组装文件夹复用真机原始结构)。
    // 当前桌面条目优先注册,备份条目只兜底,避免旧格式条目混进新布局。
    NSMutableDictionary *entryMap = [NSMutableDictionary dictionary];
    [self collectEntryMap:clean into:entryMap];
    [self collectEntryMap:cur[@"buttonBar"] into:entryMap];
    [self collectEntryMap:cur[@"iconLists"] into:entryMap];

    // 面板数据:所有被选中的 app。
    NSArray *rawFolders = plan ?: [ITPrefsManager folders];
    NSMutableSet *allSelected = [NSMutableSet set];
    for (NSDictionary *f in rawFolders) {
        NSArray *apps = [f objectForKey:@"apps"];
        if ([apps isKindOfClass:[NSArray class]]) [allSelected addObjectsFromArray:apps];
    }
    NSCountedSet *sources = [self scanState:state selected:allSelected detach:NO];
    if (!sources) {
        diag[@"error"] = @"UNKNOWN_CONTAINER";
        ITLastSync = [diag copy];
        return NO;
    }
    // 清理旧版清单误列的小组件宿主等“不在桌面上的已选应用”。只剔除不存在于真实图标位的项，
    // 其余应用照常写入；写入成功后同步清理插件草稿，避免再次报 APP_NOT_ON_DESKTOP。
    NSMutableArray *folders = [NSMutableArray array];
    NSMutableOrderedSet *missing = [NSMutableOrderedSet orderedSet];
    NSMutableSet *ourNames = [NSMutableSet set];
    NSMutableSet *allSelectedValid = [NSMutableSet set];
    NSMutableDictionary *expectedApps = [NSMutableDictionary dictionary];
    for (NSDictionary *f in rawFolders) {
        NSMutableDictionary *clean = [f mutableCopy];
        NSMutableArray *valid = [NSMutableArray array];
        NSArray *apps = [f objectForKey:@"apps"];
        if ([apps isKindOfClass:NSArray.class]) for (NSString *bid in apps) {
            if ([bid isKindOfClass:NSString.class] && [sources countForObject:bid] > 0) {
                if (![valid containsObject:bid]) [valid addObject:bid];
            } else if ([bid isKindOfClass:NSString.class] && bid.length && ![missing containsObject:bid]) [missing addObject:bid];
        }
        clean[@"apps"] = valid;
        [folders addObject:clean];
        [allSelectedValid addObjectsFromArray:valid];
        NSString *fid = f[@"id"];
        if ([fid isKindOfClass:NSString.class]) expectedApps[fid] = valid;
        NSString *n = [f objectForKey:@"name"];
        if ([n isKindOfClass:[NSString class]] && n.length) [ourNames addObject:n];
    }
    allSelected = allSelectedValid;
    if (missing.count) diag[@"skippedMissing"] = missing.array;
    NSMutableSet *managed = plan ? [NSMutableSet set] : [NSMutableSet setWithArray:settings[@"managedIDs"] ?: @[]];
    if (!plan && [settings[@"pendingRemovals"] isKindOfClass:NSArray.class]) [managed addObjectsFromArray:settings[@"pendingRemovals"]];
    for (NSDictionary *f in folders) [managed addObject:f[@"id"]];
    // 整理时只移动实际入选的应用，原文件夹中未参与的条目保留。
    NSUInteger stripped = expected ? 0 : [self stripFoldersWithIDs:managed fromPages:pages];
    NSCountedSet *moved = [self scanState:state selected:allSelected detach:YES];
    if (!moved) {
        diag[@"error"] = @"DETACH_UNKNOWN_CONTAINER";
        ITLastSync = [diag copy];
        return NO;
    }
    NSUInteger removed = 0;
    for (NSString *bid in moved) removed += [moved countForObject:bid];
    // 文件夹移除后释放的应用如果挤满原页，按空位规则安置。
    NSMutableArray *overflow = [NSMutableArray array];
    for (NSMutableArray *page in pages) {
        while ([self occupiedSlots:page] != NSNotFound && [self occupiedSlots:page] > pageCapacity) {
            id last = page.lastObject;
            if (!last || ![self bundleIDOfEntry:last] || [self isFolderEntry:last]) {
                diag[@"error"] = @"ROOT_OVERFLOW_NON_APP_TAIL";
                diag[@"pageCapacity"] = @(pageCapacity);
                diag[@"pageIndex"] = @([pages indexOfObjectIdenticalTo:page]);
                diag[@"occupiedSlots"] = @([self occupiedSlots:page]);
                ITLastSync = [diag copy];
                return NO;
            }
            [overflow insertObject:last atIndex:0];
            [page removeLastObject];
        }
    }
    NSUInteger originalPageCount = pages.count;
    [self appendFolders:overflow toPages:pages capacity:pageCapacity landing:nil];

    // 组装文件夹条目。落位规则:塞进"第一个还有空位的页"的末尾 ——
    // 第一页有位置就在第一页,没位置才去第二页,以此类推;全满才新建页。
    // 绝不重排已有图标,用户手动摆的位置原样保留。
    NSMutableArray *writtenFolders = [NSMutableArray array];   // 诊断:实际写入的文件夹结构
    NSMutableArray *folderEntries = [NSMutableArray array];
    for (NSDictionary *f in folders) {
        NSString *name = [f objectForKey:@"name"] ?: @"未命名";
        NSArray *apps = [f objectForKey:@"apps"] ?: @[];
        if (!apps.count) continue;
        NSMutableDictionary *folder = [self makeFolderNamed:name
                                                bids:apps
                                           entryMap:entryMap
                                            template:folderTemplate
                                   appEntriesAreDict:appDict settings:settings];
        folder[@"uniqueIdentifier"] = f[@"id"];
        [folderEntries addObject:folder];
        // 诊断只记键名和名字,不记整棵 app 树(太大)。
        NSMutableDictionary *sum = [NSMutableDictionary dictionary];
        [sum setObject:name forKey:@"requestedName"];
        [sum setObject:[folder objectForKey:@"displayName"] ?: @"" forKey:@"displayName"];
        sum[@"uniqueIdentifier"] = folder[@"uniqueIdentifier"];
        sum[@"listUniqueIdentifiers"] = folder[@"listUniqueIdentifiers"];
        [sum setObject:[[folder allKeys] sortedArrayUsingSelector:@selector(compare:)] forKey:@"keys"];
        [sum setObject:@(apps.count) forKey:@"appCount"];
        [writtenFolders addObject:sum];
    }

    NSMutableSet *identifiers = [NSMutableSet set];
    NSMutableSet *seenApps = [NSMutableSet set];
    for (NSDictionary *entry in folderEntries) {
        NSString *fid = entry[@"uniqueIdentifier"];
        NSMutableArray *actual = [NSMutableArray array];
        for (NSArray *list in entry[@"iconLists"]) {
            for (id icon in list) [actual addObject:[self bundleIDOfEntry:icon] ?: @""];
        }
        if ([identifiers containsObject:fid] || ![actual isEqual:(plan ? plan[identifiers.count][@"apps"] : (expectedApps[fid] ?: @[]))] ||
            [seenApps intersectsSet:[NSSet setWithArray:actual]]) {
            diag[@"error"] = @"FOLDER_MEMBERSHIP_CONFLICT";
            ITLastSync = [diag copy];
            return NO;
        }
        [identifiers addObject:fid];
        [seenApps addObjectsFromArray:actual];
    }
    NSUInteger pageCountBefore = originalPageCount;
    NSMutableArray *landing = [NSMutableArray array];
    [self appendFolders:folderEntries toPages:pages capacity:pageCapacity landing:landing];
    NSMutableArray *pageIDs = state[@"listUniqueIdentifiers"];
    if (pages.count > pageCountBefore && [pageIDs isKindOfClass:NSMutableArray.class] && pageIDs.count == pageCountBefore) {
        while (pageIDs.count < pages.count) [pageIDs addObject:NSUUID.UUID.UUIDString];
    }
    NSCountedSet *final = [self scanState:state selected:allSelected detach:NO];
    BOOL valid = final && (!pageIDs || ([pageIDs isKindOfClass:NSArray.class] && pageIDs.count == pages.count && [NSSet setWithArray:pageIDs].count == pages.count));
    for (NSString *bid in allSelected) if ([final countForObject:bid] != 1) valid = NO;
    if (!valid) {
        diag[@"error"] = @"DUPLICATE_ICON_OR_INVALID_PAGE";
        ITLastSync = [diag copy];
        return NO;
    }
    diag[@"uniqueAppsVerified"] = @(final.count);
    NSMutableArray *usage = [NSMutableArray array];
    for (NSArray *page in pages) {
        NSUInteger slots = [self occupiedSlots:page];
        [usage addObject:@(slots == NSNotFound ? -1 : (NSInteger)slots)];
        if (slots != NSNotFound && slots > pageCapacity) {
            diag[@"error"] = @"PAGE_OVERFLOW";
            ITLastSync = [diag copy];
            return NO;
        }
    }
    if (![(state[@"buttonBar"] ?: @[]) isEqual:(cur[@"buttonBar"] ?: @[])]) {
        diag[@"error"] = @"DOCK_CHANGED";
        ITLastSync = [diag copy];
        return NO;
    }
    if (plan) {
        NSUInteger actualCount = 0;
        for (NSArray *page in pages) {
            for (id icon in page) if ([self isFolderEntry:icon]) actualCount++;
        }
        diag[@"desktopFolderCount"] = @(actualCount);
        if (actualCount != plan.count) {
            diag[@"error"] = @"RESIDUAL_DESKTOP_FOLDER";
            ITLastSync = [diag copy];
            return NO;
        }
    }
    diag[@"pageSlotsUsed"] = usage;
    [state setObject:pages forKey:@"iconLists"];
    NSUInteger inserted = folderEntries.count;

    // 诊断:每个文件夹最终落在第几页
    for (NSUInteger i = 0; i < writtenFolders.count && i < landing.count; i++) {
        [writtenFolders[i] setObject:landing[i] forKey:@"landedPage"];
    }

    // 按原格式写回(binary plist)。
    NSError *err = nil;
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:state
                                                             format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:&err];
    BOOL ok = NO;
    if (out && [[NSDictionary dictionaryWithContentsOfFile:path] isEqual:cur]) {
        ok = [out writeToFile:path options:NSDataWritingAtomic error:&err];
        if (ok) {
            NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
            ok = [disk isEqual:state];
            diag[@"readbackVerified"] = @(ok);
            if (!ok) diag[@"error"] = @"READBACK_MISMATCH";
        }
    } else if (out) {
        diag[@"error"] = @"LAYOUT_CHANGED";
    }
    if (ok) {
        // 不能再留 DesiredIconState(见 updateDesiredIconStateWithPages 注释):删掉它,
        // SB 启动时只读我们写好的 IconState,Dock 才不会被重建成默认布局。
        BOOL dOk = [self updateDesiredIconStateWithPages:pages pageIDs:state[@"listUniqueIdentifiers"]];
        diag[@"desiredPurged"] = @(dOk);
        // 第三源:旧版 com.apple.springboard 的 iconState 键。0.7.44 起不再写入并主动清掉,
        // 否则 SpringBoard 启动时把它当迁移源消费,按默认布局重建 Dock(塞入 Safari)。
        [self purgeLegacyPrefsIconState];
    }
    if (ok && !plan) {
        // 写回清理后的草稿选择，并清空已执行的待移除记录。
        NSDictionary *oldPrefs = [NSDictionary dictionaryWithContentsOfFile:[self syncPrefsPath]];
        if ([oldPrefs[@"folders"] isKindOfClass:NSArray.class]) {
            NSMutableDictionary *cleanPrefs = [oldPrefs mutableCopy];
            if (missing.count) cleanPrefs[@"folders"] = folders;
            if (oldPrefs[@"pendingRemovals"]) [cleanPrefs removeObjectForKey:@"pendingRemovals"];
            if (missing.count || oldPrefs[@"pendingRemovals"]) {
                if (![cleanPrefs writeToFile:[self syncPrefsPath] atomically:YES]) diag[@"cleanupWarning"] = @"配置清理写入失败";
            }
        }
    }
    if (ok && !plan) {
        // 记下写过的名字,下次同步才能把改名/删除后残留的文件夹从桌面摘掉。
        [ITPrefsManager setWrittenFolderNames:[[ourNames allObjects] sortedArrayUsingSelector:@selector(compare:)]];
    }

    // 诊断:文件夹内仍以根页字符串形式写入的条目。文件夹内必须是字典条目,
    // 字符串条目会被 SpringBoard 丢弃,进而把 Safari 按默认位置补回 Dock。
    NSMutableArray *stringEntries = [NSMutableArray array];
    for (NSDictionary *entry in folderEntries) {
        for (NSArray *list in entry[@"iconLists"]) {
            if (![list isKindOfClass:NSArray.class]) continue;
            for (id e in list) if ([e isKindOfClass:NSString.class]) [stringEntries addObject:e];
        }
    }
    diag[@"stringFolderEntryCount"] = @(stringEntries.count);
    if (stringEntries.count) diag[@"stringFolderEntries"] = stringEntries;

    [diag setObject:@(ok) forKey:@"success"];
    [diag setObject:writtenFolders forKey:@"writtenFolders"];
    [diag setObject:(folderTemplate ? [folderTemplate allKeys] : @[]) forKey:@"nativeTemplateKeys"];
    [diag setObject:@(folders.count) forKey:@"folderCount"];
    [diag setObject:@(inserted) forKey:@"inserted"];
    [diag setObject:@(removed) forKey:@"removedFromHome"];
    [diag setObject:@(stripped) forKey:@"strippedOldFolders"];
    [diag setObject:@(pageCountBefore) forKey:@"pageCountBefore"];
    [diag setObject:@(pages.count) forKey:@"pageCountAfter"];
    [diag setObject:@(pageCapacity) forKey:@"pageCapacity"];
    [diag setObject:@(([pages.firstObject isKindOfClass:[NSArray class]] ? [pages.firstObject count] : 0)) forKey:@"page0Count"];
    [diag setObject:@(allSelected.count) forKey:@"selectedApps"];
    [diag setObject:@(appDict) forKey:@"appEntriesAreDict"];
    [diag setObject:(folderTemplate ? @"YES" : @"NO") forKey:@"usedNativeFolderTemplate"];
    [diag setObject:[NSDate date] forKey:@"time"];
    if (!ok && err) [diag setObject:err.localizedDescription forKey:@"writeError"];
    ITLastSync = [diag copy];

    return ok;
}

+ (void)collectApps:(NSArray *)list into:(NSMutableOrderedSet *)out {
    if (![list isKindOfClass:NSArray.class]) return;
    for (id x in list) {
        if ([self isFolderEntry:x]) {
            if ([x[@"iconLists"] isKindOfClass:NSArray.class]) for (NSArray *p in x[@"iconLists"]) [self collectApps:p into:out];
            continue;
        }
        if ([x isKindOfClass:NSDictionary.class] && (x[@"gridSize"] || x[@"widgetIdentifier"] || x[@"elementType"])) continue;
        NSString *bid = [self bundleIDOfEntry:x];
        // 图标容器里的字符串也可能是短名称或 Web Clip 的不透明标识。
        if (bid.length) [out addObject:bid];
    }
}

+ (NSDictionary *)organizationPlan:(NSUInteger)count labels:(NSDictionary *)labels {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    if (![state[@"iconLists"] isKindOfClass:NSArray.class] || count < 2 || count > 12) return nil;
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSet], *dock = [NSMutableOrderedSet orderedSet];
    [self collectApps:state[@"buttonBar"] into:dock];
    for (NSArray *page in state[@"iconLists"]) [self collectApps:page into:apps];
    [apps minusOrderedSet:dock];
    if (apps.count < count) return nil;
    NSArray *rules = @[
        @[@"社交通讯",@"微信|weixin|tencent.xin|telegram|whatsapp|discord|微博|社交|messenger|facetime|mobilephone|mobilesms|contacts|mqq|weibo|邮件|mail|social-networking"],
        @[@"游戏",@"游戏|game|王者|和平精英|原神|mihoyo|steam|pubg|minecraft"],
        @[@"影音娱乐",@"视频|音乐|影音|music|video|抖音|快手|哔哩|bili|youtube|netflix|spotify|player|aweme|podcast|爱奇艺|优酷|entertainment"],
        @[@"摄影创作",@"相机|照片|摄影|剪辑|剪映|美图|相册|photo|camera|capcut|gifmaker|lightroom|图像|醒图"],
        @[@"购物消费",@"淘宝|天猫|拼多多|京东|闲鱼|购物|商城|taobao|amazon|shopping|jingdong|pinduoduo|得物"],
        @[@"金融支付",@"银行|金融|钱包|支付|证券|理财|bank|wallet|alipay|finance|passbook|股票|stocks"],
        @[@"交通出行",@"地图|出行|导航|铁路|打车|旅游|旅行|酒店|maps|travel|navigation|携程|滴滴|地铁|航班"],
        @[@"办公效率",@"办公|文档|会议|备忘|日历|提醒|效率|钉钉|飞书|office|notes|reminders|calendar|mobilecal|wps|excel|word|productivity|网盘|drive|chatgpt|openai|deepseek"],
        @[@"阅读学习",@"阅读|学习|教育|新闻|小说|词典|翻译|book|education|news|translate|知乎|课程|英语"],
        @[@"生活健康",@"健康|天气|运动|健身|生活|外卖|美团|饿了么|health|weather|fitness|lifestyle|food|医疗|快递|家居"],
        @[@"系统工具",@"越狱|sileo|filza|dopamine|zebra|terminal|工具|设置|文件|时钟|计算器|浏览器|safari|chrome|utilities|calculator|timer|preferences|widget|appstore|助手|vpn|字体|图标"]];
    NSMutableDictionary *bins = [NSMutableDictionary dictionary];
    for (NSString *bid in apps) {
        NSString *text = [[NSString stringWithFormat:@"%@ %@",labels[bid] ?: @"",bid] lowercaseString];
        NSString *name = @"其他应用";
        for (NSArray *rule in rules) {
            if ([text rangeOfString:rule[1] options:NSRegularExpressionSearch].location != NSNotFound) { name = rule[0]; break; }
        }
        if (!bins[name]) bins[name] = [NSMutableArray array];
        [bins[name] addObject:bid];
    }
    NSMutableArray *groups = [NSMutableArray array];
    for (NSString *name in [bins.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [groups addObject:[@{@"name":name,@"apps":bins[name]} mutableCopy]];
    }
    // 合并较小类别；数量不足时仅在最大类别内部拆分。
    while (groups.count > count) {
        [groups sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSUInteger x = [a[@"apps"] count], y = [b[@"apps"] count];
            return x == y ? [a[@"name"] compare:b[@"name"]] : (x < y ? NSOrderedAscending : NSOrderedDescending);
        }];
        NSMutableDictionary *a = groups[0], *b = groups[1];
        [a[@"apps"] addObjectsFromArray:b[@"apps"]];
        a[@"name"] = [NSString stringWithFormat:@"%@·%@",a[@"name"],b[@"name"]];
        [groups removeObjectAtIndex:1];
    }
    while (groups.count < count) {
        NSDictionary *big = groups.firstObject;
        for (NSDictionary *g in groups) if ([g[@"apps"] count] > [big[@"apps"] count]) big = g;
        NSMutableArray *members = big[@"apps"];
        NSRange range = NSMakeRange((members.count+1)/2,members.count/2);
        NSString *name = [NSString stringWithFormat:@"%@ %lu",big[@"name"],(unsigned long)groups.count+1];
        [groups addObject:[@{@"name":name,@"apps":[[members subarrayWithRange:range] mutableCopy]} mutableCopy]];
        [members removeObjectsInRange:range];
    }
    // 分组完成后统一命名，不改变合并顺序或应用归属。
    NSArray *alternates = @[@"综合应用", @"日常应用", @"实用合集", @"应用精选", @"应用天地", @"随身应用", @"应用集锦", @"应用空间", @"应用百宝", @"应用乐园", @"应用专区", @"应用收藏"];
    NSMutableSet *used = [NSMutableSet set];
    for (NSMutableDictionary *g in groups) {
        NSString *name = [g[@"name"] componentsSeparatedByString:@" "].firstObject;
        NSArray *parts = [name componentsSeparatedByString:@"·"];
        if (parts.count == 2) {
            name = [[parts[0] substringToIndex:2] stringByAppendingString:[parts[1] substringToIndex:2]];
        } else if (parts.count > 2) name = @"综合应用";
        if ([name isEqual:@"游戏"]) name = @"游戏娱乐";
        if (name.length != 4 || [used containsObject:name]) {
            for (NSString *candidate in alternates) {
                if (![used containsObject:candidate]) { name = candidate; break; }
            }
        }
        [used addObject:name];
        g[@"name"] = name;
        g[@"id"] = NSUUID.UUID.UUIDString;
    }
    return @{@"state":state,@"groups":groups,@"total":@(apps.count)};
}

+ (NSString *)commitPlan:(NSDictionary *)plan {
    NSArray *groups = plan[@"groups"];
    NSString *path = [self syncPrefsPath];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!old && [NSFileManager.defaultManager fileExistsAtPath:path]) return @"插件配置读取失败";
    if (!groups.count || !plan[@"state"] || ![self syncExpected:plan[@"state"] plan:groups]) return @"桌面变化或布局校验失败，请重新预览。";
    NSMutableDictionary *prefs = [old mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *base = [NSMutableDictionary dictionary];
    for (NSDictionary *g in groups) base[g[@"id"]] = g;
    prefs[@"folders"] = groups; prefs[@"desktopBaseline"] = base;
    prefs[@"managedIDs"] = base.allKeys; prefs[@"writtenNames"] = [groups valueForKey:@"name"];
    if (![prefs writeToFile:path atomically:YES] || ![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:prefs]) {
        BOOL rolled = [plan[@"state"] writeToFile:[self iconStatePath] atomically:YES];
        if (old) rolled = [old writeToFile:path atomically:YES] && rolled;
        return rolled ? @"配置写入失败，已回滚。" : @"回滚未完成，请检查当前布局。";
    }
    return nil;
}

+ (NSDictionary *)compactDesktopPlan {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    NSArray *pages = state[@"iconLists"], *ids = state[@"listUniqueIdentifiers"];
    if (![pages isKindOfClass:NSArray.class] || !pages.count) return nil;
    if (ids && (![ids isKindOfClass:NSArray.class] || ids.count != pages.count || [NSSet setWithArray:ids].count != ids.count)) return nil;
    // Keep every widget and its preceding slots fixed. Reserve those slots on later pages.
    NSDictionary *prefs = [ITPrefsManager readPrefs];
    NSMutableArray *queue = [NSMutableArray array], *sources = [NSMutableArray array];
    NSMutableArray *limits = [NSMutableArray array], *minimums = [NSMutableArray array];
    NSUInteger capacity = ITHasDesktopGrid(prefs) ? ITDesktopCapacity(prefs) : [self rootPageCapacity];
    NSUInteger reserved = 0;
    for (NSArray *page in pages) {
        if (![page isKindOfClass:NSArray.class]) return nil;
        NSUInteger used = [self occupiedSlots:page];
        if (used == NSNotFound || used > capacity) return nil;
        NSUInteger movable = 0, minimum = 0;
        for (id item in page) {
            if ([item isKindOfClass:NSDictionary.class] && item[@"gridSize"]) { minimum = movable; continue; }
            if (![item isKindOfClass:NSDictionary.class] && ![item isKindOfClass:NSString.class]) return nil;
            if (![self isFolderEntry:item] && ![self bundleIDOfEntry:item].length) return nil;
            [queue addObject:item]; [sources addObject:@(limits.count)]; movable++;
        }
        [limits addObject:@(used - movable)]; [minimums addObject:@(minimum)]; reserved += minimum;
    }
    NSMutableArray *result = [NSMutableArray array], *check = [NSMutableArray array];
    NSUInteger cursor = 0, moved = 0;
    for (NSUInteger i = 0; i < pages.count; i++) {
        NSUInteger required = [minimums[i] unsignedIntegerValue];
        reserved -= required;
        if (queue.count - cursor < reserved + required) return nil;
        NSUInteger take = MIN(capacity - [limits[i] unsignedIntegerValue], queue.count - cursor - reserved);
        NSMutableArray *dest = [NSMutableArray array];
        // Preserve widget indices and fill every other slot in global order.
        NSUInteger start = cursor;
        for (id item in pages[i]) {
            if ([item isKindOfClass:NSDictionary.class] && item[@"gridSize"]) [dest addObject:item];
            else if (cursor - start < take) [dest addObject:queue[cursor++]];
        }
        while (cursor - start < take) [dest addObject:queue[cursor++]];
        for (NSUInteger j = start; j < cursor; j++) if ([sources[j] unsignedIntegerValue] != i) moved++;
        if ([self occupiedSlots:dest] > capacity) return nil;
        for (id item in dest) if (![item isKindOfClass:NSDictionary.class] || !item[@"gridSize"]) [check addObject:item];
        [result addObject:dest];
    }
    if (![check isEqual:queue]) return nil;
    while (result.count > 1 && ![result.lastObject count]) [result removeLastObject];
    NSMutableDictionary *next = [state mutableCopy];
    next[@"iconLists"] = result;
    if (ids) next[@"listUniqueIdentifiers"] = [ids subarrayWithRange:NSMakeRange(0,result.count)];
    return @{@"state":state,@"next":next,@"moved":@(moved),@"before":@(pages.count),@"after":@(result.count)};
}

+ (NSString *)commitCompactDesktop:(NSDictionary *)plan {
    NSString *path = [self iconStatePath];
    NSDictionary *next = plan[@"next"], *state = plan[@"state"];
    if (!next || !state || [state isEqual:next] || ![[self compactDesktopPlan] isEqual:plan] ||
        ![(state[@"buttonBar"] ?: @[]) isEqual:(next[@"buttonBar"] ?: @[])]) return @"桌面已变化，请重新点击桌面整理。";
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:next format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data || ![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:state]) return @"桌面已变化或布局无效，未整理。";
    if (![data writeToFile:path options:NSDataWritingAtomic error:NULL]) return @"桌面写入失败，未整理。";
    if (![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:next]) return @"桌面回读校验失败，未重启。";
    [self updateDesiredIconStateWithPages:next[@"iconLists"] pageIDs:next[@"listUniqueIdentifiers"]];
    return nil;
}

+ (NSDictionary *)scatterPlan {
    NSDictionary *settings = [ITPrefsManager readPrefs];
    NSUInteger pageCapacity = ITHasDesktopGrid(settings) ? ITDesktopCapacity(settings) : [self rootPageCapacity];
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[self iconStatePath]];
    NSArray *original = state[@"iconLists"];
    if (![original isKindOfClass:NSArray.class]) return nil;
    NSMutableDictionary *next = [state mutableCopy];
    NSMutableArray *pages = [NSMutableArray array], *icons = [NSMutableArray array];
    NSUInteger count = 0;
    for (id page in original) {
        if (![page isKindOfClass:NSArray.class]) return nil;
        NSMutableArray *kept = [NSMutableArray array];
        [pages addObject:kept];
        for (id entry in page) {
            if (![self isFolderEntry:entry]) { [kept addObject:entry]; continue; }
            if ((entry[@"listType"] && ![entry[@"listType"] isEqual:@"folder"]) || (entry[@"iconLists"] && entry[@"iconList"])) return nil;
            NSArray *lists = entry[@"iconLists"] ?: @[entry[@"iconList"] ?: @NO];
            if (![lists isKindOfClass:NSArray.class]) return nil;
            count++;
            for (id list in lists) {
                if (![list isKindOfClass:NSArray.class]) return nil;
                for (id icon in list) {
                    if ([self isFolderEntry:icon] || ![self bundleIDOfEntry:icon].length) return nil;
                    [icons addObject:icon];
                }
            }
        }
    }
    if (!count) return @{@"count":@0};
    [self appendFolders:icons toPages:pages capacity:pageCapacity landing:nil];
    next[@"iconLists"] = pages;
    id ids = state[@"listUniqueIdentifiers"];
    if (ids) {
        if (![ids isKindOfClass:NSArray.class] || [ids count]!=original.count || [NSSet setWithArray:ids].count!=original.count) return nil;
        NSMutableArray *updated = [ids mutableCopy];
        while (updated.count < pages.count) [updated addObject:NSUUID.UUID.UUIDString];
        next[@"listUniqueIdentifiers"] = updated;
    }
    return @{@"count":@(count), @"total":@(icons.count), @"state":state, @"next":next};
}

+ (NSString *)commitScatter:(NSDictionary *)plan {
    NSString *path = [self iconStatePath], *prefsPath = [self syncPrefsPath];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:prefsPath];
    if (!old && [NSFileManager.defaultManager fileExistsAtPath:prefsPath]) return @"插件设置读取失败，未打散。";
    NSMutableDictionary *prefs = [old mutableCopy] ?: [NSMutableDictionary dictionary];
    prefs[@"folders"] = @[]; prefs[@"desktopBaseline"] = @{};
    prefs[@"managedIDs"] = @[]; prefs[@"writtenNames"] = @[];
    NSDictionary *next = plan[@"next"];
    if (!next || ![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:plan[@"state"]]) return @"桌面已变化，请重新点击一键打散。";
    if (![next writeToFile:path atomically:YES]) return @"桌面写入失败，未打散。";
    if (![[NSDictionary dictionaryWithContentsOfFile:path] isEqual:next]) return @"桌面校验失败，请检查当前布局。";
    // 打散后的摊平布局同样要清掉 DesiredIconState,防止 SB 启动时按旧期望布局重建 Dock。
    [self updateDesiredIconStateWithPages:next[@"iconLists"] pageIDs:next[@"listUniqueIdentifiers"]];
    if (![prefs writeToFile:prefsPath atomically:YES] || ![[NSDictionary dictionaryWithContentsOfFile:prefsPath] isEqual:prefs]) {
        BOOL rolled = [[NSDictionary dictionaryWithContentsOfFile:path] isEqual:next] && [plan[@"state"] writeToFile:path atomically:YES];
        if (old) rolled = [old writeToFile:prefsPath atomically:YES] && rolled;
        return rolled ? @"设置写入失败，已回滚桌面。" : @"回滚未完成，请检查桌面和插件设置。";
    }
    return nil;
}

// 稳健重启 SpringBoard：rootless 常见路径 + 传统路径 + PATH 兜底全部尝试。
// 之前只写死 /var/jb/usr/bin/killall 且不检查返回值；该路径在部分设备上不存在时，
// 文件写成功了但桌面没重启，表现为"应用了却不显示""恢复备份也没反应"。
+ (NSString *)restartSpringBoardOnce {
    const char *paths[] = {
        "/var/jb/usr/bin/killall",
        "/usr/bin/killall",
        "/bin/killall",
        "/var/jb/bin/killall",
        NULL
    };
    // 先确认有可用的 killall,但不立即执行:调用方需要先弹结果框,否则
    // SpringBoard 重启会把设置页整个冲掉,用户看不到任何诊断。
    const char *chosen = NULL;
    for (int i = 0; paths[i]; i++) {
        if (access(paths[i], X_OK) == 0) { chosen = paths[i]; break; }
    }
    if (!chosen) {
        if (access("/usr/bin/killall", F_OK) == 0) chosen = "/usr/bin/killall";
        else return @"重启命令未找到,请手动重启桌面";
    }
    char *const args[] = {"killall", "-9", "SpringBoard", NULL};
    pid_t pid = -1;
    ITDiagLog(@"RESTART REQUEST immediate path=%@", [NSString stringWithUTF8String:chosen]);
    int rc = posix_spawn(&pid, chosen, NULL, NULL, args, environ);
    if (rc != 0) rc = posix_spawnp(&pid, "killall", NULL, NULL, args, environ);
    return rc == 0 ? nil : [NSString stringWithFormat:@"注销命令启动失败(%d)，请手动注销桌面", rc];
}

+ (BOOL)restartDesktop {
    return [self restartSpringBoardOnce] == nil;
}

+ (NSDictionary *)applyToHomeScreen {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *path = [self iconStatePath];
    ITDiagLog(@"=== APPLY BEGIN path=%@ ===", path);
    ITDiagLog(@"%@", ITPathIdentity(@"PREFS BEFORE APPLY", (const void *)&ITDiagLog));
    ITDiagLog(@"BEFORE WRITE:\n%@", ITDiagStateSummary(path));
    NSArray *cfg = [ITPrefsManager folders];
    ITDiagLog(@"CONFIG folders=%lu", (unsigned long)cfg.count);
    for (NSDictionary *f in cfg) {
        ITDiagLog(@"  cfg id=%@ name=%@ apps=%lu list=%@", f[@"id"] ?: @"?", f[@"name"] ?: @"?", (unsigned long)[f[@"apps"] count], f[@"apps"] ?: @[]);
    }

    // 应用前只刷新基线、绝不改文件夹配置(mode 1):SB 把写入布局打回后,mode 0 的
    // 桌面差异同步会把刚配好的文件夹当成"用户在桌面删除了"而从配置里删掉。
    NSString *problem = [self pullDesktop:1];
    if (problem) [result setObject:problem forKey:@"pullWarning"];
    ITDiagLog(@"pullDesktop(1)=%@", problem ?: @"OK");
    BOOL ok = [self syncFoldersToIconState];
    ITDiagLog(@"syncFoldersToIconState=%@ diag=%@", ok ? @"YES" : @"NO", [self lastSyncInfo]);
    if (ok) {
        NSString *err = [self pullDesktop:1];
        if (err) result[@"baselineWarning"] = err;
    }
    [result setObject:@(ok) forKey:@"sync"];
    [result addEntriesFromDictionary:[self lastSyncInfo]];
    if (!ok && !result[@"error"]) result[@"error"] = @"SYNC_FAILED_WITHOUT_DETAIL";
    ITDiagLog(@"AFTER WRITE:\n%@", ITDiagStateSummary(path));
    ITDiagLog(@"%@", ITPathIdentity(@"PREFS AFTER APPLY", (const void *)&ITDiagLog));

    if (ok) {
        NSString *restartErr = [self restartSpringBoardOnce];
        [result setObject:@(restartErr == nil) forKey:@"respringSent"];
        if (restartErr) result[@"restartWarning"] = restartErr;
        ITDiagLog(@"RESCHEDULE restart=%@", restartErr ?: @"sent immediately");
    } else {
        [result setObject:@(NO) forKey:@"respringSent"];
        ITDiagLog(@"NO RESTART (write failed)");
    }
    ITLastSync = nil;
    return result;
}

@end
