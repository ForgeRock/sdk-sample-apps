/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ping_journey/ping_journey.dart';

/// Shows a waiting state for a [PollingWaitCallback] and calls [onTimeout] after the
/// server-specified interval to resubmit the node. The timer starts when the widget is first
/// built and is cancelled if it leaves the tree first (the node changed, or the user left).
///
/// If [onTimeout] reports that the node did not advance (the request failed, or was ignored
/// because another was in flight), the timer is re-armed: the node and so this widget stay the
/// same after a failure, so without a retry polling would stop for good. A successful submit
/// replaces the node, and with it this widget, so it needs no re-arming.
class PollingWaitCallbackView extends StatefulWidget {
  const PollingWaitCallbackView({
    super.key,
    required this.callback,
    required this.onTimeout,
  });

  final PollingWaitCallback callback;

  /// Resubmits the node; completes `true` if it advanced, `false` if it did not and polling
  /// should be retried after another interval.
  final Future<bool> Function() onTimeout;

  @override
  State<PollingWaitCallbackView> createState() =>
      _PollingWaitCallbackViewState();
}

class _PollingWaitCallbackViewState extends State<PollingWaitCallbackView> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    _timer = Timer(widget.callback.waitTime, _poll);
  }

  Future<void> _poll() async {
    if (!mounted) return;
    final advanced = await widget.onTimeout();
    if (!advanced && mounted) _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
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
