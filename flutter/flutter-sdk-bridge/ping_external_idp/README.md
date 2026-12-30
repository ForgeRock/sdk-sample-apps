[![Ping Identity](https://www.pingidentity.com/content/dam/picr/nav/Ping-Logo-2.svg)](https://github.com/ForgeRock/sdk-sample-apps)

# ping_external_idp

External identity provider (social sign-in) bridge plugin for the Flutter Ping SDK bridge — see [`../README.md`](../README.md) for the bridge overview and its architecture diagrams.

Wraps the native Ping External IdP SDK (Android `com.pingidentity.sdks:external-idp`, iOS SPM `PingExternalIdP` plus `PingExternalIdPGoogle`, `PingExternalIdPFacebook` and `PingExternalIdPApple`, all pinned to `2.2.0`) so a Journey with a Select Identity Provider node completes from Flutter. It is an add-on to `ping_journey`: it depends on `ping_core` at both the Dart and native levels, and on `ping_journey` at the Dart level only.

The module is deliberately small and stateless. The live native callbacks live in `ping_journey`'s handle (see `ping_core`'s `ActiveNodeAccess` seam), so this package has no configure call, no handle of its own, and no dispose: every call resolves the callback fresh from the journey's current node, under the same lock that serializes the journey's `next()`.

## How social sign-in works in a Journey

A social-login Journey has two callbacks, and the bridge maps both:

| Wire type | Dart type | What it is |
|---|---|---|
| `SelectIdPCallback` | `SelectIdpCallback` | The chooser. Lists the providers the server offers; the app picks one with `select(provider)`. |
| `IdPCallback` | `IdpCallback` | The sign-in step for the chosen provider. The app runs it with `authorize()`. |

```dart
final node = await client.start('SocialLogin');

// 1. The chooser. Render one button per provider, then submit the choice.
final chooser = node.callbacks.whereType<SelectIdpCallback>().single;
for (final provider in chooser.providers) {
  // provider.provider      the server's name for it, e.g. "google-ios"
  // provider.displayName   the button label (uiConfig.buttonDisplayName, else the name)
}
await chooser.select('google-ios');
final signInNode = await client.next(node) as ContinueNode;

// 2. The sign-in step. authorize() shows the provider's own sign-in UI and returns when it is done.
final idp = signInNode.callbacks.whereType<IdpCallback>().single;
await idp.authorize();
final result = await client.next(signInNode);   // submits the provider's token, held natively
```

The chooser's list also contains a `localAuthentication` entry (`IdpProvider.isLocalAuthentication`) when the node allows signing in with a username and password instead. Selecting it is how the app tells the server to take the local path; there is no `IdpCallback` to authorize after it.

### The token never reaches Dart

`authorize()` returns `void`. The native `IdpCallback` finishes the provider's sign-in and keeps the provider's token on itself; the generic `JourneyClient.next` submits it. This matches [`ping_device_profile`](../ping_device_profile/README.md), and keeps provider tokens out of Dart.

A callback belongs to the node it came from. Once the Journey has moved on (a `next()` or a restart), calling `select` or `authorize` on the old callback throws a `PingException` of type `state`, even if the new node holds an identical callback at the same index — it is never applied to a later node.

## What "sign in" means on each platform

The native SDK signs in with each provider's own SDK, not through the browser redirect round trip a Journey can also ask for. This is what a Journey with a Social Provider Handler node set to `NATIVE` expects. Where a provider's SDK shows web content itself, that is the provider's own sign-in UI.

| Provider | Android | iOS |
|---|---|---|
| Google | Credential Manager sheet (no browser) | Google Sign-In SDK, which shows Google's own web sign-in sheet |
| Facebook | Facebook SDK | Facebook SDK |
| Apple | **Browser**: a Custom Tab, or an Auth Tab when you pass a `redirectUri` and the browser supports it | Native `ASAuthorization` sheet |

Provider selection follows the native SDK: the provider name sent by the server is matched case-insensitively as a **substring**, so the order of the checks decides a name that contains two of them.
- **Android** checks `google`, then `facebook`, then `apple`. `siwa` and `fb-limited` are not recognised there, so a name that matches only those fails with the `unsupported` error below.
- **iOS** checks `apple` or `siwa`, then `google`, then `fb-limited` (Facebook limited login), then `facebook`.

A name matching none of them fails with the `unsupported` error below.

**Browser-redirect sign-in is not supported.** A Journey can ask for a browser round trip (a Social Provider Handler with `clientType = BROWSER` and a `RedirectCallback`), but neither native SDK implements `RedirectCallback` for Journey, so the bridge cannot either. Apple on Android is the one browser-based path, and it is handled inside the native SDK.

### Redirect URI (Apple on Android only)

`authorize({redirectUri})` takes the app's return URI. Only the browser-based Apple flow on Android uses it; on every other combination it is ignored. When given, it must contain a scheme (`com.example.app://callback`); anything else throws `argument` before reaching native code.

It is optional on Android. Without one, the native `browser` module opens a Custom Tab and returns to the app when the final redirect's scheme is the `appRedirectUriScheme` placeholder. With one, a browser that supports Auth Tabs uses one, which returns when the final redirect has the scheme of that `redirectUri` instead (other browsers fall back to the Custom Tab).

**Keep the scheme the same in all three places.** Apple's authorize request carries the *server's* callback URL, not the app's. Apple posts the result to AM, AM redirects the browser to the Apple provider's "redirect after form post" URL, and the browser returns to the app only when that final URL has the scheme the path above waits for. Using one scheme everywhere makes both paths work:

| Where | Value |
|---|---|
| App manifest placeholder | `manifestPlaceholders["appRedirectUriScheme"]` (see [Android setup](#android)) |
| Return URI the app passes, if any | `authorize(redirectUri: ...)` |
| AIC Apple provider | The provider's "redirect after form post" URL, such as `<scheme>://oauth2redirect` |

Apple's own return URL is separate and stays AM's form-post endpoint. If they differ, the sign-in succeeds but the browser tab stays open instead of returning to the app, and `authorize()` stays pending while it is open. Closing the tab completes `authorize()` with `cancelled`. A scheme registered for OIDC centralized login with the same `appRedirectUriScheme` can be reused.

## Setup

The package declares the native Ping External IdP SDK. The two platforms differ in what belongs to your app:

- **Android:** each provider's own SDK is declared `compileOnly` by the native SDK, so your app adds the dependencies for the providers it uses.
- **iOS:** the plugin links all three provider modules itself; what belongs to your app is the registration — the credentials and `Info.plist` entries for the providers you use.

Set up only the providers your Journey offers. All values below are **public identifiers**; never commit a client secret.

[`flutter-journey`](../../flutter-journey) is a working reference: its `android/app` and `ios/Runner` carry every edit below with placeholder values.

The native SDKs register themselves through AndroidX Startup (an `InitializationProvider` merged from their manifests), which is what registers the Journey callbacks and tracks the current activity. If your app strips startup providers with `tools:node="remove"` — a common pattern in release builds — restore the Ping ones, or callback resolution and `EXTERNAL_IDP_ACTIVITY_UNAVAILABLE` silently stop working.

### Android

The app needs `minSdk 29` or higher, which the native SDK requires. Flutter's own default is 24, so set `minSdk = 29` in your app's `defaultConfig`, or the manifest merge fails.

1. **Provider SDKs.** Add what you use to your app's `dependencies {}`. The native SDK declares these `compileOnly`, so it does not bring them in. The versions below are the ones the native SDK `2.2.0` is built with:

   ```kotlin
   implementation("androidx.credentials:credentials-play-services-auth:1.6.0")   // Google
   implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1") // Google
   implementation("com.facebook.android:facebook-login:18.1.3")                    // Facebook
   ```

   A provider whose SDK is missing fails with the `unsupported` error rather than crashing. That holds in release builds too: the plugin ships R8 rules (`consumer-rules.pro`) that stop R8 from failing the build over a provider SDK your app does not bundle.

2. **`appRedirectUriScheme`.** The native `browser` module (used for Apple on Android) leaves this manifest placeholder for the app to fill. **A library's placeholder does not reach the app**, so each app sets its own, in `android/app/build.gradle.kts`:

   ```kotlin
   defaultConfig {
       manifestPlaceholders["appRedirectUriScheme"] = "com.example.app"
   }
   ```

   It must match the scheme of the `redirectUri` you pass to `authorize()`, and of the Apple provider's "redirect after form post" URL in AIC (see [Redirect URI](#redirect-uri-apple-on-android-only)).

3. **Facebook.** Add `facebook_app_id`, `facebook_client_token` and `fb_login_protocol_scheme` (`fb` followed by the app ID) to `res/values/strings.xml`, then in `AndroidManifest.xml`:

   ```xml
   <meta-data android:name="com.facebook.sdk.ApplicationId" android:value="@string/facebook_app_id" />
   <meta-data android:name="com.facebook.sdk.ClientToken" android:value="@string/facebook_client_token" />
   <!-- On by default in the Facebook SDK; set to false unless your app wants them (see Privacy). -->
   <meta-data android:name="com.facebook.sdk.AutoLogAppEventsEnabled" android:value="false" />
   <meta-data android:name="com.facebook.sdk.AdvertiserIDCollectionEnabled" android:value="false" />
   <activity android:name="com.facebook.CustomTabActivity" android:exported="true">
       <intent-filter>
           <action android:name="android.intent.action.VIEW" />
           <category android:name="android.intent.category.DEFAULT" />
           <category android:name="android.intent.category.BROWSABLE" />
           <data android:scheme="@string/fb_login_protocol_scheme" />
       </intent-filter>
   </activity>
   ```

   and, inside `<queries>`, `<provider android:authorities="com.facebook.katana.provider.PlatformProvider" />`.

4. **Google.** Nothing in the manifest. Register an **Android** OAuth client in Google Cloud for your `applicationId` and the signing certificate's SHA-1, and a **Web** OAuth client whose ID goes in your Journey's Google provider configuration in PingAM/AIC (it is the server client ID Credential Manager asks for).

### iOS

1. **`Info.plist`.**

   | Key | Provider | Value |
   |---|---|---|
   | `GIDClientID` | Google | The iOS OAuth client ID |
   | `CFBundleURLTypes` entry | Google | The client ID's reversed form (`com.googleusercontent.apps.<id>`) |
   | `FacebookAppID`, `FacebookClientToken`, `FacebookDisplayName` | Facebook | From your Facebook app |
   | `CFBundleURLTypes` entry | Facebook | `fb<app id>` |
   | `LSApplicationQueriesSchemes` | Facebook | `fbapi`, `fb-messenger-share-api`, `fbauth2` |

   Google Sign-In ends the app with an exception it cannot be stopped from raising if `GIDClientID` or its reversed URL scheme is missing, so the plugin checks both before it starts Google sign-in. If either is missing, `authorize()` throws `EXTERNAL_IDP_CONFIG_ERROR` (type `argument`) naming what to add, and Google's sign-in is never started.

   The Facebook SDK does the same: it ends the app if `FacebookAppID` or the `fb<FacebookAppID>` URL scheme is missing, or if `fbapi` / `fb-messenger-share-api` are registered as URL schemes (they belong in `LSApplicationQueriesSchemes`). The plugin checks those too, with the same `EXTERNAL_IDP_CONFIG_ERROR` and a message naming what to fix.

2. **Sign in with Apple.** Add the capability to your app (an entitlements file with `com.apple.developer.applesignin` = `Default`). Building to a device then needs a provisioning profile that includes it, so the signing team must be able to create one.

3. **URL handling is automatic.** The plugin registers for URL callbacks on both the classic and the `UIScene` lifecycles and hands Google and Facebook the URLs they own, so no `AppDelegate` or `SceneDelegate` code is needed. It claims a URL for Facebook only when its scheme is exactly `fb<FacebookAppID>` (followed by `FacebookUrlSchemeSuffix` if you set one), read from your `Info.plist`; Facebook's own handler answers `true` for any URL, which would otherwise swallow your app's other deep links, including ones whose scheme merely starts with `fb`. An app with no `FacebookAppID` gets nothing claimed.

### In the Journey

Use a **Select Identity Provider** node feeding a **Social Provider Handler** node. Set `filteredProviders` to the platform's names — the node distinguishes them (`google-ios`/`google-android`, `facebook-ios`/`facebook-android`, `apple-ios`/`apple-android`) — so an Android build needs a Journey, or a clone, that filters to the `*-android` providers. Leave `clientType` at `NATIVE`.

If the chooser shares a page with a username and password, the app should select `localAuthentication` before submitting the page's Next; otherwise the server takes the social branch.

## Cancelling

A user dismissing the provider's sign-in is not a failure: `authorize()` throws a `PingException` of type `cancelled`, and `PingException.isCancelled` is a convenience for it.

The Journey itself is left on the `IdpCallback` node. The Social Provider Handler node has no cancel or failure outcome, so there is nothing to submit; the usual way back to the chooser is to **start the journey again** (the chooser is normally its entry node). [`flutter-journey`](../../flutter-journey) shows no error for a cancel. It offers "Try again", which signs in again on the same node, and "Choose another provider", which starts the journey over at the chooser.

## A sign-in that never returns (known limitation)

While a provider's sign-in is on screen, `authorize()` holds the Journey's node lock, the same lock `next()`, a restart (`start`, `resume`) and closing the Journey wait on. Usually that is invisible: the user signs in or cancels, and the call completes. But if the provider flow never calls back, `authorize()` stays pending and **everything that needs the lock on that Journey waits with it**. There is no cancel call and no timeout. Cases that can do this:

- On Android, the user leaves the Apple browser tab open and returns to the app (the tab runs in its own task).
- A Facebook return URL that is never delivered, or a provider activity the system killed.
- On Android, an Apple sign-in whose redirect scheme does not match (see [Redirect URI](#redirect-uri-apple-on-android-only)): the tab stays open until it is closed.

What to do:

- **Close the provider's UI.** Dismissing the tab or sheet completes `authorize()` with `cancelled`, which releases the lock. On Android this is the only way out of an abandoned Apple tab.
- **Do not call `next()` or restart the Journey while a sign-in is pending.** The call waits for the lock: a `next()` goes through once the sign-in completes, with the token, and never returns if the sign-in never does. [`flutter-journey`](../../flutter-journey) blocks its own UI while a request is in flight, and has no cancel button either, so a sign-in that never returns leaves it on its spinner.
- **On Android, other browser flows can wait too.** The native SDK's browser launcher takes a process-wide lock, so while an Apple tab is open, another Apple attempt, and other browser flows that use the SDK's launcher (such as `ping_oidc`'s `authorize`), can wait for it.

Stopping an abandoned sign-in from Dart would need the provider flows to be cancellable, which the native SDKs do not offer: on iOS the providers' completion handlers do not respond to task cancellation, and on Android the browser launcher keeps its state for the abandoned flow. A future change could stop holding the lock while the provider UI is up, at the cost of `next()` no longer waiting for an in-progress sign-in.

## Registration

`SelectIdpCallback` and `IdpCallback` are registered with `ping_journey`'s add-on callback registry **automatically**: the package declares `dartPluginClass: PingExternalIdp`, so Flutter's generated plugin registrant calls `PingExternalIdp.registerWith()` before `main()` on both platforms. No app code is needed. Both are `AddOnCallback`s, so an app that switches over callbacks handles them in the add-on branch.

If they are somehow not registered, the chooser falls back to the placeholder `TextOutputCallback` that `ping_journey` renders for unknown callbacks.

## Errors

`select` and `authorize` throw a typed `PingException`. The codes are the same on every layer and live in `ExternalIdpErrorCodes`.

| `code` | `type` | When |
|---|---|---|
| `EXTERNAL_IDP_CANCELLED` | `cancelled` | The user dismissed the provider's sign-in |
| `EXTERNAL_IDP_UNSUPPORTED_PROVIDER` | `unsupported` | The provider name matches no handler, or its SDK is not in the app |
| `EXTERNAL_IDP_CALLBACK_NOT_FOUND` | `state` | Unknown journey id, no active node, or the callback's node is no longer the active one (a stale callback) |
| `EXTERNAL_IDP_CALLBACK_NOT_FOUND` | `argument` | The active node holds no callback of that type at the requested index |
| `EXTERNAL_IDP_CONFIG_ERROR` | `argument` | A missing provider name, a redirect URI with no scheme, a provider configuration the native SDK rejects as an invalid argument (such as a missing client ID), or on iOS Google or Facebook sign-in without the `Info.plist` entries above (`GIDClientID` and its scheme, or `FacebookAppID` and its scheme) |
| `EXTERNAL_IDP_ACTIVITY_UNAVAILABLE` | `state` | Android only: there is no usable activity to present the provider's sign-in from (none has been seen yet, or the last one has finished or been destroyed) |
| `EXTERNAL_IDP_AUTHORIZE_ERROR` | `unknown` | Any other sign-in failure. `message` is the provider handler's own message, with no native wrapper text in front |

Two platform differences to know about:

- **Detecting a cancel.** Facebook and Apple report a cancel as a typed error on both platforms. Google on Android does too (Credential Manager's cancellation exception). Google on **iOS** reports it only as text: "The user canceled the sign-in flow." when the user dismisses the system sheet, and `access_denied` when they tap Cancel or Deny on Google's consent page. The bridge matches both; if the Google SDK ever changes either text, a cancel shows as `EXTERNAL_IDP_AUTHORIZE_ERROR`.
- **The node lock.** While the provider's UI is up, the call holds the journey's node lock, as `next()` does. An app that calls `next()` on the same journey meanwhile waits for the sign-in to finish. If the provider never returns, so does everything else on that journey: see [A sign-in that never returns](#a-sign-in-that-never-returns-known-limitation).

## Privacy

The bridge never logs a provider token, and no token is returned to Dart. Your app's iOS `PrivacyInfo.xcprivacy` and store privacy answers are yours to make, including the identifiers and sign-in data the providers you enable collect.

**Facebook collects data by default.** The Facebook SDK logs app events (`com.facebook.sdk.AutoLogAppEventsEnabled`) and collects the advertising ID (`com.facebook.sdk.AdvertiserIDCollectionEnabled`) unless you set both to `false` in `AndroidManifest.xml`, as the Facebook step above does. The `flutter-journey` sample disables both. On iOS the equivalent `Info.plist` keys are `FacebookAutoLogAppEventsEnabled` and `FacebookAdvertiserIDCollectionEnabled`.

## Tests

- Dart unit tests: `flutter test` from this directory.
- Integration tests (hermetic, on a device/emulator): `flutter test integration_test/ -d <device>` from `example/` — see [`example/README.md`](example/README.md). They cover the callback mapping, `select`, the typed `unsupported` and stale-node errors, and (live mode only) the chooser a real tenant sends. Real provider sign-in needs a person and a registered app, so it is a manual check; use the sample app.
- Android JVM unit tests: `./gradlew testDebugUnitTest` from this package's `android/` directory.
- iOS native tests: `example/ios/RunnerTests`. A package test target can't link `Flutter.framework`, so they run through the example host; see [`ping_davinci`'s Tests section](../ping_davinci/README.md#tests) for why and for the `xcodebuild` command.
