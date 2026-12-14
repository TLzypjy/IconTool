#import <Foundation/Foundation.h>
@interface ITSnapshots : NSObject
- (instancetype)initWithLayout:(NSString *)layout preferences:(NSString *)prefs directory:(NSString *)directory;
- (NSArray *)items;
- (NSTimeInterval)automaticDelayAt:(NSDate *)now;
- (NSString *)updateAutomaticAt:(NSDate *)now;
- (NSString *)save:(NSString *)name;
- (NSString *)rename:(NSString *)key name:(NSString *)name;
- (NSString *)remove:(NSString *)key;
- (NSString *)restore:(NSString *)key;
@end
