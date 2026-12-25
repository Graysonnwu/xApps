// 菜单栏里的两个数字。这里只做三件事：每隔几秒读一次总量、数字变了才重画、内存偏紧时提醒。
// 面板由另一个进程显示，用时才启动，关掉一分钟后退出，平时不占内存。
#import <AppKit/AppKit.h>
#import <fcntl.h>
#import <mach-o/dyld.h>
#import <notify.h>
#import <spawn.h>
#import <sys/param.h>
#import <sys/socket.h>
#import "app.h"
#import "history.h"
#import "icon.h"
#import "sample.h"

extern char **environ;

@interface Agent : NSObject <NSApplicationDelegate>
@end

@implementation Agent {
    NSStatusItem *_item;
    id _activity;
    NSString *_shown;
    double _cpu, _memory;
    int _level;
    NSInteger _interval;
    History _history;
    Alarm _alarm;
    dispatch_source_t _timer;
    int _pipe;
    pid_t _panel;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _pipe = -1;
    signal(SIGPIPE, SIG_IGN);
    // 没有窗口的 App 会被系统降速，数字就不准时了；不影响电脑睡眠
    _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"live readings"];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ @"alert": @YES, @"icon": @(IconLetters), @"interval": @2 }];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.autosaveName = @"Main";
    _item.button.target = self;
    _item.button.action = @selector(clicked:);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown];
    _cpu = _memory = -1; _level = 1;
    [self redraw];
    int token;
    notify_register_dispatch(XGAUGE_RELOAD, &token, dispatch_get_main_queue(), ^(int t) { CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication); [self redraw]; [self schedule]; });
    notify_register_dispatch(XGAUGE_QUIT, &token, dispatch_get_main_queue(), ^(int t) { [NSApp terminate:nil]; });
    CPULoad load;
    sample_cpu(&load);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    [self schedule];
    __weak Agent *weak = self;
    dispatch_source_set_event_handler(_timer, ^{ @autoreleasepool { [weak tick]; } });
    dispatch_resume(_timer);
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible { [self send:@"open"]; return NO; }

- (void)tick {
    CPULoad load; Memory memory;
    if (!sample_cpu(&load) || !sample_memory(&memory)) return;
    const char *fake = getenv("XGAUGE_LEVEL");          // 测试用：假装内存偏紧
    if (fake) memory.level = atoi(fake);
    double used = (double)memory.used / memory.total, now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
    history_add(&_history, load.user, load.system, used, memory.level, now);
    _cpu = load.user + load.system; _memory = used; _level = memory.level;
    [self redraw];
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"alert"]) _alarm = (Alarm){0};
    Alarm next = _alarm;
    BOOL due = alarm_step(&next, memory.level, now);
    if (!due || [self send:@"alert"]) _alarm = next;      // 没送到就不算提醒过，下一次采样再试
    if (!due && _pipe >= 0) [self sendHistory];
}

// MARK: 图标

- (void)redraw {
    NSStatusBarButton *button = _item.button;
    BOOL dark = [[button.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:@"icon"];
    if (style < 0 || style >= IconStyleCount) style = IconLetters;
    NSString *key = [NSString stringWithFormat:@"%.0f %.0f %d %d %ld", _cpu * 100, _memory * 100, _level, _level > 1 && dark, style];
    if ([key isEqualToString:_shown]) return;                // 数字没变就不重画
    _shown = key;
    NSImage *image = menu_icon(style, _cpu, _memory, _level, dark);
    button.image = image;
    _item.length = image.size.width;
    button.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"CPU %.0f%%，内存 %.0f%%", nil), MAX(0, _cpu) * 100, MAX(0, _memory) * 100];
}

/// 按设置的间隔重新开始计时。
- (void)schedule {
    NSInteger seconds = [NSUserDefaults.standardUserDefaults integerForKey:@"interval"];
    if (seconds < 1 || seconds > 60) seconds = 2;
    if (seconds == _interval) return;
    _interval = seconds;
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), seconds * NSEC_PER_SEC, 200 * NSEC_PER_MSEC);
}

- (void)clicked:(NSStatusBarButton *)button {
    if (NSApp.currentEvent.type == NSEventTypeRightMouseDown || NSApp.currentEvent.modifierFlags & NSEventModifierFlagControl) [self showMenu];
    else [self send:@"open"];
}

