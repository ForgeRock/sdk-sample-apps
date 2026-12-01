/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ping_journey/ping_journey.dart';

/// Shows a waiting state for a [PollingWaitCallback] and calls [onTimeout] once, after the
/// server-specified interval, to resubmit the node. The timer starts when the widget is first
/// built and is cancelled if it leaves the tree first (the node changed, or the user left).
class PollingWaitCallbackView extends StatefulWidget {
  const PollingWaitCallbackView({
    super.key,
    required this.callback,
    required this.onTimeout,
  });

  final PollingWaitCallback callback;
  final VoidCallback onTimeout;

  @override
  State<PollingWaitCallbackView> createState() =>
      _PollingWaitCallbackViewState();
}

class _PollingWaitCallbackViewState extends State<PollingWaitCallbackView> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.callback.waitTime, () {
      if (mounted) widget.onTimeout();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.callback.message;
    return Row(
      children: [
        const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(message.isEmpty ? 'Waiting…' : message)),
      ],
    );
  }
}
