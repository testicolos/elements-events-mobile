# Elements for iPhone · 1.0.0 (3)

This is the iOS customer app for Elements Experience in Qatar. Open `ios/ElementsCustomer.xcodeproj` and use the shared scheme `ElementsCustomer`. The Xcode project uses SwiftUI, WebKit, Core Image and Safari Services. It targets iPhone on iOS 17 or later. The bundle identifier is `com.shiptavio.elements`.

## Build from the extracted ZIP

Use Xcode 26.3 or a compatible newer Xcode. The app needs no downloaded packages, environment file, customer credentials or payment keys. Shiptavio handles team selection, signing and distribution. Run the following from the folder containing this file.

```sh
xcodebuild build -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
```

## Archive for App Store Connect

Select the publishing organization under Signing & Capabilities. Confirm the reserved bundle ID and use the publisher's signing settings. From Xcode, select **Any iOS Device** and **Product → Archive**. For a command-line archive, set `DEVELOPMENT_TEAM` to the publisher’s Team ID in the signing environment and run the following.

```sh
xcodebuild archive -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer -configuration Release -destination 'generic/platform=iOS' -archivePath "$PWD/ElementsCustomer.xcarchive" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
```

## Service integration

The native event catalogue reads https://elements.com.qa/events/ in English and Arabic. Customer sign-in, event details, ticket selection, orders, profile management and account deletion use the public Elements ticketing service. The ticket list and entry codes come from the authenticated customer API. Do not put reviewer credentials in project files.

SkipCash hosts payments for physical event admission. The app opens the payment link in the system browser sheet and asks Elements for order status after the sheet closes. Only the server can confirm payment. No card details, payment secrets or signing keys belong in the app. Avoid authorizing a live payment during review.

## Tables and wallet

The Elements service handles reservation approval, share amounts, deadlines, eligibility, credits, transfers and settlement. The app uses the same signed-in customer session for booking, the wallet and payment status. Table splitting is available only for eligible reservations when enabled by Elements.

Under **Account → Open a table link** or **الحساب ← فتح رابط طاولة**, paste the individual Elements payment link. The app accepts only a complete Elements table-share URL. The app does not monitor the clipboard. Links opened from other apps can stay in the browser. This build does not require Universal Links or a website change. Treat the links as private and omit real links from screenshots and review notes.

**Account → My wallet** or **الحساب ← محفظتي** opens the balance, transaction history and transfer flow. Signed-in customers can also use the account menu. Verify the displayed recipient and amount before confirming a transfer.

## Build 3 checks

1. Open the cart and confirm that Pay opens the hosted SkipCash sheet. Check the same handoff for an approved reservation and a permitted retry. The app accepts production checkout links from `api.skipcash.app` only. SkipCash controls the available payment methods.
2. Tap Done to refresh the order in the signed-in app. Closing the sheet alone cannot mark an order as paid. The Elements server verifies the payment, normalizes the capture time and handles tickets and email. The app does not adjust the payment timestamp.
3. Check the three-line menu next to the cart after signing in. Choose **Sign out** or **تسجيل الخروج**. Confirm the app returns to Events and My tickets asks for sign-in. Guests should see no account menu.
4. With an eligible test reservation, confirm the organizer can review the share breakdown and deadline, copy a link or choose WhatsApp. Check a guest link and a signed-in contribution. After the payment sheet closes, the app reloads that specific share so Elements can verify its status. A failed connection must never resubmit a charge or transfer.
5. Check the wallet balance and ledger, recipient preview and available wallet credit at checkout. Stop before confirming a live transfer or payment. Test settlement, expiry and credit allocation only in an authorized test environment.
6. Check English and Arabic on a compact iPhone, a standard iPhone and a larger iPhone, including landscape, larger text, the software keyboard and safe areas. Cover iOS 17 and later supported releases. Verify account controls, table links, wallet, tickets and privacy remain accessible by scrolling.

## Account and privacy

The app has no public posting, advertising SDK, device location request or digital purchases. It may request camera or photo access when a customer elects to upload a profile photo.

**Account → Delete account** (Arabic **الحساب ← حذف الحساب**) opens the live deletion form. The customer enters a fresh six-digit email code, checks the permanent deletion confirmation and taps **Permanently delete my account**. The code expires after 10 minutes. Eligible accounts are deleted immediately. Deletion permanently removes the profile and signs the customer out on all devices. Wallet credit, active tickets or bookings, and unresolved payments or refunds can require staff review while the account stays active. Elements keeps transaction records without the customer’s profile details.

Keep CustomerLanguage.js and both localized InfoPlist.strings resources in the application bundle. CustomerLanguage.js is a local WebKit content script limited to Elements ticketing pages. It localizes the existing form labels and validation on older server versions. The server controls the language of verification emails and the translated ticket data.


# Elements for Android · 1.0.0 (4)

Native Java project. Use Android SDK Platform 36, Build Tools 35.0.0 and JDK 17. Gradle 8.13 is included via the wrapper. The standard Android SDK and JDK environment is sufficient. No project-specific variables or signing secrets are needed to compile. Package ID is `qa.com.elements.customer`.

Run from the extracted ZIP root on Linux or macOS.

```sh
cd android && sh gradlew --no-daemon :app:lintRelease :app:bundleRelease
```

The unsigned bundle is in `android/app/build/outputs/bundle/release/app-release.aab`. The publisher must sign for Google Play. Additional notes are in android/README.md. Target the public Google Play listing. The Android app uses HTTPS production services and supports API 26 and later. No reviewer credentials are built in.
