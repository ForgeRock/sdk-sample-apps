/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_journey/data/journey_repository.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/journey_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:provider/provider.dart';

/// Records every [next] call and answers with [nextNode]; a [Completer] can hold the answer back
/// to model a submit that is still in flight.
class _RecordingRepository extends JourneyRepository {
  _RecordingRepository(this.firstNode, {JourneyNode? nextNode})
    : nextNode = nextNode ?? SuccessNode();

  final JourneyNode firstNode;
  final JourneyNode nextNode;
  final submitted = <ContinueNode>[];
  Completer<void>? gate;

  /// How many upcoming [next] calls throw instead of answering.
  int failNext = 0;

  @override
  Future<JourneyNode> startJourney(String journeyName) async => firstNode;

  @override
  Future<JourneyNode> next(ContinueNode node) async {
    submitted.add(node);
    await gate?.future;
    if (failNext > 0) {
      failNext--;
      throw const PingException('NETWORK', 'network', 'offline');
    }
    return nextNode;
  }
}

ConfirmationCallback _confirmation() => ConfirmationCallback(
  type: 'ConfirmationCallback',
  index: 0,
  prompt: 'Proceed?',
  options: const ['Yes', 'No'],
);

PollingWaitCallback _polling({
  Duration waitTime = const Duration(seconds: 3),
}) => PollingWaitCallback(
  type: 'PollingWaitCallback',
  index: 0,
  message: 'Waiting for approval',
  waitTime: waitTime,
);

SuspendedTextOutputCallback _suspended() => SuspendedTextOutputCallback(
  type: 'SuspendedTextOutputCallback',
  index: 0,
  message: 'We emailed you a link.',
);

Future<(JourneyViewModel, _RecordingRepository)> _pump(
  WidgetTester tester,
  ContinueNode node, {
  JourneyNode? nextNode,
}) async {
  final repository = _RecordingRepository(node, nextNode: nextNode);
  final viewModel = JourneyViewModel(repository: repository);
  await viewModel.startJourney('Login');
  await tester.pumpWidget(
    ChangeNotifierProvider<JourneyViewModel>.value(
      value: viewModel,
      child: MaterialApp(
        home: JourneyView(onSuccess: () {}, onRestart: () {}),
      ),
    ),
  );
  await tester.pump();
  return (viewModel, repository);
}

ContinueNode _node(List<Callback> callbacks) =>
    ContinueNode(journeyId: 'journey-1', callbacks: callbacks);

final _nextButton = find.widgetWithText(ElevatedButton, 'Next');

void main() {
  group('shared Next button', () {
    testWidgets('is offered for an ordinary node (control)', (tester) async {
      await _pump(
        tester,
        _node([
          NameCallback(type: 'NameCallback', index: 0, prompt: 'User Name'),
        ]),
      );

      expect(_nextButton, findsOneWidget);
    });

    testWidgets('is suppressed for ConfirmationCallback', (tester) async {
      await _pump(tester, _node([_confirmation()]));

      expect(_nextButton, findsNothing);
    });

    testWidgets('is suppressed for SuspendedTextOutputCallback', (
      tester,
    ) async {
      await _pump(tester, _node([_suspended()]));

      expect(_nextButton, findsNothing);
      expect(find.text('We emailed you a link.'), findsOneWidget);
    });

    testWidgets('is suppressed for PollingWaitCallback', (tester) async {
      await _pump(tester, _node([_polling()]));

      expect(_nextButton, findsNothing);
      expect(find.text('Waiting for approval'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays suppressed when mixed with an input callback', (
      tester,
    ) async {
      await _pump(
        tester,
        _node([
          NameCallback(type: 'NameCallback', index: 0, prompt: 'User Name'),
          _confirmation(),
        ]),
      );

      expect(_nextButton, findsNothing);
    });
  });

  group('ConfirmationCallback', () {
    testWidgets('submits the chosen option with no Next tap', (tester) async {
      final callback = _confirmation();
      final (viewModel, repository) = await _pump(tester, _node([callback]));

      await tester.tap(find.widgetWithText(FilledButton, 'No'));
      await tester.pumpAndSettle();

      expect(repository.submitted, hasLength(1));
      final submitted =
          repository.submitted.single.callbacks.single as ConfirmationCallback;
      expect(submitted.toValue()!.value, 1);
      expect(viewModel.node, isA<SuccessNode>());
    });

    testWidgets('a second tap while the first is in flight is ignored', (
      tester,
    ) async {
      final (_, repository) = await _pump(tester, _node([_confirmation()]));
      repository.gate = Completer<void>();

      await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'No'));
      await tester.pump();

      expect(repository.submitted, hasLength(1));

      repository.gate!.complete();
      await tester.pumpAndSettle();
    });
  });

  group('PollingWaitCallback', () {
    testWidgets('auto-advances after the server-specified interval', (
      tester,
    ) async {
      final (viewModel, repository) = await _pump(tester, _node([_polling()]));

      await tester.pump(const Duration(seconds: 2));
      expect(repository.submitted, isEmpty);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(repository.submitted, hasLength(1));
      expect(viewModel.node, isA<SuccessNode>());
    });

    testWidgets('keeps polling when the server returns another wait node', (
      tester,
    ) async {
      final (viewModel, repository) = await _pump(
        tester,
        _node([_polling(waitTime: const Duration(seconds: 1))]),
        nextNode: _node([_polling(waitTime: const Duration(seconds: 1))]),
      );

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(repository.submitted, hasLength(2));
      expect(viewModel.node, isA<ContinueNode>());

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keeps polling after a failed request', (tester) async {
      final (viewModel, repository) = await _pump(
        tester,
        _node([_polling(waitTime: const Duration(seconds: 1))]),
      );
      repository.failNext = 1;

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(repository.submitted, hasLength(1));
      expect(viewModel.error, contains('offline'));
      expect(viewModel.node, isA<ContinueNode>());

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(repository.submitted, hasLength(2));
      expect(viewModel.node, isA<SuccessNode>());
    });
  });
}
