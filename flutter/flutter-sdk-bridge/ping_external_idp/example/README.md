# ping_external_idp integration-test host

This is not a sample app. If you are looking for one, see [`flutter-journey`](../../../flutter-journey).

The `integration_test` package can only run from a Flutter *application*, and `ping_external_idp`
is a plugin. This app exists solely to give the plugin's integration tests a process to run in. Its
`lib/main.dart` is a deliberately empty screen — the tests drive the package's public API directly
and never pump a widget tree.

## Running the tests

Hermetically, against an in-process mock AM server. No tenant, no configuration, no network beyond
loopback. A device or emulator must be attached, because the tests exercise the native SDK through
the platform channel:

```sh
cd flutter-sdk-bridge/ping_external_idp/example
flutter test integration_test/ -d <device-id>
```

Five scenarios (seven `testWidgets` cases in total, six of them hermetic and one live-only), one file per scenario under `integration_test/`:

| File | Mode | What it proves |
|---|---|---|
| `external_idp_select_test.dart` | hermetic | The chooser maps to `SelectIdpCallback`, its providers come through, and `select()` is what `next()` submits |
| `external_idp_mapping_test.dart` | hermetic | An `IdPCallback` exposes the provider, client ID and scopes |
| `external_idp_unsupported_test.dart` | hermetic | `authorize()` with an unknown provider throws a typed `unsupported` error before any provider UI appears |
| `external_idp_stale_test.dart` | hermetic | `select()` and `authorize()` on a submitted node throw a typed `state` error |
| `external_idp_live_chooser_test.dart` | live only | A real tenant's journey starts with a chooser that lists providers |

Real provider sign-in is not tested here: it needs a person and a registered app on each platform.
To try it, run the sample app, [`flutter-journey`](../../../flutter-journey).

To run the live scenario, point it at a journey whose first node is a Select Identity Provider node:

```sh
flutter test integration_test/external_idp_live_chooser_test.dart -d <device-id> \
  --dart-define=E2E_SERVER_URL=https://openam.example.com/am \
  --dart-define=E2E_REALM=alpha \
  --dart-define=E2E_JOURNEY=SocialLogin
```

The four hermetic scenarios skip themselves in live mode, and the live one skips itself in hermetic mode.
