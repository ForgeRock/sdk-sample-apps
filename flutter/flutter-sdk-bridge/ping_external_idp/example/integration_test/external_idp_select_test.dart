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

/// The chooser: a Journey page carrying a `SelectIdPCallback` maps to the add-on Dart type, its
/// providers come through, and `select` sets the native callback's value so `next()` submits it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a chooser lists its providers and select() is what next() submits', (
    tester,
  ) async {
    if (E2eConfig.isLive) {
      markTestSkipped(E2eConfig.hermeticOnlySkipReason);
      return;
    }

    final harness = await ExternalIdpHarness.start(
      authenticate: ExternalIdpHarness.chooserScript(),
    );
    addTearDown(harness.dispose);

    final first = harness.expectContinue(
      await harness.client.start('Login', forceAuth: true),
    );

    // The add-on mapping produced our type, not the TextOutputCallback placeholder.
    expect(first.callbacks, hasLength(1));
    final chooser = first.callbacks.single;
    expect(chooser, isA<SelectIdpCallback>());
    final select = chooser as SelectIdpCallback;

    expect(select.providers.map((p) => p.provider), <String>[
      'google',
      'facebook',
      'apple',
      IdpProvider.localAuthentication,
    ]);
    expect(select.providers.first.displayName, 'Google');
    // The local-authentication entry has no uiConfig at all, so it falls back to its own name.
    expect(select.providers.last.isLocalAuthentication, isTrue);
    expect(select.providers.last.displayName, IdpProvider.localAuthentication);

    await select.select('facebook');
    final second = harness.expectContinue(await harness.client.next(first));

    // The selection rode natively on the callback's stored input. Check the submitted `input`, not
    // the raw body: the body also echoes the callback's `output.providers`, which already lists
    // 'facebook', so a body check would pass even if `select()` did nothing.
    final submit = harness.server!.authenticateRequests.last;
    expect(submit.callbacks.single['type'], 'SelectIdPCallback');
    expect(submit.inputValues(0)['IDToken1'], 'facebook');

    // And the journey moved on to the sign-in page for the chosen provider.
    expect(second.callbacks.single, isA<IdpCallback>());
    harness.server!.expectNoUnmatchedRequests();
  });

  testWidgets('next() without a select() submits no choice', (tester) async {
    if (E2eConfig.isLive) {
      markTestSkipped(E2eConfig.hermeticOnlySkipReason);
      return;
    }

    final harness = await ExternalIdpHarness.start(
      authenticate: ExternalIdpHarness.chooserScript(),
    );
    addTearDown(harness.dispose);
    final first = harness.expectContinue(
      await harness.client.start('Login', forceAuth: true),
    );

    await harness.client.next(first);

    // The control for the test above: the submitted choice is empty unless `select()` set it, so
    // that test's 'facebook' really came from `select()`.
    final submit = harness.server!.authenticateRequests.last;
    expect(submit.callbacks.single['type'], 'SelectIdPCallback');
    expect(submit.inputValues(0)['IDToken1'], '');
  });

  testWidgets('selecting local authentication submits it as the choice', (
    tester,
  ) async {
    if (E2eConfig.isLive) {
      markTestSkipped(E2eConfig.hermeticOnlySkipReason);
      return;
    }

    final harness = await ExternalIdpHarness.start(
      authenticate: ExternalIdpHarness.chooserScript(),
    );
    addTearDown(harness.dispose);
    final first = harness.expectContinue(
      await harness.client.start('Login', forceAuth: true),
    );
    final select = first.callbacks.single as SelectIdpCallback;

    // This is what the sample's Next button does for a user who typed a username and password.
    await select.select(IdpProvider.localAuthentication);
    await harness.client.next(first);

    final submit = harness.server!.authenticateRequests.last;
    expect(submit.inputValues(0)['IDToken1'], IdpProvider.localAuthentication);
  });
}
