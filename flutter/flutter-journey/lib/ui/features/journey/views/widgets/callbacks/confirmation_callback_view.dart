/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:ping_journey/ping_journey.dart';

/// Renders a [ConfirmationCallback]'s options as buttons. Tapping one records it on the callback
/// and calls [onSelected] to submit the node straight away — there is no separate Next tap.
class ConfirmationCallbackView extends StatelessWidget {
  const ConfirmationCallbackView({
    super.key,
    required this.callback,
    required this.onSelected,
    this.enabled = true,
  });

  final ConfirmationCallback callback;

  /// Called right after [ConfirmationCallback.selectedIndex] is set; submits the node.
  final VoidCallback onSelected;

  /// False while a submit is in flight, so a double tap can't send a second answer.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final prompt = callback.prompt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (prompt != null && prompt.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(prompt, style: Theme.of(context).textTheme.titleMedium),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (index, option) in callback.options.indexed)
              FilledButton(
                onPressed: enabled
                    ? () {
                        callback.selectedIndex = index;
                        onSelected();
                      }
                    : null,
                child: Text(option),
              ),
          ],
        ),
      ],
    );
  }
}
