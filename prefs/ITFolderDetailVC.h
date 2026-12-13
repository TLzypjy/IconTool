#import <UIKit/UIKit.h>

@interface ITFolderDetailVC : UITableViewController <UISearchBarDelegate>

// 用文件夹稳定 ID 初始化(不用 index:面板重建后行位置会错位)
- (instancetype)initWithFolderID:(NSString *)folderID name:(NSString *)name;

@end
