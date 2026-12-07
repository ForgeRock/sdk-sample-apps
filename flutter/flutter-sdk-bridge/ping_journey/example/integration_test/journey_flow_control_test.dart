/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ping_journey/ping_journey.dart';

import 'support/journey_fixtures.dart';
import 'support/journey_harness.dart';
import 'support/mock_am_server.dart';
import 'support/test_config.dart';

const _link = 'com.pingidentity.flutter.journey://resume?suspendedId=abc123';

/// The flow-control callbacks (Confirmation, PollingWait, SuspendedTextOutput) and `resume()`,
/// against the real native SDKs.
///
/// Hermetic only: a live tenant would need an Email Suspend node, a mail provider, and a way to read
/// the mail — see the `flutter-journey` README for the manual end-to-end procedure.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<JourneyHarness?> startHarness(List<MockResponse> script) async {
    if (E2eConfig.isLive) {
      markTestSkipped(E2eConfig.hermeticOnlySkipReason);
      return null;
    }
    final harness = await JourneyHarness.start(authenticate: script);
    addTearDown(harness.dispose);
    return harness;
  }

  testWidgets('ConfirmationCallback submits the selected option index', (
    tester,
  ) async {
    final harness = await startHarness(<MockResponse>[
      MockResponse.json(JourneyFixtures.confirmationNode()),
      MockResponse.json(JourneyFixtures.success()),
    ]);
    if (harness == null) return;

    final node = harness.expectContinue(
      await harness.client.start(harness.journeyName),
    );
    final confirmation = node.callbacks
        .whereType<ConfirmationCallback>()
        .single;
    expect(confirmation.prompt, 'Proceed?');
    expect(confirmation.options, <String>['Yes', 'No', 'Cancel']);
    expect(confirmation.messageType, TextOutputMessageType.warning);
    expect(confirmation.selectedIndex, isNull);

    confirmation.selectedIndex = 2;
    harness.expectSuccess(await harness.client.next(node));

    // The chosen index lands in the input AM named, not in a position-based slot.
    final submitted = harness.mock.authenticateRequests[1];
    expect(submitted.inputValues(0)['IDToken1'], 2);
    harness.mock.expectNoUnmatchedRequests();
  });

  testWidgets('PollingWaitCallback and SuspendedTextOutputCallback map and '
      'submit no value', (tester) async {
    final harness = await startHarness(<MockResponse>[
      MockResponse.json(JourneyFixtures.pollingWaitNode(waitTime: '2000')),
      MockResponse.json(JourneyFixtures.suspendedNode()),
      MockResponse.json(JourneyFixtures.success()),
    ]);
    if (harness == null) return;

    final polling = harness.expectContinue(
      await harness.client.start(harness.journeyName),
    );
    final wait = polling.callbacks.whereType<PollingWaitCallback>().single;
    expect(wait.message, 'Waiting for approval');
    expect(wait.waitTime, const Duration(seconds: 2));
    expect(wait.toValue(), isNull);

    final suspended = harness.expectContinue(
      await harness.client.next(polling),
    );
    final held = suspended.callbacks
        .whereType<SuspendedTextOutputCallback>()
        .single;
    expect(held.message, 'An email has been sent to your address.');
    expect(held.messageType, TextOutputMessageType.information);
    expect(held.toValue(), isNull);
    // A distinct type, not folded into TextOutputCallback.
    expect(suspended.callbacks.whereType<TextOutputCallback>(), isEmpty);

    harness.expectSuccess(await harness.client.next(suspended));
    harness.mock.expectNoUnmatchedRequests();
  });

  testWidgets('resume() continues a suspended journey from the emailed link', (
    tester,
  ) async {
    final harness = await startHarness(<MockResponse>[
      MockResponse.json(JourneyFixtures.suspendedNode()),
      MockResponse.json(JourneyFixtures.usernamePasswordNode()),
      MockResponse.json(JourneyFixtures.success()),
    ]);
    if (harness == null) return;

    harness.expectContinue(await harness.client.start(harness.journeyName));

    final resumed = harness.expectContinue(await harness.client.resume(_link));

    // The link's suspendedId — and nothing of its scheme or host — goes to the server.
    final resumeRequest = harness.mock.authenticateRequests[1];
    expect(resumeRequest.query['suspendedId'], 'abc123');

    // The resumed node is cached natively, so the journey carries on with next().
    expect(harness.fillCredentials(resumed), 2);
    harness.expectSuccess(await harness.client.next(resumed));
    harness.mock.expectNoUnmatchedRequests();
  });

  testWidgets('resume() with a stale link throws a typed PingException', (
    tester,
  ) async {
    final harness = await startHarness(<MockResponse>[
      MockResponse.json(JourneyFixtures.suspendedNode()),
      MockResponse.json(
        JourneyFixtures.authenticationFailed(
          message: 'Suspended authentication ID is invalid',
        ),
        status: HttpStatus.unauthorized,
      ),
    ]);
    if (harness == null) return;

    harness.expectContinue(await harness.client.start(harness.journeyName));

    await expectLater(
      harness.client.resume(_link),
      throwsA(
        isA<PingException>()
            .having((e) => e.code, 'code', 'JOURNEY_RESUME_ERROR')
            .having((e) => e.type, 'type', 'exchange'),
      ),
    );
    harness.mock.expectNoUnmatchedRequests();
  });

  testWidgets('resume() with a malformed link throws before any request', (
    tester,
  ) async {
    final harness = await startHarness(<MockResponse>[
      MockResponse.json(JourneyFixtures.suspendedNode()),
    ]);
    if (harness == null) return;

    harness.expectContinue(await harness.client.start(harness.journeyName));

    for (final bad in <String>[
      '',
      'com.pingidentity.flutter.journey://resume',
      'com.pingidentity.flutter.journey://resume?other=1',
      'com.pingidentity.flutter.journey://resume?suspendedId=',
    ]) {
      await expectLater(
        harness.client.resume(bad),
        throwsA(
          isA<PingException>()
              .having((e) => e.code, 'code', 'JOURNEY_RESUME_ERROR')
              .having((e) => e.type, 'type', 'argument'),
        ),
        reason: 'resume("$bad")',
      );
    }

    // Only start() reached the server; none of the malformed links did.
    expect(harness.mock.authenticateRequests, hasLength(1));
    harness.mock.expectNoUnmatchedRequests();
  });
}
