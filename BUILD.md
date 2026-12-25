# Elements Events for iPhone

**Shiptavio • iOS 1.0.1 (12) • Local source for the existing App Store listing**

Keep the original publisher account, team, **com.shiptavio.elements** App ID, and shared **ElementsCustomer** scheme. The existing display name is Elements. Changing store metadata does not require a new App ID or a new listing. Build 12 follows the reported TestFlight build 11. Confirm that 1.0.1 is still eligible and 12 is unused in App Store Connect before archiving. If either value has changed, stop and request a coordinated version update.

This package contains source for a signed device archive. No archive, IPA, signing material or server component is included. No build or test result is claimed for this candidate. Upload and public release require separate approval.

## Prepare the publisher Mac

Use Xcode 26.3 or a compatible newer release, a configured Xcode command-line toolchain and Python 3. The deployment target remains iOS 17. The app has no external Swift dependencies.

Use the existing Apple Distribution identity in the publisher Mac's keychain and an already installed, unexpired App Store Connect distribution profile for this exact App ID. The profile must permit production Push Notifications and Sign in with Apple. Confirm the original team against the existing listing or the previous accepted archive. Keep all private keys, provider files, passwords and server credentials outside the project.

## Create the production archive

From the extracted folder containing this file, replace the two placeholders below with the existing team ID and the UUID of the installed App Store Connect profile. Both are identifiers. The helper accepts no keys, passwords, profile files or command-line arguments.

```sh
export DEVELOPMENT_TEAM='<existing publisher team ID>'
export ELEMENTS_APP_STORE_PROFILE_UUID='<installed App Store profile UUID>'
python3 ios/ArchiveForShiptavio.py
```

The helper selects the shared Release scheme for a physical iPhone, manual distribution signing and `-xcconfig ElementsCustomer/BoothPush.xcconfig`. It uses the already installed profile and identity. It requests no provisioning updates and performs no export, upload or submission. The ordinary Xcode archive action alone uses the development project's sign-in entitlement and omits the push selection.

The helper checks the effective configuration and the actual Swift compiler command for `ELEMENTS_BOOTH_PUSH`. It checks the resulting application identity and version, the signature, the embedded profile, the publisher team, production APNs, and the Default Apple sign-in entitlement. A failed check or missing compiler evidence stops the handoff. Keep the archive on hold if Xcode hides compiler flags or the selected profile cannot be verified.

A successful run prints the verified local `ElementsCustomer.xcarchive` path under `~/Library/Developer/ElementsLocalArchives/`. Each run uses a separate private directory. Keep the build log private. No existing archive is replaced. The helper checks the supplied team and profile against the finished archive. Shiptavio remains responsible for confirming ownership and the prior build history in App Store Connect.

## Booth alerts

The authenticated inbox remains available independently of APNs. The website must support `GET /events/api/booth-approvals/?ios=1` with a boolean `push_available` and integer `unread`, plus the authenticated `POST /events/api/mobile/v1/booth-notifications`. Registration requires the customer session and the `X-Elements-Booth: 1` header. The iPhone sends a hexadecimal device token, language and enabled flag. Preserve support for the three-field iPhone request without a platform field. Successful registration returns HTTP 200 JSON with `success` set to true.

Only a signed-in customer with service availability sees **Account → Turn on booth alerts**. Permission requires an explicit tap. The app shows an English or Arabic waiting message while registration is pending. A foreground signal refreshes the in-app banner. A background alert contains generic text and `elements=booth`. Opening it uses the current authenticated inbox and navigates only to Reservation requests when there is an unread decision. A staff decision and a payment decline are separate events.

The website operator owns readiness, protected registration, session revocation, worker scheduling and APNs provider authorization. Signing alone cannot activate delivery. Confirm the approved audience, privacy disclosures and service readiness separately. Never include provider signing material in the mobile source or build package.

## Customer features and development builds

The app retains the Elements launch screen, bilingual navigation, active catalogue refresh, cart, tickets, calendar and the existing Apple and Google sign-in flow. Apple sign-in provisioning is required in both ordinary and push-enabled device builds. Provider setup is described in [the sign-in notes](ios/Tests/AUTH.md).

Payment remains under the existing live Elements integration. Card entry uses an isolated browser and the authenticated Elements session obtains the verified result. A return URL alone cannot prove payment. Never create a live order or charge for build verification.

For ordinary development, open `ios/ElementsCustomer.xcodeproj` and keep the existing scheme and default build settings. Leave the production override out of Simulator and BrowserStack builds. The Simulator cannot register for APNs through this app. The supplied QA fixtures remain separate from distribution builds.
