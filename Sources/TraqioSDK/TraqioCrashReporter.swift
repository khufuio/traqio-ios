import Foundation
#if canImport(TraqioCrashC)
import TraqioCrashC
#endif
#if canImport(MachO)
import MachO
#endif

/// Native crash capture (HQ cmxs7iy8) — opt-in (`captureCrashes: true`).
///
/// At crash time a minimal report is written to disk; the NEXT launch reads it back
/// (`takePending`), deletes it, and the SDK sends it as a `$error` with
/// `kind: "native_crash"`.
///
/// - Uncaught `NSException`: its name and `callStackSymbols` — never its `reason`,
///   which can carry app data. Written from the exception handler (a normal context,
///   Foundation is fine there), then the PREVIOUS handler runs.
/// - Fatal signals (SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE, SIGTRAP): written by the
///   async-signal-safe C handler (TraqioCrashSignals.c) — name, instant, raw frame
///   addresses and the app image's load address for symbolication. Then the previous
///   action is restored and the signal re-raised.
///
/// Both chain: another crash reporter installed before Traqio still gets the crash.
enum TraqioCrashReporter {
  static let fileName = "traqio-crash.report"

  /// Where the report lives: Application Support, never backed up to iCloud.
  static func defaultDirectory() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSTemporaryDirectory())
    return base.appendingPathComponent("io.khufu.traqio", isDirectory: true)
  }

  private static var reportPath = ""
  private static var headerText = ""
  private static var installed = false
  private static let lock = NSLock()

  /// The `key=value` lines every report carries: where it happened. Newlines and `=`
  /// are never part of a value.
  static func header(platform: String, appVersion: String?, appBuild: String?, osVersion: String?, image: String?) -> String {
    func clean(_ v: String) -> String {
      String(v.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").prefix(128))
    }
    var lines = ["platform=\(clean(platform))"]
    if let v = appVersion, !v.isEmpty { lines.append("appVersion=\(clean(v))") }
    if let v = appBuild, !v.isEmpty { lines.append("appBuild=\(clean(v))") }
    if let v = osVersion, !v.isEmpty { lines.append("osVersion=\(clean(v))") }
    if let v = image, !v.isEmpty { lines.append("image=\(clean(v))") }
    return lines.joined(separator: "\n") + "\n"
  }

  /// The main executable's name and load address (`MyApp 0x0000000100000000`): what
  /// symbolicating a signal's raw frames needs. Never the full path (it names the
  /// device's container).
  static func mainImage() -> String? {
    #if canImport(MachO)
    guard let header = _dyld_get_image_header(0), let rawName = _dyld_get_image_name(0) else { return nil }
    let name = (String(cString: rawName) as NSString).lastPathComponent
    return "\(name) 0x" + String(format: "%016lx", UInt(bitPattern: header))
    #else
    return nil
    #endif
  }

  /// Install the handlers, once per process. Returns false when they could not be.
  @discardableResult
  static func install(appVersion: String?, appBuild: String?, osVersion: String?, directory: URL = defaultDirectory()) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent(fileName).path
    let text = header(platform: "ios", appVersion: appVersion, appBuild: appBuild, osVersion: osVersion, image: mainImage())
    reportPath = path
    headerText = text
    #if canImport(ObjectiveC)
    if !installed {
      previousExceptionHandler = NSGetUncaughtExceptionHandler()
      NSSetUncaughtExceptionHandler { exception in TraqioCrashReporter.handle(exception) }
    }
    #endif
    let signals = installSignals(path: path, header: text)
    installed = true
    return signals >= 0
  }

  static func installSignals(path: String, header: String) -> Int32 {
    traqio_crash_install_signals(path, header)
  }

  static func markReported() {
    traqio_crash_mark_reported()
  }

  #if canImport(ObjectiveC)
  private static var previousExceptionHandler: (@convention(c) (NSException) -> Void)?

  private static func handle(_ exception: NSException) {
    let report = exceptionReport(name: exception.name.rawValue, symbols: exception.callStackSymbols, ts: Date().timeIntervalSince1970 * 1000, header: headerText)
    if !reportPath.isEmpty, (try? report.write(toFile: reportPath, atomically: false, encoding: .utf8)) != nil {
      // The SIGABRT that follows must not overwrite this richer report.
      markReported()
    }
    previousExceptionHandler?(exception)
  }
  #endif

  /// The report of an uncaught exception. The name only — the reason stays out.
  static func exceptionReport(name: String, symbols: [String], ts: Double, header: String) -> String {
    var lines = ["type=exception", "name=\(name.replacingOccurrences(of: "\n", with: " "))", "ts=\(Int64(ts))"]
    var text = lines.joined(separator: "\n") + "\n" + header
    lines = symbols.prefix(64).map { "frame=\($0.replacingOccurrences(of: "\n", with: " "))" }
    if !lines.isEmpty { text += lines.joined(separator: "\n") + "\n" }
    return text
  }

  /// A report read back: `type`, `name`, `ts` (epoch ms), `stack` (the image line, then
  /// one frame per line), `platform`, `appVersion`, `appBuild`, `osVersion`. Nil when it
  /// has no name.
  static func parse(_ text: String) -> [String: Any]? {
    var out: [String: Any] = [:]
    var frames: [String] = []
    var image: String?
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
      guard let eq = line.firstIndex(of: "=") else { continue }
      let key = String(line[line.startIndex..<eq])
      let value = String(line[line.index(after: eq)...])
      switch key {
      case "frame": frames.append(value)
      case "image": image = value
      case "ts": if let ms = Double(value) { out["ts"] = ms }
      case "type", "name", "platform", "appVersion", "appBuild", "osVersion": out[key] = value
      default: continue
      }
    }
    guard let name = out["name"] as? String, !name.isEmpty else { return nil }
    let stack = (image.map { ["image \($0)"] } ?? []) + frames
    if !stack.isEmpty { out["stack"] = stack.joined(separator: "\n") }
    return out
  }

  /// The report an earlier run left, removed from disk as it is read — nil when none.
  static func takePending(directory: URL = defaultDirectory()) -> [String: Any]? {
    let url = directory.appendingPathComponent(fileName)
    guard let data = try? Data(contentsOf: url) else { return nil }
    try? FileManager.default.removeItem(at: url)
    guard let text = String(data: data, encoding: .utf8) else { return nil }
    return parse(text)
  }
}
