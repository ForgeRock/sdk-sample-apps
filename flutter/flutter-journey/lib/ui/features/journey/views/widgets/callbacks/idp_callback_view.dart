/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ping_external_idp/ping_external_idp.dart';

import 'package:flutter_journey/ui/core/widgets/primary_button.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';

/// Renders an [IdpCallback] as an automatic "Signing in with …" step.
///
/// There is nothing for the user to fill in: when the view appears it runs [signIn] — the journey
/// view model's sign-in-and-advance action — once and shows a progress indicator while the
/// provider's own sign-in is on screen. If the user cancels, or the sign-in fails, the journey is
/// still waiting on this node, so the view offers to try again or to start over and pick another
/// provider. A failure's message is shown by the journey view's error banner.
///
/// Analog of the native samples' `IdPCallback` composable and `IdpCallbackView`, which also start
/// the sign-in on appearance.
class IdpCallbackView extends StatefulWidget {
  /// Creates the sign-in step for [callback].
  const IdpCallbackView({
    super.key,
    required this.callback,
    required this.signIn,
    required this.onChooseAnother,
  });

  /// The callback whose provider the user is signing in with.
  final IdpCallback callback;

  /// Runs the provider's sign-in and advances the journey. Called once when the view appears, and
  /// again for each "Try again".
  final Future<IdpSignInResult> Function() signIn;

  /// Starts the journey over so the user can pick a different provider.
  final VoidCallback onChooseAnother;

  @override
  State<IdpCallbackView> createState() => _IdpCallbackViewState();
}

enum _Phase { signingIn, cancelled, failed }

class _IdpCallbackViewState extends State<IdpCallbackView> {
  _Phase _phase = _Phase.signingIn;

  @override
  void initState() {
    super.initState();
    // Start after the first frame, not here: signing in updates the journey view model, which
    // notifies the widgets above this one, and that is not allowed while a frame is being built.
    // Fire-and-forget: the sign-in's progress is this view's spinner, and its outcome — success
    // advances the journey and replaces this view — is rendered elsewhere.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run());
    });
  }

  Future<void> _run() async {
    IdpSignInResult result;
    try {
      result = await widget.signIn();
    } catch (error, stackTrace) {
      // The view model turns a failed sign-in into a result, so this is something it did not expect.
      // The sign-in started by itself, so show the way out instead of a spinner that never ends, and
      // still report the error rather than swallow it.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'flutter_journey',
          context: ErrorDescription(
            'while signing in with an identity provider',
          ),
        ),
      );
      result = IdpSignInResult.failed;
    }
    // A signed-in user has moved the journey on, which replaces this view.
    if (!mounted) return;
    setState(() {
      _phase = switch (result) {
        IdpSignInResult.cancelled => _Phase.cancelled,
        IdpSignInResult.signedIn => _Phase.signingIn,
        IdpSignInResult.failed || IdpSignInResult.ignored => _Phase.failed,
      };
    });
  }

  void _tryAgain() {
    setState(() => _phase = _Phase.signingIn);
    unawaited(_run());
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.signingIn) {
      return Center(
        child: Column(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              'Signing in with ${widget.callback.provider}...',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _phase == _Phase.cancelled
              ? 'Sign-in was cancelled.'
              : 'Sign-in did not complete.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        PrimaryButton(label: 'Try again', onPressed: _tryAgain),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: widget.onChooseAnother,
          child: const Text('Choose another provider'),
        ),
      ],
    );
  }
}
