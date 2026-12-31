#ifndef wifi_guard_h
#define wifi_guard_h
#include <stddef.h>

/// Keeps AWDL, LLW and Wi-Fi Aware down until it is stopped. A Wi-Fi Aware that already works is left alone until macOS switches it off. Returns 0, or -1 with a message in `error`.
int wifi_guard_start(char *error, size_t size);
/// Stops watching and brings AWDL and LLW back.
int wifi_guard_stop(char *error, size_t size);
int wifi_guard_count(void);
const char *wifi_guard_name(int index);
int wifi_guard_hits(int index);
#endif
