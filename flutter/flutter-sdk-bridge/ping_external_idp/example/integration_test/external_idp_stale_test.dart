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

/// A callback whose node has been submitted is stale: the flow moved on, and acting on the old
/// object fails with a typed `state` error instead of selecting or signing in on a different node.
///
/// A callback addresses itself by its own index and node serial, so a mismatched index is not
/// reachable through the public API — a stale callback is the realistic failure.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'select and authorize on a submitted node throw a typed state error',
    (tester) async {
      if (E2eConfig.isLive) {
        markTestSkipped(E2eConfig.hermeticOnlySkipReason);
        return;
      }

      final harness = await ExternalIdpHarness.start(
        authenticate: ExternalIdpHarness.chooserScript(),
      );
      addTearDown(harness.dispose);

      final chooserNode = harness.expectContinue(
        await harness.client.start('Login', forceAuth: true),
      );
      final chooser = chooserNode.callbacks.single as SelectIdpCallback;
      await chooser.select('google');

      // Submit the chooser: the sign-in page replaces it, and the chooser's node is gone.
      final signInNode = harness.expectContinue(
        await harness.client.next(chooserNode),
      );
      final signIn = signInNode.callbacks.single as IdpCallback;

      await expectLater(
        chooser.select('facebook'),
        throwsA(_stateError(ExternalIdpErrorCodes.callbackNotFound)),
      );

      // Submit the sign-in page too; the journey completes and its callback is stale as well.
      harness.expectSuccess(await harness.client.next(signInNode));

      await expectLater(
        signIn.authorize(),
        throwsA(_stateError(ExternalIdpErrorCodes.callbackNotFound)),
      );
    },
  );
}

Matcher _stateError(String code) => isA<PingException>()
    .having((e) => e.type, 'type', 'state')
    .having((e) => e.code, 'code', code);
