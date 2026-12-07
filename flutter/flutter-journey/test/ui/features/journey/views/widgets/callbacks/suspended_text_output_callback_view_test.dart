/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/suspended_text_output_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';

void main() {
  testWidgets('renders the message and a hint, with no actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SuspendedTextOutputCallbackView(
            callback: SuspendedTextOutputCallback(
              type: 'SuspendedTextOutputCallback',
              index: 0,
              message: 'We emailed you a link.',
            ),
          ),
        ),
      ),
    );

    expect(find.text('We emailed you a link.'), findsOneWidget);
    expect(
      find.text('Open the link in the email to continue.'),
      findsOneWidget,
    );
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });
}
