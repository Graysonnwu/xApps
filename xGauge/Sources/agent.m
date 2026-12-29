// 菜单栏里的两个数字。这里只做三件事：每隔几秒读一次总量（只读设置里选了要监视的）、数字变了才重画、内存偏紧时提醒。
// 面板由另一个进程显示，用时才启动，关掉一分钟后退出，平时不占内存。
#import <AppKit/AppKit.h>
#import <fcntl.h>
#import <mach-o/dyld.h>
#import <notify.h>
#import <spawn.h>
#import <sys/param.h>
#import <sys/socket.h>
#import "app.h"
#import "devices.h"
#import "history.h"
#import "icon.h"
#import "sample.h"
#import "smc.h"

extern char **environ;

@interface Agent : NSObject <NSApplicationDelegate>
@end

@implementation Agent {
    NSStatusItem *_item;
    id _activity;
    NSString *_shown;
    NSUInteger _watch;
    Metric _chosen[2];
    double _values[MetricCount], _shares[MetricCount];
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
    for (int i = 0; i < MetricCount; i++) _values[i] = _shares[i] = NAN;
    _level = 1;
    [self settings];
    int token;
    notify_register_dispatch(XGAUGE_RELOAD, &token, dispatch_get_main_queue(), ^(int t) { CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication); [self settings]; [self schedule]; });
    notify_register_dispatch(XGAUGE_QUIT, &token, dispatch_get_main_queue(), ^(int t) { [NSApp terminate:nil]; });
    double ignored[SeriesCount];
    [self read:ignored];          // 占用和速度要两次相减才有，先读一次垫底
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    [self schedule];
    __weak Agent *weak = self;
    dispatch_source_set_event_handler(_timer, ^{ @autoreleasepool { [weak tick]; } });
    dispatch_resume(_timer);
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible { [self send:@"open"]; return NO; }

/// 监视哪些、菜单栏放哪两项，面板改过之后重新读。
- (void)settings {
    _watch = watch_mask();
    chosen_metrics(_watch, _chosen);
    for (int i = 0; i < MetricCount; i++) if (!watching(_watch, metric_watch(i))) _values[i] = _shares[i] = NAN;
    if (!watching(_watch, WatchMemory)) _level = 1;
    _shown = nil;
    [self redraw];
}

- (BOOL)uses:(Metric)m { return _chosen[0] == m || _chosen[1] == m; }

/// 读一遍选中的各项。只有菜单栏要用时才读的，是温度和风扇：它们没有历史曲线，面板打开时自己会读。
- (void)read:(double *)v {
    for (int i = 0; i < SeriesCount; i++) v[i] = NAN;
    for (int i = 0; i < MetricCount; i++) _values[i] = _shares[i] = NAN;
    if (watching(_watch, WatchCPU)) {
        CPULoad load; double hottest;
        if (sample_cpu(&load)) { v[SeriesUser] = load.user; v[SeriesSystem] = load.system; _values[MetricCPU] = _shares[MetricCPU] = load.user + load.system; }
        if ([self uses:MetricTemperature] && core_temperature(&_values[MetricTemperature], &hottest)) _shares[MetricTemperature] = _values[MetricTemperature] / 110;
        else _values[MetricTemperature] = NAN;
    }
    if (watching(_watch, WatchGPU)) {
        double share; Fans fans;
        if (sample_gpu(&share)) v[SeriesGPU] = _values[MetricGPU] = _shares[MetricGPU] = share;
        if ([self uses:MetricFan] && sample_fans(&fans)) for (int i = 0; i < fans.count; i++) if (!(fans.rpm[i] <= _values[MetricFan])) { _values[MetricFan] = fans.rpm[i]; if (fans.most[i] > 0) _shares[MetricFan] = fans.rpm[i] / fans.most[i]; }
    }
    if (watching(_watch, WatchMemory)) {
        Memory memory;
        if (sample_memory(&memory)) {
            const char *fake = getenv("XGAUGE_LEVEL");          // 测试用：假装内存偏紧
            _level = fake ? atoi(fake) : memory.level;
            v[SeriesMemory] = _values[MetricMemory] = _shares[MetricMemory] = (double)memory.used / memory.total; v[SeriesLevel] = _level;
        }
    }
    if (watching(_watch, WatchDisk)) {
        Rates rates; double left, total;
        if (sample_disk(&rates)) { _values[MetricRead] = rates.in; _values[MetricWrite] = rates.out; v[SeriesRead] = rates.in / 1e6; v[SeriesWrite] = rates.out / 1e6; }
        if (disk_space(&left, &total)) { _values[MetricFree] = left; _shares[MetricFree] = 1 - left / total; }
    }
    if (watching(_watch, WatchNetwork)) {
        Rates rates;
        if (sample_network(&rates)) { _values[MetricDown] = rates.in; _values[MetricUp] = rates.out; v[SeriesDown] = rates.in / 1e6; v[SeriesUp] = rates.out / 1e6; }
    }
    if (watching(_watch, WatchBattery)) {
        double level, watts;
        if (battery_level(&level)) v[SeriesBattery] = _values[MetricBattery] = _shares[MetricBattery] = level;
        if (system_power(&watts)) v[SeriesPower] = _values[MetricPower] = watts;
    }
}

