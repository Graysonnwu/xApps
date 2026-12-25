#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

// 哪个程序在跑流量。只在“网络”页打开时才看。
// 本机程序之间的通信不算。经过代理的，算在真正发起的那个程序头上，代理程序自己另外标出来。

typedef struct { pid_t pid, owner; uint64_t down, up; bool proxy; char name[64]; } Flow;        // 开始看以来的累计字节；owner 是它算在谁名下

/// 开始看。系统没有这个功能时返回 false。
bool flows_start(void);
void flows_stop(void);
/// 请系统报一次数，等它报完（最多半秒）再返回个数，out 由调用者 free。
int flows_read(Flow **out);

/// 系统设置里开着的本机代理端口，没有时为 0。
int proxy_port(void);
