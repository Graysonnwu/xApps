#include "walk.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>

int list_folder(const char *path, void *context, void (*each)(const Entry *, void *)) {
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return errno;
    struct attrlist want = { .bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID | ATTR_CMN_ERROR, .dirattr = ATTR_DIR_MOUNTSTATUS, .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE };
    enum { SIZE = 128 << 10 };
    char *buffer = malloc(SIZE); int n, code = 0;
    if (!buffer) { close(fd); return ENOMEM; }
    while ((n = getattrlistbulk(fd, &want, buffer, SIZE, 0)) > 0) {
        char *p = buffer;
        for (int i = 0; i < n; i++) {
            char *q = p; uint32_t length; memcpy(&length, q, 4); q += 4;
            attribute_set_t got; memcpy(&got, q, sizeof got); q += sizeof got;
            Entry e = { 0 }; uint32_t error = 0;
            if (got.commonattr & ATTR_CMN_ERROR) { memcpy(&error, q, 4); q += 4; }
            if (got.commonattr & ATTR_CMN_NAME) { attrreference_t r; memcpy(&r, q, sizeof r); e.name = q + r.attr_dataoffset; q += sizeof r; }
            if (got.commonattr & ATTR_CMN_OBJTYPE) { fsobj_type_t t; memcpy(&t, q, sizeof t); q += sizeof t; e.dir = t == VDIR; e.link = t == VLNK; }
            if (got.commonattr & ATTR_CMN_MODTIME) { struct timespec t; memcpy(&t, q, sizeof t); q += sizeof t; e.changed = t.tv_sec; }
            if (got.commonattr & ATTR_CMN_FILEID) { memcpy(&e.id, q, 8); q += 8; }
            if (got.dirattr & ATTR_DIR_MOUNTSTATUS) { uint32_t m; memcpy(&m, q, 4); q += 4; e.mount = m & (DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER); }
            if (got.fileattr & ATTR_FILE_LINKCOUNT) { memcpy(&e.links, q, 4); q += 4; }
            if (got.fileattr & ATTR_FILE_ALLOCSIZE) { off_t s; memcpy(&s, q, 8); q += 8; e.bytes = s > 0 ? (uint64_t)s : 0; }
            if (e.name && !error) each(&e, context);
            p += length;
        }
    }
    if (n < 0) code = errno;
    free(buffer); close(fd);
    return code;
}

uint64_t volume_used(const char *path) {
    struct attrlist want = { .bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_SPACEUSED };
    struct __attribute__((packed)) { uint32_t length; uint64_t used; } got = { 0 };
    return getattrlist(path, &want, &got, sizeof got, 0) == 0 ? got.used : 0;
}

static int open_plain(const char *path) { return open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC); }
bool plain_folder(const char *path) { int fd = open_plain(path); if (fd < 0) return false; close(fd); return true; }

