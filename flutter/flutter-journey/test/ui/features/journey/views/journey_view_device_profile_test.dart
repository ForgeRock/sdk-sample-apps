/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/core/widgets/error_banner.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/journey_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:provider/provider.dart';

import '../../../../support/device_profile_test_support.dart';

/// Shows [JourneyView] over a journey whose first node holds [callbacks], with the native bridge
/// faked. [onSuccess] is called when the journey ends in a [SuccessNode].
Future<(JourneyViewModel, RecordingRepository)> _pump(
  WidgetTester tester,
  List<Callback> callbacks, {
  VoidCallback? onSuccess,
}) async {
  final repository = RecordingRepository(deviceProfileNode(callbacks));
  final viewModel = JourneyViewModel(repository: repository);
  await viewModel.startJourney('DeviceProfile');
  await tester.pumpWidget(
    ChangeNotifierProvider<JourneyViewModel>.value(
      value: viewModel,
      child: MaterialApp(
        home: JourneyView(onSuccess: onSuccess ?? () {}, onRestart: () {}),
      ),
    ),
  );
  await tester.pump();
  return (viewModel, repository);
}

final _next = find.widgetWithText(ElevatedButton, 'Next');
final _tryAgain = find.widgetWithText(ElevatedButton, 'Try again');

void main() {
  late FakeDeviceProfileHostApi host;

  setUp(() => host = FakeDeviceProfileHostApi());

  group('a Journey page with a device profile collection', () {
    testWidgets(
      'collects as soon as it appears, with no error from starting it',
      (tester) async {
        var succeeded = false;
        final (_, repository) = await _pump(tester, [
          deviceProfileCallback(host),
        ], onSuccess: () => succeeded = true);
        await tester.pumpAndSettle();

        // Starting the collection updates the view model, which must not happen while a frame is
        // being built: Flutter reports that as an error.
        expect(tester.takeException(), isNull);
        expect(host.collectCalls, 1);
        expect(repository.submitted, hasLength(1));
        expect(succeeded, isTrue);
      },
    );

    testWidgets('offers no Next button while it collects', (tester) async {
      host.gate = Completer<void>();

      await _pump(tester, [deviceProfileCallback(host)]);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_next, findsNothing);
    });

    testWidgets('a failed collection does not let the journey continue', (
      tester,
    ) async {
      host.collectOutcomes.add(failedCollection());

      final (viewModel, repository) = await _pump(tester, [
        deviceProfileCallback(host),
      ]);
      await tester.pumpAndSettle();

      // The reason is shown, the only way forward is to try again, and nothing was submitted: with
      // Next shown, the journey could have continued without a collected profile.
      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.textContaining('Location access was denied'), findsOneWidget);
      expect(_tryAgain, findsOneWidget);
      expect(_next, findsNothing);
      expect(repository.submitted, isEmpty);
      expect(viewModel.node, isA<ContinueNode>());
    });

    testWidgets('Try again collects once more and then advances the journey', (
      tester,
    ) async {
      var succeeded = false;
      host.collectOutcomes.add(failedCollection());
      final (_, repository) = await _pump(tester, [
        deviceProfileCallback(host),
      ], onSuccess: () => succeeded = true);
      await tester.pumpAndSettle();

      await tester.tap(_tryAgain);
      await tester.pumpAndSettle();

      expect(host.collectCalls, 2);
      expect(repository.submitted, hasLength(1));
      expect(find.byType(ErrorBanner), findsNothing);
      expect(succeeded, isTrue);
    });

    testWidgets('a retry that fails again keeps the journey on the node', (
      tester,
    ) async {
      host.collectOutcomes
        ..add(failedCollection())
        ..add(failedCollection());
      final (_, repository) = await _pump(tester, [
        deviceProfileCallback(host),
      ]);
      await tester.pumpAndSettle();

      await tester.tap(_tryAgain);
      await tester.pumpAndSettle();

      expect(host.collectCalls, 2);
      expect(_tryAgain, findsOneWidget);
      expect(_next, findsNothing);
      expect(repository.submitted, isEmpty);
    });
  });
}
