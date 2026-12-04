import Foundation

/// The two fields that let the server key a purchase on the STORE's transaction id
/// (HQ cmuf0i3q). Same rule as @traqio/core `track()`: with a transaction id, the
/// event goes out with `transactionId` + `store`, and the server files it under the
/// same `tq1_` key RevenueCat / App Store Server Notifications produce for that
/// transaction (apps/api/src/revenuecat/revenue-key.ts#sdkEventId) — counted once.
enum TraqioRevenueKey {
  /// The store every purchase made through this SDK defaults to: the App Store.
  static let defaultStore = "app_store"

  /// The fields to add to the event; empty when there is no transaction id.
  static func fields(transactionId: String?, store: String?) -> [String: String] {
    let id = (transactionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else { return [:] }
    let st = (store ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return ["transactionId": id, "store": st.isEmpty ? defaultStore : st]
  }
}
