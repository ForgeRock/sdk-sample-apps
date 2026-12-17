/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ping_device_profile/ping_device_profile.dart';

import 'package:flutter_journey/ui/core/widgets/primary_button.dart';

/// Renders a [DeviceProfileCallback] as an automatic "Gathering device profile…" step.
///
/// There is nothing for the user to fill in: when the view appears it runs [collect] — the
/// journey view model's collect-and-advance action — once, shows a progress indicator while it
/// runs, and shows the callback's server `message` while waiting. Collecting through the view
/// model (rather than inside the widget) keeps [PingException] flowing through the same
/// `_run`/error-banner path every other callback's submit takes.
///
/// The shared Next button is hidden for this callback, so the journey can only advance once the
/// profile has been collected. If the collection fails, the journey is still waiting on this node:
/// the error banner says why, and this view offers "Try again" rather than leaving the user on a
/// spinner with no way forward.
///
/// Analog of the native samples' `DeviceProfileCallback` composable/view (Kotlin
/// `DeviceProfileCallback.kt`, SwiftUI `DeviceProfileCallbackView.swift`), which also collect on
/// appearance and advance when done.
class DeviceProfileCallbackView extends StatefulWidget {
  /// Creates a device profile view for [callback].
  const DeviceProfileCallbackView({
    super.key,
    required this.callback,
    required this.collect,
  });

  /// The callback whose `message` may be displayed while collecting.
  final DeviceProfileCallback callback;

  /// Runs the native collection and advances the journey, and reports whether it worked: `true`
  /// once the profile was collected and the journey advanced, `false` when the collection failed
  /// (the view model has set its error) or the request was ignored. Called once when the view
  /// appears, and again for each "Try again".
  final Future<bool> Function() collect;

  @override
  State<DeviceProfileCallbackView> createState() =>
      _DeviceProfileCallbackViewState();
}

enum _Phase { collecting, failed }

class _DeviceProfileCallbackViewState extends State<DeviceProfileCallbackView> {
  _Phase _phase = _Phase.collecting;

  @override
  void initState() {
    super.initState();
    // Start after the first frame, not here: collecting updates the journey view model, which
    // notifies the widgets above this one, and that is not allowed while a frame is being built.
    // Fire-and-forget: the collection's progress is this view's spinner, and its outcome (success
    // advances the journey and replaces this view; a PingException lands in the view model's
    // error banner) is rendered elsewhere.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run());
    });
  }

  Future<void> _run() async {
    bool collected;
    try {
      collected = await widget.collect();
    } catch (error, stackTrace) {
      // The view model turns a failed collection into a result, so this is something it did not
      // expect. The collection started by itself, so show the way out instead of a spinner that
      // never ends, and still report the error rather than swallow it.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'flutter_journey',
          context: ErrorDescription('while collecting the device profile'),
        ),
      );
      collected = false;
    }
    // A collected profile has advanced the journey, which replaces this view.
    if (!mounted || collected) return;
    setState(() => _phase = _Phase.failed);
  }

  void _tryAgain() {
    setState(() => _phase = _Phase.collecting);
    unawaited(_run());
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.failed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'The device profile could not be collected.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          PrimaryButton(label: 'Try again', onPressed: _tryAgain),
        ],
      );
    }

    final message = widget.callback.message.isEmpty
        ? 'Gathering device profile...'
        : widget.callback.message;
    return Center(
      child: Column(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
