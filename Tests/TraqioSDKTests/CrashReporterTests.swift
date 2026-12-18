import Foundation
import XCTest
@testable import TraqioSDK
import TraqioCrashC
#if os(Linux)
import Glibc
#endif

/// HQ cmxs7iy8: native crash capture — the report written at crash time, read back
/// and removed at the next launch, turned into the web snippet's `$error` shape.
final class CrashReporterTests: XCTestCase {
  private func tempDir() -> URL {
    let d = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("traqio-crash-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }

  func testHeaderNeverLetsAValueBreakALine() {
    let h = TraqioCrashReporter.header(platform: "ios", appVersion: "1.2\n=evil", appBuild: "7", osVersion: nil, image: "MyApp 0x0000000100000000")
    XCTAssertEqual(h, "platform=ios\nappVersion=1.2 =evil\nappBuild=7\nimage=MyApp 0x0000000100000000\n")
  }

  func testAnExceptionReportRoundTripsWithoutItsReason() {
    let header = TraqioCrashReporter.header(platform: "ios", appVersion: "1.3.8", appBuild: "40", osVersion: "18.2", image: nil)
    let text = TraqioCrashReporter.exceptionReport(
      name: "NSInvalidArgumentException",
      symbols: ["0   CoreFoundation   0x1 __exceptionPreprocess + 164", "1   MyApp   0x2 main + 20"],
      ts: 1_765_000_000_000,
      header: header
    )
    let r = TraqioCrashReporter.parse(text)!
    XCTAssertEqual(r["type"] as? String, "exception")
    XCTAssertEqual(r["name"] as? String, "NSInvalidArgumentException")
    XCTAssertEqual(r["ts"] as? Double, 1_765_000_000_000)
    XCTAssertEqual(r["appVersion"] as? String, "1.3.8")
    XCTAssertEqual(r["stack"] as? String, "0   CoreFoundation   0x1 __exceptionPreprocess + 164\n1   MyApp   0x2 main + 20")
  }

  func testASignalReportPutsTheImageLineFirst() {
    let r = TraqioCrashReporter.parse("type=signal\nname=SIGSEGV\nts=12\nplatform=ios\nimage=MyApp 0x0000000100000000\nframe=0x0000000100004f2c\nframe=0x00000001000051a0\n")!
    XCTAssertEqual(r["stack"] as? String, "image MyApp 0x0000000100000000\n0x0000000100004f2c\n0x00000001000051a0")
    XCTAssertNil(TraqioCrashReporter.parse("type=signal\nts=12\n"))
    XCTAssertNil(TraqioCrashReporter.parse("garbage"))
  }

  func testTakePendingReadsOnceThenNothing() {
    let dir = tempDir()
    try! "type=signal\nname=SIGABRT\nts=5\nplatform=ios\n".write(to: dir.appendingPathComponent(TraqioCrashReporter.fileName), atomically: true, encoding: .utf8)
    XCTAssertEqual(TraqioCrashReporter.takePending(directory: dir)?["name"] as? String, "SIGABRT")
    XCTAssertNil(TraqioCrashReporter.takePending(directory: dir))
  }

  func testACrashBecomesANativeCrashErrorInTheSessionItEnded() {
    var state = TraqioAnalyticsState()
    var n = 0
    let ids: () -> String = { n += 1; return "s\(n)" }
    _ = state.capture("checkout_started", props: nil, now: 1_000_000, newId: ids)
    let report: [String: Any] = ["type": "exception", "name": "RCTFatalException: Unhandled JS Exception: bob@example.com", "ts": 1_060_000.0, "stack": "0 x", "platform": "ios", "appVersion": "1.3.8", "appBuild": "40"]
    let e = state.nativeCrash(report, now: 9_000_000, newId: ids)!
    XCTAssertEqual(e["kind"] as? String, "error")
    XCTAssertEqual(e["ts"] as? Int64, 1_060_000)
    XCTAssertEqual(e["sessionId"] as? String, "s1") // the session the crash ended
    let p = e["props"] as! [String: Any]
    XCTAssertEqual(p["message"] as? String, "RCTFatalException")
    XCTAssertEqual(p["kind"] as? String, "native_crash")
    XCTAssertEqual(p["appVersion"] as? String, "1.3.8")
    XCTAssertEqual(p["fatal"] as? Bool, true)
    XCTAssertFalse("\(e)".contains("bob@example.com"))
    XCTAssertNil(state.nativeCrash(["name": " "], now: 1, newId: ids))
  }

  func testSignalNames() {
    XCTAssertEqual(String(cString: traqio_crash_signal_name(SIGSEGV)), "SIGSEGV")
    XCTAssertEqual(String(cString: traqio_crash_signal_name(SIGABRT)), "SIGABRT")
    XCTAssertNil(traqio_crash_signal_name(SIGPIPE))
  }

  #if os(Linux)
  /// A REAL fatal signal, in a forked child: the C handler writes the report, then the
  /// signal reaches the handler that was installed before ours (chaining), then the
  /// default action kills the child.
  func testARealSignalIsWrittenThenHandedToThePreviousHandler() {
    let dir = tempDir()
    let report = dir.appendingPathComponent(TraqioCrashReporter.fileName).path
    let marker = dir.appendingPathComponent("previous-ran").path
    previousMarkerPath = strdup(marker)

    let pid = fork()
    if pid == 0 {
      // The child: a handler of "another crash reporter", then ours, then a crash.
      var previous = sigaction()
      previous.__sigaction_handler.sa_handler = { sig in
        let fd = open(previousMarkerPath!, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        _ = write(fd, "1", 1)
        close(fd)
        signal(sig, SIG_DFL)
        raise(sig)
      }
      sigemptyset(&previous.sa_mask)
      sigaction(SIGSEGV, &previous, nil)
      _ = traqio_crash_install_signals(report, "platform=ios\nappVersion=9.9.9\n")
      raise(SIGSEGV)
      _exit(0) // never reached
    }
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    // Killed by SIGSEGV in the end: we never swallowed the crash.
    XCTAssertEqual(status & 0x7f, SIGSEGV)
    XCTAssertTrue(FileManager.default.fileExists(atPath: marker), "the previous handler must run after ours")
    let r = TraqioCrashReporter.takePending(directory: dir)
    XCTAssertEqual(r?["type"] as? String, "signal")
    XCTAssertEqual(r?["name"] as? String, "SIGSEGV")
    XCTAssertEqual(r?["appVersion"] as? String, "9.9.9")
    XCTAssertGreaterThan((r?["ts"] as? Double) ?? 0, 1_700_000_000_000)
    XCTAssertTrue(((r?["stack"] as? String) ?? "").hasPrefix("0x"), "raw frame addresses")
  }

  func testAnExceptionAlreadyReportedIsNotOverwrittenByItsAbort() {
    let dir = tempDir()
    let report = dir.appendingPathComponent(TraqioCrashReporter.fileName).path
    let pid = fork()
    if pid == 0 {
      _ = traqio_crash_install_signals(report, "platform=ios\n")
      let fd = open(report, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      _ = write(fd, "type=exception\nname=NSRangeException\n", 37)
      close(fd)
      traqio_crash_mark_reported()
      abort()
    }
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    XCTAssertEqual(status & 0x7f, SIGABRT)
    XCTAssertEqual(TraqioCrashReporter.takePending(directory: dir)?["name"] as? String, "NSRangeException")
  }
  #endif
}

#if os(Linux)
/// For the forked child's previous handler: a C function pointer cannot capture.
private var previousMarkerPath: UnsafeMutablePointer<CChar>?
#endif
