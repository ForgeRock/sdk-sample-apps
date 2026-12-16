/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:ping_journey/ping_journey.dart';

import 'callback_output.dart';
import 'external_idp_errors.dart';
import 'messages.g.dart';

/// A Journey callback that signs the user in with one external identity provider, contributed by
/// this add-on package. It comes from the server's Social Provider Handler node, which follows the
/// node holding the user's choice.
///
/// Rendering: there is normally nothing to fill in, so a UI typically calls [authorize] when the
/// view appears and shows a progress indicator while the provider's sign-in is on screen, then
/// submits the node with `JourneyClient.next`. A user who cancels leaves the journey on this same
/// node, so offer to try again or to start the journey over and pick another provider.
///
/// The provider's token never crosses into Dart: the native SDK keeps it on the callback, and the
/// generic `JourneyClient.next` sends it.
final class IdpCallback extends AddOnCallback {
  /// Creates an IdP callback from its wire [message], the [journeyId] it belongs to and the
  /// [nodeSerial] of the node it came from. Called by `NodeMapper` once
  /// `PingExternalIdp.registerWith` has registered this class.
  ///
  /// [hostApi] is for tests only; production callers get the default channel-backed API.
  IdpCallback(
    super.message,
    super.journeyId,
    super.nodeSerial, {
    PingExternalIdpHostApi? hostApi,
  }) : _hostApi = hostApi ?? PingExternalIdpHostApi();

  final PingExternalIdpHostApi _hostApi;

  /// The provider's name in the server's Social Identity Provider Service, such as `google-ios`.
  String get provider => outputField(raw, 'provider') as String? ?? '';

  /// The OAuth client id the server configured for this provider.
  String get clientId => outputField(raw, 'clientId') as String? ?? '';

  /// The scopes the server asks the provider for.
  List<String> get scopes {
    final value = outputField(raw, 'scopes');
    if (value is! List<Object?>) return const <String>[];
    return List<String>.unmodifiable(value.whereType<String>());
  }

  /// Signs the user in with [provider] and completes when they have. Submit the node with
  /// `JourneyClient.next` afterwards.
  ///
  /// Google and Facebook use the provider's own SDK; Apple uses the system sheet on iOS and the
  /// browser on Android.
  ///
  /// [redirectUri] is the app's return URI. Only the browser-based Apple flow on Android uses it;
  /// it is ignored everywhere else. It is optional there: without it the browser returns to the app
  /// through the `appRedirectUriScheme` manifest placeholder. Either way the scheme must be the one
  /// the Apple provider redirects to in the server's configuration, or the browser stays open and
  /// this call stays pending until the user closes it (which completes it with `cancelled`). When
  /// given, it must include a URI scheme.
  ///
  /// While the provider's sign-in is on screen this call holds the Journey's lock, the one
  /// `JourneyClient.next`, a restart and closing wait on, so do not call those until it completes.
  /// There is no cancel call: if the provider never returns (an abandoned browser tab on Android,
  /// say) the call stays pending, and so does everything else on the Journey, until the user closes
  /// the provider's UI, which completes it with `cancelled`.
  ///
  /// Throws a [PingException]:
  /// - `cancelled` ([ExternalIdpException.isCancelled]) when the user dismissed the sign-in. Not a
  ///   failure: the journey is still on this node.
  /// - `unsupported` when no handler is linked for [provider].
  /// - `state` when the Journey has no active node or has moved on from the node this callback
  ///   came from, or, on Android, when no foreground activity is available.
  /// - `argument` when [redirectUri] has no scheme, or the node no longer holds this callback.
  /// - `unknown` for any other failure of the provider's sign-in.
  Future<void> authorize({String? redirectUri}) async {
    final uri = redirectUri?.trim();
    if (uri != null &&
        uri.isNotEmpty &&
        !(Uri.tryParse(uri)?.hasScheme ?? false)) {
      throw const PingException(
        ExternalIdpErrorCodes.configError,
        'argument',
        'The redirect URI must include a URI scheme, such as com.example.app://callback.',
      );
    }
    await guardHostCall(
      () => _hostApi.authorize(
        journeyId,
        nodeSerial,
        index,
        uri == null || uri.isEmpty ? null : uri,
      ),
    );
  }
}
