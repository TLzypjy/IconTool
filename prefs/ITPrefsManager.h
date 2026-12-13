#import <Foundation/Foundation.h>

@interface ITPrefsManager : NSObject

+ (NSString *)prefsPath;
+ (NSMutableDictionary *)readPrefs;
+ (void)writePrefs:(NSDictionary *)prefs;

+ (NSArray *)folders;
+ (void)setFolders:(NSArray *)folders;
+ (void)addFolderNamed:(NSString *)name;
+ (void)removeFolderAtIndex:(NSUInteger)index;
+ (void)renameFolderAtIndex:(NSUInteger)index to:(NSString *)name;
+ (NSArray *)appsInFolderAtIndex:(NSUInteger)index;
+ (void)setApps:(NSArray *)apps inFolderAtIndex:(NSUInteger)index;

// ---- ID 版接口(唯一可靠定位方式) ----
// 每个文件夹带稳定 UUID。面板重建 specifier 后行位置不可信,只有 ID 永远对得上。
+ (NSInteger)indexOfFolderWithID:(NSString *)fid;          // 找不到返回 NSIntegerMax
+ (NSDictionary *)folderWithID:(NSString *)fid;            // 找不到返回 nil
+ (NSArray *)appsInFolderWithID:(NSString *)fid;
+ (void)setApps:(NSArray *)apps inFolderWithID:(NSString *)fid;
+ (BOOL)removeFolderWithID:(NSString *)fid;
+ (BOOL)renameFolderWithID:(NSString *)fid to:(NSString *)name;
// 除指定文件夹外,其它所有文件夹已加入的 bundleID 集合
+ (NSSet *)bundleIDsInOtherFoldersExceptID:(NSString *)fid;
// 旧接口保留(底层同样走 ID)
+ (NSSet *)bundleIDsInOtherFoldersExceptIndex:(NSUInteger)index;

// 上次写入桌面时用过的文件夹名(含已改名/已删除的),用于从桌面摘掉残留文件夹。
+ (NSArray *)writtenFolderNames;
+ (void)setWrittenFolderNames:(NSArray *)names;   // 只落盘,不触发桌面同步

@end
