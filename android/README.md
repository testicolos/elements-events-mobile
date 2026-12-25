# Elements for Android

This repository builds the customer app for Elements Experience. It uses Java 17, Android Views and the platform WebView. The app ID is `qa.com.elements.customer`, the version is `1.0.1` and the version code is `5`.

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

The catalogue and forms use the Elements customer service at `https://elements.com.qa/events/`. The app uses a shared first-party session for customer forms and ticket requests. The live checkout redirect and the Elements cart policy must both allow the provider. Android 9+ opens a separate hosted payment process. Android 8 uses an external browser and requires returning to the app. The original customer session requests the verified receipt. The app displays confirmed outcomes, never infers a failure from closing the gateway and does not offer a retry on a failed receipt. The service controls release of inventory, payment verification, cancellations and refunds. Check server-side enforcement independently. The test code runs separately from the distributed app.

While the main screen is visible, the app refreshes cart units and booth decisions on return and every 30 seconds. Events refresh when opened and while visible, preserving the search field. The app does not reload active forms on routine resume. A lost renderer is replaced using a safe GET. Calendar actions open a draft in the user's calendar app with Doha times. A repeated handoff warns of a possible duplicate, including when the previous editor was dismissed.

## Booth notifications

Both approval and decline banners appear in English or Arabic for the signed-in member. The Account opt-in enables local Android notifications for new decisions detected during foreground refresh. Android 13 or later asks for permission on opt-in. A tap requires the matching login and a fresh authenticated check before opening reservation requests. Signing out, changing sessions or opting out clears local alerts. The service controls which decisions are unread.

Closed-app push requires a separate Android FCM integration, the existing publisher's project for this package, an authenticated registration and removal service and server delivery. No FCM token, credentials or background delivery are provisioned in this build. Coordinate with the website operator before promising remote alerts.

## Offline regression checks

On a disposable guest-only emulator build the debug app and its separate instrumentation APK. Install both APKs, then run the instrumentation below. The test uses an in-memory fixture for customer API requests and blocks network loads in its cart WebView. It exercises synthetic member login state, sign out, badge counts, accepted and declined requests, language switching and native payment outcomes. API 30 also covers posting a local alert. Test the opt-in and denial paths separately on Android 13+.

```sh
sh gradlew --offline :app:assembleDebug :app:assembleDebugAndroidTest
adb install -r app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell am instrument -w qa.com.elements.customer.dev.test/qa.com.elements.customer.CustomerChecks
```

Run the four pure Java checks in `checks/` with JDK 17 using the application's existing jsoup jar.

```sh
src=app/src/main/java/qa/com/elements/customer
out=$(mktemp -d)
javac -encoding UTF-8 -d "$out" -cp "$JSOUP_JAR" "$src/Links.java" "$src/PaymentPolicy.java" "$src/GoogleContract.java" "$src/CalendarEntry.java" "$src/BoothAlertPolicy.java" checks/*.java checks/*/*.java
for check in PaymentChecks GoogleContractChecks CalendarChecks BoothAlertChecks
do
  java -cp "$out:$JSOUP_JAR" "qa.com.elements.customer.$check" || exit 1
done
```

## Release checks

Check both languages on compact and larger screens, including landscape, keyboard visibility and enlarged system text. Use the publisher's authorized reviewer account to verify protected pages. Only run actual charges, wallet transfers, QR admissions and permanent deletion in a controlled test environment with explicit authorization.
