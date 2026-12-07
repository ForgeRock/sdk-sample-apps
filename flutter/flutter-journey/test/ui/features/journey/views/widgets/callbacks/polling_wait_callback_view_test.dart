/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/polling_wait_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';

Future<void> _pump(WidgetTester tester, Widget child) =>
    tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

PollingWaitCallback _callback({
  String message = 'Please wait',
  Duration waitTime = const Duration(seconds: 5),
}) => PollingWaitCallback(
  type: 'PollingWaitCallback',
  index: 0,
  message: message,
  waitTime: waitTime,
);

void main() {
  testWidgets('renders a waiting state with the server message', (
    tester,
  ) async {
    await _pump(
      tester,
      PollingWaitCallbackView(
        callback: _callback(),
        onTimeout: () async => true,
      ),
    );

    expect(find.text('Please wait'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // Leave no pending timer behind.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('falls back to a default message when the server sent none', (
    tester,
  ) async {
    await _pump(
      tester,
      PollingWaitCallbackView(
        callback: _callback(message: ''),
        onTimeout: () async => true,
      ),
    );

    expect(find.text('Waiting…'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('auto-advances once, after the server-specified interval', (
    tester,
  ) async {
    var timeouts = 0;
    await _pump(
      tester,
      PollingWaitCallbackView(
        callback: _callback(),
        onTimeout: () async {
          timeouts++;
          return true;
        },
      ),
    );

    await tester.pump(const Duration(seconds: 4, milliseconds: 900));
    expect(timeouts, 0);

    await tester.pump(const Duration(milliseconds: 200));
    expect(timeouts, 1);

    await tester.pump(const Duration(seconds: 30));
    expect(timeouts, 1);
  });

  testWidgets('does not advance if it leaves the tree before the interval', (
    tester,
  ) async {
    var timeouts = 0;
    await _pump(
      tester,
      PollingWaitCallbackView(
        callback: _callback(),
        onTimeout: () async {
          timeouts++;
          return true;
        },
      ),
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));

    expect(timeouts, 0);
  });

  testWidgets('re-arms the timer when the submit did not advance the node', (
    tester,
  ) async {
    var timeouts = 0;
    await _pump(
      tester,
      PollingWaitCallbackView(
        callback: _callback(),
        onTimeout: () async {
          timeouts++;
          return false;
        },
      ),
    );

    await tester.pump(const Duration(seconds: 5));
    expect(timeouts, 1);

    await tester.pump(const Duration(seconds: 5));
    expect(timeouts, 2);

    await tester.pumpWidget(const SizedBox());
  });
}
