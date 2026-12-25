#ifndef WALK_H
#define WALK_H
#include <stdbool.h>
#include <stdint.h>
#include <time.h>
typedef struct { const char *name; bool dir, link; uint64_t bytes, id; uint32_t links; time_t changed; bool mount; } Entry;
/// 列一层文件夹，一次系统调用拿一大批。返回 0，或 errno。
int list_folder(const char *path, void *context, void (*each)(const Entry *, void *));
/// 这个宗卷自己占了多少（APFS 的几个宗卷共用空间，statfs 分不开）。
uint64_t volume_used(const char *path);
/// 清空一个文件夹，自己留着。older 不为 0 时只删那之前改过的文件，不删文件夹。
/// 全程抓着打开的文件夹删，不走路径：路上任何一段是链接就拒绝，里面的链接只删链接本身，挂着别的盘的地方跳过。
/// 返回 0，或打不开的 errno；failed 是没删成的个数。
int empty_folder(const char *path, time_t older, uint64_t *freed, int *failed);
/// 路径真实存在、是文件夹，而且一路上没有链接。
bool plain_folder(const char *path);
/// 有没有程序正开着这个文件夹里的东西。只看自己名下的进程。
bool folder_in_use(const char *path);
#endif
