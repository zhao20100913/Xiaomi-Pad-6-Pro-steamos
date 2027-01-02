// Minimal, self-contained replacement for ChromaOS's prebuilt vsh on liuqin.
//
// Why this exists: the prebuilt vsh binary in common/cros-container/usr/bin/vsh
// calls setns() into the container anchor's namespaces and then runs
// chroot("/run/cros-debian13"). The anchor already did
// pivot_root(/run/cros-debian13) and unmounted /.old_root, so after setns(mnt)
// "/" IS the Debian rootfs and /run/cros-debian13 no longer exists. Every vsh
// invocation therefore exited with status 1 before starting a shell.
//
// This implementation:
//   * joins the anchor's ipc/uts/mnt/pid namespaces (keeps host net namespace);
//   * uses "/" directly (with a legacy chroot fallback if needed);
//   * resolves the canonical uid-1000 user from the container's own /etc/passwd
//     (via /proc/<anchor>/root/etc/passwd before setns) and supports --user=;
//   * handles Chrome's flags (--owner_id, --vm_name, --target_container, --cwd,
//     --container_features, --user, ...) and `-- <command>` passthrough;
//   * preserves the caller's PTY (stdin/stdout/stderr) and exit status.

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <sched.h>
#include <limits.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <termios.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAX_GROUPS 64

struct user_info {
    char name[64];
    char shell[64];
    char home[PATH_MAX];
    uid_t uid;
    gid_t gid;
};

static void die_errno(const char *what) {
    dprintf(STDERR_FILENO, "vsh: %s: %s\n", what, strerror(errno));
    _exit(126);
}

static int read_anchor_pid(void) {
    const char *paths[] = {
        "/run/cros-container-anchor.pid",
        "/run/cros-container/anchor.pid",
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "r");
        if (!f) continue;
        int pid = 0;
        int n = fscanf(f, "%d", &pid);
        fclose(f);
        if (n == 1 && pid > 1) {
            char p[64];
            snprintf(p, sizeof(p), "/proc/%d/ns/mnt", pid);
            if (access(p, F_OK) == 0) return pid;
        }
    }
    return -1;
}

static int parse_passwd_line(const char *line, struct user_info *out) {
    // name:passwd:uid:gid:gecos:home:shell
    char buf[1024];
    size_t n = strcspn(line, "\r\n");
    if (n >= sizeof(buf)) return 0;
    memcpy(buf, line, n);
    buf[n] = '\0';
    char *save = NULL;
    char *fields[7] = {0};
    char *tok = strtok_r(buf, ":", &save);
    for (int i = 0; i < 7 && tok; i++) {
        fields[i] = tok;
        tok = strtok_r(NULL, ":", &save);
    }
    if (!fields[0] || !fields[2] || !fields[3]) return 0;
    unsigned long uid = strtoul(fields[2], NULL, 10);
    unsigned long gid = strtoul(fields[3], NULL, 10);
    memset(out, 0, sizeof(*out));
    snprintf(out->name, sizeof(out->name), "%s", fields[0]);
    snprintf(out->home, sizeof(out->home), "%s",
             (fields[5] && fields[5][0] == '/') ? fields[5] : "/");
    snprintf(out->shell, sizeof(out->shell), "%s",
             (fields[6] && fields[6][0] == '/') ? fields[6] : "/bin/bash");
    out->uid = (uid_t)uid;
    out->gid = (gid_t)gid;
    return 1;
}

static int open_container_file(int anchor_pid, const char *rel) {
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "/proc/%d/root/%s", anchor_pid, rel);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) return fd;
    snprintf(path, sizeof(path), "/run/cros-debian13/%s", rel);
    return open(path, O_RDONLY | O_CLOEXEC);
}

static int find_user(int anchor_pid, const char *want_name, uid_t want_uid,
                     int match_by_name, struct user_info *out) {
    int fd = open_container_file(anchor_pid, "etc/passwd");
    if (fd < 0) return 0;
    FILE *fp = fdopen(fd, "r");
    if (!fp) {
        close(fd);
        return 0;
    }
    char line[1024];
    struct user_info cand;
    int found_uid1000 = 0;
    struct user_info u1000;
    while (fgets(line, sizeof(line), fp)) {
        if (!parse_passwd_line(line, &cand)) continue;
        if (match_by_name && strcmp(cand.name, want_name) == 0 && cand.uid != 0) {
            *out = cand;
            fclose(fp);
            return 1;
        }
        if (cand.uid == 1000) {
            u1000 = cand;
            found_uid1000 = 1;
        }
        if (!match_by_name && cand.uid == want_uid) {
            *out = cand;
            fclose(fp);
            return 1;
        }
    }
    fclose(fp);
    if (found_uid1000) {
        *out = u1000;
        return 1;
    }
    return 0;
}

