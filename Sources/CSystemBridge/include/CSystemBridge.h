#ifndef CSYSTEMBRIDGE_H
#define CSYSTEMBRIDGE_H

#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>
#include <CoreFoundation/CoreFoundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t pid;
    int32_t family;          // AF_INET (2) or AF_INET6 (30)
    int32_t proto;           // IPPROTO_TCP (6) or IPPROTO_UDP (17)
    int32_t tcp_state;       // TSI_S_ESTABLISHED (4), TSI_S_LISTEN (1), etc. (-1 for UDP)
    uint16_t local_port;
    uint16_t remote_port;
    char local_ip[64];
    char remote_ip[64];
} TailIMESocketInfo;

/// Checks if a Mach bootstrap service is currently registered (used for TextInputSwitcher on macOS 26+).
bool tailime_mach_service_exists(const char *service_name);

/// Lists open IPv4/IPv6 TCP & UDP sockets for a given PID. Returns count written (up to max_count).
int32_t tailime_list_pid_sockets(pid_t pid, TailIMESocketInfo *out_list, int32_t max_count);

/// Lists PIDs whose executable path contains the given case-insensitive substring (e.g., "RustDesk.app").
int32_t tailime_find_pids_matching_path(const char *path_substring, pid_t *out_pids, int32_t max_count);

/// Returns process executable basename or path into out_buf. Returns true on success.
bool tailime_pid_path(pid_t pid, char *out_buf, int32_t buf_size);

/// Returns command-line arguments joined by spaces (up to buf_size) via KERN_PROCARGS2. Returns true on success.
bool tailime_pid_cmdline(pid_t pid, char *out_buf, int32_t buf_size);

/// Resolves an interface index (e.g. from IP_RECVIF / IPV6_PKTINFO) to its interface name (e.g. "utun4", "lo0").
bool tailime_ifindex_to_name(uint32_t ifindex, char *out_buf, int32_t buf_size);

/// Checks if the interface name for a given IPv4/IPv6 address is a utun or loopback interface.
bool tailime_interface_name_for_ip(const char *ip_str, char *out_ifname, int32_t buf_size);

/// Reads the PID currently holding Secure Input via IORegistry (kCGSSessionSecureInputPID), or 0 if none.
int32_t tailime_secure_input_pid(void);

/// Enables RFC 3542 IPV6_RECVPKTINFO on a UDP IPv6 socket. Returns true on success.
bool tailime_enable_ipv6_pktinfo(int32_t fd);

/// Returns RFC 3542 IPV6_PKTINFO cmsg_type constant on macOS.
int32_t tailime_ipv6_pktinfo_cmsg_type(void);

// MARK: - CoreGraphics Virtual Display Bridge (runtime-resolved private SPI)

typedef struct {
    uint32_t width;
    uint32_t height;
    double refresh_rate;
} MacSuiteVirtualDisplayModeSpec;

typedef struct {
    const char *name;
    uint32_t vendor_id;
    uint32_t product_id;
    uint32_t serial_number;
    uint32_t max_pixels_wide;
    uint32_t max_pixels_high;
    double width_mm;
    double height_mm;
    bool hi_dpi;
    uint32_t rotation;
    const MacSuiteVirtualDisplayModeSpec *modes;
    int32_t mode_count;
} MacSuiteVirtualDisplayConfig;

typedef void *MacSuiteVirtualDisplayRef;
typedef void (*MacSuiteVirtualDisplayTerminationCallback)(uint64_t token, uint32_t display_id);

/// Returns true if private CoreGraphics CGVirtualDisplay classes and required selectors exist at runtime.
bool macsuite_virtual_display_is_supported(void);

/// Creates and applies settings to a virtual display. Returns an opaque retained handle on success,
/// writing the assigned CGDirectDisplayID to *out_display_id. Returns NULL on failure.
/// Threading contract: all operations on a returned handle (`apply_settings`, `get_id`, `destroy`)
/// must be serialized by the caller (e.g., main thread). `termination_cb` may be invoked on an
/// internal dispatch queue and may still fire once if already in flight when `destroy` is called;
/// callers must validate `termination_token` after hopping to their serialized queue.
MacSuiteVirtualDisplayRef macsuite_virtual_display_create(
    const MacSuiteVirtualDisplayConfig *config,
    MacSuiteVirtualDisplayTerminationCallback termination_cb,
    uint64_t termination_token,
    uint32_t *out_display_id);

/// Updates HiDPI, rotation, and mode list on an active virtual display handle.
bool macsuite_virtual_display_apply_settings(
    MacSuiteVirtualDisplayRef ref,
    bool hi_dpi,
    uint32_t rotation,
    const MacSuiteVirtualDisplayModeSpec *modes,
    int32_t mode_count);

/// Returns the CGDirectDisplayID for an active handle, or 0 if invalid.
uint32_t macsuite_virtual_display_get_id(MacSuiteVirtualDisplayRef ref);

/// Safely invalidates and destroys a virtual display handle (safe on NULL).
void macsuite_virtual_display_destroy(MacSuiteVirtualDisplayRef ref);

// MARK: - Secure Memory Wipe & PTY Subprocess Password Runner

/// Securely zeroes memory using memset_s so the compiler cannot optimize it away.
void macsuite_wipe_memory(void *ptr, size_t len);

typedef struct {
    int32_t exit_code;
    bool timed_out;
    bool cancelled;
    bool truncated;
    bool wrong_password_detected;
    int32_t passwords_sent;
    int32_t output_len;
} MacSuitePTYRunResult;

/// Runs an executable inside an isolated PTY/process-group so interactive tools (`zip -e`,
/// `unzip`, `7zz`) receive passwords over `/dev/tty` instead of process argv/env.
/// - `argv` must be NULL-terminated with `argv[0]` set to executable name/path.
/// - `working_dir` may be NULL.
/// - `password_bytes` / `password_len`: raw UTF-8 password bytes (never copied to argv/env).
/// - `max_password_prompts`: max times to answer a "password" prompt (e.g. 2 for zip -e, 1 for unzip).
/// - `cancel_flag`: optional atomic/volatile int32 pointer; non-zero cancels and kills `-pgid`.
/// - `out_buf` / `out_cap`: bounded output buffer (NUL-terminated).
MacSuitePTYRunResult macsuite_pty_run_with_password(
    const char *executable,
    char *const argv[],
    const char *working_dir,
    const uint8_t *password_bytes,
    size_t password_len,
    int32_t max_password_prompts,
    int32_t timeout_ms,
    volatile int32_t *cancel_flag,
    char *out_buf,
    int32_t out_cap);

#ifdef __cplusplus
}
#endif

#endif /* CSYSTEMBRIDGE_H */
