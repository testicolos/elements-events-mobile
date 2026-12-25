# Elements for Android

This private testing candidate builds the customer app for Elements Experience. It uses Java 17, Android Views and the platform WebView. The app ID is `qa.com.elements.customer`, the version is `1.0.1` and the proposed version code is `7`.

The publisher must confirm that code 7 is unused and higher than every previous upload across all Play tracks. If another build has taken that code, select the next unused higher value before building. Keep the existing listing, package and signing ownership. Use the registered upload key only in the publisher's private signing process. This source copy grants no authority to sign, upload, activate delivery or release.

## Build

Install JDK 17, Android SDK Platform 36 and Android SDK Build Tools 35.0.0. Set `ANDROID_HOME` to the SDK directory and `JAVA_HOME` to JDK 17. The Gradle 8.13 wrapper downloads dependencies from Google and Maven Central.

On a macOS or Linux build worker, run

```sh
sh gradlew --no-daemon :app:lintRelease :app:bundleRelease
```

On Windows, run

```powershell
.\gradlew.bat --no-daemon :app:lintRelease :app:bundleRelease
```

The unsigned release bundle is `app/build/outputs/bundle/release/app-release.aab`. Use the publisher's secure signing workflow for the intended listing. Confirm that the Play account can publish under this package ID and that the version code is higher than any previous upload. No signing credentials or reviewer accounts are included.

For local development use `:app:assembleDebug`. Do not upload a debug APK. The project supports Android 8.0 (API 26) and higher and targets Android 16 (API 36). Use an up-to-date Android System WebView and a browser for hosted payment.

## Customer flows

- Browse upcoming events and search by name or venue without an account. Hearts save event links locally. The language switch changes the app and booking pages between English and Arabic.
- Choose **View event** to select tickets or request a reservation. Sign in by email or choose Google at the bottom of Account or Sign in. Google authorization uses an external browser and the existing mobile challenge exchange. The callback is a wake-up signal. Only the active verifier can complete the exchange. Apple sign-in is an iPhone integration. **Account → Reservation requests** shows request decisions and payment actions when available.
- To split payment, add one eligible table to an otherwise empty cart. The service checks account eligibility, table limits and the hold deadline. Choose **Split Payment** in the cart when available. Visit **Account → Orders and receipts** to follow individual contributions and share payment links. Only the organizer gets the table ticket after the full payment clears.
- A payer can paste an individual Elements invitation in **Account → Open a table link** and review the amount and deadline. On devices that offer this app as a link handler, it can also receive an invitation directly. Automatic App Link verification is not configured.
- **Account → My wallet** opens available balance, credit history and transfers using the recipient's registered email. Wallet credit can be applied at eligible checkout. If the split expires, the service handles credits for signed-in contributors and routes guest credits to the organizer.
- **Tickets** loads the signed-in customer's passes. The app requests a QR code from the ticketing service when a pass is opened. **Account → Tickets and refunds** opens full ticket and refund management.
- **Account → Privacy policy** contains the Android notice. **Account → Delete account** opens the email verification and permanent deletion form. Wallet balances, active tickets or bookings and pending payments or refunds can trigger staff review.

The catalogue and forms use the Elements customer service at `https://elements.com.qa/events/`. The app uses a shared first-party session for customer forms and ticket requests. The live checkout redirect and the Elements cart policy must both allow the provider. Ticket and booth checkout prefers a Chrome Custom Tab. Only the approved gateway URL goes to Chrome. During checkout an in-memory observer uses the existing authenticated Elements status endpoint for up to 15 minutes. When Elements confirms an outcome the app requests closure of its own tab. Android can suspend the app or place the browser in a different task. In that case close the payment tab to return. On devices without Chrome and for split-table shares, the existing isolated checkout on Android 9+ and system browser on Android 8 remain available. The original customer session requests the verified receipt. The app displays confirmed outcomes, never infers a failure from closing the gateway and does not offer a retry on a failed receipt. The service controls release of inventory, payment verification, cancellations and refunds. Check server-side enforcement independently. The test code runs separately from the distributed app.

While the main screen is visible, the app refreshes cart units and booth decisions on return and every 30 seconds. Events refresh when opened and while visible, preserving the search field. The app does not reload active forms on routine resume. A lost renderer is replaced using a safe GET. Calendar actions open a draft in the user's calendar app with Doha times. A repeated handoff warns of a possible duplicate, including when the previous editor was dismissed.

## Booth notifications

Both approval and decline banners appear in English or Arabic for the signed-in member. The Account opt-in enables local Android notifications for new decisions detected during foreground refresh. Android 13 or later asks for permission on opt-in. A tap requires the matching login and a fresh authenticated check before opening reservation requests. Signing out, changing sessions or opting out clears local alerts. The service controls which decisions are unread.

Background delivery is optional. Existing Android code 5 in internal testing has local alerts only. In this source the default build and all debug builds exclude Firebase. The optional release integration uses Firebase Messaging 26.0.3, with analytics and automatic token registration disabled. A separate checkbox appears after local opt-in when the authenticated Android inbox advertises availability. An existing local notification preference alone never enrolls a phone. Each new local opt-in waits for a fresh authenticated inbox and saves existing unread decisions silently. New decisions trigger alerts only after this sync. Signing out or opting out clears the baseline.