static int collect_groups(int anchor_pid, const struct user_info *u, gid_t *gids) {
    int n = 0;
    gids[n++] = u->gid;
    if (u->uid == 1000 && u->gid != 1000 && n < MAX_GROUPS) gids[n++] = 1000;
    int fd = open_container_file(anchor_pid, "etc/group");
    if (fd < 0) return n;
    FILE *fp = fdopen(fd, "r");
    if (!fp) {
        close(fd);
        return n;
    }
    char line[2048];
    while (fgets(line, sizeof(line), fp)) {
        char *save = NULL;
        strtok_r(line, ":", &save);          // name
        strtok_r(NULL, ":", &save);          // passwd
        char *gs = strtok_r(NULL, ":", &save);  // gid
        char *members = strtok_r(NULL, ":\n", &save);  // members
        if (!gs || !members) continue;
        gid_t gid = (gid_t)strtoul(gs, NULL, 10);
        int member = 0;
        char *msave = NULL;
        for (char *m = strtok_r(members, ",", &msave); m; m = strtok_r(NULL, ",", &msave)) {
            if (strcmp(m, u->name) == 0) {
                member = 1;
                break;
            }
        }
        if (!member) continue;
        int dup = 0;
        for (int i = 0; i < n; i++) if (gids[i] == gid) dup = 1;
        if (!dup && n < MAX_GROUPS) gids[n++] = gid;
    }
    fclose(fp);
    return n;
}

static int resolve_cwd_from_pid(int pid_in_container, char *out, size_t out_sz) {
    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/cwd", pid_in_container);
    ssize_t r = readlink(path, out, out_sz - 1);
    if (r <= 0) return 0;
    out[r] = '\0';
    return out[0] == '/';
}

