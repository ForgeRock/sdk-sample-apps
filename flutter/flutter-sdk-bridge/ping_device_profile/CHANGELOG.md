## Unreleased

#### Added
- Added `ping_device_profile`, a Pigeon-generated bridge over the native Ping Device Profile SDK `2.2.0`: `collect(journeyId, nodeSerial, callbackIndex)` runs the native collection on a Journey's `DeviceProfileCallback` and returns the profile. The `nodeSerial` names the node the Dart callback came from, so collecting with a callback from an earlier node throws a `state` error instead of running on a later node. The package registers its Dart callback type with `ping_journey`'s add-on registry automatically (via `dartPluginClass: PingDeviceProfile`, the package registrant), so a Journey with a Device Profile Collector node completes end-to-end from Flutter [SDKS-5263]
- The Dart `DeviceProfileCallback` exposes the server's display fields (`metadata`, `location`, `message`) and collects with no arguments; the native SDK stores the profile on the callback, and `JourneyClient.next` submits it [SDKS-5263]

#### Known limitations
- Denied location access differs by platform. On Android the native SDK treats a denial as a successful collection with location omitted, so `collect()` does not throw. On iOS a denial throws, and because the native SDK's location error types are internal it classifies as `unknown` [SDKS-5263]
