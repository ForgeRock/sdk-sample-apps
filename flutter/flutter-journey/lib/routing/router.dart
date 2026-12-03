/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:flutter_journey/config/env.dart';
import 'package:flutter_journey/routing/resume_link.dart';
import 'package:flutter_journey/ui/features/config/views/config_view.dart';
import 'package:flutter_journey/ui/features/config/views/journey_name_view.dart';
import 'package:flutter_journey/ui/features/journey/view_models/journey_view_model.dart';
import 'package:flutter_journey/ui/features/journey/views/journey_view.dart';
import 'package:flutter_journey/ui/features/resume/views/resume_view.dart';
import 'package:flutter_journey/ui/features/success/views/success_view.dart';

/// `/config` -> `/journey-name` -> `/journey` -> `/success`, plus `/resume`, which the emailed
/// magic link lands on (see [ResumeLink]) to continue a suspended journey.
final GoRouter router = buildRouter();

/// Builds the app's router; [initialLocation] is overridable so tests can start elsewhere.
GoRouter buildRouter({String initialLocation = '/config'}) => GoRouter(
  initialLocation: initialLocation,
  // The OS hands the emailed link to Flutter as an inbound route. Normalise it to `/resume`,
  // however the platform presents it (full custom-scheme URI or bare path).
  redirect: (context, state) {
    final uri = state.uri;
    if (ResumeLink.matches(uri) && state.matchedLocation != ResumeLink.path) {
      return ResumeLink.location(uri);
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/config',
      builder: (context, state) =>
          ConfigView(
            onContinue: () => context.go('/journey-name'),
            oidcConfig: Env.oidcConfig,
          ),
    ),
    GoRoute(
      path: '/journey-name',
      builder: (context, state) => JourneyNameView(
        onSubmit: (name) async {
          final started = await context.read<JourneyViewModel>().startJourney(
            name,
          );
          if (started && context.mounted) context.go('/journey');
        },
      ),
    ),
    GoRoute(
      path: '/journey',
      builder: (context, state) => JourneyView(
        onSuccess: () => context.go('/success'),
        onRestart: () => context.go('/journey-name'),
      ),
    ),
    GoRoute(
      path: ResumeLink.path,
      builder: (context, state) => ResumeView(
        // Keyed on the link so a second link arriving while this screen is up rebuilds it and
        // runs `initState` -> `resume()` again; otherwise go_router just updates the widget.
        key: ValueKey(state.uri.toString()),
        uri: state.uri.toString(),
        onResumed: () => context.go('/journey'),
        onRestart: () => context.go('/journey-name'),
      ),
    ),
    GoRoute(
      path: '/success',
      builder: (context, state) => SuccessView(
        onSignOff: () async {
          final viewModel = context.read<JourneyViewModel>();
          await viewModel.signOff();
          if (context.mounted) context.go('/journey-name');
        },
      ),
    ),
  ],
);
