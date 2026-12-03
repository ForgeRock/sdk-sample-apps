/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:flutter_journey/ui/core/widgets/error_banner.dart';
import 'package:flutter_journey/ui/core/widgets/primary_button.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';

/// Landing screen for the emailed resume link: continues the suspended journey from [uri], then
/// hands off to [onResumed] (the journey screen renders whatever node comes back). A stale or
/// malformed link shows the typed error with a way back to the start instead of crashing.
class ResumeView extends StatefulWidget {
  const ResumeView({
    super.key,
    required this.uri,
    required this.onResumed,
    required this.onRestart,
  });

  /// The resume link as received, carrying the `suspendedId` query parameter.
  final String uri;

  /// Called once the journey has resumed with no error.
  final VoidCallback onResumed;

  /// Called from the "Start Over" button shown when the resume failed.
  final VoidCallback onRestart;

  @override
  State<ResumeView> createState() => _ResumeViewState();
}

class _ResumeViewState extends State<ResumeView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resume());
  }

  Future<void> _resume() async {
    final viewModel = context.read<JourneyViewModel>();
    final ran = await viewModel.resume(widget.uri);
    if (mounted && ran && viewModel.error == null) widget.onResumed();
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.read<JourneyViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Resuming')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListenableBuilder(
          listenable: viewModel,
          builder: (context, _) {
            final error = viewModel.error;
            if (error != null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ErrorBanner(message: error),
                  const SizedBox(height: 16),
                  PrimaryButton(
                    label: 'Start Over',
                    onPressed: widget.onRestart,
                  ),
                ],
              );
            }
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Resuming your journey…'),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
