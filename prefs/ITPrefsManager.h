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
// 除指定文件夹外,其它所有文件夹已加入的 bundleID 集合
+ (NSSet *)bundleIDsInOtherFoldersExceptIndex:(NSUInteger)index;

@end
