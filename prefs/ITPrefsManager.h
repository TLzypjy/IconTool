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

@end
