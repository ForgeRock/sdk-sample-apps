/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ping_device_profile/ping_device_profile.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
import 'package:ping_journey/ping_journey.dart';

import 'package:flutter_journey/data/journey_repository.dart';

/// How an external identity provider's sign-in ended, from [JourneyViewModel.signInWithIdp].
enum IdpSignInResult {
  /// The user signed in and the journey moved on to its next node.
  signedIn,

  /// The user dismissed the provider's sign-in. The journey is still on the same node.
  cancelled,

  /// The sign-in failed; [JourneyViewModel.error] says why. The journey is still on the same node.
  failed,

  /// Nothing ran: another request was in flight, or there was no node to continue.
  ignored,
}

/// Drives a single Journey run: current [node], [loading] state, and any top-level [error].
/// Analog of the native samples' `JourneyViewModel` (Kotlin `JourneyViewModel.kt` /
/// SwiftUI `JourneyViewModel.swift`) — dumb state holder; node-type dispatch happens in the View.
class JourneyViewModel extends ChangeNotifier {
  /// [idpRedirectUri] is the app's return URI for external identity provider sign-in. Only the
  /// browser-based Apple flow on Android uses it; it is ignored everywhere else.
  JourneyViewModel({required this._repository, this.idpRedirectUri});

  final JourneyRepository _repository;

  /// See [JourneyViewModel.new].
  final String? idpRedirectUri;

  /// The journey the last [startJourney] began, so [restart] can start it over.
  String? _journeyName;

  JourneyNode? _node;
  bool _loading = false;
  String? _error;

  /// Completes when the request currently in flight finishes; null when idle.
  Completer<void>? _inFlight;

  JourneyNode? get node => _node;
  bool get loading => _loading;
  String? get error => _error;

  /// Every request method below returns `true` if the request ran (check [error] for whether it
  /// succeeded) and `false` if it was ignored — because another request was already in flight, or
  /// there was no node to continue. Callers must not navigate on `false`.
  Future<bool> startJourney(String name) => _run(() {
    // Recorded here, once the request is accepted, not before: a start that is ignored because
    // another request is in flight must not change which journey [restart] starts over.
    _journeyName = name;
    return _repository.startJourney(name);
  });

  /// Starts the journey [startJourney] last began over from its first node, for a user who wants
  /// to pick a different identity provider after cancelling one. Returns `false` when there is no
  /// journey to restart or a request is in flight, like the other request methods.
  Future<bool> restart() {
    final name = _journeyName;
    if (name == null) return Future.value(false);
    return startJourney(name);
  }

  Future<bool> next() {
    final current = _node;
    if (current is! ContinueNode) return Future.value(false);
    return _run(() async {
      await _chooseLocalAuthentication(current);
      return _repository.next(current);
    });
  }

  /// Submitting a node that offers a choice of identity providers, without having picked one, means
  /// the user filled in the journey's own username and password. The server only takes that path
  /// when the choice says so, so record it before submitting.
  Future<void> _chooseLocalAuthentication(ContinueNode node) async {
    for (final callback in node.callbacks.whereType<SelectIdpCallback>()) {
      if (callback.providers.any(
        (provider) => provider.isLocalAuthentication,
      )) {
        await callback.select(IdpProvider.localAuthentication);
      }
    }
  }

  /// Records [provider] as the user's choice on [callback] and submits the node — one step, since
  /// picking a provider is the whole answer. Goes through [_run] so a failure surfaces in the same
  /// error banner as any other step.
  Future<bool> selectIdp(SelectIdpCallback callback, IdpProvider provider) {
    final current = _node;
    if (current is! ContinueNode) return Future.value(false);
    return _run(() async {
      await callback.select(provider.provider);
      return _repository.next(current);
    });
  }

  /// Signs the user in with [callback]'s provider and advances the journey — one automatic step.
  ///
  /// A user who cancels is not an error: [error] stays clear and [node] stays on the same node, so
  /// the view can offer to try again or to pick another provider. Any other failure sets [error]
  /// the same way, and leaves the node where it was. That includes an [Exception] that is not a
  /// [PingException] (a platform reply the bridge could not decode, say), which is reported as an
  /// unknown sign-in failure: the sign-in starts by itself, so the user has to be left with a way
  /// out. An [Error] (a bug, such as a failed assertion) is not turned into a failure message: it
  /// propagates, and the sign-in view reports it and shows its own way out.
  Future<IdpSignInResult> signInWithIdp(IdpCallback callback) async {
    final current = _node;
    if (current is! ContinueNode) return IdpSignInResult.ignored;
    var cancelled = false;
    final ran = await _run(() async {
      try {
        await callback.authorize(redirectUri: idpRedirectUri);
      } on PingException catch (error) {
        if (!error.isCancelled) rethrow;
        cancelled = true;
        // Nothing to submit: the journey is still waiting on this node.
        return current;
      } on Exception catch (error) {
        throw PingException(
          ExternalIdpErrorCodes.authorizeError,
          'unknown',
          '$error',
        );
      }
      return _repository.next(current);
    });
    if (!ran) return IdpSignInResult.ignored;
    if (cancelled) return IdpSignInResult.cancelled;
    return _error == null ? IdpSignInResult.signedIn : IdpSignInResult.failed;
  }

  /// Runs the device profile collection for [callback] and advances the journey — one automatic
  /// step, since there is nothing for the user to fill in. Goes through [_run] so a collection
  /// failure surfaces in the same error banner as any other step.
  Future<bool> collectDeviceProfile(DeviceProfileCallback callback) {
    final current = _node;
    if (current is! ContinueNode) return Future.value(false);
    return _run(() async {
      await callback.collect();
      return _repository.next(current);
    });
  }

  /// Continues a suspended journey from [uri] — the link emailed by an Email Suspend node. On a
  /// stale or malformed link [error] is set and [node] is left as it was.
  ///
  /// A resume replaces whatever node is current, so rather than being ignored while another
  /// request is in flight (a polling submit, say) it waits for that request to finish first.
  Future<bool> resume(String uri) async {
    while (_inFlight != null) {
      await _inFlight!.future;
    }
    return _run(() => _repository.resume(uri));
  }

  Future<bool> signOff() async {
    try {
      final success = await _repository.signOff();
      if (success) {
        _node = null;
        notifyListeners();
      }
      return success;
    } on PingException catch (error) {
      // toString() (not error.message) so the on-screen banner also shows code/type.
      _error = error.toString();
      notifyListeners();
      return false;
    }
  }

  /// Notifies listeners without advancing [node] — a callback widget mutated its own field
  /// (e.g. a text field keystroke) and the view needs to rebuild, mirroring the native samples'
  /// `onNodeUpdated()`/`refresh()` convention.
  void refresh() => notifyListeners();

  Future<bool> _run(Future<JourneyNode> Function() action) async {
    // Ignore a second request while one is in flight (a double tap on a confirmation button, a
    // polling timer firing mid-submit): the native bridge applies values to whatever node is
    // current, so a duplicate would be answered against the wrong node.
    if (_loading) return false;
    _loading = true;
    _error = null;
    final inFlight = _inFlight = Completer<void>();
    notifyListeners();
    try {
      _node = await action();
    } on PingException catch (error) {
      // toString() (not error.message) so the on-screen banner also shows code/type.
      _error = error.toString();
    } finally {
      _loading = false;
      _inFlight = null;
      inFlight.complete();
      notifyListeners();
    }
    return true;
  }
}
