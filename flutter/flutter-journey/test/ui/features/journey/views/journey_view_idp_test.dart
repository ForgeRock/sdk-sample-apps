/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/core/widgets/error_banner.dart';
import 'package:flutter_journey/ui/core/widgets/primary_button.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/journey_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:provider/provider.dart';

import '../../../../support/idp_test_support.dart';

/// Shows [JourneyView] over a journey whose first nodes are [nodes], with the host API faked.
Future<(JourneyViewModel, FakeIdpRepository)> _pump(
  WidgetTester tester,
  List<JourneyNode> nodes, {
  JourneyNode? nextNode,
  VoidCallback? onRestart,
}) async {
  final repository = FakeIdpRepository(nodes, nextNode: nextNode);
  final viewModel = JourneyViewModel(repository: repository);
  await viewModel.startJourney('SocialLogin');
  await tester.pumpWidget(
    ChangeNotifierProvider<JourneyViewModel>.value(
      value: viewModel,
      child: MaterialApp(
        home: JourneyView(onSuccess: () {}, onRestart: onRestart ?? () {}),
      ),
    ),
  );
  await tester.pump();
  return (viewModel, repository);
}

/// The first page of the `SocialLogin` journey: username, password and the provider choice.
ContinueNode _chooser(FakeIdpHostApi host) => idpNode([
  NameCallback(type: 'NameCallback', index: 0, prompt: 'User Name'),
  PasswordCallback(type: 'PasswordCallback', index: 0, prompt: 'Password'),
  selectIdpCallback(host),
]);

final _next = find.widgetWithText(ElevatedButton, 'Next');

/// Whether any rendered `PrimaryButton` is labelled 'Next', whatever its loading state: while a
/// request is in flight, `PrimaryButton` shows a spinner instead of its label text, so a
/// `widgetWithText` lookup would pass even if the button were offered.
bool _offersNext(WidgetTester tester) => tester
    .widgetList<PrimaryButton>(find.byType(PrimaryButton))
    .any((button) => button.label == 'Next');

