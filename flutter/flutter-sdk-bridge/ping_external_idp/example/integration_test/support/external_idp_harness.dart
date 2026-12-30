/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';

import 'idp_fixtures.dart';
import 'mock_am_server.dart';
import 'test_config.dart';

/// A configured [JourneyClient] whose scripted Journey hands out the External IdP callbacks.
///
/// Same shape as `ping_journey`'s `JourneyHarness`, minus the credential helpers. Real provider
/// sign-in needs a person and a registered app, so these scenarios are hermetic: they prove the
/// bridge maps, addresses and validates the callbacks, not that Google, Facebook or Apple accepts
/// the sign-in.
class ExternalIdpHarness {
  ExternalIdpHarness._({required this.client, required this.server});

  /// The client under test.
  final JourneyClient client;

  /// The mock server backing [client], or `null` in live mode.
  final MockAmServer? server;

  /// Builds a harness for the active mode. [authenticate] scripts the mock's `/authenticate`
  /// responses in order and is ignored when running live.
  static Future<ExternalIdpHarness> start({
    List<MockResponse> authenticate = const <MockResponse>[],
  }) async {
    if (E2eConfig.isLive) {
      return ExternalIdpHarness._(
        client: await JourneyClient.configure(
          JourneyConfigMessage(serverUrl: E2eConfig.serverUrl)
            ..realm = E2eConfig.realm,
        ),
        server: null,
      );
    }
    final server = await MockAmServer.start(authenticate: authenticate);
    return ExternalIdpHarness._(
      client: await JourneyClient.configure(
        JourneyConfigMessage(serverUrl: server.baseUrl)
          ..realm = E2eConfig.realm,
      ),
      server: server,
    );
  }

  /// Asserts [node] is a [ContinueNode] and returns it, attaching the request log on failure.
  ContinueNode expectContinue(JourneyNode node) =>
      _expect<ContinueNode>(node, 'ContinueNode');

  /// Asserts [node] is a [SuccessNode] and returns it, attaching the request log on failure.
  SuccessNode expectSuccess(JourneyNode node) =>
      _expect<SuccessNode>(node, 'SuccessNode');

  T _expect<T extends JourneyNode>(JourneyNode node, String expected) {
    if (node is T) return node;
    fail(
      'Expected $expected but got: $node\n'
      'Mode: ${E2eConfig.describe}.'
      '${server == null ? '' : '\nRequests seen by the mock server:\n${server!.requestLog}'}',
    );
  }

  /// Releases the native `Journey` and stops the mock server, in that order.
  Future<void> dispose() async {
    await client.dispose();
    await server?.stop();
  }

  /// Chooser, then the sign-in page for [provider], then success.
  static List<MockResponse> chooserScript({String provider = 'google'}) =>
      <MockResponse>[
        MockResponse.json(IdpFixtures.chooserNode()),
        MockResponse.json(IdpFixtures.signInNode(provider: provider)),
        MockResponse.json(IdpFixtures.success()),
      ];
}
