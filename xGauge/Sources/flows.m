#import "flows.h"
#import "sample.h"
#import <Foundation/Foundation.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <arpa/inet.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <net/if.h>

// 用的是“活动监视器”和 nettop 背后的 NetworkStatistics，系统未公开。每个连接是一个 source，问一次报一次累计数。
typedef void *Source;
static struct {
    void *(*create)(CFAllocatorRef, dispatch_queue_t, void (^)(Source, void *));
    void (*destroy)(void *);
    int (*tcp)(void *), (*udp)(void *);
    void (*query)(void *, void (^)(void));
    void (*counts)(Source, void (^)(CFDictionaryRef));
    void (*describe)(Source);
} net;

@interface Tally : NSObject { @public uint64_t down, up; BOOL proxy; pid_t owner; NSString *name; }
@end
@implementation Tally
@end

static void *manager;
static NSMutableDictionary<NSNumber *, Tally *> *tallies;        // 只在 queue 上用
static NSSet<NSNumber *> *ports;
static uint64_t began;
static dispatch_queue_t queue(void) { static dispatch_queue_t q; static dispatch_once_t once; dispatch_once(&once, ^{ q = dispatch_queue_create("app.xgauge.mac.flows", DISPATCH_QUEUE_SERIAL); }); return q; }

static bool load(void) {
    static int state;
    if (state) return state > 0;
    state = -1;
    void *lib = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW);
    if (!lib) return false;
    #define LOAD(field, symbol) if (!(*(void **)&net.field = dlsym(lib, symbol))) return false;
    LOAD(create, "NStatManagerCreate") LOAD(destroy, "NStatManagerDestroy") LOAD(tcp, "NStatManagerAddAllTCP") LOAD(udp, "NStatManagerAddAllUDP")
    LOAD(query, "NStatManagerQueryAllSources") LOAD(counts, "NStatSourceSetCountsBlock") LOAD(describe, "NStatSourceQueryDescription")
    state = 1;
    return true;
}

/// 是不是本机地址，端口多少。
static BOOL loopback(NSData *address, int *port) {
    *port = 0;
    if (![address isKindOfClass:NSData.class] || address.length < sizeof(struct sockaddr_in)) return NO;
    const struct sockaddr *a = address.bytes;
    if (a->sa_family == AF_INET) {
        const struct sockaddr_in *v4 = (const void *)a;
        *port = ntohs(v4->sin_port);
        return ntohl(v4->sin_addr.s_addr) >> 24 == 127;
    }
    if (a->sa_family != AF_INET6 || address.length < sizeof(struct sockaddr_in6)) return NO;
    const struct sockaddr_in6 *v6 = (const void *)a;
    *port = ntohs(v6->sin6_port);
    return IN6_IS_ADDR_LOOPBACK(&v6->sin6_addr) || (IN6_IS_ADDR_V4MAPPED(&v6->sin6_addr) && v6->sin6_addr.s6_addr[12] == 127);
}

static NSDictionary *proxies(void) { return CFBridgingRelease(SCDynamicStoreCopyProxies(NULL)); }

static NSSet<NSNumber *> *local_ports(void) {
    NSDictionary *all = proxies(); NSMutableSet *found = [NSMutableSet new];
    for (NSString *kind in @[@"HTTP", @"HTTPS", @"SOCKS"]) {
        NSString *host = all[[kind stringByAppendingString:@"Proxy"]]; NSNumber *port = all[[kind stringByAppendingString:@"Port"]];
        BOOL here = [host isKindOfClass:NSString.class] && ([host hasPrefix:@"127."] || [host isEqualToString:@"localhost"] || [host isEqualToString:@"::1"]);
        if ([all[[kind stringByAppendingString:@"Enable"]] boolValue] && here && [port isKindOfClass:NSNumber.class]) [found addObject:port];
    }
    return found;
}

int proxy_port(void) { return local_ports().anyObject.intValue; }

/// 每个连接各记各的：上次报到多少。
static void watch(Source source) {
    __block uint64_t down = 0, up = 0, firstDown = 0, firstUp = 0; __block enum { Fresh, Unknown, Known } state = Fresh;
    net.counts(source, ^(CFDictionaryRef raw) {
        NSDictionary *d = (__bridge NSDictionary *)raw;
        uint64_t rx = [d[@"rxBytes"] unsignedLongLongValue], tx = [d[@"txBytes"] unsignedLongLongValue];
        NSNumber *pid = d[@"processID"];
        if (state == Fresh) { firstDown = rx; firstUp = tx; state = Unknown; }
        if (pid.intValue <= 0) return;                                        // 是谁的还没报来，下次一起记
        // 开始看之前就有的连接，从第一次报的数算起；之后新建的从零算起
        if (state == Unknown) { state = Known; if ([d[@"startAbsoluteTime"] unsignedLongLongValue] < began) { down = firstDown; up = firstUp; } }
        uint64_t moreDown = rx > down ? rx - down : 0, moreUp = tx > up ? tx - up : 0;
        down = MAX(down, rx); up = MAX(up, tx);
        int here, there; BOOL a = loopback(d[@"localAddress"], &here), b = loopback(d[@"remoteAddress"], &there), serves = NO;
        if (a || b) {
            serves = [ports containsObject:@(here)];
            if (!serves && ![ports containsObject:@(there)]) return;          // 本机程序之间的，不算
        }
        Tally *t = tallies[pid];
        if (!t) {
            tallies[pid] = t = [Tally new];
            t->owner = process_responsible(pid.intValue); t->name = [d[@"processName"] description] ?: @"";          // 趁它还在；有的跑完就退了
        }
        if (serves) t->proxy = YES;                                           // 代理程序这一头和发起的那一头是同一份流量
        else { t->down += moreDown; t->up += moreUp; }
    });
    net.describe(source);
}

bool flows_start(void) {
    if (!load()) return false;
    dispatch_sync(queue(), ^{
        if (manager) return;
        tallies = [NSMutableDictionary new]; ports = local_ports(); began = mach_continuous_time();          // 连接的起始时间用的是这个钟，睡眠时也走
        manager = net.create(kCFAllocatorDefault, queue(), ^(Source source, void *unused) { watch(source); });
        if (manager) { net.tcp(manager); net.udp(manager); }
    });
    return manager != NULL;
}

void flows_stop(void) { dispatch_sync(queue(), ^{ if (manager) net.destroy(manager); manager = NULL; tallies = nil; }); }

int flows_read(Flow **out) {
    *out = NULL;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block BOOL asked = NO;
    dispatch_sync(queue(), ^{ if (manager) { asked = YES; net.query(manager, ^{ dispatch_semaphore_signal(done); }); } });
    if (!asked) return 0;
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2));
    __block int n = 0; __block Flow *list = NULL;
    dispatch_sync(queue(), ^{
        list = calloc(tallies.count + 1, sizeof *list);
        [tallies enumerateKeysAndObjectsUsingBlock:^(NSNumber *pid, Tally *t, BOOL *stop) { Flow *f = &list[n++];
            *f = (Flow){ pid.intValue, t->owner, t->down, t->up, t->proxy, "" }; strlcpy(f->name, t->name.UTF8String, sizeof f->name);
        }];
    });
    *out = list;
    return n;
}
