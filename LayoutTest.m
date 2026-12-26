#import "prefs/ITIconStateManager.h"
#import "prefs/ITPrefsManager.h"
#include <assert.h>
static NSMutableArray *folders;
static NSString *dir;
#import "ITGrid.h"
static NSInteger pageSize;
static NSDictionary *gridPrefs;
@implementation ITPrefsManager (LayoutTest)
+ (NSArray *)folders { return folders; }
+ (NSMutableDictionary *)readPrefs {
    NSMutableDictionary *d = [(gridPrefs ?: @{@"folderPageSize":@(pageSize)}) mutableCopy];
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"prefs.plist"]];
    if (disk[@"managedIDs"]) d[@"managedIDs"] = disk[@"managedIDs"];
    if (disk[@"pendingRemovals"]) d[@"pendingRemovals"] = disk[@"pendingRemovals"];
    return d;
}
+ (NSArray *)appsInFolderWithID:(NSString *)fid {
    for (NSDictionary *f in folders) if ([f[@"id"] isEqual:fid]) return f[@"apps"];
    return nil;
}
+ (void)setWrittenFolderNames:(NSArray *)names {}
@end
@interface LayoutTest : ITIconStateManager @end
@implementation LayoutTest
+ (NSString *)springBoardDir { return dir; }
+ (NSString *)syncPrefsPath { return [dir stringByAppendingPathComponent:@"prefs.plist"]; }
@end
int main(void) { @autoreleasepool {
    dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *path = [dir stringByAppendingPathComponent:@"IconState.plist"];
    folders = [NSMutableArray array];
    NSMutableArray *pages = [NSMutableArray array], *ids = [NSMutableArray array], *pool = [NSMutableArray array];
    for (int i=0;i<40;i++) [pool addObject:[NSString stringWithFormat:@"test.app%d",i]];
    for (int i=0;i<4;i++) {
        NSMutableArray *p = [NSMutableArray array];
        [pages addObject:p]; [ids addObject:NSUUID.UUID.UUIDString];
        if (!i) [p addObject:@{@"gridSize":@"large",@"elementType":@"widget"}];
        if (i==1) [p addObject:@{@"listType":@"folder",@"displayName":@"F5",@"uniqueIdentifier":@"native",@"iconLists":@[@[@"stay"],pool],@"listUniqueIdentifiers":@[@"a",@"b"]}];
        while (p.count < (i ? 24 : 9)) [p addObject:[NSString stringWithFormat:@"p%d.%lu",i,(unsigned long)p.count]];
    }
    NSDictionary *initial = @{ @"iconLists":pages,@"listUniqueIdentifiers":ids,@"buttonBar":@[@"dock"] };
    assert([initial writeToFile:path atomically:YES]);
    for (int i=1;i<=30;i++) {
        NSArray *apps = i==5 ? @[pool[4],pool[30],pool[31]] : @[pool[i-1]];
        [folders addObject:@{@"name":[NSString stringWithFormat:@"F%d",i],@"id":NSUUID.UUID.UUIDString,@"apps":apps}];
        for (int pass=0;pass<2;pass++) {
            assert([LayoutTest syncFoldersToIconState]);
            NSDictionary *out = [NSDictionary dictionaryWithContentsOfFile:path];
            NSArray *lists = out[@"iconLists"];
            assert(lists.count==4+(i+23)/24 && [out[@"listUniqueIdentifiers"] count]==lists.count);
            NSArray *remaining=lists[1][0][@"iconLists"][1];
            assert(remaining.count==40-i-(i>=5?2:0));
            for (int j=0;j<i;j++) {
                NSDictionary *folder=lists[4+j/24][j%24];
                assert([folder[@"uniqueIdentifier"] isEqual:folders[j][@"id"]]);
                assert([folder[@"iconLists"][0] isEqual:folders[j][@"apps"]]);
                for (NSString *bid in folders[j][@"apps"]) assert(![remaining containsObject:bid]);
            }
        }
    }
    NSLog(@"PASS 30 folders x 2, native same-name folder preserved, 5th and 6th pages verified");
    NSString *prefs = [LayoutTest syncPrefsPath];
    assert([@{@"folders":folders} writeToFile:prefs atomically:YES]);
    assert(![LayoutTest pullDesktop:0]);
    NSMutableDictionary *live = [NSMutableDictionary dictionaryWithContentsOfFile:path];
    NSMutableArray *lists = [live[@"iconLists"] mutableCopy];
    NSMutableArray *page = [lists[4] mutableCopy];
    NSMutableDictionary *first = [page[0] mutableCopy];
    first[@"displayName"] = @"新名字";
    first[@"iconLists"] = @[@[pool[1]],@[pool[0]]];
    page[0] = first; [page removeObjectAtIndex:1]; lists[4] = page; live[@"iconLists"] = lists;
    assert([live writeToFile:path atomically:YES]);
    // 桌面上整个文件夹消失(用户手动删除或 SB 打回)现在按冲突处理,不再静默删除插件配置。
    assert([[LayoutTest pullDesktop:0] isEqual:@"CONFLICT"]);
    NSMutableDictionary *draft = [NSMutableDictionary dictionaryWithContentsOfFile:prefs];
    assert([draft[@"folders"] count]==30 && [draft[@"folders"][0][@"name"] isEqual:@"F1"]);
    NSMutableArray *rows = [draft[@"folders"] mutableCopy];
    NSMutableDictionary *edit = [rows[0] mutableCopy]; edit[@"name"] = @"草稿"; rows[0] = edit;
    [rows addObject:@{@"id":@"draft",@"name":@"新建",@"apps":@[]}]; draft[@"folders"] = rows;
    assert([draft writeToFile:prefs atomically:YES]);
    first[@"iconLists"] = @[@[pool[0]]]; first[@"displayName"] = @"桌面";
    assert([live writeToFile:path atomically:YES]);
    assert([[LayoutTest pullDesktop:0] isEqual:@"CONFLICT"]);
    assert([[NSDictionary dictionaryWithContentsOfFile:prefs] isEqual:draft]);
    assert(![LayoutTest pullDesktop:2] && ![LayoutTest pullDesktop:0]);
    NSArray *after = [NSDictionary dictionaryWithContentsOfFile:prefs][@"folders"];
    assert(after.count==30 && [after[0][@"name"] isEqual:@"桌面"] && [after[0][@"apps"] count]==1);
    assert([[NSDictionary dictionaryWithContentsOfFile:path] isEqual:live]);
    NSLog(@"PASS desktop pull, move, rename, removal, draft and conflict");
    NSArray *dock = @[@"com.apple.phone",@{@"listType":@"folder",@"uniqueIdentifier":@"dockfolder",@"iconLists":@[@[@"com.dock.app"]]}];
    NSDictionary *widget = @{@"gridSize":@"large",@"widgetIdentifier":@"widget"};
    NSDictionary *native = @{@"listType":@"folder",@"uniqueIdentifier":@"old",@"iconLists":@[pool]};
    NSDictionary *start = @{@"iconLists":@[@[widget,native,@"com.game.app",@"com.photo.app"]],@"buttonBar":dock,@"listUniqueIdentifiers":@[@"home"]};
    assert([start writeToFile:path atomically:YES]);
    for (int n=2;n<=12;n++) {
        NSDictionary *plan = [LayoutTest organizationPlan:n labels:@{pool[1]:@"微信",pool[2]:@"银行"}];
        assert([plan[@"groups"] count]==n && [plan[@"total"] intValue]==42);
        NSMutableSet *names = [NSMutableSet set];
        for (NSDictionary *g in plan[@"groups"]) {
            NSString *name = g[@"name"];
            assert(name.length == 4 && [name rangeOfString:@"^[一-龥]{4}$" options:NSRegularExpressionSearch].location == 0);
            [names addObject:name];
        }
        assert(names.count == n);
        assert(![LayoutTest commitPlan:plan]);
        NSDictionary *out = [NSDictionary dictionaryWithContentsOfFile:path];
        assert([out[@"buttonBar"] isEqual:dock] && [out[@"iconLists"][0][0] isEqual:widget]);
        NSMutableSet *seen = [NSMutableSet set];
        int actualCount = 0;
        for (NSArray *page2 in out[@"iconLists"]) for (NSDictionary *x in page2) if (x[@"iconLists"]) {
            actualCount++;
            for (NSArray *sub in x[@"iconLists"]) [seen addObjectsFromArray:sub];
        }
        assert(actualCount == n);
        assert(seen.count==42 && ![seen containsObject:@"com.dock.app"] && ![seen containsObject:@"com.apple.phone"]);
    }
    NSLog(@"PASS auto organize 2-12, Dock folder, widget, native folders and repeated application");
    NSMutableArray *nine = [NSMutableArray arrayWithObject:widget];
    NSArray *extra = @[@"ShortID",@"0123456789ABCDEF0123456789ABCDEF",@"clipTwo",@"clipThree",@"com.apple.webclip.test"];
    for (int k=0;k<9;k++) {
        NSArray *members = k<6 ? @[pool[k]] : (k==6 ? @[extra[0]] : (k==7 ? @[extra[1],extra[2],extra[3]] : @[extra[4]]));
        [nine addObject:@{@"listType":@"folder",@"uniqueIdentifier":NSUUID.UUID.UUIDString,@"iconLists":@[members]}];
    }
    NSDictionary *fixture = @{@"buttonBar":dock,@"iconLists":@[[nine subarrayWithRange:NSMakeRange(0,9)],@[nine.lastObject]]};
    assert([fixture writeToFile:path atomically:YES]);
    for (int n=2;n<=11;n++) {
        NSDictionary *plan = [LayoutTest organizationPlan:n labels:@{}];
        assert([plan[@"total"] intValue]==11 && ![LayoutTest commitPlan:plan]);
        NSDictionary *out = [NSDictionary dictionaryWithContentsOfFile:path];
        assert([out[@"buttonBar"] isEqual:dock] && [out[@"iconLists"][0][0] isEqual:widget]);
        int actual=0;
        NSCountedSet *members = [[NSCountedSet alloc] init];
        for (NSArray *p in out[@"iconLists"]) for (NSDictionary *x in p) if (x[@"iconLists"]) {
            actual++;
            for (NSArray *sub in x[@"iconLists"]) for (NSString *bid in sub) [members addObject:bid];
        }
        assert(actual==n && members.count==11);
        for (NSString *bid in extra) assert([members countForObject:bid]==1);
    }
    NSLog(@"PASS opaque icons and actual desktop folder totals");
    NSDictionary *many = @{@"iconLists":@[pool],@"buttonBar":dock};
    assert([many writeToFile:path atomically:YES]);
    folders = [@[@{@"id":NSUUID.UUID.UUIDString,@"name":@"分页测试",@"apps":pool}] mutableCopy];
    for (NSNumber *n in @[@9,@16,@25,@36,@12,@0,@37]) {
        pageSize = n.integerValue;
        NSUInteger cap = pageSize == 36 ? 25 : (pageSize > 0 && pageSize <= 36 ? pageSize : 9);
        assert([LayoutTest syncFoldersToIconState]);
        NSDictionary *folder = [NSDictionary dictionaryWithContentsOfFile:path][@"iconLists"][0][0];
        NSArray *parts = folder[@"iconLists"];
        assert(parts.count == (pool.count+cap-1)/cap && [folder[@"listUniqueIdentifiers"] count]==parts.count);
        NSMutableArray *flat = [NSMutableArray array];
        for (NSArray *part in parts) { assert(part.count==MIN(cap,pool.count-flat.count)); [flat addObjectsFromArray:part]; }
        assert([flat isEqual:pool]);
    }
    pageSize = 16;
    NSDictionary *autoPlan = [LayoutTest organizationPlan:2 labels:@{}];
    assert(![LayoutTest commitPlan:autoPlan]);
    for (NSDictionary *f in [NSDictionary dictionaryWithContentsOfFile:path][@"iconLists"][0]) assert([f[@"iconLists"][0] count]==16);
    NSLog(@"PASS page capacities, order and automatic organization");
    for (int x=1;x<=8;x++) for (int y=1;y<=8;y++) {
        gridPrefs = @{@"folderX":@(x),@"folderY":@(y),@"folderPageSize":@9,@"folderIconPercent":@(x==1?50:150)};
        ITGrid grid = ITReadGrid(gridPrefs);
        NSUInteger capXY = MAX(3,MIN(x,5))*MAX(3,MIN(y,5));
        assert(grid.x==MAX(3,MIN(x,5)) && grid.y==MAX(3,MIN(y,5)) && grid.percent==(x==1?50:100));
        assert([many writeToFile:path atomically:YES] && [LayoutTest syncFoldersToIconState]);
        NSArray *sheets = [NSDictionary dictionaryWithContentsOfFile:path][@"iconLists"][0][0][@"iconLists"];
        assert(sheets.count==(pool.count+capXY-1)/capXY);
        NSMutableArray *joined = [NSMutableArray array];
        for (NSArray *sheet in sheets) { assert(sheet.count<=capXY); [joined addObjectsFromArray:sheet]; }
        assert([joined isEqual:pool]);
    }
    // Legacy compatibility: even when old folderPageSize=9 remains on disk,
    // explicit current 4x4 X/Y must pack exactly 16 applications per page.
    gridPrefs = @{@"folderX":@4,@"folderY":@4,@"folderPageSize":@9,@"folderIconPercent":@70};
    folders = [@[@{@"id":NSUUID.UUID.UUIDString,@"name":@"旧容量回归",@"apps":pool}] mutableCopy];
    assert([many writeToFile:path atomically:YES] && [LayoutTest syncFoldersToIconState]);
    NSArray *regressionSheets = [NSDictionary dictionaryWithContentsOfFile:path][@"iconLists"][0][0][@"iconLists"];
    assert(regressionSheets.count==3);
    assert([regressionSheets[0] count]==16 && [regressionSheets[1] count]==16 && [regressionSheets[2] count]==8);
    NSLog(@"PASS 64 grid combinations, stale legacy capacity ignored, and scale endpoints");
    for (NSInteger dx=4;dx<=7;dx++) for (NSInteger dy=4;dy<=7;dy++) {
        NSDictionary *desktopPrefs = @{@"desktopX":@(dx),@"desktopY":@(dy),@"desktopIconPercent":@70,
                                       @"folderX":@3,@"folderY":@5,@"folderIconPercent":@60};
        ITGrid desktop = ITReadDesktopGrid(desktopPrefs), folder = ITReadGrid(desktopPrefs);
        assert(ITHasDesktopGrid(desktopPrefs));
        assert(desktop.x==dx && desktop.y==dy && desktop.percent==70);
        assert(ITDesktopCapacity(desktopPrefs)==(NSUInteger)(dx*dy));
        assert(folder.x==3 && folder.y==5 && folder.percent==60);
    }
    assert(!ITHasDesktopGrid(@{@"folderX":@5,@"folderY":@6}));
    NSLog(@"PASS 16 desktop grids, independent folder grid and unchanged Dock data");
    NSDictionary *secondFolder = @{@"listType":@"folder",@"iconLists":@[@[@"ShortID"],@[@"clip"]]};
    NSDictionary *beforeScatter = @{@"iconLists":@[@[widget,@"loose",native,secondFolder]],@"buttonBar":dock,@"listUniqueIdentifiers":@[@"first"]};
    assert([beforeScatter writeToFile:path atomically:YES]);
    NSDictionary *scatter = [LayoutTest scatterPlan];
    assert([scatter[@"count"] intValue]==2 && [scatter[@"total"] intValue]==42);
    assert([[NSDictionary dictionaryWithContentsOfFile:path] isEqual:beforeScatter]);
    assert(![LayoutTest commitScatter:scatter]);
    NSDictionary *afterScatter = [NSDictionary dictionaryWithContentsOfFile:path];
    assert([afterScatter[@"buttonBar"] isEqual:dock] && [afterScatter[@"listUniqueIdentifiers"] count]==3);
    NSMutableArray *expectedScatter = [NSMutableArray arrayWithObjects:widget,@"loose",nil];
    [expectedScatter addObjectsFromArray:pool]; [expectedScatter addObjectsFromArray:@[@"ShortID",@"clip"]];
    NSMutableArray *flatScatter = [NSMutableArray array];
    for (NSArray *p in afterScatter[@"iconLists"]) [flatScatter addObjectsFromArray:p];
    assert([flatScatter isEqual:expectedScatter]);
    assert([LayoutTest commitScatter:scatter] && ![[LayoutTest scatterPlan][@"count"] intValue]);
    assert(![NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:@"IconState.icontool-backup.plist"]]);
    NSLog(@"PASS scatter order, paging, Dock, stale preview and no automatic backup");
    NSDictionary *ghostWidget = @{@"gridSize":@"large",@"widgetIdentifier":@"w.host",@"bundleIdentifier":@"com.ghost.host"};
    NSDictionary *ghostState = @{@"iconLists":@[@[ghostWidget,@{@"bundleIdentifier":@"com.real.app"},@{@"listType":@"folder",@"iconLists":@[@[@{@"bundleIdentifier":@"com.folder.app"}]]}]]};
    assert([ghostState writeToFile:path atomically:YES]);
    NSSet *homeIDs = [LayoutTest homeScreenBundleIDs];
    assert([homeIDs containsObject:@"com.real.app"] && [homeIDs containsObject:@"com.folder.app"] && ![homeIDs containsObject:@"com.ghost.host"] && ![homeIDs containsObject:@"dock.app"]);
    NSDictionary *dockState = @{@"iconLists":@[@[@"page.app"]],@"buttonBar":@[@"dock.app"]};
    assert([dockState writeToFile:path atomically:YES]);
    NSSet *selectable = [LayoutTest homeScreenBundleIDs];
    assert([selectable containsObject:@"page.app"] && ![selectable containsObject:@"dock.app"]);
    assert([ghostState writeToFile:path atomically:YES]);
    folders = [@[@{@"id":NSUUID.UUID.UUIDString,@"name":@"测试",@"apps":@[@"com.real.app",@"com.ghost.host"]}] mutableCopy];
    assert([@{@"folders":folders} writeToFile:prefs atomically:YES]);
    assert([LayoutTest syncFoldersToIconState]);
    NSArray *cleaned = [NSDictionary dictionaryWithContentsOfFile:prefs][@"folders"];
    assert([cleaned[0][@"apps"] isEqual:@[@"com.real.app"]]);
    NSMutableSet *placed = [NSMutableSet set];
    for (NSDictionary *page in [NSDictionary dictionaryWithContentsOfFile:path][@"iconLists"])
        for (NSDictionary *x in page) if (x[@"iconLists"])
            for (NSArray *part in x[@"iconLists"]) for (NSDictionary *app in part) if (app[@"bundleIdentifier"]) [placed addObject:app[@"bundleIdentifier"]];
    assert([placed containsObject:@"com.real.app"] && [placed containsObject:@"com.folder.app"] && ![placed containsObject:@"com.ghost.host"]);
    NSLog(@"PASS real icon traversal excludes widget hosts and cleans stale selections");
    NSString *delA = NSUUID.UUID.UUIDString, *delB = NSUUID.UUID.UUIDString;
    folders = [@[@{@"id":delA,@"name":@"保留",@"apps":@[@"com.a.app"]},@{@"id":delB,@"name":@"删除",@"apps":@[@"com.b.app",@"com.c.app"]}] mutableCopy];
    NSDictionary *delState = @{@"iconLists":@[@[@"com.a.app",@"com.b.app",@"com.c.app"]],@"listUniqueIdentifiers":@[@"home"]};
    assert([delState writeToFile:path atomically:YES]);
    NSDictionary *delPrefs = @{@"folders":folders,@"managedIDs":@[delA,delB]};
    assert([delPrefs writeToFile:prefs atomically:YES]);
    assert([LayoutTest syncFoldersToIconState]);
    NSDictionary *delBase = @{@"folders":folders,@"managedIDs":@[delA,delB],@"desktopBaseline":@{delA:folders[0],delB:folders[1]}};
    assert([delBase writeToFile:prefs atomically:YES]);
    folders = [@[folders[0]] mutableCopy];
    NSDictionary *afterDel = @{@"folders":folders,@"managedIDs":@[delA,delB],@"pendingRemovals":@[delB],@"desktopBaseline":@{delA:folders[0],delB:@{@"id":delB,@"name":@"改名了",@"apps":@[@"com.c.app"]}}};
    assert([afterDel writeToFile:prefs atomically:YES]);
    assert(![LayoutTest pullDesktop:0]);
    assert([LayoutTest syncFoldersToIconState]);
    NSDictionary *delOut = [NSDictionary dictionaryWithContentsOfFile:path];
    int remainingFolders = 0;
    NSMutableSet *loose = [NSMutableSet set];
    for (NSArray *p in delOut[@"iconLists"]) for (id x in p) {
        if ([x isKindOfClass:NSDictionary.class] && x[@"iconLists"]) { remainingFolders++; assert(![x[@"uniqueIdentifier"] isEqual:delB]); continue; }
        if ([x isKindOfClass:NSString.class]) [loose addObject:x];
    }
    assert(remainingFolders==1 && [loose containsObject:@"com.b.app"] && [loose containsObject:@"com.c.app"]);
    assert(![[NSDictionary dictionaryWithContentsOfFile:prefs] objectForKey:@"pendingRemovals"]);
    NSLog(@"PASS deleted folder strips from desktop and spreads its icons even after desktop drift");
    // DesiredIconState must be removed: SpringBoard consumes an existing Desired on boot and rebuilds
    // the Dock from defaults (Safari pushed into slot 2, last icon evicted).
    NSString *desiredPath = [dir stringByAppendingPathComponent:@"DesiredIconState.plist"];
    NSDictionary *dockFixture = @{@"iconLists":@[@[@"loose"]], @"buttonBar":@[@"phone",@"messages",@"sileo",@"qq",@"wechat"]};
    NSDictionary *oldDesired = @{@"iconLists":@[@[]], @"buttonBar":@[@"phone",@"safari"], @"preserved":@YES};
    assert([dockFixture writeToFile:path atomically:YES]);
    assert([oldDesired writeToFile:desiredPath atomically:YES]);
    assert([LayoutTest updateDesiredIconStateWithPages:dockFixture[@"iconLists"] pageIDs:nil]);
    assert(![[NSFileManager defaultManager] fileExistsAtPath:desiredPath]);
    assert([[NSDictionary dictionaryWithContentsOfFile:path] isEqual:dockFixture]);
    NSLog(@"PASS Desired state purged so SpringBoard keeps committed Dock");
    // 源码级约束：封面切分读取 SBIconGridImage 自己的行列；静止缩放走整层 transform。
    NSError *scaleErr = nil;
    NSString *scalePath = [@(__FILE__) stringByDeletingLastPathComponent];
    scalePath = [scalePath stringByAppendingPathComponent:@"ITFolderScale.x"];
    NSString *scaleSrc = [NSString stringWithContentsOfFile:scalePath encoding:NSUTF8StringEncoding error:&scaleErr];
    assert(scaleSrc.length && [scaleSrc rangeOfString:@"[source numberOfColumns]"].location != NSNotFound && [scaleSrc rangeOfString:@"[source numberOfRows]"].location != NSNotFound);
    assert([scaleSrc rangeOfString:@"layer.transform = target"].location != NSNotFound && [scaleSrc rangeOfString:@"ITZoomFresh"].location != NSNotFound && [scaleSrc rangeOfString:@"rectAtIndex:inLayout:maxCount:"].location != NSNotFound);
    assert([scaleSrc rangeOfString:@"ITMatchCrossfadeToPreview"].location != NSNotFound && [scaleSrc rangeOfString:@"prepareToCrossfadeWithFloatyFolderView"].location != NSNotFound);
    assert([scaleSrc rangeOfString:@"ITMiniIconView"].location != NSNotFound && [scaleSrc rangeOfString:@"ITZoomLandingTarget"].location != NSNotFound);
} return 0; }
