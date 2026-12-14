#import <Foundation/Foundation.h>
@interface ITSnapshots : NSObject
- (instancetype)initWithLayout:(NSString *)layout preferences:(NSString *)prefs directory:(NSString *)directory;
#ifndef IT_TIMER_ONLY
- (NSArray *)items;
#endif
- (NSTimeInterval)automaticDelayAt:(NSDate *)now;
- (NSString *)updateAutomaticAt:(NSDate *)now;
#ifndef IT_TIMER_ONLY
- (NSString *)save:(NSString *)name;
- (NSString *)rename:(NSString *)key name:(NSString *)name;
- (NSString *)remove:(NSString *)key;
- (NSString *)restore:(NSString *)key;
#endif
@end
