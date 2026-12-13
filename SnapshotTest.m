#import "prefs/ITSnapshots.h"
#include <assert.h>
int main(void) { @autoreleasepool {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *layout = [dir stringByAppendingPathComponent:@"desktop"], *prefs = [dir stringByAppendingPathComponent:@"prefs"];
    ITSnapshots *s = [[ITSnapshots alloc] initWithLayout:layout preferences:prefs directory:[dir stringByAppendingPathComponent:@"backups"]];
    NSDictionary *a = @{@"iconLists":@[@[@{@"gridSize":@"large",@"widgetIdentifier":@"widget"}]],@"buttonBar":@[@"dock"]};
    NSDictionary *b = @{@"iconLists":@[@[@"app"]]};
    NSDictionary *p = @{@"folders":@[@{@"id":@"id",@"name":@"A",@"apps":@[@"app"]}]};
    assert([a writeToFile:layout atomically:YES] && [p writeToFile:prefs atomically:YES]);
    assert(![s save:@"A"] && [s save:@"A"] && [s save:@" "]);
    NSString *key = s.items.firstObject[@"id"];
    assert(![s rename:key name:@"工作"]);
    assert([b writeToFile:layout atomically:YES] && [@{@"folders":@[]} writeToFile:prefs atomically:YES]);
    assert(![s save:@"B"] && s.items.count==2);
    assert(![s restore:key] && s.items.count==3);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:a] && [[NSDictionary dictionaryWithContentsOfFile:prefs] isEqual:p]);
    for (NSDictionary *item in s.items) if ([item[@"name"] hasPrefix:@"恢复前"]) assert(![s restore:item[@"id"]]);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:b]);
    assert(![s remove:key] && [s restore:key] && s.items.count==3);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:b]);
} return 0; }