static void wipe(int fd, dev_t dev, time_t older, int depth, uint64_t *freed, int *failed) {
    struct stat me; if (depth > 150 || fstat(fd, &me)) { ++*failed; return; }          // 每层占一个打开的文件，一个程序默认只有 256 个
    // 先把名字记全再删，边列边删会漏
    int copy = fcntl(fd, F_DUPFD_CLOEXEC, 0); DIR *d = copy < 0 ? NULL : fdopendir(copy); if (!d) { if (copy >= 0) close(copy); ++*failed; return; }
    char **names = NULL; size_t n = 0, room = 0;
    for (struct dirent *e; (e = readdir(d));) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        if (n == room) { char **more = realloc(names, (room = room ? room * 2 : 64) * sizeof *names); if (!more) break; names = more; }
        if (!(names[n] = strdup(e->d_name))) break;
        n++;
    }
    closedir(d);
    for (size_t i = 0; i < n; i++) {
        struct stat s; const char *name = names[i];
        if (fstatat(fd, name, &s, AT_SYMLINK_NOFOLLOW)) { if (errno != ENOENT) ++*failed; continue; }
        bool dir = S_ISDIR(s.st_mode);
        if (dir) {
            if (s.st_dev != dev) { ++*failed; continue; }
            int child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (child < 0 && errno == EACCES && !older && !fchmodat(fd, name, (s.st_mode & 07777) | S_IRWXU, AT_SYMLINK_NOFOLLOW)) child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (child < 0) { ++*failed; continue; }
            struct stat c; bool same = !fstat(child, &c) && c.st_dev == dev;          // 挂载点打开后才看得出是别的盘
            if (same && !older && (c.st_mode & S_IRWXU) != S_IRWXU) fchmod(child, (c.st_mode & 07777) | S_IRWXU);          // Go 的模块缓存是只读的
            if (same) wipe(child, dev, older, depth + 1, freed, failed); else ++*failed;
            close(child);
            if (!same || older) continue;
        } else if (older && (!S_ISREG(s.st_mode) || s.st_mtimespec.tv_sec >= older)) continue;
        int flag = dir ? AT_REMOVEDIR : 0, bad = unlinkat(fd, name, flag);
        if (bad && errno == EACCES && !older && !depth && !fchmod(fd, (me.st_mode & 07777) | S_IRWXU)) bad = unlinkat(fd, name, flag);
        if (bad) { if (!(dir && errno == ENOTEMPTY) && errno != ENOENT) ++*failed; } else if (!dir && s.st_nlink == 1) *freed += (uint64_t)s.st_blocks * 512;
    }
    for (size_t i = 0; i < n; i++) free(names[i]);
    free(names);
}
int empty_folder(const char *path, time_t older, uint64_t *freed, int *failed) {
    int fd = open_plain(path); struct stat s;
    if (fd < 0) return errno;
    if (!fstat(fd, &s)) {
        wipe(fd, s.st_dev, older, 0, freed, failed);
        struct stat now; if (!fstat(fd, &now) && now.st_mode != s.st_mode) fchmod(fd, s.st_mode & 07777);          // 这个文件夹要留着，权限还原
    }
    close(fd); return 0;
}

bool folder_in_use(const char *path) {
    char real[PATH_MAX]; if (!realpath(path, real)) return errno != ENOENT;          // 弄不清就当有人在用
    size_t n = strlen(real); bool found = false;
    int count = proc_listallpids(NULL, 0); if (count <= 0) return true;
    pid_t *pids = calloc((size_t)count + 64, sizeof *pids); if (!pids) return true;
    count = proc_listallpids(pids, (count + 64) * (int)sizeof *pids); if (count <= 0) { free(pids); return true; }
    for (int i = 0; i < count && !found; i++) {
        struct proc_vnodepathinfo where;
        if (proc_pidinfo(pids[i], PROC_PIDVNODEPATHINFO, 0, &where, sizeof where) == sizeof where && !strncmp(where.pvi_cdir.vip_path, real, n) && (where.pvi_cdir.vip_path[n] == '/' || !where.pvi_cdir.vip_path[n])) { found = true; break; }
        char exe[PROC_PIDPATHINFO_MAXSIZE]; int m = proc_pidpath(pids[i], exe, sizeof exe);
        if (m > (int)n && !strncmp(exe, real, n) && exe[n] == '/') { found = true; break; }
        int size = proc_pidinfo(pids[i], PROC_PIDLISTFDS, 0, NULL, 0); if (size <= 0) continue;
        size += 64 * (int)sizeof(struct proc_fdinfo);
        struct proc_fdinfo *fds = malloc((size_t)size); if (!fds) continue;
        size = proc_pidinfo(pids[i], PROC_PIDLISTFDS, 0, fds, size);
        for (int k = 0; k < size / (int)sizeof *fds && !found; k++) {
            if (fds[k].proc_fdtype != PROX_FDTYPE_VNODE) continue;
            struct vnode_fdinfowithpath v;
            if (proc_pidfdinfo(pids[i], fds[k].proc_fd, PROC_PIDFDVNODEPATHINFO, &v, sizeof v) == sizeof v && !strncmp(v.pvip.vip_path, real, n) && (v.pvip.vip_path[n] == '/' || !v.pvip.vip_path[n])) found = true;
        }
        free(fds);
    }
    free(pids);
    return found;
}
