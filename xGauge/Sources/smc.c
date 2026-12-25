#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

typedef struct {
    uint32_t key; struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command; uint32_t index; uint8_t bytes[32];
} Message;

static bool call(Message *in, Message *out) {
    static io_connect_t port; static bool tried;
    if (!tried) {
        tried = true;
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (service) { if (IOServiceOpen(service, mach_task_self(), 0, &port)) port = 0; IOObjectRelease(service); }
    }
    size_t size = sizeof *out;
    memset(out, 0, sizeof *out);
    return port && IOConnectCallStructMethod(port, 2, in, sizeof *in, out, &size) == kIOReturnSuccess && out->result == 0;
}

bool smc_read(uint32_t key, double *value) {
    Message in = { .key = key, .info.size = 4, .command = 5 }, out;
    if (!call(&in, &out)) return false;
    float v; memcpy(&v, out.bytes, 4);
    *value = v;
    return true;
}

bool smc_byte(uint32_t key, int *value) {
    Message in = { .key = key, .info.size = 1, .command = 5 }, out;
    if (!call(&in, &out)) return false;
    *value = out.bytes[0];
    return true;
}

static bool celsius(uint32_t key, double *v) { return smc_read(key, v) && *v > 5 && *v < 130; }

/// 以 Tp、Te 开头的是各核心旁边的传感器。
bool core_temperature(double *mean, double *hottest) {
    static uint32_t keys[64]; static int count = -1;
    if (count < 0) {
        count = 0;
        Message in = { .key = '#KEY', .info.size = 4, .command = 5 }, out;
        if (!call(&in, &out)) return false;
        uint32_t total = (uint32_t)out.bytes[0] << 24 | out.bytes[1] << 16 | out.bytes[2] << 8 | out.bytes[3];
        // 键按字母排序：二分找到 Te 的起点，不必问遍两千多个
        uint32_t low = 0, high = total;
        while (low < high) {
            uint32_t middle = (low + high) / 2;
            in = (Message){ .command = 8, .index = middle };
            if (!call(&in, &out)) break;
            if (out.key < 'Te00') low = middle + 1; else high = middle;
        }
        for (uint32_t i = low; i < total && count < 64; i++) {
            in = (Message){ .command = 8, .index = i };
            if (!call(&in, &out)) break;
            uint32_t key = out.key, kind = key >> 16;
            if (kind > 'Tp') break;
            if (kind != 'Te' && kind != 'Tp') continue;
            in = (Message){ .key = key, .command = 9 };
            double value;
            if (call(&in, &out) && out.info.type == 'flt ' && out.info.size == 4 && celsius(key, &value)) keys[count++] = key;
        }
    }
    double sum = 0, top = 0; int n = 0;
    for (int i = 0; i < count; i++) {
        double value;
        if (!celsius(keys[i], &value)) continue;
        sum += value; n++;
        if (value > top) top = value;
    }
    if (!n) return false;
    *mean = sum / n; *hottest = top;
    return true;
}