- (void)tick {
    double v[SeriesCount], now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
    [self read:v];
    history_add(&_history, v, now);
    [self redraw];
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"alert"] || !watching(_watch, WatchMemory)) _alarm = (Alarm){0};
    Alarm next = _alarm;
    BOOL due = alarm_step(&next, _level, now);
    if (!due || [self send:@"alert"]) _alarm = next;      // 没送到就不算提醒过，下一次采样再试
    if (!due && _pipe >= 0) [self sendHistory];
}

// MARK: 图标

- (void)redraw {
    NSStatusBarButton *button = _item.button;
    BOOL dark = [[button.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:@"icon"];
    if (style < 0 || style >= IconStyleCount) style = IconLetters;
    MenuLine lines[2]; NSMutableString *key = [NSMutableString stringWithFormat:@"%ld", style], *spoken = [NSMutableString new];
    for (int i = 0; i < 2; i++) {
        Metric m = _chosen[i];
        lines[i] = (MenuLine){ m, _values[m], _shares[m], metric_tone(m, _values[m], _level) };
        NSString *value = metric_text(m, _values[m], YES);
        [key appendFormat:@"|%ld %@ %d %d", m, value, lines[i].tone, lines[i].tone && dark];
        if (style == IconBars && !isnan(_shares[m])) [key appendFormat:@" %.0f", _shares[m] * 40];
        [spoken appendFormat:@"%@%@ %@", i ? @", " : @"", metric_name(m), value];
    }
    if ([key isEqualToString:_shown]) return;                // 样子没变就不重画
    _shown = key;
    NSImage *image = menu_icon(style, lines, dark);
    // 系统在每个图标两边各留 8 点空白。往里各借 5 点来画，中间留了余量，总宽也不会变大
    const CGFloat spill = 5, length = image.size.width - 2 * spill;
    image.alignmentRect = NSMakeRect(spill, 0, length, image.size.height);
    button.image = image;
    if (_item.length != length) _item.length = length;
    button.accessibilityLabel = spoken;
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

static NSString *encoded(const void *bytes, NSUInteger length) { return [[NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO] base64EncodedStringWithOptions:0]; }

- (BOOL)sendHistory {
    double now[2][MetricCount];
    memcpy(now[0], _values, sizeof _values); memcpy(now[1], _shares, sizeof _shares);
    return [self write:[NSString stringWithFormat:@"now %@\nfine %@\ncoarse %@\n", encoded(now, sizeof now), encoded(_history.fine, _history.fineUsed * sizeof(Tick)), encoded(_history.coarse, _history.coarseUsed * sizeof(Tick))]];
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
