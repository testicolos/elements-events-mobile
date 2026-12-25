# Elements Events for iPhone

**Release candidate 1.0.1 (10) · Shiptavio · Hold for verification**

This is an update to the existing Elements Events iPhone listing. Keep `com.shiptavio.elements`, the original signing organization and the shared `ElementsCustomer` scheme. The baseline in GitHub is 1.0.0 (3). Verify the last uploaded build in App Store Connect before signing. Increase both target configurations together if build 10 is already in use. Do not create a new listing or App ID.

## Build on a Mac

Use Xcode 26.3 or a compatible newer Xcode with an iOS simulator runtime. The minimum deployment target is iOS 17. The app has no third-party Swift dependencies. Open `ios/ElementsCustomer.xcodeproj`. The project contains English and Arabic resources, the original app icon and the privacy manifest. The SwiftUI/WebKit app uses the existing live Elements service. Do not put Apple keys, payment credentials or test usernames in the project.

From the extracted project root, verify a clean unsigned build.

```sh
xcodebuild build -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer \
  -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
```

Use `cd ios && bash Tests/Verify.sh` for an unsigned rebuild, Swift checks and iPhone Simulator screenshots. Run from a clean extraction with a disposable simulator and the Ruby xcodeproj gem installed. The test runner adds its UI test target only to a temporary copy. It archives the normal simulator app before compiling synthetic account responses for the UI test. The optional browser checks use `node Tests/bridge.cjs` with Playwright and WebKit installed. The test copies are never used for distribution.

## Matching the build to the source

Use the full revision in the Actions run and the source-revision.txt file inside the unsigned-iphone artifact. The device IPA is for BrowserStack test signing. The iPhone-checks artifact from the same run includes the matching unmodified Simulator app. The disposable UI tests exercise the app with simulated checkout and member data. They do not verify live authorization or settlement.

Card entry uses an isolated WebKit window with no injected scripts or customer session. A top-level Elements callback dismisses it and the original customer view requests its stored result. Never use a callback status as proof. Keep the foreground result view covered while the server is still deciding. A verified failure must end the attempt without Retry or automatic cart restoration. Explicit cancellation of an unpaid reservation is a separate action. Verify issuer redirects, 3DS, Apple Pay availability and cancellation on a controlled physical device before submission.

## Checkout confirmation and launch

A verified result for the current hosted attempt appears in a native page above the authenticated browser. My tickets and Orders keep the same customer session. Done intentionally leaves the checkout. Issuance still pending must never claim that tickets are ready. Unresolved status stays covered with a bilingual waiting message and an Orders exit. The active screen asks Elements for a verified update at most once per second, with no overlapping requests. Slower server responses can extend the wait. Confirmed failure offers no retry. The server still determines payment, stock and ticket issuance.

Both apps open to the Elements tab. The native Events tab remains accessible. On iPhone, Apple and Google sign-in appear at the bottom of Account, Sign in and Register. The launch animation uses the three homepage panels, moving upward in 800 ms with a 120 ms stagger. It runs once at startup, skips Reduce Motion and never waits for the network. The UI test holds the first frame in a disposable copy to capture it.

## Admin changes

The app refreshes the active native list on foreground, on return from a website screen and every 30 seconds while visible. A slow connection adds to this interval. Pull to refresh still works. Public catalogue and artwork requests force revalidation. No notifications entitlement, admin login or server deployment is needed. The app does not reload an active web form, payment or QR pass to refresh the underlying list.

## Booth request alerts

A signed-in customer sees a private English or Arabic banner on a native screen after a staff approval or rejection. The app checks on login, on return to the app or from a web screen, and periodically while active. A payment decline on its own never supplies a staff decision. The native bell opens Reservation requests under the active session. The website controls which visible rows count as read. Dismissing the banner leaves the unread count on Account. If individual rows cannot be matched, the message reports an update without guessing the decision.

The ordinary build includes these in-app notifications. The separate push integration requires publisher and server setup. The unsigned QA build will never register for Apple push notifications. To prepare a production push build, complete each step below.

