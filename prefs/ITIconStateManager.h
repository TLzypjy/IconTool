#import <Foundation/Foundation.h>

@interface ITIconStateManager : NSObject

// 把 ITPrefsManager 里的文件夹配置真正写入 SpringBoard 桌面布局(IconState.plist)。
// 返回 YES 表示文件写入成功(仍需 respring 才会显示)。
+ (BOOL)syncFoldersToIconState;

// 把面板里的文件夹配置完整写一次并重启桌面。返回诊断字典。
+ (NSDictionary *)applyToHomeScreen;

// 诊断信息,便于真机排错。
+ (NSDictionary *)lastSyncInfo;

// 用备份恢复原始桌面布局(应急)。
+ (BOOL)restoreBackup;

// 手动备份当前桌面布局。已存在原始备份时不覆盖(保证回滚点干净)。
+ (NSDictionary *)createBackup;

// mode: 0 自动，1 冲突保留插件，2 冲突保留桌面。返回 nil 表示成功。
+ (NSString *)pullDesktop:(NSInteger)mode;
+ (NSDictionary *)organizationPlan:(NSUInteger)count labels:(NSDictionary *)labels;
+ (NSString *)commitPlan:(NSDictionary *)plan;
+ (NSDictionary *)scatterPlan;
+ (NSString *)commitScatter:(NSDictionary *)plan;
+ (BOOL)restartDesktop;
@end
