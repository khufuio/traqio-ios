import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

/// Which environment this app runs in, and the signal that says so
/// (docs/MEASUREMENT_TRUTH.md §1.12): `debug` for a development build or a
/// simulator, `sandbox` for TestFlight and App Review, `production` for the App Store.
///
/// - iOS 16+: `AppTransaction.environment`, « the server environment that signs the
///   app transaction » (https://developer.apple.com/documentation/storekit/apptransaction/environment).
///   TestFlight apps « always run in the sandbox environment »
///   (https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox)
///   and « the App Review team reviews apps in the sandbox » (Apple TN2413): the two are
///   the same answer here. Only `shared` is read; `refresh()` is the call Apple documents
///   as showing a sign-in prompt, and it is never made.
/// - Below iOS 16, or when StoreKit does not answer in time (`shared` « may require
///   network connectivity »): the receipt's file name, `sandboxReceipt` outside the App
///   Store. Apple does not document that name, hence the order.
///
/// Kept identical in packages/sdk-ios, packages/sdk (Expo), packages/sdk-capacitor and
/// packages/sdk-flutter.
struct TraqioEnvironment: Equatable {
  let environment: String
  let signal: String

  static let production = "production"
  static let sandbox = "sandbox"
  static let debug = "debug"

  /// How long the first request may wait for StoreKit before the receipt name decides.
  private static let timeout: TimeInterval = 1.5

  /// `done` is called exactly once, on any queue.
  static func detect(_ done: @escaping (TraqioEnvironment) -> Void) {
    #if targetEnvironment(simulator)
    done(TraqioEnvironment(environment: debug, signal: "simulator"))
    #elseif DEBUG
    done(TraqioEnvironment(environment: debug, signal: "debug_build"))
    #else
    let once = Once(done)
    #if canImport(StoreKit)
    if #available(iOS 16.0, macOS 13.0, *) {
      Task.detached {
        guard let result = try? await AppTransaction.shared else {
          once.call(fromReceipt(name: Bundle.main.appStoreReceiptURL?.lastPathComponent))
          return
        }
        // Verified or not: an environment is a label for statistics, not an entitlement.
        let transaction: AppTransaction
        switch result {
        case .verified(let t): transaction = t
        case .unverified(let t, _): transaction = t
        }
        once.call(fromAppTransaction(transaction.environment.rawValue))
      }
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
        once.call(fromReceipt(name: Bundle.main.appStoreReceiptURL?.lastPathComponent))
      }
      return
    }
    once.call(fromReceipt(name: Bundle.main.appStoreReceiptURL?.lastPathComponent))
    #else
    once.call(fromReceipt(name: nil))
    #endif
    #endif
  }

  /// `AppStore.Environment`: Production, Sandbox or Xcode (StoreKit Testing).
  static func fromAppTransaction(_ raw: String) -> TraqioEnvironment {
    switch raw.lowercased() {
    case "production": return TraqioEnvironment(environment: production, signal: "app_transaction")
    case "xcode": return TraqioEnvironment(environment: debug, signal: "app_transaction")
    default: return TraqioEnvironment(environment: sandbox, signal: "app_transaction")
    }
  }

  static func fromReceipt(name: String?) -> TraqioEnvironment {
    switch name {
    case "sandboxReceipt": return TraqioEnvironment(environment: sandbox, signal: "receipt")
    case "receipt": return TraqioEnvironment(environment: production, signal: "receipt")
    default: return TraqioEnvironment(environment: production, signal: "none")
    }
  }

  /// The first answer wins: StoreKit's, or the timeout's.
  private final class Once {
    private let lock = NSLock()
    private var done: ((TraqioEnvironment) -> Void)?
    init(_ done: @escaping (TraqioEnvironment) -> Void) { self.done = done }
    func call(_ value: TraqioEnvironment) {
      lock.lock()
      let f = done
      done = nil
      lock.unlock()
      f?(value)
    }
  }
}
