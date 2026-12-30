/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:ping_device_profile/ping_device_profile.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:provider/provider.dart';

import 'package:flutter_journey/ui/core/widgets/error_banner.dart';
import 'package:flutter_journey/ui/core/widgets/primary_button.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/boolean_attribute_input_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/choice_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/confirmation_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/device_profile_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/idp_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/kba_create_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/name_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/number_attribute_input_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/password_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/polling_wait_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/select_idp_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/string_attribute_input_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/suspended_text_output_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/terms_and_conditions_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/text_input_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/text_output_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/validated_password_callback_view.dart';
import 'package:flutter_journey/ui/features/journey/views/widgets/callbacks/validated_username_callback_view.dart';

/// Dynamic renderer: dispatches on the sealed [JourneyNode], then on the sealed [Callback] type
/// to build one widget each. Analog of the native samples' `Journey`/`JourneyNodeView`.
class JourneyView extends StatefulWidget {
  const JourneyView({
    super.key,
    required this.onSuccess,
    required this.onRestart,
  });

  final VoidCallback onSuccess;

  /// The Journey ended in an [ErrorNode]/[FailureNode] with no further step to render — invoked
  /// by a "Try Again" button so the user isn't stuck on a dead-end screen.
  final VoidCallback onRestart;

  @override
  State<JourneyView> createState() => _JourneyViewState();
}

class _JourneyViewState extends State<JourneyView> {
  bool _successHandled = false;

  @override
  Widget build(BuildContext context) {
    final viewModel = context.read<JourneyViewModel>();
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final node = viewModel.node;

        if (node is SuccessNode && !_successHandled) {
          _successHandled = true;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => widget.onSuccess(),
          );
        } else if (node is! SuccessNode) {
          _successHandled = false;
        }

        return Scaffold(
          appBar: AppBar(title: const Text('Journey')),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: switch (node) {
              ContinueNode() => _ContinueNodeView(
                node: node,
                viewModel: viewModel,
                onRestart: widget.onRestart,
              ),
              ErrorNode() => _ErrorBanner(
                message: node.message,
                onRestart: widget.onRestart,
              ),
              FailureNode() => _ErrorBanner(
                message: node.cause,
                onRestart: widget.onRestart,
              ),
              SuccessNode() || null => const SizedBox.shrink(),
            },
          ),
        );
      },
    );
  }
}

class _ContinueNodeView extends StatelessWidget {
  const _ContinueNodeView({
    required this.node,
    required this.viewModel,
    required this.onRestart,
  });

  final ContinueNode node;
  final JourneyViewModel viewModel;

  /// Used when starting the journey over is not possible from the view model, which only happens
  /// before any journey was started: sends the user back to choose a journey.
  final VoidCallback onRestart;

  /// Starts the journey over so the user can pick a different identity provider, falling back to
  /// [onRestart] when there is no journey to restart.
  ///
  /// Does nothing while another request is in flight: `restart` also returns `false` for that, and
  /// that must not send the user away from a journey that is still running.
  Future<void> _chooseAnotherProvider() async {
    if (viewModel.loading) return;
    final restarted = await viewModel.restart();
    if (!restarted) onRestart();
  }

