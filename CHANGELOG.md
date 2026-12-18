# Changelog — TraqioSDK (iOS)

## Unreleased

### Added

- **Native crash capture, opt-in** — `Traqio.start(…, captureCrashes: true)`: an uncaught `NSException` and the fatal signals SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE and SIGTRAP. At crash time a minimal report is written to disk (the signal handler is async-signal-safe C: `open`/`write` only, frame addresses plus the app image's load address for symbolication); the next launch sends it as `$error` with `kind: "native_crash"`, the platform, the app version and build. The handlers installed before Traqio still receive the crash. No third-party crash SDK. Default `false`.

### Privacy

- Only the exception's or signal's NAME and the stack leave the device — never the exception's reason, never anything about the user.
