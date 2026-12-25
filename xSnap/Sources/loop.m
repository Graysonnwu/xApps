#import <AppKit/AppKit.h>
#import "loop.h"

@interface Loop : NSObject <NSApplicationDelegate>
@property (copy) void (^reopen)(void);
@end
@implementation Loop
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible { self.reopen(); return NO; }
@end

void run_app_loop(void (^reopen)(void)) {
    @autoreleasepool {
        static Loop *delegate; static id activity __unused;
        // 没有窗口的 App 会被系统降速，点击改写却要随叫随到；不影响电脑睡眠
        activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"rewriting clicks"];
        delegate = [Loop new];
        delegate.reopen = reopen;
        NSApplication *app = NSApplication.sharedApplication;
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
}
