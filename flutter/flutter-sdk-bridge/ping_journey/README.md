[![Ping Identity](https://www.pingidentity.com/content/dam/picr/nav/Ping-Logo-2.svg)](https://github.com/ForgeRock/sdk-sample-apps)

# ping_journey

Journey bridge plugin for the Flutter Ping SDK bridge — see [`../README.md`](../README.md) for the bridge overview and its architecture diagrams.

Wraps the native Ping Journey SDK (Android `com.pingidentity.sdks:journey`, iOS SPM `PingJourney`) behind a Pigeon-generated `HostApi`, exposing:

- `JourneyClient.configure(config)` / `.start(name)` — build a native `Journey` and start it.
- `.next(node)` — submit callback values and advance the flow.
- `.user()` / `.signOff()` / `.dispose()` — session/token retrieval, sign-off, cleanup.

Depends on `ping_core` (for the shared `CoreRuntime` registry) at both the Dart and native levels.

## Why a federated plugin, not part of `ping_core`

`ping_journey` carries the one thing `ping_core` deliberately does *not*: a Pigeon `@HostApi` and the native Ping Journey SDK dependency itself. Splitting them means a future `ping_davinci` or `ping_oidc` can depend on `ping_core`'s registry without also pulling in the Journey SDK — each module plugin owns its own wire schema and its own native SDK dependency, and only shares the registry mechanism.

## Wire schema (`pigeons/messages.dart`)

The Pigeon schema is the source of truth for everything crossing the channel — it's a flat, serializable, `@async` HostApi (Pigeon binds one channel at plugin registration).

- `JourneyConfigMessage` — server URL, realm, cookie name, timeout, and OIDC configuration via one of two mutually exclusive paths:
  - **Inline fields** — client id, discovery endpoint, redirect URI, scopes, etc., repeated directly on the message. Works standalone, with no dependency on `ping_oidc`.
  - **`oidcClientId`** — the id of an OIDC client already configured via `ping_oidc`'s `OidcClient.configure` (read via `OidcClient.handleId`), registered in `ping_core`'s shared `CoreRuntime.oidcClientRegistry`. Use this when an app already configures OIDC once via `ping_oidc` and wants Journey to reuse the same client rather than repeating every field. Setting both this and any inline field throws `ArgumentError` before the native call.
- `StartOptionsMessage` — `forceAuth`, `noSession`.
- `CallbackMessage` — a flat union of every v1 callback's fields (`type`, `index`, `prompt`, `value`, `choices`, `terms`, ...) plus a `raw` escape hatch for anything not modeled explicitly.
- `CallbackValueMessage` — the Dart→native direction: `{ type, index, value }`, addressing the specific callback a value belongs to.
- `NodeMessage` — `{ type: continue|success|error|failure, message?, cause?, callbacks?, ... }`.
- `SessionMessage` — `{ accessToken, refreshToken?, expiresIn, userInfo? }`.
- `PingJourneyHostApi` (`@HostApi`, all methods `@async`) — `configureJourney`, `start`, `next`, `getSession`, `signOff`, `dispose`.

Message type names use a `*Message` suffix (`NodeMessage`, not `PingNode`) — Pigeon reserves the literal `Pigeon` prefix for its own generated helpers and refuses to codegen user types that collide with it.

After editing the schema, regenerate from this directory and check in the generated files:

```sh
dart run pigeon --input pigeons/messages.dart
```

## Node / callback mapping

Native and Dart never share live objects — only the flat messages above. `node_mapper` (native side) and its Dart counterpart translate between the real SDK's node/callback types and the wire format:

```mermaid
graph LR
    SDKNode["Native SDK node (ContinueNode, callbacks)"] -->|NodeMapper| Msg["NodeMessage + CallbackMessage list"]
    Msg -->|platform channel| DartMsg["NodeMessage (Dart, generated)"]
    DartMsg -->|"node_mapper.dart"| Sealed["sealed JourneyNode + sealed Callback"]
```

On the way back, Dart addresses each answered callback by `{ type, index }` rather than sending a whole object back; native re-resolves that pair against the `ContinueNode` it already has cached in `CoreRuntime` and applies the value to the real callback (`JourneyCallbackValueApplier`) before calling the native SDK's own `next()`.

### Add-on callbacks

The v1 callback set above is closed, but Journey pages can carry callback types belonging to optional native modules (device profile, device binding, FIDO). An add-on package contributes a Dart type for those:

- `ping_journey` declares `abstract base class AddOnCallback extends Callback` (the one open branch of the sealed hierarchy) and a registry: `Callback.registerAddOn(type, factory)`, keyed by the callback's server `"type"` string. A later registration for the same type replaces an earlier one; registering a core type throws.
- `NodeMapper` consults the registry before falling back to the placeholder `TextOutputCallback` it renders for unknown types. An add-on callback submits nothing by default (`toValue()` returns `null`), because the native callback holds its own result and the generic `next()` carries it.
- The factory receives the node's `journeyId` and `nodeSerial` along with the wire message, and `AddOnCallback` exposes both plus the callback's full server JSON (`raw`), which is everything an add-on needs to call back into native against the same live callback — through `ping_core`'s `ActiveNodeAccess` seam, which hands the live item out under the same lock that serializes `next()`.
- **A callback can only act on its own node.** Native assigns every cached node a strictly increasing serial (`NodeMessage.nodeSerial` → `ContinueNode.nodeSerial`), and an add-on sends it back with each call. `ActiveNodeAccess.withItem` checks it under the lock and rejects a serial that is no longer current with a `state` error, so a callback from node A can't be applied to node B when B holds a callback of the same type at the same index (a tree that loops back, say).
- **A submit can only act on its own node, either.** `JourneyClient.next(node)` sends `node.nodeSerial` too, and native checks it under the same lock before applying any value. A double tap on one node therefore advances the Journey once: the second submit finds the node already submitted and throws a `state` error, instead of applying the first page's values to the second page and advancing it. A submit that *fails* (a network error, say) doesn't move the serial, so retrying the same node works. A `next()` or a restart (`start`, `resume`) moves the serial on, and so does a terminal node. A node built without a serial gets `ContinueNode.unknownNodeSerial` (`-1`), which never matches.
- Registration is done by the add-on package, typically automatically through Flutter's `dartPluginClass` hook. `ping_device_profile` is the first consumer and the working example; `ping_external_idp` (two callbacks, one of which needs a follow-up call before `next()`) is a second.

## Dart public API

The generated Pigeon code (`lib/src/messages.g.dart`) is intentionally low-level — flat messages, no sealed types. `ping_journey.dart` and the rest of `lib/src/` wrap it in the API the sample app actually uses:

- `journey_node.dart` — `sealed class JourneyNode`: `ContinueNode(journeyId, callbacks, nodeSerial?, header?, description?, stage?)`, `SuccessNode`, `ErrorNode(message, status?)`, `FailureNode(cause)`.
- `callback/*.dart` — `sealed class Callback` and one subclass per supported callback type (`NameCallback`, `PasswordCallback`, `ChoiceCallback`, `KbaCreateCallback`, `TermsAndConditionsCallback`, ..., plus the flow-control callbacks below), each exposing a mutable field the UI sets and a `toValue()` that produces a `CallbackValueMessage` (`null` for callbacks that contribute no value, like `TextOutputCallback`).
- `journey_client.dart` — `JourneyClient`: `.configure(JourneyConfig)`, `.start(name, {forceAuth, noSession})`, `.next(ContinueNode)`, `.resume(uri)`, `.user()`, `.signOff()`, `.dispose()`. This is the type the sample app's repository layer depends on.
- `node_mapper.dart` — `NodeMessage` → sealed `JourneyNode` via a switch expression on `NodeType` (exhaustiveness checked by `dart analyze`), re-inflating each `CallbackMessage` into its typed `Callback` subclass.
- `callback_helpers.dart` — pure logic (no platform calls) deciding which widget a callback renders as and whether it's interactive or output-only.
- Native failures surface as `PlatformException` and are caught and rethrown as `ping_core`'s typed `PingException`, so callers never need to know a platform channel is involved.

## Flow-control callbacks and resuming a suspended journey

Three callbacks change how a journey advances, because unlike the input callbacks they don't wait for a Next tap:

| Callback | Dart type | Contributes a value | How the UI should advance |
|---|---|---|---|
| `ConfirmationCallback` | `ConfirmationCallback` (`options`, `selectedIndex`) | the selected option index, once chosen | submit as soon as an option is picked |
| `PollingWaitCallback` | `PollingWaitCallback` (`message`, `waitTime`) | none | call `next()` after `waitTime` |
| `SuspendedTextOutputCallback` | `SuspendedTextOutputCallback` (`message`) | none | don't — hold until the emailed link is opened |

`CallbackHelpers.resolveFieldKind` classifies them as `confirmation`, `polling` and `output`. A node containing any of them should hide a shared Next button; `PollingWaitCallback` is `ExecutionMode.autoCapable`.

`JourneyClient.resume(uri)` continues a journey suspended by an Email Suspend node, from the link the user opens in their email. It takes the same path as `next()`: the returned node is cached natively, so `next()` works on it afterwards.

- `uri` must carry the `suspendedId` query parameter. Its scheme and host are not inspected, so a custom-scheme link and an https link both work.
- A `uri` that is empty, malformed, or lacks `suspendedId` throws a `PingException` with `code: JOURNEY_RESUME_ERROR` and `type: argument`, before any network call. This is checked in the bridge because native Android would otherwise silently start an ordinary journey.
- A link the server rejects (stale, already used, or expired) throws a `PingException` with `type: exchange`. Network failures use the same classification as `start()`/`next()`.
- On any failure the previously active node is left in place.
- The `journeyId` is bound to the `JourneyClient`, so resuming continues on the same configured client. If the app was killed while the user was in their mail app, configure a new client first; the suspended state lives on the server, keyed by `suspendedId`.

Receiving the link is the host app's job (an Android intent filter, an iOS `CFBundleURLTypes` entry, and a router route) — see [`flutter-journey`'s README](../../flutter-journey/README.md#resuming-a-suspended-journey-deep-link) for a working setup.

## Native implementation shape

Both platforms follow the same layering, so a change on one side has an obvious counterpart on the other:

| Concern | Android | iOS |
|---|---|---|
| Pigeon-generated types | `Messages.g.kt` | `Messages.g.swift` |
| Plugin registration | `PingJourneyPlugin.kt` | `PingJourneyPlugin.swift` |
| `HostApi` implementation | `JourneyHostApiImpl.kt` | `JourneyHostApiImpl.swift` |
| Build a native `Journey` from config | `JourneyClientFactory.kt` / `JourneyConfigParser.kt` | `JourneyClientFactory.swift` / `JourneyConfigParser.swift` |
| Node → wire message | `mapper/JourneyNodeMapper.kt` | `Mapper/JourneyNodeMapper.swift` |
| Wire values → callback | `callback/JourneyCallbackValueApplier.kt` | `Callback/JourneyCallbackValueApplier.swift` |
| Native error → wire error | `error/JourneyErrorMapper.kt` | `Error/JourneyErrorMapper.swift` |
| Resume URI validation | `JourneyResumeUri.kt` | `JourneyResumeUri.swift` |

`ErrorNode.status` is present on iOS but has no Android equivalent, hence nullable on the wire — a platform difference in the native SDKs themselves, not a bridge limitation.

## Build / dependency wiring

- **Android**: `namespace 'com.pingidentity.flutter.journey'`, `minSdk 29`, `compileSdk 36`, Java 17; `implementation project(':ping_core')` + `implementation 'com.pingidentity.sdks:journey:2.2.0'` (pulls in orchestrate/oidc/storage transitively) + `kotlinx-coroutines-android`.
- **iOS (SPM)**: platform `.iOS(.v16)`; dependencies = local `ping_core` package + `.package(url: "https://github.com/ForgeRock/ping-ios-sdk", exact: "2.2.0")`; the target links the `PingJourney` product, which transitively pulls in `PingOrchestrate`/`PingOidc`. A CocoaPods podspec is kept as an optional fallback for host apps not yet on SPM.
- Native SDK version is pinned to **2.2.0** on both platforms — see [`../README.md`](../README.md).

## License

This software may be modified and distributed under the terms of the MIT license. See the LICENSE file for details.

© Copyright 2026 Ping Identity Corporation. All rights reserved.