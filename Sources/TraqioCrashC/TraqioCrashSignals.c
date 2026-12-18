// Traqio — fatal signal capture (HQ cmxs7iy8). See TraqioCrashSignals.h.
//
// The report, written at crash time with write(2) only:
//
//   type=signal
//   name=SIGSEGV
//   ts=1765000000000
//   <header: platform=ios, appVersion=…, appBuild=…, osVersion=…, image=MyApp 0x…>
//   frame=0x0000000100004f2c
//   …
//
// Frames are return addresses: symbolicate them against the app's dSYM with the
// `image` load address (`atos -o MyApp.dSYM -l <image> <frame>…`). backtrace() is not
// on POSIX's async-signal-safe list; it is called once at install so that it never
// has to load anything at crash time, and on Darwin it walks frame pointers without
// allocating.
#include "TraqioCrashSignals.h"

#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#if __has_include(<execinfo.h>)
#include <execinfo.h>
#define TRAQIO_HAS_BACKTRACE 1
#endif

#define TQ_MAX_FRAMES 64
#define TQ_SIGNAL_COUNT 6

static const int tq_signals[TQ_SIGNAL_COUNT] = {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP};
static const char *const tq_names[TQ_SIGNAL_COUNT] = {"SIGABRT", "SIGBUS", "SIGFPE", "SIGILL", "SIGSEGV", "SIGTRAP"};
static struct sigaction tq_previous[TQ_SIGNAL_COUNT];
static char *tq_path = NULL;
static char *volatile tq_header = NULL;
static volatile sig_atomic_t tq_installed = 0;
static volatile sig_atomic_t tq_in_handler = 0;
static volatile sig_atomic_t tq_reported = 0;

static int tq_index(int sig) {
  for (int i = 0; i < TQ_SIGNAL_COUNT; i++) {
    if (tq_signals[i] == sig) return i;
  }
  return -1;
}

const char *traqio_crash_signal_name(int sig) {
  int i = tq_index(sig);
  return i < 0 ? NULL : tq_names[i];
}

void traqio_crash_mark_reported(void) { tq_reported = 1; }

static void tq_write_str(int fd, const char *s) {
  if (!s) return;
  size_t len = strlen(s);
  while (len > 0) {
    ssize_t n = write(fd, s, len);
    if (n <= 0) return;
    s += n;
    len -= (size_t)n;
  }
}

static void tq_write_u64(int fd, unsigned long long v) {
  char buf[24];
  int i = (int)sizeof(buf);
  buf[--i] = '\0';
  do {
    buf[--i] = (char)('0' + (v % 10));
    v /= 10;
  } while (v && i > 0);
  tq_write_str(fd, &buf[i]);
}

static void tq_write_hex(int fd, unsigned long long v) {
  static const char digits[] = "0123456789abcdef";
  char buf[19];
  buf[0] = '0';
  buf[1] = 'x';
  for (int i = 0; i < 16; i++) buf[2 + i] = digits[(v >> (60 - 4 * i)) & 0xf];
  buf[18] = '\0';
  tq_write_str(fd, buf);
}

static void tq_write_report(int sig) {
  if (!tq_path) return;
  int fd = open(tq_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) return;
  tq_write_str(fd, "type=signal\nname=");
  tq_write_str(fd, traqio_crash_signal_name(sig));
  tq_write_str(fd, "\nts=");
  struct timespec now;
  if (clock_gettime(CLOCK_REALTIME, &now) == 0) {
    tq_write_u64(fd, (unsigned long long)now.tv_sec * 1000ULL + (unsigned long long)(now.tv_nsec / 1000000));
  }
  tq_write_str(fd, "\n");
  tq_write_str(fd, tq_header);
#ifdef TRAQIO_HAS_BACKTRACE
  void *frames[TQ_MAX_FRAMES];
  int count = backtrace(frames, TQ_MAX_FRAMES);
  // The first frames are this file's own (the writer, the handler) and the kernel's
  // trampoline: what crashed starts after them. Kept anyway — skipping a fixed number
  // is wrong on half the toolchains; two extra lines cost nothing.
  for (int i = 0; i < count; i++) {
    tq_write_str(fd, "frame=");
    tq_write_hex(fd, (unsigned long long)(unsigned long)frames[i]);
    tq_write_str(fd, "\n");
  }
#endif
  close(fd);
}

static void tq_handler(int sig, siginfo_t *info, void *context) {
  (void)info;
  (void)context;
  // A second fault inside the handler, or an exception report already on disk: no write.
  if (!tq_in_handler && !tq_reported) {
    tq_in_handler = 1;
    tq_write_report(sig);
  }
  // Hand the signal on: restore the previous action and re-raise. The signal is blocked
  // while this handler runs, so it is delivered as soon as we return — to the previous
  // crash reporter, or to the default action, which ends the process.
  int i = tq_index(sig);
  if (i >= 0) {
    sigaction(sig, &tq_previous[i], NULL);
  } else {
    signal(sig, SIG_DFL);
  }
  raise(sig);
}

int traqio_crash_install_signals(const char *report_path, const char *header) {
  if (!report_path) return -1;
  char *h = strdup(header ? header : "");
  if (!h) return -1;
  if (tq_installed) {
    // Never freed: a handler may be reading the old one right now.
    tq_header = h;
    return 0;
  }
  tq_path = strdup(report_path);
  if (!tq_path) {
    free(h);
    return -1;
  }
  tq_header = h;
#ifdef TRAQIO_HAS_BACKTRACE
  // Warm up: the first call may load the unwinder; never let that happen at crash time.
  void *warm[2];
  (void)backtrace(warm, 2);
#endif
  // An alternate stack for this thread: a stack overflow leaves no room on the normal one.
  stack_t ss;
  memset(&ss, 0, sizeof(ss));
  ss.ss_size = SIGSTKSZ > 65536 ? SIGSTKSZ : 65536;
  ss.ss_sp = malloc(ss.ss_size);
  if (ss.ss_sp) {
    if (sigaltstack(&ss, NULL) != 0) free(ss.ss_sp);
  }

  struct sigaction action;
  memset(&action, 0, sizeof(action));
  action.sa_sigaction = tq_handler;
  action.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&action.sa_mask);
  for (int i = 0; i < TQ_SIGNAL_COUNT; i++) {
    if (sigaction(tq_signals[i], &action, &tq_previous[i]) != 0) {
      memset(&tq_previous[i], 0, sizeof(tq_previous[i]));
      tq_previous[i].sa_handler = SIG_DFL;
    }
  }
  tq_installed = 1;
  return 1;
}
