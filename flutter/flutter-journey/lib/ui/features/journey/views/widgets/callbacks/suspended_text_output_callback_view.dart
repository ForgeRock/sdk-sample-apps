/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:ping_journey/ping_journey.dart';

/// Shows a [SuspendedTextOutputCallback]'s message and holds the journey there: there is nothing
/// to submit, so the shared Next button is suppressed. The journey continues when the user opens
/// the emailed link, which the app routes to `/resume`.
class SuspendedTextOutputCallbackView extends StatelessWidget {
  const SuspendedTextOutputCallbackView({super.key, required this.callback});

  final SuspendedTextOutputCallback callback;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.mark_email_unread_outlined, color: scheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(callback.message),
              const SizedBox(height: 8),
              Text(
                'Open the link in the email to continue.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
