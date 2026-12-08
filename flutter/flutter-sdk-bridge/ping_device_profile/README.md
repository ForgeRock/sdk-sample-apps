[![Ping Identity](https://www.pingidentity.com/content/dam/picr/nav/Ping-Logo-2.svg)](https://github.com/ForgeRock/sdk-sample-apps)

# ping_device_profile

Device profile bridge plugin for the Flutter Ping SDK bridge — see [`../README.md`](../README.md) for the bridge overview and its architecture diagrams.

Wraps the native Ping Device Profile SDK (Android `com.pingidentity.sdks:device-profile`, iOS SPM `PingDeviceProfile`, both pinned to `2.2.0`) so a Journey that contains a Device Profile Collector node completes from Flutter. It is an add-on to `ping_journey`: it depends on `ping_core` at both the Dart and native levels, and on `ping_journey` at the Dart level only.

The module is deliberately small and stateless. The live native callback lives in `ping_journey`'s handle (see `ping_core`'s `ActiveNodeAccess` seam), so this package has no configure call, no handle of its own, and no dispose: every call resolves the callback fresh from the journey's current node, under the same lock that serializes the journey's `next()`.

## Usage

```dart
final node = await client.start('Login');
final callback = node.callbacks.whereType<DeviceProfileCallback>().single;

final profile = await callback.collect();   // native collection; never log the result
final next = await client.next(node);       // the profile rides natively on next()
```

There is normally nothing to render: collection is automatic, so a UI shows a progress indicator while `collect` runs. The callback's server-sent display fields are available as `callback.metadata`, `callback.location` and `callback.message`.

`collect()` returns the profile (`Map<String, Object?>`) for display or audit. The app does not send it back: the native SDK stores it on the callback itself (`input()`), and the generic `JourneyClient.next` submits it. A callback belongs to the node it came from: once the Journey has moved on (a `next()` or a restart), collecting with the old callback throws `PingException` type `state`, even if the new node holds a `DeviceProfileCallback` at the same index — it is never applied to a later node.

## Registration

`DeviceProfileCallback` is registered with `ping_journey`'s add-on callback registry **automatically**: the package declares `dartPluginClass: PingDeviceProfile`, so Flutter's generated plugin registrant calls `PingDeviceProfile.registerWith()` before `main()` on both platforms. No app code is needed.

`PingDeviceProfile` is the package registrant: `registerWith()` registers everything the package contributes to the Dart side. Today that is the one `DeviceProfileCallback` type; a package that contributes several types (FIDO, external IdP) adds them all to its own `registerWith()`. Calling it manually works too, with identical semantics — a later registration replaces an earlier one.

If the type is somehow not registered, a Device Profile node falls back to the placeholder `TextOutputCallback` that `ping_journey` renders for unknown callbacks, and the flow can still be submitted.

## Errors

`collect()` throws a typed `PingException`:

| `type` | When | Platform |
|---|---|---|
| `state` | Unknown journey id, no active node, or the callback's node is no longer the active one (e.g. collecting after `next` or a restart) | both |
| `argument` | The active node holds no `DeviceProfileCallback` at the requested index (a misuse: a callback from the active node always has one) | both |
| `unknown` | Any native collection failure. On iOS this includes denied location access | both (see below) |

**Denied location access behaves differently on each platform.** The difference is native, not bridge-made:

- **Android**: a denial is **not an error**. When the location permission is missing, the native module shows its own prompt. If the user denies it (or the prompt times out), the collection succeeds and the profile is returned **without location**. `collect()` does not throw, so there is no error to wait for. Check whether the returned profile contains location if your app needs it.
- **iOS**: a denial throws, and it surfaces as `unknown`. The native location errors (`LocationError.authorizationDenied` and friends) are `internal` to the native module and cannot be type-matched from here.

Android has no `permission` error type: the native SDK catches every exception from the location step and returns no location instead. The Android mapper still classifies a `SecurityException` as `permission` as defensive hardening, but the native SDK does not raise one on this path.

## Native registration of the callback type

The native SDKs register `DeviceProfileCallback` with the native Journey callback registry themselves:

- **Android**: the module's own manifest declares an AndroidX Startup initializer (`CallbackInitializer`), which merges into the app when the dependency is present. It also declares the module's transparent `LocationRequestActivity` for permission prompts.
- **iOS**: `Journey` reaches optional modules by reflection at configuration time (`NSClassFromString("PingDeviceProfile.DeviceProfile")` → `registerCallbacks()`). Once the product is linked, nothing else is needed.

The registration runs asynchronously during `configure`, before any `start()` completes, so a `collect()` cannot race it in practice.

## Permissions

The bridge declares none. Requesting location is the integrating app's privacy decision:

- **Android**: add `ACCESS_NETWORK_STATE` (harmless, used by the network collector) and, if the server asks for location, `ACCESS_FINE_LOCATION`/`ACCESS_COARSE_LOCATION` to your app manifest. The native module shows its own permission prompt and continues without location when denied.
- **iOS**: if the server asks for location, add `NSLocationWhenInUseUsageDescription` to your app's Info.plist. See the native SDK's `LocationManager` documentation for the variants it distinguishes.

The integration tests run with `metadata: true, location: false` so no OS dialog can block them.

## Privacy

The collected profile contains a device identifier and, when enabled, location. The bridge never logs it — and your app shouldn't either.

### iOS privacy manifest

This package's `PrivacyInfo.xcprivacy` declares **no collected data types** (`NSPrivacyCollectedDataTypes` is empty), and so does the native `PingDeviceProfile` manifest it wraps (checked at native SDK `2.2.0`, which bundles it). Xcode's aggregated privacy report therefore **won't list** the device identifier, device metadata or location this callback collects and sends to your Journey server.

That declaration is your app's to make. Add the data types you actually collect to your app's own `PrivacyInfo.xcprivacy` — typically *Device ID*, and *Precise Location* if the server asks for location (the metadata collectors cover platform, hardware, network, Bluetooth, telephony and browser details; match what your Journey's `DeviceProfileCallback` is configured to collect) — and keep your App Store privacy answers in step with them.

## Tests

- Dart unit tests: `flutter test` from this directory.
- Integration tests (hermetic, on a device/emulator): `flutter test integration_test/ -d <device>` from `example/` — see [`example/README.md`](example/README.md).
- Android JVM unit tests: `./gradlew testDebugUnitTest` from this package's `android/` directory.
- iOS native tests: none. A package test target can't link `Flutter.framework`, so any would live in `example/ios/RunnerTests` (currently an empty stub); see [`ping_davinci`'s Tests section](../ping_davinci/README.md#tests) for why and for the `xcodebuild` command.
