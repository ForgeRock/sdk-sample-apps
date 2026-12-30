/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ping_external_idp/ping_external_idp.dart';

import 'support/external_idp_harness.dart';
import 'support/test_config.dart';

/// The sign-in step: a Journey page carrying an `IdPCallback` maps to the add-on Dart type, with
/// the provider, client ID and scopes the server sent.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('an IdPCallback exposes the provider, client id and scopes', (
    tester,
  ) async {
    if (E2eConfig.isLive) {
      markTestSkipped(E2eConfig.hermeticOnlySkipReason);
      return;
    }

    // Skip the chooser: the mock's first response is already the sign-in page.
    final harness = await ExternalIdpHarness.start(
      authenticate: ExternalIdpHarness.chooserScript().skip(1).toList(),
    );
    addTearDown(harness.dispose);

    final node = harness.expectContinue(
      await harness.client.start('Login', forceAuth: true),
    );

    final callback = node.callbacks.single;
    expect(callback, isA<IdpCallback>());
    final idp = callback as IdpCallback;
    expect(idp.provider, 'google');
    expect(idp.clientId, 'mock-client-id.apps.example.com');
    expect(idp.scopes, <String>['openid', 'profile', 'email']);
  });
}
