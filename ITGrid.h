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
        @"[PATH IDENTITY v0.7.74 side=%@] time=%@ process=%@ pid=%d uid=%u euid=%u executable=%@ image=%s\n",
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
// Desktop preferences are independent of folder capacity and opt in on first edit.
static inline BOOL ITHasDesktopGrid(NSDictionary *p) {
    return ITNumber(p[@"desktopX"],4,7,0) && ITNumber(p[@"desktopY"],4,7,0);
}
static inline ITGrid ITReadDesktopGrid(NSDictionary *p) {
    return (ITGrid){ITNumber(p[@"desktopX"],4,7,4), ITNumber(p[@"desktopY"],4,7,6),
                    ITNumber(p[@"desktopIconPercent"],50,100,100)};
}
static inline NSUInteger ITDesktopCapacity(NSDictionary *p) {
    ITGrid desktop = ITReadDesktopGrid(p);
    return (NSUInteger)(desktop.x * desktop.y);
}
static inline ITGrid ITReadGrid(NSDictionary *prefs) {
    NSInteger old = ITNumber(prefs[@"folderPageSize"],1,36,9);
    NSInteger cols = 3, rows = 3;
    for (NSInteger i=1;i<=8;i++) if (old%i==0 && old/i<=8 && i>=old/i) { cols=i; rows=old/i; break; }
    NSInteger x = ITNumber(prefs[@"folderX"],1,8,cols);
    NSInteger y = ITNumber(prefs[@"folderY"],1,8,rows);
    NSInteger percent = ITNumber(prefs[@"folderIconPercent"],50,150,100);
    return (ITGrid){MAX(3,MIN(x,5)),MAX(3,MIN(y,5)),MIN(percent,100)};
}
