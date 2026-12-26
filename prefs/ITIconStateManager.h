#import <Foundation/Foundation.h>

// 持久化诊断日志(设置端与 SpringBoard 端共用同一文件)。
void ITDiagLog(NSString *fmt, ...);

@interface ITIconStateManager : NSObject

// 把 ITPrefsManager 里的文件夹配置真正写入 SpringBoard 桌面布局(IconState.plist)。
// 返回 YES 表示文件写入成功(仍需 respring 才会显示)。
+ (BOOL)syncFoldersToIconState;
+ (NSUInteger)rootPageCapacity;

// 把面板里的文件夹配置完整写一次并重启桌面。返回诊断字典。
+ (NSDictionary *)applyToHomeScreen;

// 诊断信息,便于真机排错。
+ (NSDictionary *)lastSyncInfo;

// 用备份恢复原始桌面布局(应急)。
+ (BOOL)restoreBackup;

// 稳健重启桌面:多路径 killall + PATH 兜底。返回 nil 表示命令已发出。
+ (NSString *)restartSpringBoardOnce;

// 把当前布局同步进 SpringBoard 的权威期望布局(DesiredIconState.plist)。
// iOS 16 SB 启动时以 Desired 为准覆盖 IconState,不同步则每次重启都被打回。
+ (BOOL)updateDesiredIconStateWithPages:(NSArray *)pages pageIDs:(NSArray *)pageIDs;


// mode: 0 自动，1 冲突保留插件，2 冲突保留桌面。返回 nil 表示成功。
+ (NSString *)pullDesktop:(NSInteger)mode;
+ (NSDictionary *)organizationPlan:(NSUInteger)count labels:(NSDictionary *)labels;
+ (NSString *)commitPlan:(NSDictionary *)plan;
+ (NSSet *)homeScreenBundleIDs;
+ (NSDictionary *)compactDesktopPlan;
+ (NSString *)commitCompactDesktop:(NSDictionary *)plan;
+ (NSDictionary *)scatterPlan;
+ (NSString *)commitScatter:(NSDictionary *)plan;
+ (BOOL)restartDesktop;
@end
