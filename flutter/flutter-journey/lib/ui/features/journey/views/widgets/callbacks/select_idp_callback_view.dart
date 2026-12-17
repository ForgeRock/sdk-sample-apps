/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:ping_external_idp/ping_external_idp.dart';

/// Renders a [SelectIdpCallback] as one button per social identity provider the server offers,
/// labelled with the provider's display name.
///
/// Picking a provider is the whole answer, so a tap calls [onSelected] to submit the node straight
/// away. The journey's own username-and-password path is not a button: it is the form the rest of
/// the page shows, and its Next button takes that path (see `JourneyViewModel.next`).
///
/// Analog of the native samples' `SelectIdpCallback` composable/view.
class SelectIdpCallbackView extends StatelessWidget {
  /// Creates the provider chooser for [callback].
  const SelectIdpCallbackView({
    super.key,
    required this.callback,
    required this.onSelected,
    this.enabled = true,
  });

  /// The callback whose [SelectIdpCallback.providers] are offered.
  final SelectIdpCallback callback;

  /// Called with the provider the user picked; records it on the callback and submits the node.
  final void Function(IdpProvider provider) onSelected;

  /// False while a request is in flight, so a double tap can't send a second answer.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final social = callback.providers
        .where((provider) => !provider.isLocalAuthentication)
        .toList();
    if (social.isEmpty) return const SizedBox.shrink();
    final offersLocal = callback.providers.any(
      (provider) => provider.isLocalAuthentication,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            offersLocal ? 'Or continue with' : 'Sign in with',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final provider in social)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              onPressed: enabled ? () => onSelected(provider) : null,
              child: Text(provider.displayName),
            ),
          ),
      ],
    );
  }
}
