#import <Foundation/Foundation.h>
typedef struct { NSInteger x, y, percent; } ITGrid;
static inline NSInteger ITNumber(id v, NSInteger lo, NSInteger hi, NSInteger fallback) {
    NSInteger n = [v isKindOfClass:NSNumber.class] ? [v integerValue] : 0;
    return n >= lo && n <= hi ? n : fallback;
}
static inline ITGrid ITReadGrid(NSDictionary *prefs) {
    NSInteger old = ITNumber(prefs[@"folderPageSize"],1,36,9);
    NSInteger cols = 3, rows = 3;
    for (NSInteger i=1;i<=8;i++) if (old%i==0 && old/i<=8 && i>=old/i) { cols=i; rows=old/i; break; }
    return (ITGrid){ITNumber(prefs[@"folderX"],1,8,cols),ITNumber(prefs[@"folderY"],1,8,rows),ITNumber(prefs[@"folderIconPercent"],50,150,100)};
}
