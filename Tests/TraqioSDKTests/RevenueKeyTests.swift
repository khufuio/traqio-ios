import XCTest
@testable import TraqioSDK

// HQ cmuf0i3q: transactionId + store on track(), same rule as @traqio/core.
final class RevenueKeyTests: XCTestCase {
  func testNoTransactionIdAddsNothing() {
    XCTAssertEqual(TraqioRevenueKey.fields(transactionId: nil, store: nil), [:])
    XCTAssertEqual(TraqioRevenueKey.fields(transactionId: "  ", store: "app_store"), [:])
  }

  func testTransactionIdDefaultsToTheAppStore() {
    XCTAssertEqual(
      TraqioRevenueKey.fields(transactionId: " 2000000123456789 ", store: nil),
      ["transactionId": "2000000123456789", "store": "app_store"])
    XCTAssertEqual(TraqioRevenueKey.fields(transactionId: "1", store: " ")["store"], "app_store")
  }

  func testExplicitStoreWins() {
    XCTAssertEqual(TraqioRevenueKey.fields(transactionId: "1", store: "mac_app_store")["store"], "mac_app_store")
  }
}
