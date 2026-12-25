# Elements Events · Sign in with Google and Apple

The Release and Debug candidates anchor both options above the tab bar on the signed-out Account screen and below the scrolling form on Sign in and Register. Check that the last field remains reachable with the keyboard and in Arabic. Account shortcuts open the normal sign-in screen and request a single provider authorization once WebKit is attached. No sign-in sheet opens just by viewing a page.

**Do not submit before verification.** Shiptavio must enable Sign in with Apple on the existing App ID and refresh profiles. A re-signed BrowserStack installation can lack this entitlement. Use a signed physical device for approval. The private Apple backend requires separate installation and secure configuration. When unavailable the app must show a localized error and leave password sign-in accessible.

## Apple

1. Begin a short-lived session at the fixed Apple start endpoint using a new verifier challenge. Pass the server nonce unchanged and the handle as state to the native Apple authorization controller. Request only name and email.
2. Require the exact active controller and returned state. Send the identity token and authorization code once to the Elements finish endpoint with the handle and verifier. Apple credentials are never stored in preferences or given to web content.
3. The server must verify the exchange, nonce, audience, expiry and account identity. Never merge identities by email. Allow a private relay address. The first authorization can supply a name for editable prefill. A profile continuation only uses its handle, verifier and form fields.
4. Review the separate Elements profile requirements against guideline 4.8 before release. The current account creation form asks for personal details beyond name and email. Do not fabricate values. Confirm any additional data is genuinely required and defer collection where necessary.
5. Test first sign-in, repeat sign-in, cancellation, hidden email delivery, conflicting accounts, denial, expired proof, revocation, sign-out and deletion. Confirm both providers preserve an existing guest cart once and never override a new competing login.

## Google

1. On a signed-out Elements sign-in or registration page, the native button generates a fresh 256-bit verifier. The app posts only its SHA-256 digest to the existing `/events/api/mobile/v1/google/start` endpoint. It accepts only the expected HTTPS begin URL, handle and lifetime.
2. [ASWebAuthenticationSession](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession) opens the Elements handoff. Elements handles Google authorization, PKCE, browser binding, state and nonce. The WKWebView cannot navigate to the provider. The browser's **Back to Elements** link returns to the active system session through `elements-experience://google-return`. No app-wide callback handler is needed. The callback conveys no identity or payment result.
3. The app sends the locally held handle and verifier to the fixed Elements finish endpoint. For a new account it collects the required profile only after the server requests it. An unlinked existing email requires password sign-in and linking from the website. The app never links accounts solely by matching email.
4. Only a signed-in customer response with two protected site cookies can update WebKit. A still-present older cookie requires an explicit signed-out response from the account API. A newer login blocks replacement. The app retains language, consent and cart state. An existing guest selection returns through the authenticated sign-in route so the website can merge or review the cart.

## Repeatable checks

- Run `bash Tests/Verify.sh` from the iOS folder on a Mac. `AuthChecks.swift` exercises the start URL and expiry, exact callback, customer role, cookie attributes and protection against replacing a newer session.
- The companion server fixture `tests/mobile-google-local.php` runs against a disposable copy of the ticketing schema named `elements_auth_test` on loopback port 33781. It reads local database credentials from the ticketing test workspace's untracked `runtime/mysql.json`. Never package that file. Run `php -d allow_url_fopen=0 -d zend.exception_ignore_args=1 tests/mobile-google-local.php` from that workspace. The fixture replaces Google's result with synthetic identities and rolls back database writes. It exercises profile validation, cookie rotation and revocation, guest cart transfer, account conflicts, disabled accounts, denial, expiry and one-time use.
- The test fixture does not open a provider login. For end-to-end verification use a controlled deployment with test accounts. Debug points to the production Elements service by default. Do not create test accounts, reserve production inventory or capture authentication screens with personal data.

## Before publisher approval

1. On both Simulator and iPhone, start with a signed-out English or Arabic profile. Confirm that dismissing the system browser and denying consent leave the app signed out. Repeat after switching apps. Confirm password sign-in still works.
2. On an authorized test environment, verify linked and new customers, an existing unlinked email, a rejected profile followed by a corrected submission, and an expired attempt. Verify the native menu, website profile and tickets agree after sign-in and sign-out. Confirm a guest cart survives a round trip exactly once. Sign out on another device during the test and check how the revoked cookie is handled.
3. Validate an equally prominent privacy-preserving alternative. For Sign in with Apple, Shiptavio must enable the capability for the existing app, refresh signing profiles and configure the account integration. Implement and test server-side identity verification, private email relay, safe account linking and token revocation on deletion. See [Apple configuration](https://developer.apple.com/documentation/signinwithapple/configuring-your-environment-for-sign-in-with-apple) and [Google OAuth policies](https://developers.google.com/identity/protocols/oauth2/policies).
