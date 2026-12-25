// 连续重启触控板 80 次，确认不崩、最后仍有设备在跑。测试时把手指放在触控板上更有意义。
#include "../Sources/agent.c"
static void *drive(void *arg) {
    sleep(1);
    for (int i = 0; i < 80; i++) { dispatch_async(work, ^{ restart_devices(0); }); usleep(40000); }
    sleep(2);
    dispatch_sync(work, ^{ printf("触控板 %ld 块，运行中 %d 块\n", devices ? CFArrayGetCount(devices) : 0, running); });
    exit(running > 0 ? 0 : 1);
}
int main(void) { setenv("XSNAP_TEST", "1", 1); pthread_t t; pthread_create(&t, NULL, drive, NULL); return agent_main(); }
