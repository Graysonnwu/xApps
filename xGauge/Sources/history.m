#include "history.h"
#include <string.h>

static void push(Tick *points, int *used, int capacity, Tick p) {
    if (*used == capacity) { memmove(points, points + 1, (capacity - 1) * sizeof *points); (*used)--; }
    points[(*used)++] = p;
}

static void pile_add(Pile *p, const double v[SeriesCount]) {
    for (int i = 0; i < SeriesCount; i++) {
        if (isnan(v[i])) continue;
        p->sum[i] = i == SeriesLevel ? fmax(p->sum[i], v[i]) : p->sum[i] + v[i];         // 内存压力取最严重的，其余取平均
        p->count[i]++;
    }
}

static void pile_take(Pile *p, double out[SeriesCount]) {
    for (int i = 0; i < SeriesCount; i++) out[i] = !p->count[i] ? NAN : i == SeriesLevel ? p->sum[i] : p->sum[i] / p->count[i];
    *p = (Pile){0};
}

static Tick packed(const double v[SeriesCount]) {
    Tick t;
    for (int i = 0; i < SeriesCount; i++) t.v[i] = (_Float16)(isnan(v[i]) ? NAN : fmax(0, fmin(60000, v[i])));
    return t;
}

void history_add(History *h, const double v[SeriesCount], double now) {
    double gap = h->last ? now - h->last : FineSeconds;
    if (h->last && gap > 20) {                       // 睡过一觉之后，前后两段接在一起会误导
        if (gap > 600) h->coarseUsed = 0;
        h->fineUsed = h->pending = 0;
        h->thick = h->thin = (Pile){0};
        h->slot = now - FineSeconds;
    } else if (!h->last) h->slot = now - FineSeconds;
    h->last = now;
    pile_add(&h->thin, v);
    // 每一点固定代表 2 秒：采样更密就取平均，更疏就补齐
    int slots = (int)((now - h->slot) / FineSeconds + 0.25);
    if (slots < 1) return;
    double mean[SeriesCount];
    pile_take(&h->thin, mean);
    for (int i = 0; i < slots; i++) {
        push(h->fine, &h->fineUsed, FineCount, packed(mean));
        pile_add(&h->thick, mean);
        if (++h->pending < CoarseEvery) continue;
        double wide[SeriesCount];
        pile_take(&h->thick, wide);
        push(h->coarse, &h->coarseUsed, CoarseCount, packed(wide));
        h->pending = 0;
    }
    h->slot += slots * FineSeconds;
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
