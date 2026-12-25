#pragma once
#include <stdbool.h>
#include <stdint.h>

// 系统管理控制器：温度、风扇、整机功耗都从这里读。

/// 读一个浮点数的键，如 'PSTR'。
bool smc_read(uint32_t key, double *value);
/// 读一个单字节的键。
bool smc_byte(uint32_t key, int *value);
/// 各核心旁边传感器的平均值和最热的一个，读不到时为 false。
bool core_temperature(double *mean, double *hottest);
