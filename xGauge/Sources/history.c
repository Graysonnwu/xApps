#include "history.h"
#include <string.h>

static uint8_t scaled(double v) { return v <= 0 ? 0 : v >= 1 ? 250 : (uint8_t)(v * 250 + 0.5); }

static void push(Tick *points, int *used, int capacity, Tick p) {
    if (*used == capacity) { memmove(points, points + 1, (capacity - 1) * sizeof *points); (*used)--; }
    points[(*used)++] = p;
}

static void push_fine(History *h, const double v[3], int level) {
    push(h->fine, &h->fineUsed, FineCount, (Tick){ scaled(v[0]), scaled(v[1]), scaled(v[2]), level });
    for (int i = 0; i < 3; i++) h->sums[i] += v[i];
    if (level > h->worst) h->worst = level;
    if (++h->pending < CoarseEvery) return;
    push(h->coarse, &h->coarseUsed, CoarseCount, (Tick){ scaled(h->sums[0] / h->pending), scaled(h->sums[1] / h->pending), scaled(h->sums[2] / h->pending), h->worst });
    h->pending = 0; h->worst = 0;
    memset(h->sums, 0, sizeof h->sums);
}

void history_add(History *h, double user, double system, double memory, int level, double now) {
    double gap = h->last ? now - h->last : FineSeconds;
    if (h->last && gap > 20) {                       // 睡过一觉之后，前后两段接在一起会误导
        int coarse = gap > 600 ? 0 : h->coarseUsed;
        h->fineUsed = h->pending = h->worst = h->seen = h->seenLevel = 0;
        memset(h->sums, 0, sizeof h->sums); memset(h->seenSums, 0, sizeof h->seenSums);
        h->coarseUsed = coarse;
        h->slot = now - FineSeconds;
    } else if (!h->last) h->slot = now - FineSeconds;
    h->last = now;
    h->seenSums[0] += user; h->seenSums[1] += system; h->seenSums[2] += memory; h->seen++;
    if (level > h->seenLevel) h->seenLevel = level;
    // 每一点固定代表 2 秒：采样更密就取平均，更疏就补齐
    int slots = (int)((now - h->slot) / FineSeconds + 0.25);
    if (slots < 1) return;
    double mean[3] = { h->seenSums[0] / h->seen, h->seenSums[1] / h->seen, h->seenSums[2] / h->seen };
    for (int i = 0; i < slots; i++) push_fine(h, mean, h->seenLevel);
    h->slot += slots * FineSeconds;
    h->seen = h->seenLevel = 0; memset(h->seenSums, 0, sizeof h->seenSums);
}

void history_hex(const Tick *points, int used, char *out) {
    static const char digits[] = "0123456789abcdef";
    const uint8_t *bytes = (const uint8_t *)points;
    for (int i = 0; i < used * 4; i++) { *out++ = digits[bytes[i] >> 4]; *out++ = digits[bytes[i] & 15]; }
    *out = 0;
}

bool alarm_step(Alarm *a, int level, double now) {
    double gap = a->previous ? now - a->previous : 0;
    a->previous = now;
    if (gap > 20) { a->tightSince = 0; a->calmSince = 0; }                   // 睡了一觉，之前的观察不算数
    if (gap > 600) a->announced = 0;
    // 缓和满一分钟才降级，免得在边缘反复提醒；降了之后再恶化会重新提醒
    if (level >= a->announced) a->calmSince = 0;
    else if (!a->calmSince) a->calmSince = now;
    else if (now - a->calmSince >= 60) { a->announced = level < 2 ? 0 : level; a->calmSince = 0; }
    if (level < 2) { a->tightSince = 0; return false; }
    if (!a->tightSince) a->tightSince = now;
    if (now - a->tightSince < 1.8 || level <= a->announced) return false;          // 一闪而过的、已经说过的不提醒
    if (!a->announced && level < 4 && a->last && now - a->last < 600) return false;       // “偏紧”十分钟内只说一次，“告急”总要说
    a->announced = level;
    a->last = now;
    return true;
}
