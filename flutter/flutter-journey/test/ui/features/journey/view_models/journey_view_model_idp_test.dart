/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
import 'package:ping_journey/ping_journey.dart';

import '../../../../support/idp_test_support.dart';

void main() {
  late FakeIdpHostApi host;

  setUp(() => host = FakeIdpHostApi());

  /// A view model that has started a journey whose first node is [node].
  Future<(JourneyViewModel, FakeIdpRepository)> started(
    ContinueNode node, {
    String? redirectUri,
  }) async {
    final repository = FakeIdpRepository([node]);
    final viewModel = JourneyViewModel(
      repository: repository,
      idpRedirectUri: redirectUri,
    );
    await viewModel.startJourney('SocialLogin');
    return (viewModel, repository);
  }

  group('selectIdp', () {
    test(
      'records the provider on the callback, then submits the node',
      () async {
        final chooser = selectIdpCallback(host);
        final node = idpNode([chooser]);
        final (viewModel, repository) = await started(node);

        final ran = await viewModel.selectIdp(chooser, chooser.providers.first);

        expect(ran, isTrue);
        expect(host.selected, ['google-ios']);
        expect(repository.submitted, [node]);
        expect(viewModel.error, isNull);
      },
    );

    test(
      'a failure to record the provider is reported and nothing is submitted',
      () async {
        host.selectError = PlatformException(
          code: ExternalIdpErrorCodes.callbackNotFound,
          message: 'no longer active',
          details: 'state',
        );
        final chooser = selectIdpCallback(host);
        final (viewModel, repository) = await started(idpNode([chooser]));

        await viewModel.selectIdp(chooser, chooser.providers.first);

        expect(
          viewModel.error,
          contains(ExternalIdpErrorCodes.callbackNotFound),
        );
        expect(repository.submitted, isEmpty);
      },
    );

    test('is ignored when there is no node to continue', () async {
      final viewModel = JourneyViewModel(repository: FakeIdpRepository([]));
      final chooser = selectIdpCallback(host);

      expect(
        await viewModel.selectIdp(chooser, chooser.providers.first),
        isFalse,
      );
      expect(host.selected, isEmpty);
    });
  });

  group('next on a node that offers a provider choice', () {
    test(
      'takes the local path: selects localAuthentication, then submits',
      () async {
        final node = idpNode([selectIdpCallback(host)]);
        final (viewModel, repository) = await started(node);

        await viewModel.next();

        expect(host.selected, [IdpProvider.localAuthentication]);
        expect(repository.submitted, [node]);
      },
    );

    test(
      'does not select local authentication when the journey does not offer it',
      () async {
        final node = idpNode([
          selectIdpCallback(host, providers: socialProviders(withLocal: false)),
        ]);
        final (viewModel, repository) = await started(node);

        await viewModel.next();

        expect(host.selected, isEmpty);
        expect(repository.submitted, [node]);
      },
    );

    test('leaves a node with no provider choice alone', () async {
      final node = idpNode([
        NameCallback(type: 'NameCallback', index: 0, prompt: 'User Name'),
      ]);
      final (viewModel, repository) = await started(node);

      await viewModel.next();

      expect(host.selected, isEmpty);
      expect(repository.submitted, [node]);
    });
  });

  group('signInWithIdp', () {
    test('signs in, then submits the node and reports signedIn', () async {
      final signIn = idpCallback(host);
      final node = idpNode([signIn]);
      final (viewModel, repository) = await started(node);

      final result = await viewModel.signInWithIdp(signIn);

      expect(result, IdpSignInResult.signedIn);
      expect(host.authorizeCalls, 1);
      expect(repository.submitted, [node]);
      expect(viewModel.error, isNull);
    });

    test(
      'passes the app return URI through for the browser-based Apple flow',
      () async {
        final signIn = idpCallback(host, provider: 'apple-android');
        final (viewModel, _) = await started(
          idpNode([signIn]),
          redirectUri: 'com.example.app://callback',
        );

        await viewModel.signInWithIdp(signIn);

        expect(host.redirectUris, ['com.example.app://callback']);
      },
    );

    test(
      'a cancel is not an error: nothing is submitted and the node stays',
      () async {
        host.authorizeOutcomes.add(cancelledSignIn());
        final signIn = idpCallback(host);
        final node = idpNode([signIn]);
        final (viewModel, repository) = await started(node);

        final result = await viewModel.signInWithIdp(signIn);

        expect(result, IdpSignInResult.cancelled);
        expect(viewModel.error, isNull);
        expect(viewModel.loading, isFalse);
        expect(viewModel.node, same(node));
        expect(repository.submitted, isEmpty);
      },
    );

    test('a failed sign-in sets the error and submits nothing', () async {
      host.authorizeOutcomes.add(failedSignIn());
      final signIn = idpCallback(host);
      final node = idpNode([signIn]);
      final (viewModel, repository) = await started(node);

      final result = await viewModel.signInWithIdp(signIn);

      expect(result, IdpSignInResult.failed);
      expect(viewModel.error, contains(ExternalIdpErrorCodes.authorizeError));
      expect(viewModel.node, same(node));
      expect(repository.submitted, isEmpty);
    });

    test(
      'an Exception that is not a PingException is a failed sign-in, not a hang',
      () async {
        // Not a PlatformException, so the bridge does not convert it to a PingException: a reply
        // the platform channel could not decode, say.
        host.authorizeOutcomes.add(const FormatException('unreadable reply'));
        final signIn = idpCallback(host);
        final node = idpNode([signIn]);
        final (viewModel, repository) = await started(node);

        final result = await viewModel.signInWithIdp(signIn);

        expect(result, IdpSignInResult.failed);
        expect(viewModel.error, contains(ExternalIdpErrorCodes.authorizeError));
        expect(viewModel.error, contains('unreadable reply'));
        expect(viewModel.loading, isFalse);
        expect(viewModel.node, same(node));
        expect(repository.submitted, isEmpty);
      },
    );

    test(
      'an Error is not turned into a failure message, and clears loading',
      () async {
        // A bug, not a failed sign-in: it propagates so the view can report it. The view model must
        // still leave its in-flight state, or nothing after it could run.
        host.authorizeOutcomes.add(StateError('a bug'));
        final signIn = idpCallback(host);
        final node = idpNode([signIn]);
        final (viewModel, repository) = await started(node);

        await expectLater(viewModel.signInWithIdp(signIn), throwsStateError);

        expect(viewModel.loading, isFalse);
        expect(viewModel.error, isNull);
        expect(viewModel.node, same(node));
        expect(repository.submitted, isEmpty);
      },
    );

    test('can be tried again after a cancel', () async {
      host.authorizeOutcomes.add(cancelledSignIn());
      final signIn = idpCallback(host);
      final node = idpNode([signIn]);
      final (viewModel, repository) = await started(node);

      final first = await viewModel.signInWithIdp(signIn);
      final second = await viewModel.signInWithIdp(signIn);

      expect(first, IdpSignInResult.cancelled);
      expect(second, IdpSignInResult.signedIn);
      expect(repository.submitted, [node]);
    });

    test('a retry after a failure clears the earlier error', () async {
      host.authorizeOutcomes.add(failedSignIn());
      final signIn = idpCallback(host);
      final (viewModel, _) = await started(idpNode([signIn]));

      await viewModel.signInWithIdp(signIn);
      expect(viewModel.error, isNotNull);
      await viewModel.signInWithIdp(signIn);

      expect(viewModel.error, isNull);
    });

    test('is ignored when there is no node to continue', () async {
      final viewModel = JourneyViewModel(repository: FakeIdpRepository([]));

      expect(
        await viewModel.signInWithIdp(idpCallback(host)),
        IdpSignInResult.ignored,
      );
      expect(host.authorizeCalls, 0);
    });

    test('is ignored while another request is in flight', () async {
      final signIn = idpCallback(host);
      final (viewModel, _) = await started(idpNode([signIn]));
      host.gate = Completer<void>();
      final first = viewModel.signInWithIdp(signIn);

      expect(await viewModel.signInWithIdp(signIn), IdpSignInResult.ignored);
      expect(host.authorizeCalls, 1);

      host.gate!.complete();
      expect(await first, IdpSignInResult.signedIn);
    });
  });

  group('restart', () {
    test('starts the last journey over', () async {
      final chooser = idpNode([selectIdpCallback(host)]);
      final (viewModel, repository) = await started(chooser);

      expect(await viewModel.restart(), isTrue);

      expect(repository.started, ['SocialLogin', 'SocialLogin']);
    });

    test('has nothing to restart before a journey was started', () async {
      final repository = FakeIdpRepository([]);
      final viewModel = JourneyViewModel(repository: repository);

      expect(await viewModel.restart(), isFalse);
      expect(repository.started, isEmpty);
    });

    test('restarts the most recently started journey', () async {
      final repository = FakeIdpRepository([idpNode([])]);
      final viewModel = JourneyViewModel(repository: repository);
      await viewModel.startJourney('First');
      await viewModel.startJourney('Second');

      await viewModel.restart();

      expect(repository.started, ['First', 'Second', 'Second']);
    });

    test(
      'a start that is ignored does not change what restart starts over',
      () async {
        final repository = FakeIdpRepository([idpNode([])])
          ..holdStart = Completer<void>();
        final viewModel = JourneyViewModel(repository: repository);
        final first = viewModel.startJourney('A'); // still in flight

        final ignored = await viewModel.startJourney('B');
        repository.holdStart!.complete();
        expect(await first, isTrue);
        repository.holdStart = null;
        await viewModel.restart();

        expect(ignored, isFalse);
        // 'B' was never started, so it is not what restart starts over.
        expect(repository.started, ['A', 'A']);
      },
    );

    test('a start that failed is still what restart starts over', () async {
      final repository = FakeIdpRepository([idpNode([])])
        ..startError = const PingException(
          'JOURNEY_START_ERROR',
          'network',
          'down',
        );
      final viewModel = JourneyViewModel(repository: repository);
      expect(
        await viewModel.startJourney('Flaky'),
        isTrue,
      ); // it ran, and failed
      expect(viewModel.error, isNotNull);

      repository.startError = null;
      await viewModel.restart();

      // The failed start was accepted, so a restart is how the user tries that journey again.
      expect(repository.started, ['Flaky', 'Flaky']);
      expect(viewModel.error, isNull);
    });
  });
}
