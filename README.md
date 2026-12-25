<img src="store/iOS/Icon-1024.png" width="80" alt="Elements app icon">

# Elements Events

Explore live events in Qatar, save a night out and keep tickets ready for entry. The iPhone and Android apps support English and Arabic.

تصفّح فعاليات قطر، واحفظ ما يعجبك، واحتفظ بتذاكرك جاهزة عند الدخول.

[Build instructions](BUILD.md) · [Store icons and screenshots](store/README.md) · [English and Arabic listing copy](store/Listing-EN-AR.txt)

## iOS and Android update candidates · 1.0.1

| Project | Supported phones | Build | Project identifier |
| --- | --- | --- | --- |
| [iOS](ios/) · SwiftUI and WebKit | iPhone, iOS 17 and later | 12 | `com.shiptavio.elements` |
| [Android](android/) · Java and WebView | Android 8.0 and later (API 26+) | 6 | `qa.com.elements.customer` |

Both apps include English and Arabic navigation, the Elements tab, the launch curtain, automatic payment results and in-app reservation updates. Customers can opt in to background booth decisions on signed builds with push enabled. Confirm both build numbers in the existing store accounts before signing. Verify sign-in, payment return and notification delivery on signed devices before release.

## Publisher builds with background alerts

- **iOS** — Follow [the archive instructions](BUILD.md) and run `python3 ios/ArchiveForShiptavio.py` with the existing team and installed distribution profile. The helper checks production push and Sign in with Apple.
- **Android** — Follow [the private Firebase setup](android/README.md). Set `elementsFirebaseProjectId`, `elementsFirebaseProjectNumber` and `elementsFirebaseJson` in the private build environment. Store the client file outside the checkout. From `android/`, run `sh gradlew --no-daemon -PelementsFcm=true -PelementsFcmCheck=false :app:bundleRelease` and use the existing upload key.

Keep client configuration, signing files and server credentials outside the repository. The default builds below omit remote push.

## Unsigned development checks

Use the root of the checkout on a Mac with Xcode 26.3 or later, JDK 17, Android SDK Platform 36 and Android Build Tools 35.0.0. The Android project includes the Gradle wrapper. Android debug installs use a separate `.dev` application ID.

```sh
xcodebuild build -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO && (cd android && sh gradlew --no-daemon :app:lintRelease :app:bundleRelease)
```

This checks the unsigned iOS Release build and runs Android release lint and bundle tasks. The Android bundle is written to `android/app/build/outputs/bundle/release/app-release.aab`. See [BUILD.md](BUILD.md) for iOS archiving. Confirm the reserved identifiers with the publisher before signing.

Both apps use the [live Elements event catalogue](https://elements.com.qa/events/). SkipCash handles checkout for in-person events. Reviewers should stop before completing a real payment or transfer. Keep review credentials and signing keys outside this repository.