int main(int argc, char **argv) {
    const char *user_opt = NULL;
    const char *cwd_opt = NULL;
    int cmd_start = argc;

    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (strcmp(a, "--") == 0) {
            cmd_start = i + 1;
            break;
        }
        if (strncmp(a, "--user=", 7) == 0) {
            user_opt = a + 7;
        } else if (strncmp(a, "--cwd=", 6) == 0) {
            cwd_opt = a + 6;
        } else if (strcmp(a, "update_chrome_flags") == 0) {
            return 0;
        } else if (strcmp(a, "-l") == 0 || strcmp(a, "--login") == 0) {
            continue;
        } else if (a[0] != '-') {
            // Non-switch positional args (without --) are treated as the command.
            cmd_start = i;
            break;
        }
    }

    int anchor_pid = read_anchor_pid();
    if (anchor_pid < 0) {
        dprintf(STDERR_FILENO, "vsh: Debian container anchor is not running\n");
        return 1;
    }

    struct user_info u;
    memset(&u, 0, sizeof(u));
    int got_user = 0;
    if (user_opt && *user_opt) got_user = find_user(anchor_pid, user_opt, 1000, 1, &u);
    if (!got_user) got_user = find_user(anchor_pid, NULL, 1000, 0, &u);
    if (!got_user) {
        snprintf(u.name, sizeof(u.name), "chronos");
        snprintf(u.home, sizeof(u.home), "/home/chronos");
        snprintf(u.shell, sizeof(u.shell), "/bin/bash");
        u.uid = 1000;
        u.gid = 1000;
    }
    if (u.home[0] != '/') snprintf(u.home, sizeof(u.home), "/home/%s", u.name);
    if (u.shell[0] != '/') snprintf(u.shell, sizeof(u.shell), "/bin/bash");

    gid_t groups[MAX_GROUPS];
    int ngroups = collect_groups(anchor_pid, &u, groups);

    char ns_ipc[64], ns_uts[64], ns_mnt[64], ns_pid[64];
    snprintf(ns_ipc, sizeof(ns_ipc), "/proc/%d/ns/ipc", anchor_pid);
    snprintf(ns_uts, sizeof(ns_uts), "/proc/%d/ns/uts", anchor_pid);
    snprintf(ns_mnt, sizeof(ns_mnt), "/proc/%d/ns/mnt", anchor_pid);
    snprintf(ns_pid, sizeof(ns_pid), "/proc/%d/ns/pid", anchor_pid);
    int fd_ipc = open(ns_ipc, O_RDONLY | O_CLOEXEC);
    int fd_uts = open(ns_uts, O_RDONLY | O_CLOEXEC);
    int fd_mnt = open(ns_mnt, O_RDONLY | O_CLOEXEC);
    int fd_pid = open(ns_pid, O_RDONLY | O_CLOEXEC);
    if (fd_ipc < 0 || fd_uts < 0 || fd_mnt < 0 || fd_pid < 0) {
        dprintf(STDERR_FILENO, "vsh: open namespace fds failed: %s\n", strerror(errno));
        return 1;
    }

    char orig_term[64];
    const char *t = getenv("TERM");
    snprintf(orig_term, sizeof(orig_term), "%s", (t && *t) ? t : "xterm-256color");

    if (setgid(0) != 0 || setuid(0) != 0) {
        dprintf(STDERR_FILENO, "vsh: setuid/setgid(0) failed: %s\n", strerror(errno));
        return 1;
    }
    if (setns(fd_ipc, 0) != 0 || setns(fd_uts, 0) != 0 ||
        setns(fd_mnt, 0) != 0 || setns(fd_pid, 0) != 0) {
        dprintf(STDERR_FILENO, "vsh: setns into container failed: %s\n", strerror(errno));
        return 1;
    }
    close(fd_ipc);
    close(fd_uts);
    close(fd_mnt);
    close(fd_pid);

    // After setns(mnt), anchor already did pivot_root so "/" is Debian rootfs.
    // Keep a fallback in case an older anchor layout still has it mounted.
    if (access("/bin/bash", X_OK) != 0 && access("/run/cros-debian13/bin/bash", X_OK) == 0) {
        if (chroot("/run/cros-debian13") != 0) die_errno("chroot");
        if (chdir("/") != 0) die_errno("chdir(/)");
    }

    // Resolve numeric --cwd (container shell pid) before dropping privileges.
    char resolved_cwd[PATH_MAX] = {0};
    if (cwd_opt && *cwd_opt) {
        int numeric = 1;
        for (const char *p = cwd_opt; *p; p++) {
            if (*p < '0' || *p > '9') { numeric = 0; break; }
        }
        if (numeric) {
            resolve_cwd_from_pid(atoi(cwd_opt), resolved_cwd, sizeof(resolved_cwd));
        } else if (strncmp(cwd_opt, "/", 1) == 0) {
            snprintf(resolved_cwd, sizeof(resolved_cwd), "%s", cwd_opt);
        }
    }

    pid_t child = fork();
    if (child < 0) {
        dprintf(STDERR_FILENO, "vsh: fork failed: %s\n", strerror(errno));
        return 1;
    }
    if (child == 0) {
        // Own session + controlling terminal + foreground process group so
        // interactive bash gets full job control (no "no job control" warning).
        if (setsid() < 0) die_errno("setsid");
        if (isatty(STDIN_FILENO)) {
            ioctl(STDIN_FILENO, TIOCSCTTY, 0);
            tcsetpgrp(STDIN_FILENO, getpid());
        }
        signal(SIGINT, SIG_DFL);
        signal(SIGQUIT, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);
        signal(SIGTERM, SIG_DFL);
        signal(SIGCHLD, SIG_DFL);

        if (setgroups(ngroups, groups) != 0) die_errno("setgroups");
        if (setresgid(u.gid, u.gid, u.gid) != 0) die_errno("setresgid");
        if (setresuid(u.uid, u.uid, u.uid) != 0) die_errno("setresuid");

        if (chdir(u.home) != 0) { if (chdir("/") != 0) { /* ignore */ } }
        if (resolved_cwd[0] && chdir(resolved_cwd) != 0) { /* keep home */ }

        clearenv();
        setenv("HOME", u.home, 1);
        setenv("USER", u.name, 1);
        setenv("LOGNAME", u.name, 1);
        setenv("SHELL", u.shell, 1);
        setenv("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", 1);
        setenv("LANG", "C.UTF-8", 1);
        setenv("LC_ALL", "C.UTF-8", 1);
        setenv("TERM", orig_term, 1);
        setenv("XDG_RUNTIME_DIR", "/tmp/runtime-1000", 1);
        setenv("WAYLAND_DISPLAY", "wayland-0", 1);
        setenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/tmp/runtime-1000/bus", 1);
        setenv("XDG_SESSION_TYPE", "wayland", 1);
        setenv("GDK_BACKEND", "wayland,x11", 1);
        setenv("QT_QPA_PLATFORM", "wayland;xcb", 1);
        setenv("MOZ_ENABLE_WAYLAND", "1", 1);

        if (cmd_start < argc) {
            execvp(argv[cmd_start], &argv[cmd_start]);
            dprintf(STDERR_FILENO, "vsh: exec %s failed: %s\n", argv[cmd_start], strerror(errno));
            _exit(127);
        }
        const char *base = strrchr(u.shell, '/');
        base = base ? base + 1 : u.shell;
        char login0[128];
        snprintf(login0, sizeof(login0), "-%s", base);
        execl(u.shell, login0, (char *)NULL);
        execl("/bin/bash", "-bash", (char *)NULL);
        execl("/bin/sh", "-sh", (char *)NULL);
        dprintf(STDERR_FILENO, "vsh: cannot start shell: %s\n", strerror(errno));
        _exit(127);
    }

    // Parent stays in the same process group on the PTY; let the terminal
    // deliver SIGINT/SIGQUIT directly to the foreground job (the shell).
    signal(SIGINT, SIG_IGN);
    signal(SIGQUIT, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);

    int status = 0;
    while (waitpid(child, &status, 0) < 0) {
        if (errno != EINTR) {
            dprintf(STDERR_FILENO, "vsh: waitpid failed: %s\n", strerror(errno));
            return 1;
        }
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 1;
}
