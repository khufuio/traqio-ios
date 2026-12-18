// Traqio — fatal signal capture (HQ cmxs7iy8), the async-signal-safe half of the
// native crash report. Plain C on purpose: inside a signal handler only
// async-signal-safe calls are allowed (open, write, close, clock_gettime, sigaction,
// raise) — no allocation, no lock, no Objective-C, no Swift runtime. Everything the
// handler needs (the file path, the text header) is prepared at install time.
#ifndef TRAQIO_CRASH_SIGNALS_H
#define TRAQIO_CRASH_SIGNALS_H

#ifdef __cplusplus
extern "C" {
#endif

/// Install the handlers for SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV and SIGTRAP,
/// keeping the previous ones: after writing its report, the handler restores the
/// previous action and re-raises, so another crash reporter (or the system's default)
/// still gets the signal. `header` is written as-is after the first lines (`key=value`
/// lines: platform, appVersion, appBuild, osVersion, image). Copied. Also sets up an
/// alternate signal stack for the CALLING thread, so a stack overflow there still
/// reaches the handler. Returns 1 when installed now, 0 when already installed
/// (the header is then updated), -1 on failure.
int traqio_crash_install_signals(const char *report_path, const char *header);

/// The uncaught-exception handler already wrote a richer report for this crash: the
/// SIGABRT that follows must not overwrite it.
void traqio_crash_mark_reported(void);

/// `SIGSEGV` for 11… — the name the report carries. NULL for a signal not handled.
const char *traqio_crash_signal_name(int signal);

#ifdef __cplusplus
}
#endif

#endif
