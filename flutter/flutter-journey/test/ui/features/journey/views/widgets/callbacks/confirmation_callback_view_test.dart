/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/confirmation_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';

Future<void> _pump(WidgetTester tester, Widget child) =>
    tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

ConfirmationCallback _callback() => ConfirmationCallback(
  type: 'ConfirmationCallback',
  index: 0,
  prompt: 'Proceed?',
  options: const ['Yes', 'No', 'Cancel'],
);

void main() {
  testWidgets('renders the prompt and one button per option', (tester) async {
    await _pump(
      tester,
      ConfirmationCallbackView(callback: _callback(), onSelected: () {}),
    );

    expect(find.text('Proceed?'), findsOneWidget);
    for (final option in ['Yes', 'No', 'Cancel']) {
      expect(find.widgetWithText(FilledButton, option), findsOneWidget);
    }
  });

  testWidgets('tapping an option records its index and submits straight away', (
    tester,
  ) async {
    final callback = _callback();
    var submitted = 0;
    int? indexAtSubmit;

    await _pump(
      tester,
      ConfirmationCallbackView(
        callback: callback,
        onSelected: () {
          submitted++;
          indexAtSubmit = callback.selectedIndex;
        },
      ),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'No'));
    await tester.pump();

    expect(submitted, 1);
    // The index must already be set when the submit fires, or toValue() would send nothing.
    expect(indexAtSubmit, 1);
    final value = callback.toValue()!;
    expect(value.type, 'ConfirmationCallback');
    expect(value.value, 1);
  });

  testWidgets('buttons are disabled while a submit is in flight', (
    tester,
  ) async {
    final callback = _callback();
    var submitted = 0;

    await _pump(
      tester,
      ConfirmationCallbackView(
        callback: callback,
        enabled: false,
        onSelected: () => submitted++,
      ),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump();

    expect(submitted, 0);
    expect(callback.selectedIndex, isNull);
  });
}
