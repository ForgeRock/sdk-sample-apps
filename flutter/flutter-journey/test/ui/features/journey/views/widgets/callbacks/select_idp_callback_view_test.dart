/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/select_idp_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_external_idp/ping_external_idp.dart';

import '../../../../../../support/idp_test_support.dart';

Future<void> _pump(
  WidgetTester tester,
  SelectIdpCallback callback, {
  required void Function(IdpProvider) onSelected,
  bool enabled = true,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SelectIdpCallbackView(
        callback: callback,
        onSelected: onSelected,
        enabled: enabled,
      ),
    ),
  ),
);

void main() {
  late FakeIdpHostApi host;

  setUp(() => host = FakeIdpHostApi());

  testWidgets(
    'shows one button per social provider, labelled with its display name',
    (tester) async {
      await _pump(tester, selectIdpCallback(host), onSelected: (_) {});

      expect(find.widgetWithText(OutlinedButton, 'Google'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Facebook'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Apple'), findsOneWidget);
    },
  );

  testWidgets('does not turn the local path into a button', (tester) async {
    await _pump(tester, selectIdpCallback(host), onSelected: (_) {});

    expect(find.text('localAuthentication'), findsNothing);
    expect(find.byType(OutlinedButton), findsNWidgets(3));
  });

  testWidgets(
    'says "Or continue with" when the journey also offers its own form',
    (tester) async {
      await _pump(tester, selectIdpCallback(host), onSelected: (_) {});

      expect(find.text('Or continue with'), findsOneWidget);
    },
  );

  testWidgets('says "Sign in with" when social providers are the only way in', (
    tester,
  ) async {
    final callback = selectIdpCallback(
      host,
      providers: socialProviders(withLocal: false),
    );

    await _pump(tester, callback, onSelected: (_) {});

    expect(find.text('Sign in with'), findsOneWidget);
    expect(find.text('Or continue with'), findsNothing);
  });

  testWidgets(
    'falls back to the provider name when the server sends no display name',
    (tester) async {
      final callback = selectIdpCallback(
        host,
        providers: [
          <String?, Object?>{'provider': 'line-ios'},
        ],
      );

      await _pump(tester, callback, onSelected: (_) {});

      expect(find.widgetWithText(OutlinedButton, 'line-ios'), findsOneWidget);
    },
  );

  testWidgets('tapping a provider reports that provider', (tester) async {
    final picked = <String>[];
    await _pump(
      tester,
      selectIdpCallback(host),
      onSelected: (provider) => picked.add(provider.provider),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Facebook'));

    expect(picked, ['facebook-ios']);
  });

  testWidgets('is disabled while a request is in flight', (tester) async {
    final picked = <String>[];
    await _pump(
      tester,
      selectIdpCallback(host),
      onSelected: (provider) => picked.add(provider.provider),
      enabled: false,
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Google'));

    expect(picked, isEmpty);
  });

  testWidgets('renders nothing when only the local path is offered', (
    tester,
  ) async {
    final callback = selectIdpCallback(
      host,
      providers: [
        <String?, Object?>{'provider': 'localAuthentication'},
      ],
    );

    await _pump(tester, callback, onSelected: (_) {});

    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.text('Or continue with'), findsNothing);
  });
}
