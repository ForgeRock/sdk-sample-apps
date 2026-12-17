## Unreleased

#### Added
- An add-on callback seam: `AddOnCallback` (the open branch of the sealed `Callback` hierarchy) plus `Callback.registerAddOn(type, factory)`, so an add-on package can contribute a Dart type for a callback its optional native module owns (device profile, device binding, FIDO). Unregistered types keep rendering as the placeholder `TextOutputCallback`. Add-on factories receive the node's `journeyId` and `nodeSerial`, and `AddOnCallback` exposes them with the callback's full server JSON (`raw`) [SDKS-5263]
- `NodeMessage.nodeSerial` / `ContinueNode.nodeSerial`: native assigns every cached node a strictly increasing serial and add-on callbacks send it back, so a callback can only act on its own node. A callback from an earlier node is rejected with a `state` error instead of being applied to a later node that holds a callback of the same type at the same index. `next()`, `start` and `resume` all move the serial on [SDKS-5263]
- `ConfirmationCallback`, `PollingWaitCallback` and `SuspendedTextOutputCallback` are now mapped on both platforms as their own sealed Dart types. `ConfirmationCallback` submits the selected option index; the other two contribute no value. `SuspendedTextOutputCallback` was previously folded into `TextOutputCallback` [SDKS-5262]
- `CallbackMessage.waitTimeMillis`, carrying `PollingWaitCallback`'s wait time [SDKS-5262]
- `JourneyClient.resume(uri)` / Pigeon `resume(journeyId, uri)`, implemented on Android and iOS against the native `Journey.resume`. A malformed URI or one without `suspendedId` throws a `PingException` of type `argument`; a link the server rejects throws one of type `exchange`, both with code `JOURNEY_RESUME_ERROR` [SDKS-5262]
- `CallbackHelpers`: `FieldKind.confirmation` and `FieldKind.polling`; `PollingWaitCallback` resolves to `ExecutionMode.autoCapable` [SDKS-5262]

#### Updated
- Bumped to native Ping SDK `2.2.0` (Android Maven, iOS SPM)

#### Changed
- `JourneyClient.next(node)` (Pigeon `next(journeyId, nodeSerial, values)`) now submits the values to the node they were collected for, not to whichever node is current. Submitting a node the Journey has already moved on from — a double tap, or a retry after the first call succeeded — throws a `PingException` of type `state` instead of applying the values to the next page and advancing it. A failed submit still leaves its node submittable, so a retry works. A `ContinueNode` built by hand has no real serial (`ContinueNode.unknownNodeSerial`) and is rejected the same way; submit the node the Journey returned [SDKS-5263]
- Android: an OIDC client handle carrying only `openId` no longer fails the token exchange on the native `OidcClientConfig.clone()` `lateinit discoveryEndpoint` bug
- An OIDC client handle with `openId` and no `discoveryEndpoint` now skips discovery on both platforms. With a `discoveryEndpoint` as well, discovery runs and `openId` patches the result on both platforms (Android previously skipped discovery)
- iOS: native `OidcError.configurationError` (new in 2.2.0) maps to `PingException.type == "argument"`
- `CallbackType.all` now includes `ConfirmationCallback` and `PollingWaitCallback`, so `Callback.registerAddOn` rejects them like every other core type; it previously let both be registered as add-ons. The rejection test now checks a hand-written list of every core type instead of looping over `CallbackType.all`, which could not notice a type missing from the set

#### Known limitations
- `par: true` with an `openId`-only OIDC client handle does not use PAR (no PAR endpoint in `OidcOpenIdConfig`). Supply a `discoveryEndpoint` to use PAR

## 0.0.1

#### Added
- Added `ping_journey`, a Pigeon-generated bridge over the native Ping Journey SDK: `configureJourney`, `start`, `next`, `getSession`, `signOff`, and `dispose` [SDKS-4613]
- Added Dart sealed types for `JourneyNode` (`ContinueNode`/`SuccessNode`/`ErrorNode`/`FailureNode`) and the v1 callback set (`NameCallback`, `PasswordCallback`, `ValidatedUsernameCallback`, `ValidatedPasswordCallback`, `ChoiceCallback`, `KbaCreateCallback`, `TermsAndConditionsCallback`, `TextInputCallback`, `TextOutputCallback`, `StringAttributeInputCallback`, `NumberAttributeInputCallback`, `BooleanAttributeInputCallback`) [SDKS-4613]
- Pinned both platforms to native Ping SDK `2.0.0` (Android Maven, iOS SPM)
