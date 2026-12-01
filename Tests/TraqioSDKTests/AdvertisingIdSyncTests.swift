import XCTest
@testable import TraqioSDK

/// Todo cmwlauev: the IDFA the install could not carry, posted once ATT is granted later.
final class AdvertisingIdSyncTests: XCTestCase {
  private let idfa = "6D92078A-8246-4BA4-AE5B-76104861E7DC"

  func testPostsANewIdOnceTheInstallIsReported() {
    XCTAssertEqual(TraqioAdvertisingIdSync.toPost(collect: true, installSent: true, current: idfa, acknowledged: nil), idfa)
  }

  func testNothingWhenAlreadyAcknowledged() {
    XCTAssertNil(TraqioAdvertisingIdSync.toPost(collect: true, installSent: true, current: idfa, acknowledged: idfa))
  }

  func testNothingBeforeTheInstallOrWithoutTheOptInOrWithoutATT() {
    XCTAssertNil(TraqioAdvertisingIdSync.toPost(collect: true, installSent: false, current: idfa, acknowledged: nil))
    XCTAssertNil(TraqioAdvertisingIdSync.toPost(collect: false, installSent: true, current: idfa, acknowledged: nil))
    // No ATT = `TraqioAdvertisingId.read()` answers nil.
    XCTAssertNil(TraqioAdvertisingIdSync.toPost(collect: true, installSent: true, current: nil, acknowledged: nil))
  }

  func testAResetIdIsPostedAgain() {
    XCTAssertEqual(
      TraqioAdvertisingIdSync.toPost(collect: true, installSent: true, current: idfa, acknowledged: "11111111-2222-3333-4444-555555555555"),
      idfa
    )
  }

  // HQ cmx4z20d: the IDFA read only after the app's own consent (setAdvertisingIdConsent).

  func testAnAppThatWillAskReadsNothingUntilTheAnswer() {
    XCTAssertFalse(TraqioAdvertisingIdSync.collects(answer: nil, waitForConsent: true, collectAdvertisingId: true))
    XCTAssertTrue(TraqioAdvertisingIdSync.installPending(answer: nil, waitForConsent: true))
    XCTAssertFalse(TraqioAdvertisingIdSync.installPending(answer: "granted", waitForConsent: true))
    XCTAssertTrue(TraqioAdvertisingIdSync.collects(answer: nil, waitForConsent: false, collectAdvertisingId: true))
    XCTAssertFalse(TraqioAdvertisingIdSync.collects(answer: "denied", waitForConsent: false, collectAdvertisingId: true))
  }

  func testAYesPostsTheIdOnceWithTheAnswer() {
    let post = TraqioAdvertisingIdSync.next(answer: "granted", collects: true, installSent: true, current: idfa, acknowledged: nil, answerSent: nil)
    XCTAssertEqual(post, .init(advertisingId: idfa, consent: "granted"))
    XCTAssertNil(TraqioAdvertisingIdSync.next(answer: "granted", collects: true, installSent: true, current: idfa, acknowledged: idfa, answerSent: "granted"))
  }

  func testAYesBeforeATTIsSaidOnceWithoutAnId() {
    let post = TraqioAdvertisingIdSync.next(answer: "granted", collects: true, installSent: true, current: nil, acknowledged: nil, answerSent: nil)
    XCTAssertEqual(post, .init(advertisingId: nil, consent: "granted"))
    XCTAssertNil(TraqioAdvertisingIdSync.next(answer: "granted", collects: true, installSent: true, current: nil, acknowledged: nil, answerSent: "granted"))
  }

  func testANoIsSaidOnceAndALaterYesSendsTheIdAgain() {
    XCTAssertEqual(
      TraqioAdvertisingIdSync.next(answer: "denied", collects: false, installSent: true, current: nil, acknowledged: idfa, answerSent: nil),
      .init(advertisingId: nil, consent: "denied")
    )
    XCTAssertNil(TraqioAdvertisingIdSync.next(answer: "denied", collects: false, installSent: true, current: nil, acknowledged: "", answerSent: "denied"))
    XCTAssertEqual(
      TraqioAdvertisingIdSync.next(answer: "granted", collects: true, installSent: true, current: idfa, acknowledged: "", answerSent: "denied"),
      .init(advertisingId: idfa, consent: "granted")
    )
  }
}
