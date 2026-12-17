/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/device_profile_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../../support/device_profile_test_support.dart';

/// A collection that reports [results] in order (the last one repeats) and counts its calls.
class _Collect {
  _Collect(this.results);

  final List<bool> results;
  int calls = 0;
  Completer<bool>? pending;

  /// When set, every call fails with this instead of reporting a result.
  Object? throwing;

  Future<bool> call() {
    final result = results[(calls++).clamp(0, results.length - 1)];
    final error = throwing;
    if (error != null) return Future.error(error);
    return pending?.future ?? Future.value(result);
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Collect collect, {
  String? message,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DeviceProfileCallbackView(
          callback: deviceProfileCallback(
            FakeDeviceProfileHostApi(),
            message: message,
          ),
          collect: collect.call,
        ),
      ),
    ),
  );
  await tester.pump();
}

final _tryAgain = find.widgetWithText(ElevatedButton, 'Try again');

void main() {
  testWidgets('collects once as soon as it appears and shows progress', (
    tester,
  ) async {
    final collect = _Collect([true])..pending = Completer<bool>();

    await _pump(tester, collect);

    expect(collect.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Gathering device profile...'), findsOneWidget);
    expect(_tryAgain, findsNothing);
  });

  testWidgets("shows the server's message while collecting", (tester) async {
    final collect = _Collect([true])..pending = Completer<bool>();

    await _pump(tester, collect, message: 'Checking this device');

    expect(find.text('Checking this device'), findsOneWidget);
    expect(find.text('Gathering device profile...'), findsNothing);
  });

  testWidgets('does not collect again when it rebuilds', (tester) async {
    final collect = _Collect([true])..pending = Completer<bool>();
    await _pump(tester, collect);
    expect(collect.calls, 1);

    // Pump the same view again, as a parent rebuild would: Flutter keeps the same State and hands
    // it the new widget, so a collection started anywhere but initState would run a second time.
    await _pump(tester, collect);
    await _pump(tester, collect);

    expect(collect.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'a collected profile leaves the progress showing for the journey to replace',
    (tester) async {
      await _pump(tester, _Collect([true]));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_tryAgain, findsNothing);
    },
  );

  testWidgets('a failed collection offers to try again', (tester) async {
    await _pump(tester, _Collect([false]));

    expect(
      find.text('The device profile could not be collected.'),
      findsOneWidget,
    );
    expect(_tryAgain, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('Try again collects once more and shows progress again', (
    tester,
  ) async {
    final collect = _Collect([false, true]);
    await _pump(tester, collect);
    collect.pending = Completer<bool>();

    await tester.tap(_tryAgain);
    await tester.pump();

    expect(collect.calls, 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_tryAgain, findsNothing);
  });

  testWidgets('a retry that fails again offers to try again again', (
    tester,
  ) async {
    final collect = _Collect([false]);
    await _pump(tester, collect);

    await tester.tap(_tryAgain);
    await tester.pump();

    expect(collect.calls, 2);
    expect(_tryAgain, findsOneWidget);
  });

  testWidgets('an unexpected error ends the spinner and is reported', (
    tester,
  ) async {
    final collect = _Collect([true])..throwing = StateError('boom');

    await _pump(tester, collect);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_tryAgain, findsOneWidget);
    // Reported to Flutter's error handler, not swallowed.
    expect(tester.takeException(), isA<StateError>());
  });

  testWidgets('finishing after the view has gone does nothing', (tester) async {
    final collect = _Collect([false])..pending = Completer<bool>();
    await _pump(tester, collect);

    // The journey moved on while the collection was still running, so the view is gone.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    collect.pending!.complete(false);
    await tester.pump();

    // A setState on the disposed view would be reported as an error.
    expect(tester.takeException(), isNull);
    expect(collect.calls, 1);
  });
}
