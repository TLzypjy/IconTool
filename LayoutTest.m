#import "prefs/ITIconStateManager.h"
#import "prefs/ITPrefsManager.h"
#include <assert.h>
static NSMutableArray *folders;
static NSString *dir;
@implementation ITPrefsManager (LayoutTest)
+ (NSArray *)folders { return folders; }
+ (NSMutableDictionary *)readPrefs { return [NSMutableDictionary dictionary]; }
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
    assert(![LayoutTest pullDesktop:0]);
    NSMutableDictionary *draft = [NSMutableDictionary dictionaryWithContentsOfFile:prefs];
    NSArray *expected = @[pool[1],pool[0]];
    assert([draft[@"folders"] count]==29 && [draft[@"folders"][0][@"apps"] isEqual:expected]);
    assert([draft[@"folders"][0][@"name"] isEqual:@"新名字"]);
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
        assert(![LayoutTest commitPlan:plan]);
        NSDictionary *out = [NSDictionary dictionaryWithContentsOfFile:path];
        assert([out[@"buttonBar"] isEqual:dock] && [out[@"iconLists"][0][0] isEqual:widget]);
        NSMutableSet *seen = [NSMutableSet set];
        for (NSArray *page2 in out[@"iconLists"]) for (NSDictionary *x in page2) for (NSArray *sub in x[@"iconLists"]) [seen addObjectsFromArray:sub];
        assert(seen.count==42 && ![seen containsObject:@"com.dock.app"] && ![seen containsObject:@"com.apple.phone"]);
    }
    NSLog(@"PASS auto organize 2-12, Dock folder, widget, native folders and repeated application");
} return 0; }
