# TraqioSDK — the Traqio iOS SDK

The [Traqio](https://traqio.app) SDK for native iOS apps in Swift. iOS gives apps no
install referrer, so it measures with Apple's own channels: it registers each install
with **SKAdNetwork** and sets its conversion value from the mapping you publish in the
Traqio console, and it reports the **Apple Ads** attribution token (AdServices). It
queues your events offline, records app opens and resolves universal links. No IDFA by
default (opt-in, below), no App Tracking Transparency prompt, no pasteboard.

## Install

Swift Package Manager:

```swift
.package(url: "https://github.com/khufuio/traqio-ios", from: "0.1.0")
```

or CocoaPods: `pod 'TraqioSDK', '~> 0.1'`.

In `Info.plist`, declare Traqio as the SKAdNetwork postback endpoint:

```xml
<key>NSAdvertisingAttributionReportEndpoint</key>
<string>https://api.traqio.app</string>
```

## Initialize

```swift
import TraqioSDK

@main
struct MyApp: App {
    init() {
        Traqio.start(sdkKey: "YOUR_SDK_KEY", endpoint: "https://api.traqio.app")
    }
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { Traqio.handleUrl($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { Traqio.handleUserActivity($0) }
        }
    }
}
```

## Track events

```swift
Traqio.setUserId(user.id)   // the same id you give RevenueCat (app_user_id)
Traqio.track("purchase", value: 9.99, currency: "EUR",  // also moves the SKAN conversion value
             transactionId: String(transaction.id))     // StoreKit 2 Transaction.id
```

Pass the store's **transaction id** with a purchase (StoreKit 2's `Transaction.id`, StoreKit 1's `transactionIdentifier`): the server then keys the
event on the same id RevenueCat / App Store Server Notifications / Play RTDN produce
for that transaction, so a purchase they also report is counted **once**. Without it,
such a purchase is counted twice (console warning `revenue_sdk_unkeyed`). `store`
defaults to `app_store`; also `mac_app_store`, `amazon`, `stripe`.

## Product analytics

`capture` records a product-analytics event and `screen` a screen view — what the
console's Analytics section reads (events, top screens, funnels, a split by property).
Neither is a conversion: they go to `/ingest/analytics`, are never billed and never
reach an ad network. A purchase or a sign-up stays `track`.

```swift
Traqio.capture("deck_built", properties: ["cards": 40, "format": "standard"])

// When a screen appears — viewDidAppear, or SwiftUI's .onAppear
Traqio.screen("Paywall", properties: ["variant": "b"])

// The user's properties: a breakdown, a report dimension, a cohort condition
Traqio.identify(user.id, traits: ["plan": "pro", "seats": 12], traitsOnce: ["signup_platform": "ios"])

// Super-properties: added to every analytics event from now on (kept across launches)
Traqio.register(["app_flavor": "beta"])
Traqio.unregister("app_flavor")
```

Batched (up to 50 per request), flushed when the app goes to the background, kept on
the device while offline and retried with back-off; a call never throws. Calls made
before `start` wait for it. Properties must survive JSON and stay under 4 KB, else they
are dropped and the event kept; names starting with `$` are reserved. The same screen
twice in a row counts once, and later events carry the screen in view. A session ends
after 30 idle minutes. Trait values are text, numbers or booleans — never an email or
a name. Debug builds land in the console's Test mode (Analytics) and are counted nowhere.

## Groups (B2B accounts)

If your users work inside accounts — a company, a workspace, a team — call `group`
after sign-in with the account's type and **your own account id**. Every analytics
event that follows counts for that account, so the console's Analytics can count
accounts instead of people: unique accounts, funnels and retention by account, and the
list of accounts with their properties.

```swift
Traqio.group("company", key: account.id, traits: ["plan": "pro", "seats": 12])

// On sign-out
Traqio.resetGroups()
```

The type is lowercase (`company`, `workspace`, `team`), five types at most; the key is
your account id, 256 characters at most — never an email. Traits describe the account
(a plan, a seat count) under the same rules as `identify` — never an email or a
person's name. Groups are kept across launches and attached to every analytics event
queued afterwards (never to `identify`); a call with the same key and no traits sends
nothing, so calling it at every launch is fine. Call `resetGroups()` on sign-out;
`getGroups()` returns the groups held.

## Alias, sign-out and experiments

```swift
// At sign-up: the guest id you used so far is this user.
Traqio.identify(user.id)
Traqio.alias(guestId)

// On sign-out
Traqio.reset()

// Where the user first meets an experiment's variant
Traqio.exposure("paywall_copy", variant: "b")
```

`alias` merges what this device sent under the previous id (1–256 characters) into the
current user; it needs a current user id and is ignored for the same id. `reset` forgets
the user id, the super-properties, the groups and the screen in view, and starts a new
session — the device id, consent and pending events are kept, and events queued before
it still count for the signed-out user. `exposure` sends `$exposure` with `experiment` and
`variant` (1–200 characters each), what the console's experiment analysis reads.

## Errors and crashes (opt-in)

Off by default. With `captureCrashes`, your app's native crashes show in the console under Analytics › Errors, tagged as native crashes, with the app version and the users affected:

```swift
Traqio.start(sdkKey: "YOUR_SDK_KEY", endpoint: "https://api.traqio.app", captureCrashes: true)
```

- Captured: an uncaught `NSException` and the fatal signals SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE and SIGTRAP. Call `start` early (`didFinishLaunching`), from the main thread.
- At crash time a small report is written to disk by an async-signal-safe handler; it is sent at the next launch. Handlers installed before Traqio (another crash reporter) still receive the crash.
- Privacy: the exception's or the signal's NAME (never the exception's reason), the stack, the app version and build. Nothing about the user is added. Signal reports hold raw addresses: symbolicate them with your dSYM and the `image` line at the top of the stack.

## Advertising id (opt-in)

Off by default — the SDK reads no IDFA unless you turn it on, and **never shows the
App Tracking Transparency prompt**. Turn it on when you buy on a network that
attributes by IDFA (**Unity Ads**, **AppLovin**): their click carries it, and Traqio
matches it — hashed — to the install, then sends Unity its install postback.

```swift
// 1. Your app asks ATT itself, whenever its onboarding does — before or after start.
// 2. Link AdSupport in your target (most ad SDKs already do).
Traqio.start(sdkKey: "SDK_KEY", endpoint: "https://api.traqio.app", collectAdvertisingId: true)
```

The IDFA is sent only if the user granted ATT: with the install when they already had,
otherwise once, at the first start or return to the foreground after they allowed it
(`POST /ingest/advertising-id`). Traqio keeps it on that install and sends it to Meta as
`madid` (with `advertiser_tracking_enabled: true`) and to TikTok with the device's later
conversions; it is dropped if the user withdraws ATT or denies consent. It is never used
as the user's identity — that stays the SDK's first-party device id and your user id.

Your app asks after the first launch? Start with `waitForAdvertisingIdConsent: true` and
report the ATT answer: the IDFA is not read before it, and the install's Meta / TikTok
postback waits up to one hour for it.

```swift
Traqio.start(sdkKey: "SDK_KEY", endpoint: "https://api.traqio.app", waitForAdvertisingIdConsent: true)
ATTrackingManager.requestTrackingAuthorization { status in
  Traqio.setAdvertisingIdConsent(status == .authorized)
}
```

## Ad revenue (AdMob, AppLovin MAX)

```swift
Traqio.start(sdkKey: "SDK_KEY", endpoint: "https://api.traqio.app",
             adRevenue: TraqioAdRevenueOptions(admob: true, applovinMax: true))
```

- **Google Mobile Ads (9.10 → 13.x)**: **automatic**, every format. Each ad gets Traqio's paid event handler as it loads, and a handler you set yourself keeps running (wrapped, not replaced). This goes through the SDK's public Objective-C entry points, looked up by name: Google Mobile Ads is not a dependency, and a renamed entry point is skipped, never a crash. With the option off, the per-ad alternative is `Traqio.watchAdMob(ad)`.
- **AppLovin MAX**: **automatic**, every format, through AppLovin's "Impression-Level User Revenue API for MMPs" (`max_revenue_events`).
- **Turn the option on, then call nothing by hand for that network.** Once Traqio captures it, the manual calls for it (`trackAdRevenue`, `trackMaxAdRevenue`) are ignored with one warning in the log, so an impression can never be counted twice. `Traqio.watchAdMob(ad)` stays harmless: an ad already reporting is never wrapped twice.
- Manual, with the option off: `Traqio.trackAdRevenue(valueMicros:currency:…)` / `Traqio.trackMaxAdRevenue(revenue:…)`. `testAds: true` while on test ad units.

Details, the manual fallback and the automation level of every platform: https://traqio.app/docs/integrations/admob

## Live and Test

The console has a **Live** mode and a **Test** mode. One SDK key serves both: each request
says which environment the app runs in.

| Environment | Console | Detected when |
|---|---|---|
| `production` | Live | nothing says the app is a test |
| `sandbox` | Test | installed from TestFlight, or run by App Review: StoreKit's `AppTransaction` (iOS 16+), the App Store receipt below |
| `debug` | Test | a build compiled in the Debug configuration (SwiftPM and CocoaPods build the SDK with your app's), or a simulator |

Test data is never counted in Live reports, attributed, sent to ad networks or billed. The
install is remembered per mode, so a Live app installed over a Test one on the same device
still reports its own install.

Not detected:

- **TestFlight or App Review.** Apple gives the same answer for both, `sandbox`.

```swift
Traqio.start(sdkKey: "SDK_KEY", endpoint: "https://api.traqio.app", environment: "sandbox") // overrides the detection
Traqio.environment // "production", "sandbox" or "debug"; nil until start has settled it
```

`debug: true` is short for `environment: "debug"`, `debug: false` for
`environment: "production"`; `environment` wins when both are set. `Traqio.isDebug` is true
in Test mode.

When the store says one purchase is a test, mark that event: it goes to Test and never
counts as revenue, whatever the app runs as.

```swift
Traqio.track("purchase", value: 9.99, currency: "EUR", transactionId: id, sandbox: true)
```

## Requirements

- iOS 14+ (Apple Ads attribution needs iOS 14.3+), Swift 5.7.
- StoreKit, UIKit; AdServices weakly linked.

## Documentation

**https://traqio.app/docs/sdks/ios** — universal links, conversion values, the full API.

## License

MIT
