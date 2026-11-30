/* rak-pty: runs a command on a pty of its own, for irak's TEM
 * (rak-plans/features/tem.md, step 3).
 *
 *   rak-pty [-i] [-e] [-s ROWSxCOLS] [--] command [args...]
 *
 * The command sees a terminal: its output, written to the pty, comes out on
 * rak-pty's standard output, a pipe irak reads into the transcript. The
 * window size is the real terminal's, /dev/tty, and follows it on SIGWINCH;
 * -s gives one where there is no terminal.
 *
 * While the command runs, rak-pty owns the keyboard: it puts /dev/tty in raw
 * mode and sends the keys to the pty, so ^C reaches the command as SIGINT.
 * irak does not read the terminal while a submission runs.
 *
 * ^Z suspends irak, as a shell's job would be: unless the command reads its
 * keys raw (vi, less), rak-pty stops it, gives the terminal its mode back
 * and stops its own process group, irak's; on fg, it takes the keys again
 * and lets the command go on.
 *
 * -i keeps rak-pty's standard input as the command's (a file or a pipe):
 *    then only ^C, ^\ and ^Z are sent on, and the other keys are kept.
 * -e keeps rak-pty's standard error as the command's.
 *
 * A full-screen program: when the command switches to the alternate screen,
 * rak-pty writes HANDOVER on its standard output and waits for irak's
 * SIGUSR1, which says irak stopped drawing. From then on it writes the
 * command's output to /dev/tty directly.
 *
 * Keys the command did not read: when it exits, rak-pty takes back what is
 * left in the pty's input (the line discipline has already applied the
 * erase keys, and gave Enter as \n, turned back into \r) and the keys it
 * kept, and writes them on its standard output as KEYS, then the bytes in
 * hex, then BEL, so that irak can hand them to its next prompt.
 *
 * rak-pty exits with the command's status, or dies of the signal that killed
 * it; 127 when the command could not be run.
 */

#ifndef _GNU_SOURCE
#  define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__OpenBSD__) || defined(__NetBSD__)
#  include <util.h>
#else
#  include <pty.h>
#  include <utmp.h>              /* login_tty */
#endif

#define HANDOVER "\033]rak-pty;full-screen\007"
#define KEYS     "\033]rak-pty;keys;"

static const char *alt_screen[] = { "\033[?1049h", "\033[?1047h", "\033[?47h" };
#define N_ALT (sizeof alt_screen / sizeof *alt_screen)

static int tty = -1;
static struct termios saved;
static int raw = 0;
static volatile sig_atomic_t winch = 0, acked = 0, chld = 0;

static void restore(void) {
    if (raw) {
        tcsetattr(tty, TCSADRAIN, &saved);
        raw = 0;
    }
}

static void on_winch(int s) { (void)s; winch = 1; }
static void on_usr1(int s)  { (void)s; acked = 1; }
static void on_chld(int s)  { (void)s; chld = 1; }
static void on_fatal(int s) {
    restore();
    signal(s, SIG_DFL);
    raise(s);
}