The server must return an integer unread count and boolean push_available from `GET /events/api/booth-approvals/?android=1`. Use the authenticated `POST /events/api/mobile/v1/booth-notifications` with the current customer cookie and `X-Elements-Booth: 1`. Send four fields, platform "android", the case-sensitive device token, language "en" or "ar" and boolean enabled. The reply must be HTTP 200 with JSON success true. Disable must continue working when the worker is unavailable. The server must revoke the binding on session deletion and exclude expired accounts.

FCM HTTP v1 messages must be data-only with exactly `{"elements":"booth"}` and a package restriction to `qa.com.elements.customer`. Omit both notification blocks so Android cannot bypass consent and authentication. A scheduled job rechecks the signed-in inbox. Polling and jobs share a decision snapshot. The system notification is private and its one-shot tap opens only reservation requests after revalidation. Android Keystore protects the token copy used for removal. Sign-out, revocation or a new session invalidates local eligibility. OS restrictions and network availability can delay or prevent alerts.

### Build modes

* Default `sh gradlew :app:bundleRelease` keeps local-only behavior.
* `sh gradlew -PelementsFcmCheck=true :app:assembleRelease :app:bundleRelease :app:lintRelease` compiles the service and SDK without a Firebase client, sets the -fcm-check suffix and leaves registration off. Never distribute that build.
* Only after project verification and approval, set Gradle properties elementsFcm=true, elementsFirebaseProjectId, elementsFirebaseProjectNumber and elementsFirebaseJson through the private build environment. The last property is an absolute path to an external google-services.json. Verify the ID and number independently with the Elements account owner. The build validates the package, project ID, sender number and client shape, and maps the four Android resource values for Firebase. Do not include provider credentials or client configuration in Git or handoff archives. Confirm the proposed code with the publisher and review Play Data safety and the privacy notice.

## Offline regression checks

Compile the debug app and instrumentation sources offline without assembling or signing APKs using `sh gradlew --offline :app:compileDebugJavaWithJavac :app:compileDebugAndroidTestJavaWithJavac`. This requires the SDK and Gradle dependencies to be cached.

For a separate authorized emulator run, use a disposable guest-only profile. The test uses an in-memory fixture for customer API requests and blocks network loads in its cart WebView. It exercises synthetic member login state, sign out, badge counts, accepted and declined requests, language switching and native payment outcomes. API 30 and permitted Android 13+ profiles also cover authenticated registration with an injected test driver, scheduled rotation, an Android tray notification with the Activity backgrounded, revocation and one-shot taps. The instrumented debug build contains no FCM client.

```sh
sh gradlew --offline :app:assembleDebug :app:assembleDebugAndroidTest
adb install -r app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell am instrument -w qa.com.elements.customer.dev.test/qa.com.elements.customer.CustomerChecks
```

On Android 13+, run the suite separately on QA profiles with the desired permission state already in place. An optional `-e boothAccess granted`, `-e boothAccess denied` or `-e boothAccess blocked` argument after `-w` makes a state mismatch fail. Each run reports the state it observed. Denied includes a permission that has never been granted. Blocked means permission exists but app or channel notifications are off. The suite leaves permission and channel settings unchanged. It verifies that unavailable access clears stale fixture opt-ins, prevents token acquisition and preserves in-app decisions. Verify the actual system permission dialog and a manual notification tap separately. A remote wakeup with no new authenticated decision should be silent. Do not create an order to test delivery.

Run the five pure Java checks in `checks/` with JDK 17 using the application's existing jsoup jar.

```sh
src=app/src/main/java/qa/com/elements/customer
out=$(mktemp -d)
javac -encoding UTF-8 -d "$out" -cp "$JSOUP_JAR" "$src/Links.java" "$src/PaymentPolicy.java" "$src/CheckoutWatch.java" "$src/GoogleContract.java" "$src/CalendarEntry.java" "$src/BoothAlertPolicy.java" checks/*.java checks/*/*.java
for check in PaymentChecks CheckoutWatchChecks GoogleContractChecks CalendarChecks BoothAlertChecks
do
  java -cp "$out:$JSOUP_JAR" "qa.com.elements.customer.$check" || exit 1
done
```

## Release checks

Check both languages on compact and larger screens, including landscape, keyboard visibility and enlarged system text. Use the publisher's authorized reviewer account to verify protected pages. Only run actual charges, wallet transfers, QR admissions and permanent deletion in a controlled test environment with explicit authorization.

### Cold notification regression

On a clean disposable API 30 emulator or Android 13+ QA profile with permission already granted, run these two separate instrumentation processes in order. The first saves a short-lived synthetic cookie and consent. The second starts a job without a foreground Activity, verifies the English alert, simulates an expired session and clears the fixture. The test uses a fake transport and in-memory HTTPS fixtures. It does not test the Google delivery network.

```sh
adb shell am instrument -w -e boothCold seed qa.com.elements.customer.dev.test/qa.com.elements.customer.CustomerChecks
adb shell am instrument -w -e boothCold receive qa.com.elements.customer.dev.test/qa.com.elements.customer.CustomerChecks
```
