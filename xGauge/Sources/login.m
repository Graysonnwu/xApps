#import <Foundation/Foundation.h>
#import "app.h"

// 随登录启动：写一份 LaunchAgent。没有用 SMAppService，因为它记住签名指纹，临时签名的程序重新构建后会被拒绝启动。

static NSString *const label = @"app.xgauge.agent";
static NSURL *file(void) { return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/app.xgauge.agent.plist"]]; }

static int launchctl(NSArray<NSString *> *arguments) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
    task.arguments = arguments;
    task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil]) return -1;
    [task waitUntilExit];
    return task.terminationStatus;
}

bool login_enabled(void) { return [NSFileManager.defaultManager fileExistsAtPath:file().path]; }

bool login_set(bool on) {
    if (!on) return !login_enabled() || [NSFileManager.defaultManager removeItemAtURL:file() error:nil];
    NSDictionary *plist = @{
        @"Label": label,
        @"ProgramArguments": @[NSBundle.mainBundle.executablePath, @"--agent"],
        @"AssociatedBundleIdentifiers": @[@XGAUGE_ID],
        @"RunAtLoad": @YES,
        @"KeepAlive": @{ @"SuccessfulExit": @NO },
        @"ProcessType": @"Interactive",
        @"LimitLoadToSessionType": @"Aqua",
    };
    [NSFileManager.defaultManager createDirectoryAtURL:file().URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    return [plist writeToURL:file() error:nil];
}

void login_stop(void) {
    NSString *target = [NSString stringWithFormat:@"gui/%d/%@", getuid(), label];
    launchctl(@[@"bootout", target]);
    for (int i = 0; i < 25 && launchctl(@[@"print", target]) == 0; i++) usleep(100000);       // 卸载是异步的，等旧的真正退出
}

bool login_start(void) {
    if (!login_set(true)) return false;
    login_stop();
    launchctl(@[@"enable", [NSString stringWithFormat:@"gui/%d/%@", getuid(), label]]);
    for (int i = 0; i < 10; i++) {
        if (launchctl(@[@"bootstrap", [NSString stringWithFormat:@"gui/%d", getuid()], file().path]) == 0) return true;
        usleep(200000);
    }
    return false;
}
