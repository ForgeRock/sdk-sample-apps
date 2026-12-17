/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/idp_callback_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../../support/idp_test_support.dart';

/// A sign-in that reports [results] in order (the last one repeats) and counts its calls.
class _SignIn {
  _SignIn(this.results);

  final List<IdpSignInResult> results;
  int calls = 0;
  Completer<IdpSignInResult>? pending;

  /// When set, every call fails with this instead of reporting a result.
  Object? throwing;

  Future<IdpSignInResult> call() {
    final result = results[(calls++).clamp(0, results.length - 1)];
    final error = throwing;
    if (error != null) return Future.error(error);
    return pending?.future ?? Future.value(result);
  }
}

Future<void> _pump(
  WidgetTester tester,
  _SignIn signIn, {
  VoidCallback? onChooseAnother,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: IdpCallbackView(
          callback: idpCallback(FakeIdpHostApi()),
          signIn: signIn.call,
          onChooseAnother: onChooseAnother ?? () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

final _tryAgain = find.widgetWithText(ElevatedButton, 'Try again');
final _chooseAnother = find.widgetWithText(
  OutlinedButton,
  'Choose another provider',
);

void main() {
  testWidgets('signs in once as soon as it appears and shows progress', (
    tester,
  ) async {
    final signIn = _SignIn([IdpSignInResult.signedIn])
      ..pending = Completer<IdpSignInResult>();

    await _pump(tester, signIn);

    expect(signIn.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Signing in with google-ios...'), findsOneWidget);
    expect(_tryAgain, findsNothing);
  });

  testWidgets('does not sign in again when it rebuilds', (tester) async {
    final signIn = _SignIn([IdpSignInResult.signedIn])
      ..pending = Completer<IdpSignInResult>();
    await _pump(tester, signIn);
    expect(signIn.calls, 1);

    // Pump the same view again, as a parent rebuild would: Flutter keeps the same State and hands
    // it the new widget, so a sign-in started anywhere but initState would run a second time.
    await _pump(tester, signIn);
    await _pump(tester, signIn);

    expect(signIn.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('finishing after the view has gone does nothing', (tester) async {
    final signIn = _SignIn([IdpSignInResult.cancelled])
      ..pending = Completer<IdpSignInResult>();
    await _pump(tester, signIn);

    // The journey moved on while the provider's sign-in was still on screen, so the view is gone.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    signIn.pending!.complete(IdpSignInResult.cancelled);
    await tester.pump();

    // A setState on the disposed view would be reported as an error.
    expect(tester.takeException(), isNull);
    expect(signIn.calls, 1);
  });

  testWidgets('a cancel offers to try again or to choose another provider', (
    tester,
  ) async {
    await _pump(tester, _SignIn([IdpSignInResult.cancelled]));

    expect(find.text('Sign-in was cancelled.'), findsOneWidget);
    expect(_tryAgain, findsOneWidget);
    expect(_chooseAnother, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a failure offers the same two ways out', (tester) async {
    await _pump(tester, _SignIn([IdpSignInResult.failed]));

    expect(find.text('Sign-in did not complete.'), findsOneWidget);
    expect(_tryAgain, findsOneWidget);
    expect(_chooseAnother, findsOneWidget);
  });

  testWidgets(
    'an unexpected error from the sign-in ends the spinner and is reported',
    (tester) async {
      final signIn = _SignIn([IdpSignInResult.signedIn])
        ..throwing = StateError('boom');

      await _pump(tester, signIn);

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Sign-in did not complete.'), findsOneWidget);
      expect(_tryAgain, findsOneWidget);
      expect(_chooseAnother, findsOneWidget);
      // Reported to Flutter's error handler, not swallowed.
      expect(tester.takeException(), isA<StateError>());
    },
  );

  testWidgets('Try again works after an unexpected error', (tester) async {
    final signIn = _SignIn([IdpSignInResult.signedIn])
      ..throwing = StateError('boom');
    await _pump(tester, signIn);
    expect(tester.takeException(), isA<StateError>());
    signIn.throwing = null;

    await tester.tap(_tryAgain);
    await tester.pump();

    expect(signIn.calls, 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('a sign-in that could not run does not leave the user stuck', (
    tester,
  ) async {
    await _pump(tester, _SignIn([IdpSignInResult.ignored]));

    expect(_tryAgain, findsOneWidget);
  });

  testWidgets('Try again signs in once more', (tester) async {
    final signIn = _SignIn([
      IdpSignInResult.cancelled,
      IdpSignInResult.cancelled,
    ]);
    await _pump(tester, signIn);

    await tester.tap(_tryAgain);
    await tester.pump();

    expect(signIn.calls, 2);
  });

  testWidgets(
    'Try again shows progress again while the new attempt is on screen',
    (tester) async {
      final signIn = _SignIn([IdpSignInResult.cancelled]);
      await _pump(tester, signIn);
      signIn.pending = Completer<IdpSignInResult>();

      await tester.tap(_tryAgain);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_tryAgain, findsNothing);
    },
  );

  testWidgets('a successful retry after a cancel stops offering the choice', (
    tester,
  ) async {
    final signIn = _SignIn([
      IdpSignInResult.cancelled,
      IdpSignInResult.signedIn,
    ]);
    await _pump(tester, signIn);

    await tester.tap(_tryAgain);
    await tester.pump();

    expect(_tryAgain, findsNothing);
    expect(find.text('Sign-in was cancelled.'), findsNothing);
  });

  testWidgets('Choose another provider calls back without signing in again', (
    tester,
  ) async {
    var chosen = 0;
    final signIn = _SignIn([IdpSignInResult.cancelled]);
    await _pump(tester, signIn, onChooseAnother: () => chosen++);

    await tester.tap(_chooseAnother);

    expect(chosen, 1);
    expect(signIn.calls, 1);
  });
}
