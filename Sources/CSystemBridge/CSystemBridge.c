#define __APPLE_USE_RFC_3542 1
#define __STDC_WANT_LIB_EXT1__ 1
#include "CSystemBridge.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <libproc.h>
#include <mach/mach.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <servers/bootstrap.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/proc_info.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <util.h>
#include <IOKit/IOKitLib.h>

static bool contains_case_insensitive(const char *haystack, const char *needle) {
    if (!haystack || !needle || !*needle) return false;
    size_t nlen = strlen(needle);
    for (const char *p = haystack; *p; p++) {
        size_t i = 0;
        while (i < nlen && p[i] && tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nlen) return true;
    }
    return false;
}

bool tailime_mach_service_exists(const char *service_name) {
    if (!service_name || !*service_name) return false;
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = bootstrap_look_up(bootstrap_port, service_name, &port);
    if (kr != KERN_SUCCESS) return false;
    mach_port_deallocate(mach_task_self(), port);
    return true;
}

static bool format_socket_ip(
    int family,
    uint8_t vflag,
    const struct in_addr *addr4,
    const struct in6_addr *addr6,
    char *out_buf,
    size_t out_size,
    bool *out_is_v4
) {
    if (!out_buf || out_size == 0) return false;
    out_buf[0] = '\0';

    bool vflag_v4_only = ((vflag & INI_IPV4) != 0) && ((vflag & INI_IPV6) == 0);
    if (family == AF_INET || vflag_v4_only) {
        if (out_is_v4) *out_is_v4 = true;
        return inet_ntop(AF_INET, addr4, out_buf, (socklen_t)out_size) != NULL;
    }

    if (addr6 != NULL) {
        // Unwrap IPv4-mapped (::ffff:a.b.c.d) and non-loopback/non-zero IPv4-compatible (::a.b.c.d) dual-stack addresses.
        bool is_v4_mapped = IN6_IS_ADDR_V4MAPPED(addr6);
        bool is_v4_compat = IN6_IS_ADDR_V4COMPAT(addr6);
        if (is_v4_mapped || is_v4_compat) {
            struct in_addr v4;
            memcpy(&v4, &addr6->s6_addr[12], sizeof(v4));
            uint32_t host_v4 = ntohl(v4.s_addr);
            if (is_v4_mapped || (host_v4 != 0 && host_v4 != 1)) {
                if (out_is_v4) *out_is_v4 = true;
                return inet_ntop(AF_INET, &v4, out_buf, (socklen_t)out_size) != NULL;
            }
        }
        if (out_is_v4) *out_is_v4 = false;
        return inet_ntop(AF_INET6, addr6, out_buf, (socklen_t)out_size) != NULL;
    }

    return false;
}

int32_t tailime_list_pid_sockets(pid_t pid, TailIMESocketInfo *out_list, int32_t max_count) {
    if (pid <= 0 || !out_list || max_count <= 0) return 0;

    int buf_size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (buf_size <= 0) return 0;

    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)buf_size);
    if (!fds) return 0;

    int filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, buf_size);
    if (filled <= 0) {
        free(fds);
        return 0;
    }

    int fd_count = filled / (int)sizeof(struct proc_fdinfo);
    int32_t written = 0;

    for (int i = 0; i < fd_count && written < max_count; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) continue;

        struct socket_fdinfo si;
        int sz = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, (int)sizeof(si));
        if (sz != (int)sizeof(si)) continue;

        int family = si.psi.soi_family;
        if (family != AF_INET && family != AF_INET6) continue;

        int kind = si.psi.soi_kind;
        if (kind != SOCKINFO_TCP && kind != SOCKINFO_IN) continue;

        int proto = si.psi.soi_protocol;
        if (proto != IPPROTO_TCP && proto != IPPROTO_UDP) continue;

        struct in_sockinfo *insi = (kind == SOCKINFO_TCP)
            ? &si.psi.soi_proto.pri_tcp.tcpsi_ini
            : &si.psi.soi_proto.pri_in;

        TailIMESocketInfo entry;
        memset(&entry, 0, sizeof(entry));
        entry.pid = pid;
        entry.family = family;
        entry.proto = proto;
        entry.tcp_state = (kind == SOCKINFO_TCP) ? si.psi.soi_proto.pri_tcp.tcpsi_state : -1;
        entry.local_port = ntohs((uint16_t)insi->insi_lport);
        entry.remote_port = ntohs((uint16_t)insi->insi_fport);

        bool local_v4 = false;
        bool remote_v4 = false;
        (void)format_socket_ip(
            family,
            insi->insi_vflag,
            &insi->insi_laddr.ina_46.i46a_addr4,
            &insi->insi_laddr.ina_6,
            entry.local_ip,
            sizeof(entry.local_ip),
            &local_v4
        );
        (void)format_socket_ip(
            family,
            insi->insi_vflag,
            &insi->insi_faddr.ina_46.i46a_addr4,
            &insi->insi_faddr.ina_6,
            entry.remote_ip,
            sizeof(entry.remote_ip),
            &remote_v4
        );
        if (local_v4 && remote_v4) {
            entry.family = AF_INET;
        }

        if (entry.remote_ip[0] == '\0') continue;
        out_list[written++] = entry;
    }

    free(fds);
    return written;
}

