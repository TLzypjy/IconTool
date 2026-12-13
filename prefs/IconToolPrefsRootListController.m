#import "IconToolPrefsRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <spawn.h>

extern char **environ;

@implementation IconToolPrefsRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"IconTool";
}

#pragma mark - 占位动作(面板骨架阶段:仅验证交互,实际功能阶段二接入)

- (void)placeholderAction:(PSSpecifier *)specifier {
    NSString *name = specifier.name ?: @"该功能";
    NSString *msg = [NSString stringWithFormat:@"「%@」界面骨架已就位。\n实际逻辑将在面板验证通过后接入。", name];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"IconTool"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 备份(占位:阶段二实现真实 plist 读写)

- (void)backupNow:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"备份布局"
                                                                   message:@"骨架阶段:此处阶段二接入 iconState 导出逻辑。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Respring(rootless 路径)

- (void)respringAction:(PSSpecifier *)specifier {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid;
    posix_spawn(&pid, "/var/jb/usr/bin/killall", NULL, NULL, (char *const *)argv, environ);
}

@end
