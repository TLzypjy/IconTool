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
    assert(![s restore:key] && s.items.count==2);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:a] && [[NSDictionary dictionaryWithContentsOfFile:prefs] isEqual:p]);
    for (NSDictionary *item in s.items) if ([item[@"name"] isEqual:@"B"]) assert(![s restore:item[@"id"]]);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:b]);
    assert(![s remove:key] && [s restore:key] && s.items.count==1);
    assert([[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:b]);
    NSDate *start = NSDate.date;
    NSString *autoPath = [dir stringByAppendingPathComponent:@"backups/automatic.plist"];
    assert(![s updateAutomaticAt:start] && s.items.count==2);
    assert([s automaticDelayAt:start] == 259200);
    ITSnapshots *reloaded = [[ITSnapshots alloc] initWithLayout:layout preferences:prefs directory:[dir stringByAppendingPathComponent:@"backups"]];
    assert([reloaded automaticDelayAt:[start dateByAddingTimeInterval:86400]] == 172800);
    assert([reloaded automaticDelayAt:[start dateByAddingTimeInterval:259201]] == 0);
    NSData *first = [NSData dataWithContentsOfFile:autoPath];
    assert(first && ![s save:@"自动备份（每三天）"]);
    assert([a writeToFile:layout atomically:YES]);
    assert(![s updateAutomaticAt:[start dateByAddingTimeInterval:259199]] && [first isEqual:[NSData dataWithContentsOfFile:autoPath]]);
    assert(![s updateAutomaticAt:[start dateByAddingTimeInterval:259200]] && s.items.count==3);
    assert(![first isEqual:[NSData dataWithContentsOfFile:autoPath]]);
    NSData *latest = [NSData dataWithContentsOfFile:autoPath];
    assert([@{} writeToFile:layout atomically:YES]);
    assert([s updateAutomaticAt:[start dateByAddingTimeInterval:518400]] && [latest isEqual:[NSData dataWithContentsOfFile:autoPath]]);
    assert([b writeToFile:layout atomically:YES] && ![s restore:@"automatic"] && [[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:a]);
    for (NSDictionary *row in s.items) if (![row[@"id"] isEqual:@"automatic"]) {
        assert(![s restore:row[@"id"]] && [[NSDictionary dictionaryWithContentsOfFile:layout] isEqual:b]);
    }
    NSLog(@"PASS automatic single slot, 72h boundary, invalid input and independent manual snapshots");
} return 0; }
