import XCTest
@testable import TraqioSDK

// HQ cmxl5bfn: the environment an app reports, docs/MEASUREMENT_TRUTH.md §1.12.
final class EnvironmentTests: XCTestCase {
  func testAppTransactionNamesTheEnvironment() {
    XCTAssertEqual(TraqioEnvironment.fromAppTransaction("Production"), TraqioEnvironment(environment: "production", signal: "app_transaction"))
    XCTAssertEqual(TraqioEnvironment.fromAppTransaction("Sandbox"), TraqioEnvironment(environment: "sandbox", signal: "app_transaction"))
    XCTAssertEqual(TraqioEnvironment.fromAppTransaction("Xcode"), TraqioEnvironment(environment: "debug", signal: "app_transaction"))
  }

  func testReceiptNameIsTheFallback() {
    XCTAssertEqual(TraqioEnvironment.fromReceipt(name: "sandboxReceipt"), TraqioEnvironment(environment: "sandbox", signal: "receipt"))
    XCTAssertEqual(TraqioEnvironment.fromReceipt(name: "receipt"), TraqioEnvironment(environment: "production", signal: "receipt"))
  }

  func testNoSignalIsProduction() {
    XCTAssertEqual(TraqioEnvironment.fromReceipt(name: nil), TraqioEnvironment(environment: "production", signal: "none"))
  }
}
