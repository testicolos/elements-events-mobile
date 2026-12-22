# Elements for Android

This repository builds the customer app for Elements Experience. It uses Java 17, Android Views and the platform WebView. The app ID is `qa.com.elements.customer`, the version is `1.0.0` and the version code is `4`.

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
- Choose **View event** to select tickets or request a reservation. Sign in by email when asked. **Account → Reservation requests** shows request decisions and payment actions when available.
- To split payment, add one eligible table to an otherwise empty cart. The service checks account eligibility, table limits and the hold deadline. Choose **Split Payment** in the cart when available. Visit **Account → Orders and receipts** to follow individual contributions and share payment links. Only the organizer gets the table ticket after the full payment clears.
- A payer can paste an individual Elements invitation in **Account → Open a table link** and review the amount and deadline. On devices that offer this app as a link handler, it can also receive an invitation directly. Automatic App Link verification is not configured.
- **Account → My wallet** opens available balance, credit history and transfers using the recipient's registered email. Wallet credit can be applied at eligible checkout. If the split expires, the service handles credits for signed-in contributors and routes guest credits to the organizer.
- **Tickets** loads the signed-in customer's passes. The app requests a QR code from the ticketing service when a pass is opened. **Account → Tickets and refunds** opens full ticket and refund management.
- **Account → Privacy policy** contains the Android notice. **Account → Delete account** opens the email verification and permanent deletion form. Wallet balances, active tickets or bookings and pending payments or refunds can trigger staff review.

The catalogue and forms use the Elements customer service at `https://elements.com.qa/events/`. The app uses a shared first-party session for customer forms and ticket requests. SkipCash opens in the system browser. Upon return, the app asks Elements for authoritative payment status. Closing a browser alone never confirms payment. No card entry, payment simulation or test data is built into this project.

## Release checks

Check both languages on compact and larger screens, including landscape, keyboard visibility and enlarged system text. Use the publisher's authorized reviewer account to verify protected pages. Only run actual charges, wallet transfers, QR admissions and permanent deletion in a controlled test environment with explicit authorization.