int32_t tailime_find_pids_matching_path(const char *path_substring, pid_t *out_pids, int32_t max_count) {
    if (!path_substring || !*path_substring || !out_pids || max_count <= 0) return 0;

    // Note: proc_listallpids() returns the NUMBER OF PIDS (not bytes), while its buffer size parameter is in bytes.
    int est_count = proc_listallpids(NULL, 0);
    if (est_count <= 0) return 0;

    int capacity = est_count + 128;
    pid_t *pids = (pid_t *)calloc((size_t)capacity, sizeof(pid_t));
    if (!pids) return 0;

    int actual_count = proc_listallpids(pids, capacity * (int)sizeof(pid_t));
    if (actual_count <= 0) {
        free(pids);
        return 0;
    }
    if (actual_count > capacity) {
        actual_count = capacity;
    }

    int32_t matched = 0;
    char pathbuf[PROC_PIDPATHINFO_MAXSIZE];
    for (int i = 0; i < actual_count && matched < max_count; i++) {
        pid_t p = pids[i];
        if (p <= 0) continue;
        if (proc_pidpath(p, pathbuf, sizeof(pathbuf)) > 0) {
            if (contains_case_insensitive(pathbuf, path_substring)) {
                out_pids[matched++] = p;
            }
        }
    }

    free(pids);
    return matched;
}

bool tailime_pid_path(pid_t pid, char *out_buf, int32_t buf_size) {
    if (pid <= 0 || !out_buf || buf_size <= 1) return false;
    int ret = proc_pidpath(pid, out_buf, (uint32_t)buf_size);
    return ret > 0;
}

bool tailime_pid_cmdline(pid_t pid, char *out_buf, int32_t buf_size) {
    if (pid <= 0 || !out_buf || buf_size <= 1) return false;
    out_buf[0] = '\0';

    int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size < sizeof(int)) return false;

    char *buf = (char *)malloc(size);
    if (!buf) return false;

    if (sysctl(mib, 3, buf, &size, NULL, 0) != 0) {
        free(buf);
        return false;
    }

    int argc = 0;
    memcpy(&argc, buf, sizeof(int));
    if (argc <= 0 || argc > 128) {
        free(buf);
        return false;
    }

    char *cursor = buf + sizeof(int);
    char *end = buf + size;

    // Skip exec_path and trailing NUL padding
    while (cursor < end && *cursor != '\0') cursor++;
    while (cursor < end && *cursor == '\0') cursor++;

    int32_t written = 0;
    for (int i = 0; i < argc && cursor < end; i++) {
        size_t len = strnlen(cursor, (size_t)(end - cursor));
        if (i > 0 && written + 1 < buf_size) {
            out_buf[written++] = ' ';
        }
        int32_t remain = buf_size - 1 - written;
        if (remain <= 0) break;
        size_t copy_len = len < (size_t)remain ? len : (size_t)remain;
        memcpy(out_buf + written, cursor, copy_len);
        written += (int32_t)copy_len;
        cursor += len + 1;
    }
    out_buf[written] = '\0';
    free(buf);
    return written > 0;
}

bool tailime_ifindex_to_name(uint32_t ifindex, char *out_buf, int32_t buf_size) {
    if (ifindex == 0 || !out_buf || buf_size < IF_NAMESIZE) return false;
    char tmp[IF_NAMESIZE];
    if (!if_indextoname(ifindex, tmp)) return false;
    strncpy(out_buf, tmp, (size_t)(buf_size - 1));
    out_buf[buf_size - 1] = '\0';
    return true;
}