- (void)showMenu {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:NSLocalizedString(@"设置…", nil) action:@selector(openSettings) keyEquivalent:@""];
    [menu addItemWithTitle:NSLocalizedString(@"打开活动监视器", nil) action:@selector(openActivityMonitor) keyEquivalent:@""];
    [menu addItemWithTitle:NSLocalizedString(@"退出 xGauge", nil) action:@selector(quit) keyEquivalent:@""];
    for (NSMenuItem *item in menu.itemArray) item.target = self;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, _item.button.bounds.size.height + 6) inView:_item.button];
}

- (void)openSettings { [self send:@"settings"]; }
- (void)quit { [NSApp terminate:nil]; }
- (void)openActivityMonitor {
    NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.ActivityMonitor"];
    if (url) [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:nil];
}

// MARK: 面板进程

/// 一行一条命令，后面跟着图标在屏幕上的位置。面板可能恰好正在退出，写不进去就重开一个再试。
- (BOOL)send:(NSString *)command {
    NSStatusBarButton *button = _item.button;
    NSRect r = button.window ? [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]] : NSZeroRect;
    NSString *line = [NSString stringWithFormat:@"%@ %.0f %.0f %.0f %.0f\n", command, r.origin.x, r.origin.y, r.size.width, r.size.height];
    for (int attempt = 0; attempt < 2; attempt++) if ([self startPanel] && [self sendHistory] && [self write:line]) return YES;
    return NO;
}

- (BOOL)sendHistory {
    static char fine[FineCount * 8 + 1], coarse[CoarseCount * 8 + 1];
    history_hex(_history.fine, _history.fineUsed, fine);
    history_hex(_history.coarse, _history.coarseUsed, coarse);
    return [self write:[NSString stringWithFormat:@"fine %s\ncoarse %s\n", fine, coarse]];
}

- (BOOL)write:(NSString *)line {
    if (_pipe < 0) return NO;
    const char *text = line.UTF8String; ssize_t length = strlen(text), written;
    do written = write(_pipe, text, length); while (written < 0 && errno == EINTR);
    if (written == length) return YES;
    [self closePanel];                                   // 对方已退出，或一分多钟没收：结束它，下次重开
    return NO;
}

- (void)closePanel {
    if (_pipe >= 0) close(_pipe);
    _pipe = -1;
    if (_panel > 0) kill(_panel, SIGTERM);
}

- (BOOL)startPanel {
    if (_pipe >= 0) return YES;
    char path[MAXPATHLEN]; uint32_t size = sizeof path;
    int ends[2];
    if (_NSGetExecutablePath(path, &size) || socketpair(AF_UNIX, SOCK_STREAM, 0, ends)) return NO;
    // 用套接字是因为缓冲能开大：内存吃紧时面板启动可能要好几秒，普通管道会先写满
    int room = 256 * 1024;
    setsockopt(ends[1], SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    setsockopt(ends[0], SOL_SOCKET, SO_RCVBUF, &room, sizeof room);
    fcntl(ends[1], F_SETFL, O_NONBLOCK);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, ends[0], 0);
    posix_spawn_file_actions_addinherit_np(&actions, 1);
    posix_spawn_file_actions_addinherit_np(&actions, 2);
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    sigset_t signals; sigemptyset(&signals); sigaddset(&signals, SIGPIPE);
    posix_spawnattr_setsigdefault(&attributes, &signals);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid_t pid = 0;
    int error = posix_spawn(&pid, path, &actions, &attributes, (char *[]){ path, "--panel", NULL }, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    close(ends[0]);
    if (error) { close(ends[1]); return NO; }
    _pipe = ends[1]; _panel = pid;
    dispatch_source_t child = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(child, ^{
        waitpid(pid, NULL, 0);
        dispatch_source_cancel(child);
        if (self->_panel != pid) return;
        self->_panel = 0;
        if (self->_pipe >= 0) { close(self->_pipe); self->_pipe = -1; }
    });
    dispatch_resume(child);
    return YES;
}
@end

int agent_main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        static Agent *agent;
        agent = [Agent new];
        app.delegate = agent;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
