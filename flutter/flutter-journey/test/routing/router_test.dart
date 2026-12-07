/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_journey/data/journey_repository.dart';
import 'package:flutter_journey/routing/router.dart';
import 'package:flutter_journey/ui/features/config/view_models/journey_name_view_model.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:provider/provider.dart';

class _StubJourneyRepository extends JourneyRepository {
  _StubJourneyRepository({this.resumeResult, this.resumeError});

  final JourneyNode? resumeResult;
  final PingException? resumeError;
  final resumedUris = <String>[];

  @override
  Future<JourneyNode> resume(String uri) async {
    resumedUris.add(uri);
    final error = resumeError;
    if (error != null) throw error;
    return resumeResult!;
  }

  @override
  Future<void> dispose() async {}
}

/// Hands [link] to the router the way the engine does for an inbound deep link.
Future<void> _deliverLink(WidgetTester tester, String link) async {
  final message = const JSONMethodCodec().encodeMethodCall(
    MethodCall('pushRouteInformation', {'location': link}),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<_StubJourneyRepository> _pumpApp(
  WidgetTester tester, {
  JourneyNode? resumeResult,
  PingException? resumeError,
}) async {
  final repository = _StubJourneyRepository(
    resumeResult: resumeResult,
    resumeError: resumeError,
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => JourneyViewModel(repository: repository),
        ),
        ChangeNotifierProvider(create: (_) => JourneyNameViewModel()),
      ],
      child: MaterialApp.router(
        routerConfig: buildRouter(initialLocation: '/journey-name'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

void main() {
  testWidgets(
    'a custom-scheme resume link routes into the journey and renders the resumed node',
    (tester) async {
      final repository = await _pumpApp(
        tester,
        resumeResult: ContinueNode(
          journeyId: 'journey-1',
          callbacks: [
            NameCallback(type: 'NameCallback', index: 0, prompt: 'User Name'),
          ],
        ),
      );

      await _deliverLink(
        tester,
        'com.pingidentity.flutter.journey://resume?suspendedId=abc123',
      );

      expect(repository.resumedUris, hasLength(1));
      expect(repository.resumedUris.single, contains('suspendedId=abc123'));
      expect(find.widgetWithText(TextField, 'User Name'), findsOneWidget);
    },
  );

  testWidgets(
    'a stale link surfaces the typed PingException with a Start Over button',
    (tester) async {
      await _pumpApp(
        tester,
        resumeError: const PingException(
          'JOURNEY_RESUME_ERROR',
          'exchange',
          'Suspended authentication ID is invalid',
        ),
      );

      await _deliverLink(
        tester,
        'com.pingidentity.flutter.journey://resume?suspendedId=old',
      );

      expect(
        find.text(
          'PingException(code: JOURNEY_RESUME_ERROR, type: exchange, '
          'message: Suspended authentication ID is invalid)',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(ElevatedButton, 'Start Over'), findsOneWidget);
    },
  );

  testWidgets(
    'a malformed link (no suspendedId) reaches the bridge and shows its error, not a crash',
    (tester) async {
      final repository = await _pumpApp(
        tester,
        resumeError: const PingException(
          'JOURNEY_RESUME_ERROR',
          'argument',
          'Resume URI is missing the suspendedId parameter',
        ),
      );

      await _deliverLink(tester, 'com.pingidentity.flutter.journey://resume');

      expect(repository.resumedUris, hasLength(1));
      expect(find.textContaining('type: argument'), findsOneWidget);
    },
  );

  testWidgets(
    'a second link arriving while the resume screen is up resumes again',
    (tester) async {
      final repository = await _pumpApp(
        tester,
        resumeError: const PingException(
          'JOURNEY_RESUME_ERROR',
          'exchange',
          'Suspended authentication ID is invalid',
        ),
      );

      await _deliverLink(
        tester,
        'com.pingidentity.flutter.journey://resume?suspendedId=first',
      );
      await _deliverLink(
        tester,
        'com.pingidentity.flutter.journey://resume?suspendedId=second',
      );

      expect(repository.resumedUris, hasLength(2));
      expect(repository.resumedUris.last, contains('suspendedId=second'));
    },
  );
}
