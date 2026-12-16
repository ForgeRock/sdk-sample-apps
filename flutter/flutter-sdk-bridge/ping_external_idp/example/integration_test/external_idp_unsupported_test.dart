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
import 'support/idp_fixtures.dart';
import 'support/mock_am_server.dart';
import 'support/test_config.dart';

/// A provider the native SDK has no handler for fails `authorize` with a typed `unsupported`
/// error, before any provider UI is shown — so this runs unattended on a device.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'authorize with an unknown provider throws a typed unsupported error',
    (tester) async {
      if (E2eConfig.isLive) {
        markTestSkipped(E2eConfig.hermeticOnlySkipReason);
        return;
      }

      final harness = await ExternalIdpHarness.start(
        authenticate: <MockResponse>[
          MockResponse.json(IdpFixtures.signInNode(provider: 'myspace')),
        ],
      );
      addTearDown(harness.dispose);

      final node = harness.expectContinue(
        await harness.client.start('Login', forceAuth: true),
      );
      final callback = node.callbacks.single as IdpCallback;

      await expectLater(
        callback.authorize(),
        throwsA(
          isA<PingException>()
              .having((e) => e.type, 'type', 'unsupported')
              .having(
                (e) => e.code,
                'code',
                ExternalIdpErrorCodes.unsupportedProvider,
              ),
        ),
      );
    },
  );
}
