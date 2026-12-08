## Unreleased

#### Added
- Added `CoreRuntime.davinciRegistry` (Android and iOS) for `ping_davinci`'s DaVinci client handles [SDKS-5267]
- `ActiveNodeAccess.withItem` (Android and iOS) takes the `nodeSerial` of the node the caller means, and rejects one that is no longer the active node with a `state` error (iOS: the new `ActiveNodeError.staleNode`). An add-on's call therefore can't be applied to a later node that happens to hold an item of the same type at the same index [SDKS-5263]

## 0.0.1

#### Added
- Added `ping_core`, a federated native plugin carrying the shared `CoreRuntime` handle registry, `PingException`, and JSON codec helpers used by every bridge module [SDKS-4613]