  /// Whether the shared Next button is offered. Callbacks that submit or advance the node
  /// themselves (a confirmation button, a polling timer, a device profile collection, an identity
  /// provider's sign-in) or hold it until something else happens (a suspended journey waiting for
  /// its emailed link) suppress it. This mirrors the Kotlin and SwiftUI samples' `showNext` logic,
  /// which hide it for Confirmation, SuspendedTextOutput and IdPCallback; PollingWait is suppressed
  /// here too, since a manual Next would race its auto-advance.
  ///
  /// DeviceProfile is suppressed so the journey can only advance once the profile was collected:
  /// with Next shown, a failed collection could be skipped, and the journey would continue without
  /// the profile. The view offers "Try again" instead.
  ///
  /// A node that offers a choice of providers keeps it only when the choice includes local
  /// authentication: Next is how the user takes the journey's own username-and-password path, next
  /// to the provider buttons. With social providers only, a provider button is the whole answer, and
  /// Next would submit the node without one. A choice with no providers at all keeps Next, so the
  /// user is never left with nothing to tap.
  static bool _showNext(ContinueNode node) => !node.callbacks.any(
    (callback) =>
        callback is ConfirmationCallback ||
        callback is PollingWaitCallback ||
        callback is SuspendedTextOutputCallback ||
        callback is DeviceProfileCallback ||
        callback is IdpCallback ||
        (callback is SelectIdpCallback &&
            callback.providers.isNotEmpty &&
            !callback.providers.any(
              (provider) => provider.isLocalAuthentication,
            )),
  );

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (viewModel.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: ErrorBanner(message: viewModel.error!),
            ),
          if (node.header?.isNotEmpty ?? false)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                node.header!,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          if (node.description?.isNotEmpty ?? false)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(node.description!),
            ),
          for (final callback in node.callbacks)
            Padding(
              key: ObjectKey(callback),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: switch (callback) {
                NameCallback() => NameCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                PasswordCallback() => PasswordCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                ValidatedUsernameCallback() => ValidatedUsernameCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                ValidatedPasswordCallback() => ValidatedPasswordCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                ChoiceCallback() => ChoiceCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                KbaCreateCallback() => KbaCreateCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                TermsAndConditionsCallback() => TermsAndConditionsCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                TextInputCallback() => TextInputCallbackView(
                  callback: callback,
                  onChanged: viewModel.refresh,
                ),
                TextOutputCallback() => TextOutputCallbackView(
                  callback: callback,
                ),
                SuspendedTextOutputCallback() =>
                  SuspendedTextOutputCallbackView(callback: callback),
                ConfirmationCallback() => ConfirmationCallbackView(
                  callback: callback,
                  enabled: !viewModel.loading,
                  onSelected: viewModel.next,
                ),
                PollingWaitCallback() => PollingWaitCallbackView(
                  callback: callback,
                  onTimeout: () async {
                    final ran = await viewModel.next();
                    return ran && viewModel.error == null;
                  },
                ),
                StringAttributeInputCallback() =>
                  StringAttributeInputCallbackView(
                    callback: callback,
                    onChanged: viewModel.refresh,
                  ),
                NumberAttributeInputCallback() =>
                  NumberAttributeInputCallbackView(
                    callback: callback,
                    onChanged: viewModel.refresh,
                  ),
                BooleanAttributeInputCallback() =>
                  BooleanAttributeInputCallbackView(
                    callback: callback,
                    onChanged: viewModel.refresh,
                  ),
                DeviceProfileCallback() => DeviceProfileCallbackView(
                  callback: callback,
                  // `collectDeviceProfile` returns whether the request ran; a collection that ran
                  // and failed has set the view model's error, so only both together is a success.
                  collect: () async =>
                      await viewModel.collectDeviceProfile(callback) &&
                      viewModel.error == null,
                ),
                SelectIdpCallback() => SelectIdpCallbackView(
                  callback: callback,
                  enabled: !viewModel.loading,
                  onSelected: (provider) =>
                      viewModel.selectIdp(callback, provider),
                ),
                IdpCallback() => IdpCallbackView(
                  callback: callback,
                  signIn: () => viewModel.signInWithIdp(callback),
                  onChooseAnother: _chooseAnotherProvider,
                ),
                AddOnCallback() => TextOutputCallbackView(
                  callback: TextOutputCallback(
                    type: callback.type,
                    index: callback.index,
                    message: 'Unsupported callback: ${callback.type}',
                  ),
                ),
              },
            ),
          if (_showNext(node)) ...[
            const SizedBox(height: 16),
            PrimaryButton(
              label: 'Next',
              onPressed: viewModel.next,
              loading: viewModel.loading,
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRestart});

  final String message;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: message),
        const SizedBox(height: 16),
        PrimaryButton(label: 'Try Again', onPressed: onRestart),
      ],
    );
  }
}
