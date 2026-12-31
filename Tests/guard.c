// Checks the Wi-Fi guard with pretended interfaces: no password, and the real Wi-Fi is not touched.
#include <net/if.h>
#include <net/route.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

static atomic_int up[4];
static int news[2];
static int index_of(const char *name) { return !strcmp(name, "awdl0") ? 1 : !strcmp(name, "llw0") ? 2 : 3; }
static void tell(int i) { struct if_msghdr m = {.ifm_msglen = sizeof m, .ifm_type = RTM_IFINFO, .ifm_index = (unsigned short)i, .ifm_flags = atomic_load(&up[i]) ? IFF_UP : 0}; (void)write(news[1], &m, sizeof m); }
static void turn(int i, int on) { atomic_store(&up[i], on); tell(i); usleep(50000); }
static int fake_socket(int domain, int type, int protocol) { (void)protocol; if (domain != AF_ROUTE) return socket(domain, type, 0); socketpair(AF_UNIX, SOCK_DGRAM, 0, news); return news[0]; }
static int fake_ioctl(int fd, unsigned long request, struct ifreq *r) {
    (void)fd; int i = index_of(r->ifr_name);
    if (request == SIOCGIFFLAGS) r->ifr_flags = atomic_load(&up[i]) ? IFF_UP : 0;
    else { atomic_store(&up[i], (r->ifr_flags & IFF_UP) != 0); tell(i); }
    return 0;
}
#define socket fake_socket
#define ioctl fake_ioctl
#define if_nametoindex(name) index_of(name)
#include "../Helper/wifi_guard.c"

static int failed = 0;
static void check(int ok, const char *what) { if (!ok) { failed++; printf("FAILED: %s\n", what); } }
static void state(int a, int l, int n, const char *what) { check(atomic_load(&up[1]) == a && atomic_load(&up[2]) == l && atomic_load(&up[3]) == n, what); }

int main(void) {
    char e[64];
    atomic_store(&up[1], 1); atomic_store(&up[2], 1);
    wifi_guard_start(e, sizeof e); usleep(50000); state(0, 0, 0, "AirDrop is off after the start");
    turn(3, 1); state(0, 0, 0, "a new Wi-Fi Aware is stopped at once"); check(wifi_guard_hits(2) == 1, "the stop is counted");
    turn(1, 1); state(0, 0, 0, "AirDrop is stopped again");
    wifi_guard_stop(e, sizeof e); state(1, 1, 0, "AirDrop is back, Wi-Fi Aware is not switched on");
    close(news[1]);

    atomic_store(&up[3], 1);
    wifi_guard_start(e, sizeof e); usleep(50000); state(0, 0, 1, "a working Wi-Fi Aware is left alone");
    turn(3, 1); state(0, 0, 1, "news about a working Wi-Fi Aware changes nothing");
    wifi_guard_start(e, sizeof e); usleep(50000); state(0, 0, 1, "a second start changes nothing");
    turn(3, 0); turn(3, 1); state(0, 0, 0, "after its own stop it does not start again");
    wifi_guard_stop(e, sizeof e); state(1, 1, 0, "AirDrop is back at the end");
    if (!failed) printf("Wi-Fi guard: 10 checks passed\n");
    return failed != 0;
}