void main() {
  late FakeIdpHostApi host;

  setUp(() => host = FakeIdpHostApi());

  group('the provider choice', () {
    testWidgets('shows the login form and the providers together', (
      tester,
    ) async {
      await _pump(tester, [_chooser(host)]);

      expect(find.text('User Name'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Google'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Facebook'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Apple'), findsOneWidget);
    });

    testWidgets(
      'keeps the Next button: it is how the user logs in with a password',
      (tester) async {
        await _pump(tester, [_chooser(host)]);

        expect(_next, findsOneWidget);
      },
    );

    testWidgets('Next takes the local path, then submits', (tester) async {
      final (_, repository) = await _pump(tester, [_chooser(host)]);

      await tester.tap(_next);
      await tester.pumpAndSettle();

      expect(host.selected, [IdpProvider.localAuthentication]);
      expect(repository.submitted, hasLength(1));
    });

    testWidgets('tapping a provider selects it and submits, with no Next tap', (
      tester,
    ) async {
      final (_, repository) = await _pump(tester, [_chooser(host)]);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Apple'));
      await tester.pumpAndSettle();

      expect(host.selected, ['apple-ios']);
      expect(repository.submitted, hasLength(1));
    });

    testWidgets('hides Next when the choice offers no local sign-in', (
      tester,
    ) async {
      final socialOnly = idpNode([
        selectIdpCallback(host, providers: socialProviders(withLocal: false)),
      ]);

      await _pump(tester, [socialOnly]);

      expect(find.widgetWithText(OutlinedButton, 'Google'), findsOneWidget);
      expect(_next, findsNothing);
    });

    testWidgets('keeps Next when the choice lists no providers at all', (
      tester,
    ) async {
      final empty = idpNode([
        selectIdpCallback(host, providers: const <Map<String?, Object?>>[]),
      ]);

      await _pump(tester, [empty]);

      expect(_next, findsOneWidget);
    });
  });

  group('the provider sign-in', () {
    ContinueNode signInNode() => idpNode([idpCallback(host)]);

    testWidgets('offers no Next button before, during and after a cancelled sign-in', (
      tester,
    ) async {
      host.authorizeOutcomes.add(cancelledSignIn());
      host.gate = Completer<void>();
      await _pump(tester, [signInNode()]);

      expect(host.authorizeCalls, 1);
      // Not find.widgetWithText: while a request is loading, PrimaryButton shows a spinner in
      // place of its label, so a text lookup would pass even if the button were offered.
      expect(_offersNext(tester), isFalse);

      host.gate!.complete();
      await tester.pumpAndSettle();
      // Settled on the cancel screen: loading is false, so any offered Next would carry its
      // label again — this is the state where a regression in _showNext would show up.
      expect(find.text('Sign-in was cancelled.'), findsOneWidget);
      expect(_offersNext(tester), isFalse);
    });

    testWidgets(
      'signs in as soon as the node appears, then advances the journey',
      (tester) async {
        final (_, repository) = await _pump(tester, [signInNode()]);
        await tester.pumpAndSettle();

        expect(host.authorizeCalls, 1);
        expect(repository.submitted, hasLength(1));
      },
    );

    testWidgets('a cancel returns to a choice, not a dead end', (tester) async {
      host.authorizeOutcomes.add(cancelledSignIn());
      final (viewModel, repository) = await _pump(tester, [signInNode()]);
      await tester.pumpAndSettle();

      expect(find.text('Sign-in was cancelled.'), findsOneWidget);
      expect(find.byType(ErrorBanner), findsNothing);
      expect(viewModel.error, isNull);
      expect(repository.submitted, isEmpty);
    });

    testWidgets('a failure shows the error and the same two ways out', (
      tester,
    ) async {
      host.authorizeOutcomes.add(failedSignIn());
      await _pump(tester, [signInNode()]);
      await tester.pumpAndSettle();

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(find.text('Sign-in did not complete.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets(
      'Choose another provider starts the journey over at the chooser',
      (tester) async {
        host.authorizeOutcomes.add(cancelledSignIn());
        final (_, repository) = await _pump(tester, [
          signInNode(),
          _chooser(host),
        ]);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Choose another provider'));
        await tester.pumpAndSettle();

        expect(repository.started, ['SocialLogin', 'SocialLogin']);
        expect(find.widgetWithText(OutlinedButton, 'Google'), findsOneWidget);
        expect(find.text('Sign-in was cancelled.'), findsNothing);
      },
    );

    testWidgets('a new provider can be signed in with after starting over', (
      tester,
    ) async {
      host.authorizeOutcomes.add(cancelledSignIn());
      final (_, repository) = await _pump(tester, [
        signInNode(),
        _chooser(host),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose another provider'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Google'));
      await tester.pumpAndSettle();

      expect(host.selected, ['google-ios']);
      expect(repository.submitted, hasLength(1));
    });

    testWidgets('Try again signs in once more on the same node', (
      tester,
    ) async {
      host.authorizeOutcomes.add(cancelledSignIn());
      final (_, repository) = await _pump(tester, [signInNode()]);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(host.authorizeCalls, 2);
      expect(repository.submitted, hasLength(1));
    });

    testWidgets('Choose another provider does nothing while a request is in '
        'flight', (tester) async {
      host.authorizeOutcomes.add(cancelledSignIn());
      var leftTheJourney = false;
      final (viewModel, repository) = await _pump(tester, [
        signInNode(),
        _chooser(host),
      ], onRestart: () => leftTheJourney = true);
      await tester.pumpAndSettle();
      repository.holdNext = Completer<void>();
      final pending = viewModel.next();
      await tester.pump();
      expect(viewModel.loading, isTrue);

      await tester.tap(find.text('Choose another provider'));
      await tester.pump();

      expect(leftTheJourney, isFalse);
      expect(repository.started, ['SocialLogin']);

      repository.holdNext!.complete();
      await pending;
      await tester.pumpAndSettle();
    });
  });
}
