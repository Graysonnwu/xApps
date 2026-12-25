// 边删边有别的线程把里面的文件夹换成通往外面的链接，外面的东西一个都不能少。由 scripts/test.sh 跑。
#include "../Sources/Core/walk.h"
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static char root[PATH_MAX], out[PATH_MAX]; static volatile int go = 1; static long swaps;
static void fill(const char *dir) { char f[PATH_MAX]; for (int k = 0; k < 5; k++) { snprintf(f, sizeof f, "%s/keep%d", dir, k); int d = open(f, O_CREAT | O_WRONLY, 0644); if (d >= 0) close(d); } }
static void *swap(void *n) {
    char a[PATH_MAX], l[PATH_MAX];
    while (go) for (int i = 0; i < 8 && go; i++) {
        snprintf(a, sizeof a, "%s/d%d", root, i); snprintf(l, sizeof l, "%s-link%ld-%d", root, (long)n, i);
        mkdir(a, 0755); fill(a); symlink(out, l); if (!renamex_np(a, l, RENAME_SWAP)) __sync_fetch_and_add(&swaps, 1);
        uint64_t x = 0; int y = 0; unlink(a); if (unlink(l)) { empty_folder(l, 0, &x, &y); rmdir(l); }
    }
    return NULL;
}
int main(int c, char **v) {
    char base[PATH_MAX], f[PATH_MAX]; if (c < 2 || !realpath(v[1], base)) return 2;
    snprintf(root, sizeof root, "%s/race", base); snprintf(out, sizeof out, "%s/race-outside", base); mkdir(root, 0755); mkdir(out, 0755); fill(out);
    pthread_t t[3]; for (long i = 0; i < 3; i++) pthread_create(&t[i], NULL, swap, (void *)i);
    uint64_t freed = 0; int failed = 0; long rounds = 0; for (time_t end = time(NULL) + 6; time(NULL) < end; rounds++) empty_folder(root, 0, &freed, &failed);
    go = 0; for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
    int left = 0; for (int k = 0; k < 5; k++) { snprintf(f, sizeof f, "%s/keep%d", out, k); left += !access(f, F_OK); }
    printf("边删边换链接：清了 %ld 轮，换了 %ld 次，外面的 5 个文件还剩 %d 个\n", rounds, swaps, left); return left == 5 && swaps > 100 ? 0 : 1;
}
