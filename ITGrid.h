#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>
#include <errno.h>
#include <dlfcn.h>

// Read-only path identity snapshot, shared by Preferences and SpringBoard.
static inline NSString *ITPathIdentity(NSString *side, const void *address) {
    Dl_info image = {0};
    dladdr(address, &image);
    NSMutableString *text = [NSMutableString stringWithFormat:
        @"[PATH IDENTITY v0.7.64 side=%@] time=%@ process=%@ pid=%d uid=%u euid=%u executable=%@ image=%s\n",
        side, NSDate.date, NSProcessInfo.processInfo.processName, getpid(),
        (unsigned)getuid(), (unsigned)geteuid(), NSBundle.mainBundle.executablePath,
        image.dli_fname ?: "?"];
    NSArray *paths = @[@"/var/mobile/Library/SpringBoard/IconState.plist",
        @"/private/var/mobile/Library/SpringBoard/IconState.plist",
        @"/var/mobile/Library/SpringBoard/DesiredIconState.plist",
        @"/private/var/mobile/Library/SpringBoard/DesiredIconState.plist",
        @"/var/mobile/Library/Preferences/com.ishii.icontool.plist",
        @"/private/var/mobile/Library/Preferences/com.ishii.icontool.plist",
        @"/var/mobile/Library/Preferences/com.ishii.icontool.diag.log",
        @"/var/mobile/Library/Preferences/com.apple.springboard.plist",
        @"/var/jb", @"/var/mobile", @"/private/var/mobile"];
    for (NSString *path in paths) {
        const char *name = path.fileSystemRepresentation;
        errno = 0;
        char *resolved = realpath(name, NULL);
        int resolveError = resolved ? 0 : errno;
        struct stat st = {0}, link = {0};
        errno = 0;
        int rc = stat(name, &st), statError = rc == 0 ? 0 : errno;
        errno = 0;
        int lr = lstat(name, &link), linkError = lr == 0 ? 0 : errno;
        [text appendFormat:@"  input=%@ real=%s realErr=%d statErr=%d dev=%llu ino=%llu size=%lld mtime=%lld mode=%o owner=%u:%u lstatErr=%d linkDev=%llu linkIno=%llu linkMode=%o\n",
            path, resolved ?: "?", resolveError, statError,
            (unsigned long long)st.st_dev, (unsigned long long)st.st_ino,
            (long long)st.st_size, (long long)st.st_mtime, (unsigned)st.st_mode,
            (unsigned)st.st_uid, (unsigned)st.st_gid, linkError,
            (unsigned long long)link.st_dev, (unsigned long long)link.st_ino, (unsigned)link.st_mode];
        free(resolved);
    }
    return text;
}
typedef struct { NSInteger x, y, percent; } ITGrid;
static inline NSInteger ITNumber(id v, NSInteger lo, NSInteger hi, NSInteger fallback) {
    NSInteger n = [v isKindOfClass:NSNumber.class] ? [v integerValue] : 0;
    return n >= lo && n <= hi ? n : fallback;
}
static inline ITGrid ITReadGrid(NSDictionary *prefs) {
    NSInteger old = ITNumber(prefs[@"folderPageSize"],1,36,9);
    NSInteger cols = 3, rows = 3;
    for (NSInteger i=1;i<=8;i++) if (old%i==0 && old/i<=8 && i>=old/i) { cols=i; rows=old/i; break; }
    NSInteger explicitX = ITNumber(prefs[@"folderX"],1,8,0);
    NSInteger explicitY = ITNumber(prefs[@"folderY"],1,8,0);
    // X/Y 是当前设置的权威值；pageSize 只负责旧版迁移/兼容。
    // 若只存在一条显式轴，按旧容量推导另一条；两条都有时绝不让旧 9 覆盖 4×4。
    NSInteger x = explicitX ?: (explicitY ? MAX(1, old / explicitY) : cols);
    NSInteger y = explicitY ?: (explicitX ? MAX(1, old / explicitX) : rows);
    return (ITGrid){MIN(x,8),MIN(y,8),ITNumber(prefs[@"folderIconPercent"],50,150,100)};
}
