// Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
//
// This software may be modified and distributed under the terms
// of the MIT license. See the LICENSE file for details.

import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/src/main/kotlin/com/pingidentity/flutter/externalidp/Messages.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.pingidentity.flutter.externalidp',
    ),
    swiftOut:
        'ios/ping_external_idp/Sources/ping_external_idp/Messages.g.swift',
    swiftOptions: SwiftOptions(),
    copyrightHeader: 'pigeons/copyright.txt',
    dartPackageName: 'ping_external_idp',
  ),
)
/// External identity provider (social) sign-in for a Journey's `SelectIdPCallback` and
/// `IdPCallback`.
///
/// Stateless: the live callback is resolved on every call from the Journey's handle, through
/// `ping_core`'s `ActiveNodeAccess`, so this API has no configure/dispose lifecycle of its own.
/// Neither call ever returns a token to Dart: the native `IdpCallback` keeps the provider's result
/// on itself, and `JourneyClient.next` submits it.
@HostApi()
abstract class PingExternalIdpHostApi {
  /// Sets the provider the user picked on the `SelectIdPCallback` at [callbackIndex] (0-based among
  /// `SelectIdPCallback`s) in the node of the Journey [journeyId] that carries [nodeSerial].
  ///
  /// [provider] is one of the callback's own provider names, or `localAuthentication` to take the
  /// journey's local (username and password) path. The native `SelectIdPCallback` cannot be set
  /// through `JourneyClient.next`'s generic value path, so the value is applied here, and the app
  /// then submits the node with `JourneyClient.next`.
  ///
  /// [nodeSerial] names the exact node the Dart callback came from. If the Journey has since moved
  /// on (a `next()` or a restart), the call is rejected with a `state` error rather than being
  /// applied to whichever node is current now.
  @async
  void select(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String provider,
  );

  /// Runs the provider's sign-in on the `IdPCallback` at [callbackIndex] (0-based among
  /// `IdPCallback`s) in the node of the Journey [journeyId] that carries [nodeSerial]. Completes
  /// when the user has signed in, and rejects if they cancel or the sign-in fails.
  ///
  /// Google and Facebook use the provider's native SDK; Apple uses the system sheet on iOS and the
  /// browser on Android. [redirectUri] is the app's return URI, used only by the browser-based
  /// Apple flow on Android, where it must include a URI scheme; it is ignored everywhere else.
  ///
  /// The provider's token is stored on the native callback and never returned: after this
  /// completes the app only has to submit the node with `JourneyClient.next`.
  ///
  /// [nodeSerial] has the same meaning as for [select].
  @async
  void authorize(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String? redirectUri,
  );
}
