[![Ping Identity](https://www.pingidentity.com/content/dam/picr/nav/Ping-Logo-2.svg)](https://github.com/ForgeRock/sdk-sample-apps)

# Journey app using Flutter

Ping provides these Flutter samples to help demonstrate SDK functionality/implementation. They are provided "as is" and are not official products of Ping and are not officially supported.

## Introduction

This sample is a Flutter application that uses the `ping_journey` bridge plugin (see
[`../flutter-sdk-bridge/`](../flutter-sdk-bridge/)) to authenticate against a PingAM/PingOne
Advanced Identity Cloud authentication Journey. It demonstrates:

- Starting a named Journey and rendering its callbacks dynamically (Name, Password, Validated
  Username/Password, Choice, KBA, Terms and Conditions, Text Input/Output, and String/Number/
  Boolean Attribute Input).
- Flow-control callbacks, which advance on their own instead of waiting for a Next tap:
  `ConfirmationCallback` (option buttons that submit immediately), `PollingWaitCallback` (a waiting
  state that auto-advances after the server-specified interval) and `SuspendedTextOutputCallback`
  (a message that holds the journey until the user opens an emailed link). The shared Next button
  is hidden for all three.
- Device profile collection (`ping_device_profile`): an automatic "Gathering device profile…" step
  that collects the profile and advances the journey. The shared Next button is hidden for it too,
  so the journey only advances once the profile was collected; if the collection fails (iOS, for
  example, when location access is denied) the error is shown and the step offers "Try again".
- Resuming a journey suspended by an Email Suspend node from the emailed link (deep link).
- Social sign-in (Google, Facebook, Apple): a Select Identity Provider chooser that renders one button per
  provider the server offers, and the provider's own sign-in (`ping_external_idp`).
- Advancing the flow (`next()`) and recovering from an `ErrorNode`/`FailureNode` via a "Try Again"
  button.
- Retrieving the access/refresh token and userinfo after a successful login (OIDC module).
- Signing off and restarting.

The bridge wraps the published native Android and iOS Ping SDKs (native-wrapper approach) rather
than a pure-Dart reimplementation.

## Requirements

- Flutter 3.44.x stable / Dart 3.12.x
- A PingAM/PingOne Advanced Identity Cloud server with a configured authentication Journey
- Android: API level 29+, Java 21
- iOS: 16.0+, Xcode with Swift Package Manager support

## Getting Started

To try out the Journey Flutter sample, perform these steps:

1. Configure Ping Services. Ensure you have a PingAM/AIC server configured with an authentication
   Journey (e.g. "Login") and, if you want the post-login token exchange, an OAuth 2.0 application
   for native mobile apps. More details in this
   [documentation](https://backstage.forgerock.com/docs/sdks/latest/sdks/serverconfiguration/pingone/create-oauth2-client.html).
2. Clone this repo:

   ```
   git clone https://github.com/ForgeRock/sdk-sample-apps.git
   ```
3. From `sdk-sample-apps/flutter/`, run `flutter pub get` to resolve the pub workspace
   (`flutter-sdk-bridge/ping_core`, `flutter-sdk-bridge/ping_journey`, `flutter-journey`).
4. Open [`lib/config/env.dart`](lib/config/env.dart) and replace the TODO placeholders:
   - `serverUrl`, `realm`, `cookie` — your tenant's Journey server configuration.
   - `oidcConfig` — your OAuth 2.0 client's `clientId`/`discoveryEndpoint`/`scopes`/`redirectUri`,
     or leave `null` to skip the post-login token exchange (Journey-only, session login). It stays
     `null` until `clientId` is configured.

   Every value can instead be passed at build time with `--dart-define` (or
   `--dart-define-from-file=../.env`) using the keys `PINGAIC_SERVER_URL`, `PINGAIC_REALM`, `PINGAIC_COOKIE`,
   `PINGAIC_DISCOVERY_ENDPOINT`, `PINGAIC_CLIENT_ID`, `PINGAIC_REDIRECT_URI` and `PINGAIC_SCOPES`
   (comma- or space-separated).
5. If you set `oidcConfig`, register `redirectUri`'s custom scheme with the Android host:
   - Android: set `manifestPlaceholders["appRedirectUriScheme"]` in `android/app/build.gradle.kts`
     to the scheme (already set for this sample's scheme). Since native `browser` 2.2.0 this
     placeholder is required even when `oidcConfig` is `null`, because the app links `ping_oidc`.
   - iOS: no `Info.plist` change is required — `ASWebAuthenticationSession`'s callback scheme is
     set programmatically from `redirectUri`, so there is no `CFBundleURLTypes` entry to add.
6. Run the app: `flutter run` from this directory (`flutter-journey/`), or open
   `ios/Runner.xcworkspace` in Xcode / the Android project in Android Studio.

## Social sign-in (External IdP)

A journey with a **Select Identity Provider** node renders a button for each provider the server offers
(and a "Next" for username/password when the node allows local sign-in). Picking one submits the choice;
the next page runs the provider's own sign-in (Google's Credential Manager sheet, the Facebook SDK, or
Sign in with Apple) and continues the journey when it finishes. Cancelling or a failed sign-in offers "Try again" or "Choose another
provider", which starts the journey over at the chooser. While a provider's sign-in is on screen the sample shows
its spinner and has no cancel button: close the provider's own UI to cancel (see
[A sign-in that never returns](../flutter-sdk-bridge/ping_external_idp/README.md#a-sign-in-that-never-returns-known-limitation)).
The provider's token stays in the native SDK — the app never sees it. See
[`ping_external_idp`](../flutter-sdk-bridge/ping_external_idp/README.md) for how it works and what each
platform needs.

The sample ships with **placeholder** provider values so it builds and runs with nothing configured;
a provider only signs in once you replace its placeholders with your own registrations. The buttons
come from the server, so no Dart flag is needed.

1. **Journey.** Use a Select Identity Provider node feeding a Social Provider Handler node (`clientType`
   `NATIVE`). Filter the providers to the platform you run: `google-ios`, `facebook-ios`, `apple-ios` on
   iOS, and `google-android`, `facebook-android`, `apple-android` on Android (a clone of the journey is
   the simplest way to have both).
2. **Register the app** with each provider you use. The identifiers to register against:

   | | Value |
   |---|---|
   | Android `applicationId` | `com.pingidentity.flutter.flutter_journey` |
   | iOS bundle ID | `com.pingidentity.flutter.flutterJourney` |
   | Android signing SHA-1 | your own: `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android` |

   `com.pingidentity.flutter.journey` is only the resume deep-link scheme, not an app ID.
3. **Replace the placeholders** with your public identifiers (never a client secret — this repository is
   public):

   | Provider | Android | iOS |
   |---|---|---|
   | Google | Nothing in the app; the Web client ID goes in the journey's Google provider in AIC | `GIDClientID` and the reversed client ID URL scheme in [`ios/Runner/Info.plist`](ios/Runner/Info.plist) |
   | Facebook | `facebook_app_id`, `facebook_client_token`, `fb_login_protocol_scheme` in [`android/app/src/main/res/values/strings.xml`](android/app/src/main/res/values/strings.xml) | `FacebookAppID`, `FacebookClientToken` and the `fb<app id>` URL scheme in `Info.plist` |
   | Apple | A Services ID and return URL (it signs in through the browser; see below) | The Sign in with Apple capability, already declared in [`ios/Runner/Runner.entitlements`](ios/Runner/Runner.entitlements) |

   The Android provider SDKs are already in `android/app/build.gradle.kts`. The Facebook SDK logs app
   events and collects the advertising ID by default; the sample's `AndroidManifest.xml` turns both off
   (`AutoLogAppEventsEnabled`, `AdvertiserIDCollectionEnabled`). Remove those entries if your app wants them.
4. **Signing for a device (iOS).** Because of the Sign in with Apple entitlement, a device build needs a
   provisioning profile that includes the capability. Automatic signing for a team that can create one is
   enough; to build without Apple sign-in, remove `CODE_SIGN_ENTITLEMENTS` from the Runner target.
   Simulator builds are unaffected.

On Android, Apple sign-in uses the browser, and it only returns to the app when **three values use the same
URI scheme**:

| Where | Value |
|---|---|
| App manifest placeholder | `manifestPlaceholders["appRedirectUriScheme"]` in `android/app/build.gradle.kts` |
| Return URI the app passes | `Env.redirectUri` (this sample passes it to the sign-in), set by `PINGAIC_REDIRECT_URI` |
| AIC Apple provider | The provider's "redirect after form post" URL, such as `<scheme>://oauth2redirect` |

Apple's own return URL is a different thing: it stays AM's form-post endpoint,
`https://<tenant>/am/oauth2/client/form_post/<provider>`.

If any of the three differs, the sign-in itself succeeds but the browser tab stays open afterwards instead of
returning to the app, and the sample keeps showing its progress spinner. Closing the tab ends the attempt as
"Sign-in was cancelled". `PINGAIC_REDIRECT_URI` is read at compile time, so after changing it do a full rebuild
and restart, not a hot reload. The manifest placeholder, the OIDC login redirect and this one all share the
same `appRedirectUriScheme`, so a scheme that already works for OIDC login is the one to reuse.

## Resuming a suspended journey (deep link)

A journey containing an **Email Suspend** node emails the user a link and holds at a
`SuspendedTextOutputCallback` ("check your email"). Opening the link reopens this app, which
continues the journey it started.

1. In the journey, set the Email Suspend node's return URL (the link's target) to
   `com.pingidentity.flutter.journey://resume`. AM appends `?suspendedId=…` to it.
2. The app must register that scheme. Both registrations are already in this sample; change them
   together with `ResumeLink` in [`lib/routing/resume_link.dart`](lib/routing/resume_link.dart) if
   you use another scheme:
   - **Android** — an intent filter on `MainActivity` in
     [`android/app/src/main/AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml):

     ```xml
     <intent-filter>
         <action android:name="android.intent.action.VIEW"/>
         <category android:name="android.intent.category.DEFAULT"/>
         <category android:name="android.intent.category.BROWSABLE"/>
         <data android:scheme="com.pingidentity.flutter.journey" android:host="resume"/>
     </intent-filter>
     ```

   - **iOS** — a `CFBundleURLTypes` entry in [`ios/Runner/Info.plist`](ios/Runner/Info.plist):

     ```xml
     <key>CFBundleURLTypes</key>
     <array>
       <dict>
         <key>CFBundleTypeRole</key>
         <string>Editor</string>
         <key>CFBundleURLName</key>
         <string>resume</string>
         <key>CFBundleURLSchemes</key>
         <array>
           <string>com.pingidentity.flutter.journey</string>
         </array>
       </dict>
     </array>
     ```

   > **Production:** a custom URL scheme is used here only to keep the sample self-contained.
   > Any other app can register the same scheme and intercept the link, which carries the
   > `suspendedId`. In a real app use verified links instead:
   >
   > - **Android** — [App Links](https://developer.android.com/training/app-links): an `https`
   >   `<data>` scheme and host in the intent filter with `android:autoVerify="true"`, and a
   >   `/.well-known/assetlinks.json` file on that domain.
   > - **iOS** — [Universal Links](https://developer.apple.com/documentation/xcode/supporting-universal-links-in-your-app):
   >   an Associated Domains entitlement (`applinks:<your-domain>`) and an
   >   `apple-app-site-association` file on that domain.
   >
   > Then set the Email Suspend node's return URL to that `https` URL and update `ResumeLink`
   > to match it.

3. Flutter hands the inbound link to `go_router`, whose redirect in
   [`lib/routing/router.dart`](lib/routing/router.dart) rewrites it to `/resume`. The `ResumeView`
   screen calls `JourneyClient.resume(uri)` and then shows whatever node comes back.

If the OS killed the app while the user was reading their email, the link cold-starts it with no
configured client; `JourneyRepository.resume` configures a fresh one first, since the suspended
state lives on the server, keyed by `suspendedId`.

A stale, already-used or malformed link doesn't crash the app: the resume screen shows the typed
`PingException` (`type: exchange` for a link the server rejected, `type: argument` for a malformed
one) with a "Start Over" button.

To try the link without an email, with the app running on an Android emulator or an iOS simulator:

```
# Android
adb shell am start -a android.intent.action.VIEW \
  -d "com.pingidentity.flutter.journey://resume?suspendedId=<id>"
# iOS
xcrun simctl openurl booted "com.pingidentity.flutter.journey://resume?suspendedId=<id>"
```

## Testing

This sample carries two layers of test coverage, rather than choosing one over the other:

- **This app's own widget/unit tests** — `flutter test` from this directory (or `flutter/` root)
  covers callback-view rendering (`test/ui/features/journey/views/widgets/callbacks/`),
  journey/success/config view behavior, and error-banner rendering. These exercise UI this app
  owns, which a bridge-level test host has no widget tree to render.
- **This app's own integration tests** — `integration_test/` drives real Journeys against the
  configured tenant end-to-end, including the full self-registration flow
  (`journey_registration_test.dart`). Run each file standalone against a booted
  simulator/emulator or device (not combined in one `flutter test` invocation — the native SDK
  persists the AM session cookie on-device across `Journey` instances within one app install, so
  running both back-to-back in one process changes each Journey's first-node response):

  ```
  flutter test integration_test/journey_login_test.dart \
    --dart-define=E2E_USERNAME=<username> --dart-define=E2E_PASSWORD=<password>
  flutter test integration_test/journey_registration_test.dart
  ```

  `journey_login_test.dart`'s credentialed assertions (login, Success screen, sign-off) only run
  when `E2E_USERNAME`/`E2E_PASSWORD` are supplied, since no test credentials are committed to this
  public sample repo. `journey_registration_test.dart` needs no credentials — it signs up a fresh,
  uniquely-suffixed user each run.

- **Bridge-level coverage**, additionally, lives in the bridge package: **unit tests** in
  `../flutter-sdk-bridge/ping_journey/test/` (node/callback mapping, session parsing, client error
  translation), and **integration tests** in
  `../flutter-sdk-bridge/ping_journey/example/integration_test/`, which drive the real
  `JourneyClient` API against either a hermetic mock server or a live tenant with no UI in the
  loop — including OIDC session/token operations this app's own tests don't cover in isolation.
  See [that package's README](../flutter-sdk-bridge/ping_journey/example/README.md) for how to run
  them.

## Native SDK version

Both platforms pin the native Ping SDK to **2.2.0** — Android via Maven
(`com.pingidentity.sdks:*`), iOS via Swift Package Manager
(`github.com/ForgeRock/ping-ios-sdk`, exact `2.2.0`).

## Additional Resources

Ping SDK Documentation: https://docs.pingidentity.com/sdks/latest/sdks/index.html

## License

This software may be modified and distributed under the terms of the MIT license. See the LICENSE file for details.

© Copyright 2026 Ping Identity Corporation. All rights reserved.