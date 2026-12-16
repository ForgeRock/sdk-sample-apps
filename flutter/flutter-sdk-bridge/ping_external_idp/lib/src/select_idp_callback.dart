/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:ping_journey/ping_journey.dart';

import 'callback_output.dart';
import 'external_idp_errors.dart';
import 'idp_provider.dart';
import 'messages.g.dart';

/// A Journey callback that offers the user a choice of identity providers, contributed by this
/// add-on package. It comes from the server's Select Identity Provider node.
///
/// Rendering: one button per entry in [providers]. When the journey includes local authentication,
/// one entry is [IdpProvider.localAuthentication], which takes the journey's own username and
/// password path instead of a social provider.
///
/// Choosing is two steps, because the native callback's value can't travel through the generic
/// `JourneyClient.next` value path: call [select] with the user's choice, then submit the node with
/// `JourneyClient.next`. The server's next node is then either the provider's own sign-in
/// (`IdpCallback`) or, for local authentication, the rest of the journey.
final class SelectIdpCallback extends AddOnCallback {
  /// Creates a select-provider callback from its wire [message], the [journeyId] it belongs to and
  /// the [nodeSerial] of the node it came from. Called by `NodeMapper` once
  /// `PingExternalIdp.registerWith` has registered this class.
  ///
  /// [hostApi] is for tests only; production callers get the default channel-backed API.
  SelectIdpCallback(
    super.message,
    super.journeyId,
    super.nodeSerial, {
    PingExternalIdpHostApi? hostApi,
  }) : _hostApi = hostApi ?? PingExternalIdpHostApi();

  final PingExternalIdpHostApi _hostApi;

  /// The providers the server offers, in the server's order. Entries without a provider name are
  /// skipped.
  late final List<IdpProvider> providers = _parseProviders();

  List<IdpProvider> _parseProviders() {
    final value = outputField(raw, 'providers');
    if (value is! List<Object?>) return const <IdpProvider>[];
    return List<IdpProvider>.unmodifiable(
      value.map(IdpProvider.fromJson).whereType<IdpProvider>(),
    );
  }

  /// Records [provider] as the user's choice on the native callback. Submit the node with
  /// `JourneyClient.next` afterwards.
  ///
  /// [provider] should be the [IdpProvider.provider] of one of [providers].
  ///
  /// Throws a [PingException] (type `argument`) when [provider] is blank, (type `state`) when the
  /// Journey has no active node or has moved on from the node this callback came from (after a
  /// `next()` or a restart — a stale callback is rejected, never applied to a later node), or (type
  /// `argument`) when the node no longer holds this callback.
  Future<void> select(String provider) async {
    final name = provider.trim();
    if (name.isEmpty) {
      throw const PingException(
        ExternalIdpErrorCodes.configError,
        'argument',
        'A provider name is required to select an identity provider.',
      );
    }
    await guardHostCall(
      () => _hostApi.select(journeyId, nodeSerial, index, name),
    );
  }
}
