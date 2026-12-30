/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_journey/data/journey_repository.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
// The generated host API is not part of the package's public surface; tests substitute it so the
// callbacks run without a native bridge, as the package's own tests do.
// ignore: implementation_imports
import 'package:ping_external_idp/src/messages.g.dart';
import 'package:ping_journey/ping_journey.dart';

/// Stands in for the native bridge: records what the callbacks ask of it, and can be made to fail
/// or to hold an answer back.
class FakeIdpHostApi extends PingExternalIdpHostApi {
  /// Provider names passed to `select`, in order.
  final selected = <String>[];

  /// Redirect URIs passed to `authorize`, in order.
  final redirectUris = <String?>[];

  /// How many times `authorize` was called.
  int get authorizeCalls => redirectUris.length;

  /// Thrown by `select` when set.
  Object? selectError;

  /// One entry is consumed per `authorize` call; an entry that is an error is thrown. When the
  /// queue is empty the call succeeds.
  final authorizeOutcomes = <Object?>[];

  /// Holds every `authorize` answer back until completed, to model a sign-in still on screen.
  Completer<void>? gate;

  @override
  Future<void> select(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String provider,
  ) async {
    if (selectError != null) throw selectError!;
    selected.add(provider);
  }

  @override
  Future<void> authorize(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String? redirectUri,
  ) async {
    redirectUris.add(redirectUri);
    await gate?.future;
    if (authorizeOutcomes.isNotEmpty) {
      final outcome = authorizeOutcomes.removeAt(0);
      if (outcome != null) throw outcome;
    }
  }
}

/// What the native bridge throws when the user dismisses the provider's sign-in.
PlatformException cancelledSignIn() => PlatformException(
  code: ExternalIdpErrorCodes.cancelled,
  message: 'The user cancelled sign-in',
  details: 'cancelled',
);

/// What the native bridge throws when the provider's sign-in fails.
PlatformException failedSignIn() => PlatformException(
  code: ExternalIdpErrorCodes.authorizeError,
  message: 'Sign-in failed',
  details: 'unknown',
);

Map<String?, Object?> _provider(String provider, [String? displayName]) =>
    <String?, Object?>{
      'provider': provider,
      if (displayName != null)
        'uiConfig': <String?, Object?>{'buttonDisplayName': displayName},
    };

/// The providers a `SocialLogin` journey offers on iOS, as the server sends them:
/// each social provider with a display name, and the local path with no `uiConfig` at all.
List<Map<String?, Object?>> socialProviders({bool withLocal = true}) => [
  _provider('google-ios', 'Google'),
  _provider('facebook-ios', 'Facebook'),
  _provider('apple-ios', 'Apple'),
  if (withLocal) _provider('localAuthentication'),
];

/// A `SelectIdPCallback` bound to [hostApi], built the way `NodeMapper` builds one.
SelectIdpCallback selectIdpCallback(
  FakeIdpHostApi hostApi, {
  List<Map<String?, Object?>>? providers,
}) => SelectIdpCallback(
  CallbackMessage(type: 'SelectIdPCallback', index: 0)
    ..raw = <String?, Object?>{
      'output': <Object?>[
        <String?, Object?>{
          'name': 'providers',
          'value': providers ?? socialProviders(),
        },
      ],
    },
  'journey-1',
  1,
  hostApi: hostApi,
);

/// An `IdPCallback` for [provider] bound to [hostApi].
IdpCallback idpCallback(
  FakeIdpHostApi hostApi, {
  String provider = 'google-ios',
}) => IdpCallback(
  CallbackMessage(type: 'IdPCallback', index: 0)
    ..raw = <String?, Object?>{
      'output': <Object?>[
        <String?, Object?>{'name': 'provider', 'value': provider},
      ],
    },
  'journey-1',
  1,
  hostApi: hostApi,
);

/// A node of `journey-1` holding [callbacks].
ContinueNode idpNode(List<Callback> callbacks) =>
    ContinueNode(journeyId: 'journey-1', callbacks: callbacks);

/// A repository that serves `firstNodes` from successive `startJourney` calls (the last one
/// repeats) and `nextNode` from `next`, and records what it was asked.
class FakeIdpRepository extends JourneyRepository {
  FakeIdpRepository(this.firstNodes, {JourneyNode? nextNode})
    : nextNode = nextNode ?? SuccessNode();

  final List<JourneyNode> firstNodes;
  final JourneyNode nextNode;

  /// The journey names `startJourney` was called with.
  final started = <String>[];

  /// The nodes `next` was called with.
  final submitted = <ContinueNode>[];

  /// When set, `next` records its node and then waits for this to complete, so a test can hold a
  /// request in flight.
  Completer<void>? holdNext;

  /// When set, `startJourney` records its name and then waits for this to complete, so a test can
  /// hold a start in flight.
  Completer<void>? holdStart;

  /// Thrown by `startJourney` (after it records its name) when set.
  Object? startError;

  @override
  Future<JourneyNode> startJourney(String journeyName) async {
    started.add(journeyName);
    final node =
        firstNodes[(started.length - 1).clamp(0, firstNodes.length - 1)];
    await holdStart?.future;
    if (startError != null) throw startError!;
    return node;
  }

  @override
  Future<JourneyNode> next(ContinueNode node) async {
    submitted.add(node);
    await holdNext?.future;
    return nextNode;
  }
}