1. Enable Push Notifications for the existing App ID in the publisher team. Use a distribution profile carrying the production APNs entitlement. Do not change the bundle ID.
2. Verify the authenticated registration endpoint, encrypted device bindings, session revocation, APNs sender and worker heartbeat with the website operator. Credentials stay on the server.
3. Pass <code>-xcconfig ElementsCustomer/BoothPush.xcconfig</code> to the device archive command below from the ios directory. Inspect the signed entitlement and embedded profile. Use a separate available build number for any second upload. Do not enable this configuration on BrowserStack or simulator builds.
4. Use signed internal distribution to check Account → Turn on booth alerts. The option requires the server readiness flag. Verify denial, opt-in, delivery with the app closed, tap, disable, sign out, a different login, and token renewal. Lock-screen alerts contain no customer or booking details. Open the app to see the verified decision. Review device identifier and app functionality disclosures before release.

## Release gates

- Verify the matching server release and no-retry rules with isolated fixtures and obtain separate approval for any payment-service deployment. Recheck Safari and Android against staging before any server rollout. Keep production keys, callback endpoints and merchant settings unchanged.
- Test the original iPhone symptom on a signed installation. Include several background cycles, a lock and unlock, switching apps during checkout and a long suspend. Confirm the selected event, typed fields, signed session, tickets and cart recover. For a terminated WebKit process, verify GET-only recovery, with no repeated money movement.
- Verify Google and an equivalent privacy-preserving sign-in option under [Apple guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services). Both Google and Apple appear in the signed-out interface in Release and Debug. Before distribution, enable Sign in with Apple for the existing App ID, renew the profile and verify the signed entitlement. Both the ordinary sign-in entitlement and the optional combined push entitlement include the Default Apple sign-in capability. Review the staged Apple backend, name and email privacy, relay, enrollment rules and revocation before enabling it. Verify both providers with a controlled account on the signed phone. Read ios/Tests/AUTH.md. No provider credentials belong in the app.
- Use offline fixtures for payment tests. The ordinary project points at production. Do not use it to create test orders on production. Complete successful, declined, cancelled, expired, lost-network and late-return cases, including blocked retries, no automatic add-back after failure and duplicate webhook delivery. Check the expected order, inventory, wallet and one ticket issuance before approval.
- Check profile, language, consent, privacy, account deletion access, table links, tickets and calendar on supported iPhones. Verify iOS 17 and current releases, larger text, landscape and a compact phone. Do not transfer funds, delete real accounts or submit real charges in QA.

## Build a signed archive after clearance

An unsigned device application cannot be installed directly or uploaded to the App Store. Shiptavio must use the existing signing team and distribution profile. Select the team under Signing & Capabilities, choose Any iOS Device, then Product → Archive. Alternatively use the following with the approved team selected in the environment.

```sh
xcodebuild archive -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$PWD/ElementsCustomer.xcarchive" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
```

Validate the archive and distribute internally for physical-device verification before approval. Upload only with authorization. The package does not perform a store submission, change the live site or include the Android application.

# Elements for Android · 1.0.1 (5)

Native Java project. Use Android SDK Platform 36, Build Tools 35.0.0 and JDK 17. Gradle 8.13 is included via the wrapper. The standard Android SDK and JDK environment is sufficient. No project-specific variables or signing secrets are needed to compile. Package ID is `qa.com.elements.customer`.

Run from the extracted ZIP root on Linux or macOS.

```sh
cd android && sh gradlew --no-daemon :app:lintRelease :app:bundleRelease
```

The unsigned bundle is in `android/app/build/outputs/bundle/release/app-release.aab`. The publisher must sign for Google Play. Additional notes are in android/README.md. Keep the original Play listing, publishing account, upload key and Play App Signing configuration. Confirm version code 5 is higher than every previous upload. Start with internal testing and wait for approval before public distribution. The Android app uses HTTPS production services and supports API 26 and later. No reviewer credentials are built in.
