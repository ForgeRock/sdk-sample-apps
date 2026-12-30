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

/// Live mode only: the chooser a real tenant sends maps to a `SelectIdpCallback` with providers.
///
/// This is the unattended half of a real social login. The sign-in itself needs a person and a
/// registered app on each platform, so it is a manual check; see the sample app,
/// `flutter/flutter-journey`. Point `E2E_JOURNEY` at a journey whose first node is a Select
/// Identity Provider node:
///
/// ```sh
/// flutter test integration_test/external_idp_live_chooser_test.dart \
///   --dart-define=E2E_SERVER_URL=https://openam.example.com/am \
///   --dart-define=E2E_REALM=alpha \
///   --dart-define=E2E_JOURNEY=SocialLogin
/// ```
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a live tenant sends a chooser with providers', (tester) async {
    if (E2eConfig.isHermetic) {
      markTestSkipped(
        'Live-only: needs a real tenant whose journey starts at a Select Identity Provider '
        'node. Set E2E_SERVER_URL (and E2E_REALM, E2E_JOURNEY) to run it.',
      );
      return;
    }

    final harness = await ExternalIdpHarness.start();
    addTearDown(harness.dispose);

    final node = harness.expectContinue(
      await harness.client.start(E2eConfig.journeyName, forceAuth: true),
    );

    final chooser = node.callbacks.whereType<SelectIdpCallback>().firstOrNull;
    expect(
      chooser,
      isNotNull,
      reason: 'No SelectIdPCallback on the first node: ${node.callbacks}',
    );
    expect(chooser!.providers, isNotEmpty);
  });
}