static int write_all(int fd, const char *p, size_t n) {
    while (n) {
        ssize_t w = write(fd, p, n);
        if (w < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        p += w;
        n -= (size_t)w;
    }
    return 0;
}

/* Where the first alternate-screen switch starts in buf, or -1. *hold is set
 * to the length of a trailing partial switch, kept for the next read. */
static long find_alt(const char *buf, size_t n, size_t *hold) {
    long first = -1;
    *hold = 0;
    for (size_t i = 0; i < n; i++) {
        if (buf[i] != '\033') continue;
        for (size_t k = 0; k < N_ALT; k++) {
            size_t len = strlen(alt_screen[k]);
            size_t avail = n - i;
            if (avail >= len) {
                if (memcmp(buf + i, alt_screen[k], len) == 0) return (long)i;
            }
            else if (memcmp(buf + i, alt_screen[k], avail) == 0) {
                if (first < 0) first = (long)i;
            }
        }
    }
    if (first >= 0) *hold = n - (size_t)first;
    return -1;
}

/* The keys typed ahead: those kept with -i, then those left unread. */
static char kept[4096];
static size_t n_kept = 0;

static void keep(const char *p, size_t n) {
    if (n > sizeof kept - n_kept) n = sizeof kept - n_kept;
    memcpy(kept + n_kept, p, n);
    n_kept += n;
}

/* What the command left in the pty's input. Turning ICANON off makes a
 * partly typed line readable too. */
static void take_back(int slave) {
    struct termios t;
    if (tcgetattr(slave, &t) == 0) {
        t.c_lflag &= ~(tcflag_t)(ICANON | ECHO);
        t.c_cc[VMIN] = 0;
        t.c_cc[VTIME] = 0;
        tcsetattr(slave, TCSANOW, &t);
    }
    fcntl(slave, F_SETFL, fcntl(slave, F_GETFL) | O_NONBLOCK);
    char k[1024];
    ssize_t n;
    while ((n = read(slave, k, sizeof k)) > 0) {
        for (ssize_t i = 0; i < n; i++)
            if (k[i] == '\n') k[i] = '\r';
        keep(k, (size_t)n);
    }
}

static void give_back(void) {
    if (!n_kept) return;
    static const char hex[] = "0123456789abcdef";
    char out[sizeof KEYS + 2 * sizeof kept + 1];
    size_t o = 0;
    memcpy(out, KEYS, sizeof KEYS - 1);
    o = sizeof KEYS - 1;
    for (size_t i = 0; i < n_kept; i++) {
        out[o++] = hex[(unsigned char)kept[i] >> 4];
        out[o++] = hex[(unsigned char)kept[i] & 15];
    }
    out[o++] = '\007';
    write_all(1, out, o);
}

/* ^Z: whether the command takes it as a key, its pty's ISIG off */
static int raw_command(int slave) {
    struct termios t;
    return tcgetattr(slave, &t) == 0 && !(t.c_lflag & ISIG);
}

/* Stops the command and irak's process group (irak leaves its screen on the
 * SIGTSTP), until the shell's fg; then takes the keys again. */
static void suspend(pid_t pid) {
    kill(-pid, SIGSTOP);               /* its own session: SIGTSTP is dropped */
    if (raw) tcsetattr(tty, TCSADRAIN, &saved);
    kill(0, SIGTSTP);                  /* stops rak-pty too, until SIGCONT */
    if (raw) {
        struct termios t = saved;
        cfmakeraw(&t);
        t.c_oflag = saved.c_oflag;
        tcsetattr(tty, TCSADRAIN, &t);
    }
    winch = 1;
    kill(-pid, SIGCONT);
}

static void set_size(int master) {
    struct winsize ws;
    if (tty >= 0 && ioctl(tty, TIOCGWINSZ, &ws) == 0 && ws.ws_col)
        ioctl(master, TIOCSWINSZ, &ws);
}

int main(int argc, char **argv) {
    int keep_in = 0, keep_err = 0;
    struct winsize ws = { 24, 80, 0, 0 };
    int a = 1;
    for (; a < argc && argv[a][0] == '-'; a++) {
        if (strcmp(argv[a], "--") == 0) { a++; break; }
        else if (strcmp(argv[a], "-i") == 0) keep_in = 1;
        else if (strcmp(argv[a], "-e") == 0) keep_err = 1;
        else if (strcmp(argv[a], "-s") == 0 && a + 1 < argc) {
            unsigned r, c;
            if (sscanf(argv[++a], "%ux%u", &r, &c) == 2 && r && c) {
                ws.ws_row = (unsigned short)r;
                ws.ws_col = (unsigned short)c;
            }
        }
        else break;
    }
    if (a >= argc) {
        fprintf(stderr, "usage: rak-pty [-i] [-e] [-s ROWSxCOLS] [--] command [args...]\n");
        return 2;
    }

    tty = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (tty >= 0) {
        struct winsize t;
        if (ioctl(tty, TIOCGWINSZ, &t) == 0 && t.ws_col) ws = t;
    }
    int in  = keep_in  ? dup(0) : -1;
    int err = keep_err ? dup(2) : -1;

    /* SIGCHLD is caught before the fork, so an early exit is not missed. */
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_chld;
    sigaction(SIGCHLD, &sa, NULL);
    sa.sa_handler = on_winch;
    sigaction(SIGWINCH, &sa, NULL);
    sa.sa_handler = on_usr1;
    sigaction(SIGUSR1, &sa, NULL);

    /* rak-pty keeps the slave open too: to take back the unread keys, and
     * so that a command's background child does not keep it waiting. */
    int master, slave;
    if (openpty(&master, &slave, NULL, NULL, &ws) < 0) {
        perror("rak-pty: openpty");
        return 127;
    }
    fcntl(master, F_SETFD, FD_CLOEXEC);
    pid_t pid = fork();
    if (pid < 0) {
        perror("rak-pty: fork");
        return 127;
    }
    if (pid == 0) {
        if (login_tty(slave) < 0) _exit(127);
        signal(SIGCHLD, SIG_DFL);
        signal(SIGWINCH, SIG_DFL);
        signal(SIGUSR1, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);
        if (in >= 0)  { dup2(in, 0);  close(in); }
        if (err >= 0) { dup2(err, 2); close(err); }
        if (tty >= 0) close(tty);
        execvp(argv[a], argv + a);
        fprintf(stderr, "%s: %s\n", argv[a], strerror(errno));
        _exit(127);
    }
    if (in >= 0)  close(in);
    if (err >= 0) close(err);
    fcntl(slave, F_SETFD, FD_CLOEXEC);

    if (tty >= 0 && tcgetattr(tty, &saved) == 0) {
        struct termios t = saved;
        cfmakeraw(&t);
        t.c_oflag = saved.c_oflag;     /* irak's own output stays as it was */
        if (tcsetattr(tty, TCSADRAIN, &t) == 0) raw = 1;
        atexit(restore);
        signal(SIGHUP, on_fatal);
        signal(SIGTERM, on_fatal);
        signal(SIGPIPE, on_fatal);
    }

    char buf[8192 + 16];
    size_t held = 0;                   /* a partial switch kept from the last read */
    int full = 0, exited = 0, status = 0;
    for (;;) {
        if (winch) { winch = 0; set_size(master); }
        if (chld && !exited) {
            if (waitpid(pid, &status, WNOHANG) == pid) exited = 1;
        }
        struct pollfd fds[2];
        int nfds = 0;
        fds[nfds].fd = master; fds[nfds].events = POLLIN; nfds++;
        if (raw) { fds[nfds].fd = tty; fds[nfds].events = POLLIN; nfds++; }
        /* Once the command exited, drain what it left and stop. */
        int r = poll(fds, (nfds_t)nfds, exited ? 0 : 200);
        if (r < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (r == 0) {
            if (exited) break;
            continue;
        }
        if (nfds > 1 && (fds[1].revents & POLLIN)) {
            char k[1024];
            ssize_t n = read(tty, k, sizeof k);
            for (ssize_t i = 0; i < n; i++) {
                if (k[i] == 26 && !raw_command(slave)) suspend(pid);
                else if (!keep_in || full || k[i] == 3 || k[i] == 28)
                    write_all(master, k + i, 1);
                else keep(k + i, 1);
            }
        }
        if (fds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t n = read(master, buf + held, sizeof buf - 16 - held);
            if (n <= 0) {
                if (n < 0 && errno == EINTR) continue;
                /* EIO: the command and its children closed the pty */
                if (held) write_all(full ? tty : 1, buf, held);
                break;
            }
            size_t len = held + (size_t)n;
            held = 0;
            if (full) {
                write_all(tty, buf, len);
                continue;
            }
            size_t hold;
            long at = find_alt(buf, len, &hold);
            if (at < 0) {
                if (write_all(1, buf, len - hold) < 0) break;
                memmove(buf, buf + len - hold, hold);
                held = hold;
                continue;
            }
            write_all(1, buf, (size_t)at);
            if (tty < 0) {               /* nowhere to hand over: keep piping */
                write_all(1, buf + at, len - (size_t)at);
                continue;
            }
            write_all(1, HANDOVER, sizeof HANDOVER - 1);
            /* wait for irak to stop drawing, at most two seconds */
            for (int i = 0; i < 200 && !acked; i++) {
                struct timespec ts = { 0, 10 * 1000 * 1000 };
                nanosleep(&ts, NULL);
            }
            full = 1;
            write_all(tty, buf + at, len - (size_t)at);
        }
    }
    if (!exited) waitpid(pid, &status, 0);
    restore();
    take_back(slave);
    give_back();
    if (WIFSIGNALED(status)) {
        int s = WTERMSIG(status);
        struct rlimit no = { 0, 0 };
        setrlimit(RLIMIT_CORE, &no);
        signal(s, SIG_DFL);
        sigset_t set;
        sigemptyset(&set);
        sigaddset(&set, s);
        sigprocmask(SIG_UNBLOCK, &set, NULL);
        raise(s);
        return 128 + s;
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
