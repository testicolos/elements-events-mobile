<img src="store/iOS/Icon-1024.png" width="80" alt="Elements app icon">

# Elements Events

Explore live events in Qatar, save a night out and keep tickets ready for entry. The iPhone and Android apps support English and Arabic.

تصفّح فعاليات قطر، واحفظ ما يعجبك، واحتفظ بتذاكرك جاهزة عند الدخول.

[Build instructions](BUILD.md) · [Store icons and screenshots](store/README.md) · [English and Arabic listing copy](store/Listing-EN-AR.txt)

## iOS and Android update candidates · 1.0.1

| Project | Supported phones | Build | Project identifier |
| --- | --- | --- | --- |
| [iOS](ios/) · SwiftUI and WebKit | iPhone, iOS 17 and later | 10 | `com.shiptavio.elements` |
| [Android](android/) · Java and WebView | Android 8.0 and later (API 26+) | 5 | `qa.com.elements.customer` |

Both candidates are on hold for payment, sign-in and device checks. See [release gates](BUILD.md#release-gates). Both apps include the bilingual Elements tab, the homepage curtain and an automatic wait for verified payment results. Android debug installs use a separate .dev application ID. Both apps support in-app reservation updates. See [Android testing and notification limits](android/README.md) and [iOS release checks](BUILD.md) before distribution.

## Building both projects

Use the root of the checkout on a Mac with Xcode 26.3 or later, JDK 17, Android SDK Platform 36 and Android Build Tools 35.0.0. The Android project includes the Gradle wrapper. No app-specific environment variables are required.

```sh
xcodebuild build -project ios/ElementsCustomer.xcodeproj -scheme ElementsCustomer -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO && (cd android && sh gradlew --no-daemon :app:lintRelease :app:bundleRelease)
```

This checks the unsigned iOS Release build and runs Android release lint and bundle tasks. The Android bundle is written to `android/app/build/outputs/bundle/release/app-release.aab`. See [BUILD.md](BUILD.md) for separate commands, iOS archiving and review steps. Confirm the reserved identifiers with the publisher before signing.

Both apps use the [live Elements event catalogue](https://elements.com.qa/events/). SkipCash handles checkout for in-person events. Reviewers should stop before completing a real payment or transfer. Keep review credentials and signing keys outside this repository.
