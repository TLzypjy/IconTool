#import "ITSnapshots.h"
@implementation ITSnapshots {
    NSString *_layout, *_prefs, *_dir;
}
- (instancetype)initWithLayout:(NSString *)layout preferences:(NSString *)prefs directory:(NSString *)directory {
    if ((self = [super init])) { _layout = layout; _prefs = prefs; _dir = directory; }
    return self;
}
- (NSString *)path:(NSString *)key {
    if ([key isEqual:@"automatic"]) return [_dir stringByAppendingPathComponent:@"automatic.plist"];
    if (![[[NSUUID alloc] initWithUUIDString:key].UUIDString isEqual:key]) return nil;
    return [_dir stringByAppendingPathComponent:[key stringByAppendingPathExtension:@"plist"]];
}
- (NSDictionary *)decode:(NSData *)data {
    if (![data isKindOfClass:NSData.class]) return nil;
    id obj = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}
- (BOOL)valid:(NSDictionary *)item {
    NSDictionary *state = [self decode:item[@"layout"]], *prefs = [self decode:item[@"prefs"]];
    NSArray *pages = state[@"iconLists"];
    if (![pages isKindOfClass:NSArray.class] || !pages.count || ![prefs[@"folders"] isKindOfClass:NSArray.class]) return NO;
    for (id p in pages) if (![p isKindOfClass:NSArray.class]) return NO;
    for (id f in prefs[@"folders"]) {
        if (![f isKindOfClass:NSDictionary.class] || ![f[@"id"] isKindOfClass:NSString.class] || ![f[@"name"] isKindOfClass:NSString.class] || ![f[@"apps"] isKindOfClass:NSArray.class]) return NO;
        for (id b in f[@"apps"]) if (![b isKindOfClass:NSString.class]) return NO;
    }
    return [item[@"version"] isEqual:@1] && [item[@"date"] isKindOfClass:NSDate.class] && [item[@"name"] isKindOfClass:NSString.class];
}
- (NSDictionary *)read:(NSString *)key {
    NSString *path = [self path:key];
    NSDictionary *item = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    return [item[@"id"] isEqual:key] && [self valid:item] ? item : nil;
}
#ifndef IT_TIMER_ONLY
- (NSArray *)items {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_dir error:NULL]) {
        if (![file.pathExtension isEqual:@"plist"]) continue;
        NSDictionary *item = [self read:file.stringByDeletingPathExtension];
        if (item) [result addObject:@{@"name":item[@"name"],@"date":item[@"date"],@"id":item[@"id"]}];
    }
    [result sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    return result;
}
#endif
- (NSString *)store:(NSDictionary *)item {
    if (![self valid:item]) return @"布局或插件配置不完整，已停止保存。";
    NSString *key = item[@"id"];
    if (![NSFileManager.defaultManager createDirectoryAtPath:_dir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:NULL]) return @"无法创建备份目录。";
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:item format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSString *path = [self path:key];
    if (![data writeToFile:path atomically:YES] || ![[NSData dataWithContentsOfFile:path] isEqual:data]) return @"保存或回读失败，请检查空间和权限。";
    return nil;
}
#ifndef IT_TIMER_ONLY
- (NSString *)checkName:(NSString *)name except:(NSString *)key {
    if (!name.length || name.length > 64) return @"请输入 1 到 64 个字符。";
    for (NSDictionary *row in self.items) if (![row[@"id"] isEqual:@"automatic"] && ![row[@"id"] isEqual:key] && [row[@"name"] isEqual:name]) return @"已有同名配置，请换个名称。";
    return nil;
}
#endif
- (NSDictionary *)capture:(NSString *)name {
    NSData *layout = [NSData dataWithContentsOfFile:_layout], *prefs = [NSData dataWithContentsOfFile:_prefs];
    if (!prefs && ![NSFileManager.defaultManager fileExistsAtPath:_prefs]) prefs = [NSPropertyListSerialization dataWithPropertyList:@{@"folders":@[]} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!layout || !prefs) return nil;
    return @{@"id":NSUUID.UUID.UUIDString,@"date":NSDate.date,@"name":name,@"layout":layout,@"prefs":prefs,@"version":@1};
}
- (NSTimeInterval)automaticDelayAt:(NSDate *)now {
    NSDate *last = [self read:@"automatic"][@"date"];
    if (!last) return 0;
    NSTimeInterval elapsed = [now timeIntervalSinceDate:last];
    return MAX(0, 72*3600 - elapsed);
}
- (NSString *)updateAutomaticAt:(NSDate *)now {
    if ([self automaticDelayAt:now] > 0) return nil;
    NSMutableDictionary *item = [[self capture:@"自动备份（每三天）"] mutableCopy];
    if (![self valid:item]) return @"当前布局不完整，跳过自动备份。";
    if (![item[@"layout"] isEqual:[NSData dataWithContentsOfFile:_layout]] ||
        ([NSFileManager.defaultManager fileExistsAtPath:_prefs] && ![item[@"prefs"] isEqual:[NSData dataWithContentsOfFile:_prefs]])) return @"布局正在变化，稍后重试。";
    item[@"id"] = @"automatic";
    item[@"date"] = now;
    return [self store:item];
}
#ifndef IT_TIMER_ONLY
- (NSString *)save:(NSString *)name {
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [self checkName:name except:nil] ?: [self store:[self capture:name]];
}
- (NSString *)rename:(NSString *)key name:(NSString *)name {
    if ([key isEqual:@"automatic"]) return @"自动备份名称固定。";
    NSMutableDictionary *item = [[self read:key] mutableCopy];
    if (!item) return @"配置不存在或已损坏。";
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *error = [self checkName:name except:key];
    if (error) return error;
    item[@"name"] = name;
    return [self store:item];
}
- (NSString *)remove:(NSString *)key {
    return [self read:key] && [NSFileManager.defaultManager removeItemAtPath:[self path:key] error:NULL] ? nil : @"删除失败，请检查备份文件。";
}
- (BOOL)write:(NSData *)data path:(NSString *)path {
    return [data writeToFile:path atomically:YES] && [[NSData dataWithContentsOfFile:path] isEqual:data];
}
- (NSString *)restore:(NSString *)key {
    NSDictionary *item = [self read:key];
    if (!item) return @"配置不存在或已损坏，未修改桌面。";
    // 仅在内存中保留本次写入失败时的回滚数据。
    NSDictionary *old = [self capture:@"回滚"];
    if (!old) return @"当前布局读取失败，未修改桌面。";
    if (![[NSData dataWithContentsOfFile:_layout] isEqual:old[@"layout"]]) return @"桌面正在变化，请稍后重试。";
    BOOL wrote = [self write:item[@"prefs"] path:_prefs];
    if (wrote && [self write:item[@"layout"] path:_layout]) return nil;
    BOOL a = [self write:old[@"prefs"] path:_prefs];
    BOOL b = !wrote || [self write:old[@"layout"] path:_layout];
    return a && b ? @"写入失败，已回滚。" : @"写入失败，回滚未完成，请检查当前布局及设置。";
}
#endif
@end