bool tailime_interface_name_for_ip(const char *ip_str, char *out_ifname, int32_t buf_size) {
    if (!ip_str || !out_ifname || buf_size <= 1) return false;
    struct ifaddrs *ifaddr = NULL;
    if (getifaddrs(&ifaddr) != 0) return false;

    bool found = false;
    char addr_buf[INET6_ADDRSTRLEN];

    for (struct ifaddrs *ifa = ifaddr; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || !ifa->ifa_name) continue;
        int fam = ifa->ifa_addr->sa_family;
        if (fam == AF_INET) {
            struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
            if (inet_ntop(AF_INET, &sin->sin_addr, addr_buf, sizeof(addr_buf)) &&
                strcmp(addr_buf, ip_str) == 0) {
                strncpy(out_ifname, ifa->ifa_name, (size_t)(buf_size - 1));
                out_ifname[buf_size - 1] = '\0';
                found = true;
                break;
            }
        } else if (fam == AF_INET6) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)ifa->ifa_addr;
            if (inet_ntop(AF_INET6, &sin6->sin6_addr, addr_buf, sizeof(addr_buf)) &&
                strcasecmp(addr_buf, ip_str) == 0) {
                strncpy(out_ifname, ifa->ifa_name, (size_t)(buf_size - 1));
                out_ifname[buf_size - 1] = '\0';
                found = true;
                break;
            }
        }
    }

    freeifaddrs(ifaddr);
    return found;
}

int32_t tailime_secure_input_pid(void) {
    io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
    if (root == IO_OBJECT_NULL) return 0;

    CFTypeRef prop = IORegistryEntryCreateCFProperty(
        root,
        CFSTR("IOConsoleUsers"),
        kCFAllocatorDefault,
        0
    );
    IOObjectRelease(root);
    if (!prop) return 0;

    int32_t result_pid = 0;
    if (CFGetTypeID(prop) == CFArrayGetTypeID()) {
        CFArrayRef users = (CFArrayRef)prop;
        CFIndex count = CFArrayGetCount(users);
        for (CFIndex i = 0; i < count; i++) {
            CFTypeRef item = CFArrayGetValueAtIndex(users, i);
            if (!item || CFGetTypeID(item) != CFDictionaryGetTypeID()) continue;
            CFDictionaryRef dict = (CFDictionaryRef)item;
            CFTypeRef pidVal = CFDictionaryGetValue(dict, CFSTR("kCGSSessionSecureInputPID"));
            if (pidVal && CFGetTypeID(pidVal) == CFNumberGetTypeID()) {
                int32_t pid = 0;
                if (CFNumberGetValue((CFNumberRef)pidVal, kCFNumberSInt32Type, &pid) && pid > 0) {
                    result_pid = pid;
                    break;
                }
            }
        }
    }
    CFRelease(prop);
    return result_pid;
}

bool tailime_enable_ipv6_pktinfo(int32_t fd) {
    int one = 1;
    return setsockopt(fd, IPPROTO_IPV6, IPV6_RECVPKTINFO, &one, (socklen_t)sizeof(one)) == 0;
}

int32_t tailime_ipv6_pktinfo_cmsg_type(void) {
    return IPV6_PKTINFO;
}

void macsuite_wipe_memory(void *ptr, size_t len) {
    if (!ptr || len == 0) return;
    memset_s(ptr, len, 0, len);
}

static int64_t ms_monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

