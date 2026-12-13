#import <UIKit/UIKit.h>

@interface ITFolderDetailVC : UITableViewController <UISearchBarDelegate>

- (instancetype)initWithFolderIndex:(NSUInteger)index name:(NSString *)name;

@end
