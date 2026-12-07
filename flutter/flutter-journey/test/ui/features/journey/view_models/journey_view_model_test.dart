/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter_journey/data/journey_repository.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';

/// Logs each call in order; [gate] holds every answer back to model a request still in flight.
class _Repository extends JourneyRepository {
  final calls = <String>[];
  Completer<void>? gate;

  Future<JourneyNode> _answer(String call) async {
    calls.add(call);
    await gate?.future;
    return ContinueNode(journeyId: call, callbacks: const []);
  }

  @override
  Future<JourneyNode> startJourney(String journeyName) => _answer('start');

  @override
  Future<JourneyNode> next(ContinueNode node) => _answer('next');

  @override
  Future<JourneyNode> resume(String uri) => _answer('resume:$uri');
}

void main() {
  late _Repository repository;
  late JourneyViewModel viewModel;

  setUp(() {
    repository = _Repository();
    viewModel = JourneyViewModel(repository: repository);
  });

  test('a request that runs returns true', () async {
    expect(await viewModel.startJourney('Login'), isTrue);
    expect(await viewModel.next(), isTrue);
  });

  test('next with no node to continue is ignored and returns false', () async {
    expect(await viewModel.next(), isFalse);
    expect(repository.calls, isEmpty);
  });

  test('a request made while another is in flight returns false', () async {
    await viewModel.startJourney('Login');
    repository.gate = Completer<void>();

    final first = viewModel.next();
    expect(await viewModel.next(), isFalse);
    expect(await viewModel.startJourney('Login'), isFalse);
    expect(repository.calls, ['start', 'next']);

    repository.gate!.complete();
    expect(await first, isTrue);
  });

  test('resume waits for the request in flight, then runs', () async {
    await viewModel.startJourney('Login');
    repository.gate = Completer<void>();

    final next = viewModel.next();
    final resume = viewModel.resume('link');
    await pumpEventQueue();
    expect(repository.calls, ['start', 'next']);

    repository.gate!.complete();
    expect(await next, isTrue);
    expect(await resume, isTrue);
    expect(repository.calls, ['start', 'next', 'resume:link']);
    expect((viewModel.node as ContinueNode).journeyId, 'resume:link');
  });

  test('two resumes queued behind a request both run, in order', () async {
    await viewModel.startJourney('Login');
    repository.gate = Completer<void>();

    final next = viewModel.next();
    final first = viewModel.resume('one');
    final second = viewModel.resume('two');
    repository.gate!.complete();

    await Future.wait([next, first, second]);
    expect(repository.calls, ['start', 'next', 'resume:one', 'resume:two']);
  });
}