static void ms_write_all_fd(int fd, const uint8_t *data, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = write(fd, data + sent, len - sent);
        if (n > 0) {
            sent += (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
}

static void ms_terminate_pgroup(pid_t pid) {
    if (pid <= 1) return;
    kill(-pid, SIGTERM);
    kill(pid, SIGTERM);
    int64_t deadline = ms_monotonic_ms() + 250;
    int status = 0;
    while (ms_monotonic_ms() < deadline) {
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD)) return;
        struct timespec req = {0, 20 * 1000 * 1000};
        nanosleep(&req, NULL);
    }
    kill(-pid, SIGKILL);
    kill(pid, SIGKILL);
}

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
    int32_t out_cap) {
    MacSuitePTYRunResult res;
    memset(&res, 0, sizeof(res));
    res.exit_code = -1;
    if (out_buf && out_cap > 0) out_buf[0] = '\0';
    if (!executable || !argv || !argv[0]) return res;

    int master_fd = -1;
    int slave_fd = -1;
    if (openpty(&master_fd, &slave_fd, NULL, NULL, NULL) != 0) {
        return res;
    }

    // Disable local echo on PTY so password bytes are never echoed into output buffer.
    struct termios tio;
    if (tcgetattr(slave_fd, &tio) == 0) {
        tio.c_lflag &= ~(tcflag_t)(ECHO | ECHOE | ECHOK | ECHONL);
        tcsetattr(slave_fd, TCSANOW, &tio);
    }

    fcntl(master_fd, F_SETFD, FD_CLOEXEC);
    fcntl(slave_fd, F_SETFD, FD_CLOEXEC);

    pid_t pid = fork();
    if (pid < 0) {
        close(master_fd);
        close(slave_fd);
        return res;
    }

    if (pid == 0) {
        close(master_fd);
        setsid();
        ioctl(slave_fd, TIOCSCTTY, 0);
        dup2(slave_fd, STDIN_FILENO);
        dup2(slave_fd, STDOUT_FILENO);
        dup2(slave_fd, STDERR_FILENO);
        if (slave_fd > STDERR_FILENO) close(slave_fd);
        // Close any inherited fds above stderr.
        int max_fd = (int)sysconf(_SC_OPEN_MAX);
        if (max_fd < 0 || max_fd > 4096) max_fd = 4096;
        for (int fd = 3; fd < max_fd; fd++) {
            close(fd);
        }
        if (working_dir && working_dir[0] != '\0') {
            if (chdir(working_dir) != 0) {
                _exit(126);
            }
        }
        execv(executable, argv);
        _exit(127);
    }

    close(slave_fd);
    int flags = fcntl(master_fd, F_GETFL, 0);
    if (flags >= 0) fcntl(master_fd, F_SETFL, flags | O_NONBLOCK);

    int64_t start_ms = ms_monotonic_ms();
    int64_t deadline_ms = (timeout_ms > 0) ? (start_ms + (int64_t)timeout_ms) : 0;
    int32_t out_used = 0;
    int32_t max_writable = (out_buf && out_cap > 1) ? (out_cap - 1) : 0;
    char prompt_tail[256];
    size_t tail_len = 0;
    prompt_tail[0] = '\0';
    bool exited = false;
    bool pty_eof = false;
    int wait_status = 0;
    int64_t last_pw_ms = 0;

    while (true) {
        if (cancel_flag && *cancel_flag != 0) {
            res.cancelled = true;
            ms_terminate_pgroup(pid);
            break;
        }
        int64_t now_ms = ms_monotonic_ms();
        if (deadline_ms > 0 && now_ms >= deadline_ms) {
            res.timed_out = true;
            ms_terminate_pgroup(pid);
            break;
        }

        if (!pty_eof) {
            struct pollfd pfd;
            pfd.fd = master_fd;
            pfd.events = POLLIN | POLLHUP;
            pfd.revents = 0;
            int wait_slice = 50;
            if (deadline_ms > 0) {
                int64_t rem = deadline_ms - now_ms;
                if (rem < wait_slice) wait_slice = (rem > 1) ? (int)rem : 1;
            }
            int pr = poll(&pfd, 1, wait_slice);
            if (pr > 0 && (pfd.revents & (POLLIN | POLLHUP))) {
                char chunk[1024];
                ssize_t n = read(master_fd, chunk, sizeof(chunk));
                if (n > 0) {
                    if (max_writable > out_used) {
                        int32_t copy_n = (int32_t)n;
                        if (copy_n > max_writable - out_used) {
                            copy_n = max_writable - out_used;
                            res.truncated = true;
                        }
                        memcpy(out_buf + out_used, chunk, (size_t)copy_n);
                        out_used += copy_n;
                        out_buf[out_used] = '\0';
                    } else if (out_buf && out_cap > 0) {
                        res.truncated = true;
                    }
                    // Maintain rolling tail to detect password prompts cleanly across reads.
                    for (ssize_t i = 0; i < n; i++) {
                        char ch = chunk[i];
                        if (ch == '\0') continue;
                        if (tail_len + 1 >= sizeof(prompt_tail)) {
                            memmove(prompt_tail, prompt_tail + 128, tail_len - 128);
                            tail_len -= 128;
                        }
                        prompt_tail[tail_len++] = ch;
                    }
                    prompt_tail[tail_len] = '\0';

                    if (contains_case_insensitive(prompt_tail, "incorrect password") ||
                        contains_case_insensitive(prompt_tail, "password incorrect") ||
                        contains_case_insensitive(prompt_tail, "wrong password") ||
                        contains_case_insensitive(prompt_tail, "cannot open encrypted")) {
                        res.wrong_password_detected = true;
                    }

                    bool looks_like_prompt =
                        contains_case_insensitive(prompt_tail, "password:") ||
                        contains_case_insensitive(prompt_tail, "passphrase:") ||
                        contains_case_insensitive(prompt_tail, "reenter:") ||
                        contains_case_insensitive(prompt_tail, "reenter):") ||
                        (contains_case_insensitive(prompt_tail, "enter password") && strchr(prompt_tail, ':') != NULL);
                    if (looks_like_prompt) {
                        if (password_bytes && max_password_prompts > 0 && res.passwords_sent < max_password_prompts) {
                            // Wait briefly for interactive tools (e.g. Info-ZIP getpass) that print the
                            // prompt and THEN call tcsetattr(..., TCSAFLUSH, &noecho); writing before
                            // TCSAFLUSH causes the kernel to discard our password and echo it.
                            for (int wait_i = 0; wait_i < 12; wait_i++) {
                                struct timespec req = {0, 5 * 1000 * 1000}; // 5ms
                                nanosleep(&req, NULL);
                                struct termios cur_tio;
                                if (tcgetattr(master_fd, &cur_tio) == 0 && (cur_tio.c_lflag & ECHO) == 0 && wait_i >= 3) {
                                    break;
                                }
                            }
                            if (password_len > 0) {
                                ms_write_all_fd(master_fd, password_bytes, password_len);
                            }
                            const uint8_t nl = '\n';
                            ms_write_all_fd(master_fd, &nl, 1);
                            res.passwords_sent += 1;
                            last_pw_ms = ms_monotonic_ms();
                            tail_len = 0;
                            prompt_tail[0] = '\0';
                        } else {
                            // Tool asked for password when none supplied, or asked again after we supplied it.
                            res.wrong_password_detected = true;
                            const uint8_t eot = 0x04;
                            ms_write_all_fd(master_fd, &eot, 1);
                            ms_terminate_pgroup(pid);
                            break;
                        }
                    }
                } else if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
                    // Slave side closed; keep polling waitpid under timeout/cancel until child exits.
                    pty_eof = true;
                }
            }
        } else {
            struct timespec req = {0, 20 * 1000 * 1000}; // 20ms
            nanosleep(&req, NULL);
        }

        pid_t w = waitpid(pid, &wait_status, WNOHANG);
        if (w == pid) {
            exited = true;
            if (!pty_eof) {
                char drain[512];
                while (true) {
                    ssize_t dn = read(master_fd, drain, sizeof(drain));
                    if (dn <= 0) break;
                    if (max_writable > out_used) {
                        int32_t copy_n = (int32_t)dn;
                        if (copy_n > max_writable - out_used) {
                            copy_n = max_writable - out_used;
                            res.truncated = true;
                        }
                        memcpy(out_buf + out_used, drain, (size_t)copy_n);
                        out_used += copy_n;
                        out_buf[out_used] = '\0';
                    } else if (out_buf && out_cap > 0) {
                        res.truncated = true;
                    }
                }
            }
            break;
        } else if (w < 0 && errno == ECHILD) {
            break;
        }
    }

    close(master_fd);
    if (!exited) {
        pid_t wr = waitpid(pid, &wait_status, 0);
        while (wr < 0 && errno == EINTR) {
            wr = waitpid(pid, &wait_status, 0);
        }
        if (wr == pid) {
            exited = true;
        }
    }

    if (res.timed_out || res.cancelled) {
        res.exit_code = -1;
    } else if (!exited) {
        res.exit_code = -1;
    } else if (WIFEXITED(wait_status)) {
        res.exit_code = WEXITSTATUS(wait_status);
    } else if (WIFSIGNALED(wait_status)) {
        res.exit_code = 128 + WTERMSIG(wait_status);
    } else {
        res.exit_code = -1;
    }
    // Defense-in-depth: scrub password bytes from out_buf if any tool ever echoed them.
    if (out_buf && out_used > 0 && password_bytes && password_len > 0 && password_len <= (size_t)out_used) {
        for (int32_t i = 0; i + (int32_t)password_len <= out_used; i++) {
            if (memcmp(out_buf + i, password_bytes, password_len) == 0) {
                memset(out_buf + i, '*', password_len);
                i += (int32_t)password_len - 1;
            }
        }
    }
    res.output_len = out_used;
    macsuite_wipe_memory(prompt_tail, sizeof(prompt_tail));
    return res;
}
