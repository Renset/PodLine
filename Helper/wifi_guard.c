// macOS brings these interfaces up again whenever AirDrop, Handoff or the sound menu needs them.
// The guard listens to the routing socket and switches them off at once. The idea comes from linkq.
#include "wifi_guard.h"
#include <errno.h>
#include <net/if.h>
#include <net/route.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct { const char *name; int required; } Net;
// nan0 (Wi-Fi Aware) is normally down and is missing on some Macs: it is never brought up here, and trouble with it is not an error.
// It is only stopped at the moment it starts. If it is cut while it works, macOS believes that it is off, but the radio goes on leaving
// the channel twice a second until Wi-Fi is restarted. So a nan0 that already works is left alone until macOS switches it off.
static const Net nets[] = {{"awdl0", 1}, {"llw0", 1}, {"nan0", 0}};
enum { COUNT = sizeof nets / sizeof nets[0] };
static atomic_int hits[COUNT], spared[COUNT];
static pthread_mutex_t control = PTHREAD_MUTEX_INITIALIZER;
static pthread_t thread;
static int running = 0, stopper[2] = {-1, -1};

int wifi_guard_count(void) { return COUNT; }
const char *wifi_guard_name(int i) { return nets[i].name; }
int wifi_guard_hits(int i) { return atomic_load(&hits[i]); }

/// Returns 1 if the interface was changed, 0 if it already was in this state, -1 on failure.
static int set_up(int fd, const char *name, int up) {
    struct ifreq r; memset(&r, 0, sizeof r); strlcpy(r.ifr_name, name, sizeof r.ifr_name);
    if (ioctl(fd, SIOCGIFFLAGS, &r) < 0) return -1;
    short flags = up ? r.ifr_flags | IFF_UP : r.ifr_flags & ~IFF_UP;
    if (flags == r.ifr_flags) return 0;
    r.ifr_flags = flags;
    return ioctl(fd, SIOCSIFFLAGS, &r) < 0 ? -1 : 1;
}

static void spare_working(void) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    for (int i = 0; i < COUNT; i++) {
        struct ifreq r; memset(&r, 0, sizeof r); strlcpy(r.ifr_name, nets[i].name, sizeof r.ifr_name);
        atomic_store(&spared[i], !nets[i].required && ioctl(fd, SIOCGIFFLAGS, &r) == 0 && (r.ifr_flags & IFF_UP));
    }
    close(fd);
}

static int set_all(int up, char *error, size_t size) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0), result = 0;
    if (fd < 0) { snprintf(error, size, "socket: %s", strerror(errno)); return -1; }
    for (int i = 0; i < COUNT; i++) {
        if (!nets[i].required && (up || atomic_load(&spared[i]))) continue;
        if (set_up(fd, nets[i].name, up) < 0 && nets[i].required) { snprintf(error, size, "%s: %s", nets[i].name, strerror(errno)); result = -1; }
    }
    close(fd);
    return result;
}

static void *watch(void *context) {
    int route = (int)(long)context, fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct pollfd in[2] = {{route, POLLIN, 0}, {stopper[0], POLLIN, 0}};
    _Alignas(8) unsigned char buffer[2048];
    while (poll(in, 2, -1) >= 0 || errno == EINTR) {
        if (in[1].revents) break;
        if (!(in[0].revents & POLLIN)) continue;
        ssize_t n = read(route, buffer, sizeof buffer);
        struct if_msghdr *m = (struct if_msghdr *)buffer;
        if (n < (ssize_t)sizeof *m || m->ifm_type != RTM_IFINFO) continue;
        for (int i = 0; i < COUNT; i++) {
            if (if_nametoindex(nets[i].name) != m->ifm_index) continue;
            if (!(m->ifm_flags & IFF_UP)) atomic_store(&spared[i], 0);
            else if (!atomic_load(&spared[i]) && set_up(fd, nets[i].name, 0) > 0) atomic_fetch_add(&hits[i], 1);
        }
    }
    close(route); close(fd);
    return NULL;
}

int wifi_guard_start(char *error, size_t size) {
    pthread_mutex_lock(&control);
    int result = 0;
    if (!running) {
        int route = socket(AF_ROUTE, SOCK_RAW, 0);
        for (int i = 0; i < COUNT; i++) atomic_store(&hits[i], 0);
        spare_working();
        if (route < 0 || pipe(stopper) < 0) { snprintf(error, size, "watcher: %s", strerror(errno)); if (route >= 0) close(route); result = -1; }
        else if (pthread_create(&thread, NULL, watch, (void *)(long)route)) { snprintf(error, size, "watcher did not start"); close(route); close(stopper[0]); close(stopper[1]); result = -1; }
        else running = 1;
    }
    if (!result) result = set_all(0, error, size);
    pthread_mutex_unlock(&control);
    if (result) { char ignored[8]; wifi_guard_stop(ignored, sizeof ignored); }
    return result;
}

int wifi_guard_stop(char *error, size_t size) {
    pthread_mutex_lock(&control);
    int was = running, result = 0;
    if (running) {
        (void)write(stopper[1], "x", 1); pthread_join(thread, NULL);
        close(stopper[0]); close(stopper[1]); running = 0;
    }
    if (was) result = set_all(1, error, size);
    pthread_mutex_unlock(&control);
    return result;
}
