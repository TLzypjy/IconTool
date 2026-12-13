#import <UIKit/UIKit.h>

@interface ITFolderDetailVC : UIViewController <UITableViewDataSource, UITableViewDelegate>

- (instancetype)initWithFolderIndex:(NSUInteger)index name:(NSString *)name;

@end
